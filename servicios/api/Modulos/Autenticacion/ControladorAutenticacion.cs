using System.ComponentModel.DataAnnotations;
using CargoProof.Api.Datos;
using Microsoft.AspNetCore.Antiforgery;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Identity;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace CargoProof.Api.Modulos.Autenticacion;

public sealed record CrearUsuario([Required, EmailAddress] string Correo,
    [Required, StringLength(160, MinimumLength = 1)] string Nombre,
    [Required, StringLength(128, MinimumLength = 12)] string Clave, [Required] string Rol);

public sealed record ActualizarUsuario([Required, EmailAddress] string Correo,
    [Required, StringLength(160, MinimumLength = 1)] string Nombre,
    [Required] string Rol, [StringLength(128, MinimumLength = 12)] string? Clave);

[ApiController, Route("api")]
public sealed class ControladorAutenticacion(ContextoBaseDatos datos, UserManager<Usuario> usuarios,
    SignInManager<Usuario> sesiones) : ControllerBase
{
    private static readonly HashSet<string> RolesValidos = ["administrador", "operario", "repartidor"];

    [HttpGet("autenticacion/csrf")]
    public IActionResult Csrf([FromServices] IAntiforgery proteccion)
    {
        Response.Headers.CacheControl = "no-store";
        return Ok(new { token = proteccion.GetAndStoreTokens(HttpContext).RequestToken });
    }

    [Authorize, HttpGet("autenticacion/yo")]
    public async Task<IActionResult> Yo()
    {
        var usuario = await usuarios.GetUserAsync(User);
        return usuario is null ? Unauthorized() : Ok(new { usuario.Id, usuario.Nombre, usuario.Email,
            usuario.OrganizacionId, roles = await usuarios.GetRolesAsync(usuario),
            verificacionFacial = await datos.Rostros.AnyAsync(r => r.Id == usuario.Id && r.ExpiraUtc > DateTimeOffset.UtcNow)
                ? "enrolado" : "requiere_enrolamiento" });
    }

    [Authorize, HttpPost("autenticacion/salir")]
    public async Task<IActionResult> Salir()
    {
        await sesiones.SignOutAsync();
        return NoContent();
    }

    [Authorize(Roles = "administrador,operario"), HttpGet("usuarios/operadores")]
    public async Task<IActionResult> Operadores(CancellationToken ct)
    {
        var consulta = from usuario in datos.Users
                       join ur in datos.UserRoles on usuario.Id equals ur.UserId
                       join rol in datos.Roles on ur.RoleId equals rol.Id
                       where usuario.OrganizacionId == datos.OrganizacionActual &&
                           (rol.Name == "operario" || rol.Name == "administrador") &&
                           (User.IsInRole("administrador") || usuario.Id == datos.UsuarioActual)
                       select new { usuario.Id, usuario.Nombre };
        return Ok(await consulta.Distinct().ToListAsync(ct));
    }

    [Authorize(Roles = "administrador"), HttpGet("usuarios")]
    public async Task<IActionResult> Listar(CancellationToken ct)
    {
        var lista = await datos.Users.AsNoTracking()
            .Where(x => x.OrganizacionId == datos.OrganizacionActual)
            .OrderBy(x => x.Nombre)
            .Take(200)
            .Select(x => new
            {
                x.Id,
                x.Nombre,
                x.Email,
                rol = (from ur in datos.UserRoles
                       join r in datos.Roles on ur.RoleId equals r.Id
                       where ur.UserId == x.Id
                       select r.Name).FirstOrDefault() ?? "operario",
                enrolado = datos.Rostros.Any(r => r.Id == x.Id && r.ExpiraUtc > DateTimeOffset.UtcNow),
            })
            .ToListAsync(ct);
        return Ok(lista);
    }

    [Authorize(Roles = "administrador"), HttpPost("usuarios")]
    public async Task<IActionResult> Crear(CrearUsuario entrada)
    {
        if (!RolesValidos.Contains(entrada.Rol)) return BadRequest("Rol no válido.");
        if (string.IsNullOrWhiteSpace(entrada.Nombre)) return BadRequest("Nombre obligatorio.");
        await using var transaccion = await datos.Database.BeginTransactionAsync();
        var usuario = new Usuario { Email = entrada.Correo.Trim(), UserName = entrada.Correo.Trim(),
            Nombre = entrada.Nombre.Trim(), OrganizacionId = datos.OrganizacionActual, EmailConfirmed = true };
        var resultado = await usuarios.CreateAsync(usuario, entrada.Clave);
        if (!resultado.Succeeded) return BadRequest(new { errores = resultado.Errors.Select(x => x.Description) });
        resultado = await usuarios.AddToRoleAsync(usuario, entrada.Rol);
        if (!resultado.Succeeded) return BadRequest(new { errores = resultado.Errors.Select(x => x.Description) });
        datos.Auditar("usuario.creado", Guid.Parse(usuario.Id));
        await datos.SaveChangesAsync();
        await transaccion.CommitAsync();
        return Created($"/api/usuarios/{usuario.Id}", new { usuario.Id, usuario.Nombre, usuario.Email, rol = entrada.Rol, enrolado = false });
    }

    [Authorize(Roles = "administrador"), HttpPut("usuarios/{id}")]
    public async Task<IActionResult> Actualizar(string id, ActualizarUsuario entrada, CancellationToken ct)
    {
        if (!RolesValidos.Contains(entrada.Rol)) return BadRequest("Rol no válido.");
        if (string.IsNullOrWhiteSpace(entrada.Nombre)) return BadRequest("Nombre obligatorio.");
        var usuario = await datos.Users.SingleOrDefaultAsync(x => x.Id == id && x.OrganizacionId == datos.OrganizacionActual, ct);
        if (usuario is null) return NotFound();
        if (usuario.Id == datos.UsuarioActual && entrada.Rol != "administrador")
            return Conflict("No puede quitarse el rol administrador a su propia cuenta.");

        await using var transaccion = await datos.Database.BeginTransactionAsync(ct);
        usuario.Nombre = entrada.Nombre.Trim();
        var correoLimpio = entrada.Correo.Trim();
        if (!string.Equals(usuario.Email, correoLimpio, StringComparison.OrdinalIgnoreCase))
        {
            var rCorreo = await usuarios.SetEmailAsync(usuario, correoLimpio);
            if (!rCorreo.Succeeded) return BadRequest(new { errores = rCorreo.Errors.Select(x => x.Description) });
            var rUser = await usuarios.SetUserNameAsync(usuario, correoLimpio);
            if (!rUser.Succeeded) return BadRequest(new { errores = rUser.Errors.Select(x => x.Description) });
        }
        var rUpdate = await usuarios.UpdateAsync(usuario);
        if (!rUpdate.Succeeded) return BadRequest(new { errores = rUpdate.Errors.Select(x => x.Description) });

        var rolesActuales = await usuarios.GetRolesAsync(usuario);
        if (!rolesActuales.SequenceEqual([entrada.Rol]))
        {
            if (rolesActuales.Count > 0)
            {
                var rQuitar = await usuarios.RemoveFromRolesAsync(usuario, rolesActuales);
                if (!rQuitar.Succeeded) return BadRequest(new { errores = rQuitar.Errors.Select(x => x.Description) });
            }
            var rAgregar = await usuarios.AddToRoleAsync(usuario, entrada.Rol);
            if (!rAgregar.Succeeded) return BadRequest(new { errores = rAgregar.Errors.Select(x => x.Description) });
        }

        if (!string.IsNullOrWhiteSpace(entrada.Clave))
        {
            var token = await usuarios.GeneratePasswordResetTokenAsync(usuario);
            var rClave = await usuarios.ResetPasswordAsync(usuario, token, entrada.Clave);
            if (!rClave.Succeeded) return BadRequest(new { errores = rClave.Errors.Select(x => x.Description) });
            await usuarios.SetLockoutEndDateAsync(usuario, null);
            await usuarios.ResetAccessFailedCountAsync(usuario);
        }

        datos.Auditar("usuario.actualizado", Guid.Parse(usuario.Id));
        await datos.SaveChangesAsync(ct);
        await transaccion.CommitAsync();
        return Ok(new { usuario.Id, usuario.Nombre, usuario.Email, rol = entrada.Rol });
    }

    [Authorize(Roles = "administrador"), HttpDelete("usuarios/{id}")]
    public async Task<IActionResult> Eliminar(string id, CancellationToken ct)
    {
        if (id == datos.UsuarioActual) return Conflict("No puede eliminar su propia cuenta.");
        var usuario = await datos.Users.SingleOrDefaultAsync(x => x.Id == id && x.OrganizacionId == datos.OrganizacionActual, ct);
        if (usuario is null) return NotFound();
        if (await datos.Pedidos.AnyAsync(p => p.CreadoPorId == id || p.OperadorId == id, ct))
            return Conflict("El usuario tiene pedidos asociados en el historial y no puede eliminarse.");

        await using var transaccion = await datos.Database.BeginTransactionAsync(ct);
        var resultado = await usuarios.DeleteAsync(usuario);
        if (!resultado.Succeeded) return BadRequest(new { errores = resultado.Errors.Select(x => x.Description) });
        datos.Auditar("usuario.eliminado", Guid.Parse(id));
        await datos.SaveChangesAsync(ct);
        await transaccion.CommitAsync();
        return NoContent();
    }

    [Authorize(Roles = "administrador"), HttpGet("auditoria")]
    public async Task<IActionResult> Auditoria(CancellationToken ct) => Ok(await datos.Auditoria.AsNoTracking()
        .OrderByDescending(x => x.InstanteUtc).Take(200).ToListAsync(ct));
}
