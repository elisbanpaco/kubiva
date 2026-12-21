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

[ApiController, Route("api")]
public sealed class ControladorAutenticacion(ContextoBaseDatos datos, UserManager<Usuario> usuarios,
    SignInManager<Usuario> sesiones) : ControllerBase
{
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
    public async Task<IActionResult> Listar(CancellationToken ct) => Ok(await datos.Users.AsNoTracking()
        .Where(x => x.OrganizacionId == datos.OrganizacionActual)
        .Select(x => new { x.Id, x.Nombre, x.Email }).Take(200).ToListAsync(ct));

    [Authorize(Roles = "administrador"), HttpPost("usuarios")]
    public async Task<IActionResult> Crear(CrearUsuario entrada)
    {
        if (entrada.Rol is not ("administrador" or "operario" or "repartidor")) return BadRequest("Rol no válido.");
        if (string.IsNullOrWhiteSpace(entrada.Nombre)) return BadRequest("Nombre obligatorio.");
        await using var transaccion = await datos.Database.BeginTransactionAsync();
        var usuario = new Usuario { Email = entrada.Correo, UserName = entrada.Correo,
            Nombre = entrada.Nombre.Trim(), OrganizacionId = datos.OrganizacionActual, EmailConfirmed = true };
        var resultado = await usuarios.CreateAsync(usuario, entrada.Clave);
        if (!resultado.Succeeded) return BadRequest(new { errores = resultado.Errors.Select(x => x.Description) });
        resultado = await usuarios.AddToRoleAsync(usuario, entrada.Rol);
        if (!resultado.Succeeded) return BadRequest(new { errores = resultado.Errors.Select(x => x.Description) });
        datos.Auditar("usuario.creado", Guid.Parse(usuario.Id));
        await datos.SaveChangesAsync();
        await transaccion.CommitAsync();
        return Created($"/api/usuarios/{usuario.Id}", new { usuario.Id, usuario.Nombre, usuario.Email });
    }

    [Authorize(Roles = "administrador"), HttpGet("auditoria")]
    public async Task<IActionResult> Auditoria(CancellationToken ct) => Ok(await datos.Auditoria.AsNoTracking()
        .OrderByDescending(x => x.InstanteUtc).Take(200).ToListAsync(ct));
}
