using System.ComponentModel.DataAnnotations;
using System.Net.Http.Headers;
using System.Text.Json;
using CargoProof.Api.Datos;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.Identity;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using Microsoft.EntityFrameworkCore;

namespace CargoProof.Api.Modulos.Autenticacion;

public sealed class RegistroFacial
{
    public string Id { get; set; } = "";
    public Guid OrganizacionId { get; set; }
    public string DescriptorProtegido { get; set; } = "";
    public DateTimeOffset ConsentimientoUtc { get; set; }
    public DateTimeOffset ExpiraUtc { get; set; }
}
public sealed record FotoRostro([Required, MaxLength(2700000)] string FotoBase64, bool Consentimiento);
public sealed record LoginFacial([EmailAddress] string? Email, [Required, MaxLength(2700000)] string FotoBase64, bool Consentimiento);
public sealed record SolicitudRegistroFacial(
    [Required, StringLength(160, MinimumLength = 2)] string Nombre,
    [Required, EmailAddress, StringLength(200)] string Email,
    [Required, StringLength(128, MinimumLength = 12)] string Password,
    [Required, MaxLength(2700000)] string FotoBase64,
    bool Consentimiento);
public sealed record PruebaFacial(string UsuarioId, string Sesion, DateTimeOffset ExpiraUtc, DateTimeOffset EnroladoUtc);

[ApiController, Authorize, EnableRateLimiting("autenticacion"), Route("api/rostro")]
public sealed class ControladorRostro(ContextoBaseDatos datos, IHttpClientFactory clientes,
    IConfiguration configuracion, IDataProtectionProvider proteccion,
    UserManager<Usuario> usuarios, SignInManager<Usuario> acceso) : ControllerBase
{
    [AllowAnonymous, HttpPost("registro")]
    public async Task<IActionResult> RegistrarConRostro(SolicitudRegistroFacial entrada, CancellationToken ct)
    {
        if (!entrada.Consentimiento) return BadRequest("Confirme el uso de su fotografía para crear la cuenta.");
        var correo = entrada.Email.Trim().ToLowerInvariant();
        if (await usuarios.FindByEmailAsync(correo) is not null)
            return Conflict("Ya existe una cuenta registrada con ese correo.");

        var organizacion = await datos.Organizaciones.OrderBy(o => o.Id).FirstOrDefaultAsync(ct);
        if (organizacion is null)
            return Conflict("La organización inicial aún no está configurada.");

        // Validar calidad del rostro y extraer descriptor ANTES de crear el usuario.
        var extraido = await Solicitar(entrada.FotoBase64, null, ct);
        if (extraido.Error is not null) return extraido.Error;
        var descriptorJson = extraido.Datos!.Value.GetProperty("descriptor").GetRawText();

        var usuario = new Usuario
        {
            UserName = correo,
            Email = correo,
            EmailConfirmed = true,
            Nombre = entrada.Nombre.Trim(),
            OrganizacionId = organizacion.Id,
        };

        await using var tx = await datos.Database.BeginTransactionAsync(ct);
        var creado = await usuarios.CreateAsync(usuario, entrada.Password);
        if (!creado.Succeeded)
            return BadRequest(string.Join(" ", creado.Errors.Select(e => e.Description)));

        var rol = await usuarios.AddToRoleAsync(usuario, "operario");
        if (!rol.Succeeded)
            return BadRequest("No se pudo asignar el rol de operario.");

        datos.Rostros.Add(new RegistroFacial
        {
            Id = usuario.Id,
            OrganizacionId = organizacion.Id,
            DescriptorProtegido = proteccion.CreateProtector("rostro.referencia.v1").Protect(descriptorJson),
            ConsentimientoUtc = DateTimeOffset.UtcNow,
            ExpiraUtc = DateTimeOffset.UtcNow.AddDays(90),
        });
        datos.Auditoria.Add(new RegistroAuditoria
        {
            OrganizacionId = organizacion.Id,
            UsuarioId = usuario.Id,
            Accion = "usuario.registrado_movil",
            EntidadId = Guid.Parse(usuario.Id),
        });
        await datos.SaveChangesAsync(ct);
        await tx.CommitAsync();

        // El registro guarda los datos y la referencia facial, pero no otorga sesión automática.
        return StatusCode(StatusCodes.Status201Created, new
        {
            registrado = true,
            usuarioId = usuario.Id,
            nombre = usuario.Nombre,
            correo = usuario.Email,
            mensaje = "Cuenta y rostro registrados. Inicia sesión para ingresar.",
        });
    }

    [AllowAnonymous, HttpPost("login")]
    public async Task<IActionResult> IniciarConRostro(LoginFacial entrada, CancellationToken ct)
    {
        if (!entrada.Consentimiento) return BadRequest("Confirme el uso de su fotografía para iniciar sesión.");
        var protector = proteccion.CreateProtector("rostro.referencia.v1");
        Usuario? usuario;

        if (!string.IsNullOrWhiteSpace(entrada.Email))
        {
            usuario = await usuarios.FindByEmailAsync(entrada.Email.Trim());
            if (usuario is null) return Unauthorized("No existe una cuenta registrada con ese correo.");
            if (await usuarios.IsLockedOutAsync(usuario))
                return Unauthorized("La cuenta está bloqueada temporalmente por varios intentos fallidos.");

            var registro = await datos.Rostros.IgnoreQueryFilters()
                .SingleOrDefaultAsync(r => r.Id == usuario.Id && r.ExpiraUtc > DateTimeOffset.UtcNow, ct);
            if (registro is null)
                return Conflict("Esta cuenta aún no tiene rostro enrolado. Inicia sesión con correo y contraseña o solicita enrolamiento.");

            var referencia = JsonSerializer.Deserialize<float[]>(protector.Unprotect(registro.DescriptorProtegido));
            var resultado = await Solicitar(entrada.FotoBase64, referencia, ct);
            if (resultado.Error is not null) return resultado.Error;

            if (!resultado.Datos!.Value.GetProperty("coincide").GetBoolean())
            {
                await usuarios.AccessFailedAsync(usuario);
                return Unauthorized("El rostro no coincide con el usuario indicado.");
            }
        }
        else
        {
            // Identificación 1:N sin pedir correo: extrae descriptor SFace y compara contra todos los enrolados vigentes.
            var extraido = await Solicitar(entrada.FotoBase64, null, ct);
            if (extraido.Error is not null) return extraido.Error;
            var actual = JsonSerializer.Deserialize<float[]>(extraido.Datos!.Value.GetProperty("descriptor").GetRawText());
            if (actual is null || actual.Length != 128)
                return Problem("No se pudo extraer la referencia facial.", statusCode: 409);

            var vigentes = await datos.Rostros.IgnoreQueryFilters()
                .Where(r => r.ExpiraUtc > DateTimeOffset.UtcNow)
                .AsNoTracking()
                .ToListAsync(ct);
            if (vigentes.Count == 0)
                return Conflict("Aún no hay rostros enrolados. Pide al administrador que enrolle tu rostro o entra con correo y contraseña.");

            string? mejorId = null;
            double mejor = -1.0, segundo = -1.0;
            foreach (var reg in vigentes)
            {
                float[]? refVec;
                try { refVec = JsonSerializer.Deserialize<float[]>(protector.Unprotect(reg.DescriptorProtegido)); }
                catch { continue; }
                if (refVec is null || refVec.Length != actual.Length) continue;
                var puntaje = SimilitudCoseno(actual, refVec);
                if (puntaje > mejor)
                {
                    segundo = mejor;
                    mejor = puntaje;
                    mejorId = reg.Id;
                }
                else if (puntaje > segundo)
                {
                    segundo = puntaje;
                }
            }

            if (mejorId is null || mejor < 0.42 || (vigentes.Count > 1 && mejor - segundo < 0.06))
                return Unauthorized("No te reconocimos con suficiente certeza. Mejora la iluminación o ingresa con correo y contraseña.");

            usuario = await usuarios.FindByIdAsync(mejorId);
            if (usuario is null) return Unauthorized("Cuenta no disponible.");
            if (await usuarios.IsLockedOutAsync(usuario))
                return Unauthorized("La cuenta está bloqueada temporalmente por varios intentos fallidos.");
        }

        await usuarios.ResetAccessFailedCountAsync(usuario);
        datos.Auditoria.Add(new RegistroAuditoria
        {
            OrganizacionId = usuario.OrganizacionId,
            UsuarioId = usuario.Id,
            Accion = "rostro.login",
            EntidadId = Guid.Parse(usuario.Id),
        });
        await datos.SaveChangesAsync(ct);

        acceso.AuthenticationScheme = IdentityConstants.BearerScheme;
        await acceso.SignInAsync(usuario, isPersistent: false);
        return new EmptyResult();
    }

    private static double SimilitudCoseno(float[] a, float[] b)
    {
        double punto = 0, na = 0, nb = 0;
        for (int i = 0; i < a.Length; i++)
        {
            punto += a[i] * b[i];
            na += a[i] * a[i];
            nb += b[i] * b[i];
        }
        var denom = Math.Sqrt(na) * Math.Sqrt(nb);
        return denom > 1e-9 ? punto / denom : -1.0;
    }

    [HttpGet("estado")]
    public async Task<IActionResult> Estado(CancellationToken ct) => Ok(new
    { enrolado = await datos.Rostros.AnyAsync(r => r.Id == datos.UsuarioActual && r.ExpiraUtc > DateTimeOffset.UtcNow, ct),
      limitacion = "Sin prueba de vida; uso supervisado. Referencia retenida hasta 90 días o revocación." });

    [HttpPost("enrolar/{usuarioId}")]
    public async Task<IActionResult> Enrolar(string usuarioId, FotoRostro entrada, CancellationToken ct)
    {
        if (usuarioId != datos.UsuarioActual && !User.IsInRole("administrador")) return Forbid();
        if (!entrada.Consentimiento) return BadRequest("Se requiere consentimiento informado de la persona presente.");
        if (!await datos.Users.AnyAsync(u => u.Id == usuarioId && u.OrganizacionId == datos.OrganizacionActual, ct)) return NotFound();
        var resultado = await Solicitar(entrada.FotoBase64, null, ct);
        if (resultado.Error is not null) return resultado.Error;
        var registro = await datos.Rostros.SingleOrDefaultAsync(r => r.Id == usuarioId, ct);
        if (registro is null) { registro = new() { Id = usuarioId, OrganizacionId = datos.OrganizacionActual }; datos.Rostros.Add(registro); }
        registro.DescriptorProtegido = proteccion.CreateProtector("rostro.referencia.v1")
            .Protect(resultado.Datos!.Value.GetProperty("descriptor").GetRawText());
        registro.ConsentimientoUtc = DateTimeOffset.UtcNow; registro.ExpiraUtc = DateTimeOffset.UtcNow.AddDays(90);
        datos.Auditar("rostro.enrolado", Guid.Parse(usuarioId)); await datos.SaveChangesAsync(ct);
        return Ok(new { registro.ExpiraUtc });
    }

    [HttpDelete("{usuarioId}")]
    public async Task<IActionResult> Revocar(string usuarioId, CancellationToken ct)
    {
        if (usuarioId != datos.UsuarioActual && !User.IsInRole("administrador")) return Forbid();
        var registro = await datos.Rostros.SingleOrDefaultAsync(r => r.Id == usuarioId, ct);
        if (registro is null) return NotFound();
        datos.Rostros.Remove(registro); datos.Auditar("rostro.revocado", Guid.Parse(usuarioId));
        await datos.SaveChangesAsync(ct); return NoContent();
    }

    [HttpPost("verificar")]
    public async Task<IActionResult> Verificar(FotoRostro entrada, CancellationToken ct)
    {
        if (!entrada.Consentimiento) return BadRequest("Confirme el uso de su fotografía para esta comparación.");
        var registro = await datos.Rostros.SingleOrDefaultAsync(r => r.Id == datos.UsuarioActual, ct);
        if (registro is null || registro.ExpiraUtc <= DateTimeOffset.UtcNow) return Conflict("Solicite enrolamiento presencial al administrador.");
        var referencia = JsonSerializer.Deserialize<float[]>(proteccion.CreateProtector("rostro.referencia.v1").Unprotect(registro.DescriptorProtegido));
        var resultado = await Solicitar(entrada.FotoBase64, referencia, ct);
        if (resultado.Error is not null) return resultado.Error;
        datos.Auditar("rostro.comparado", Guid.Parse(datos.UsuarioActual)); await datos.SaveChangesAsync(ct);
        if (!resultado.Datos!.Value.GetProperty("coincide").GetBoolean()) return Unauthorized("El rostro no coincide.");
        var expira = DateTimeOffset.UtcNow.AddHours(1);
        var prueba = new PruebaFacial(datos.UsuarioActual, SesionFacial.Huella(Request), expira, registro.ConsentimientoUtc);
        return Ok(new { prueba = proteccion.CreateProtector("rostro.sesion.v1").Protect(JsonSerializer.Serialize(prueba)), expiraUtc = expira });
    }

    private async Task<(JsonElement? Datos, IActionResult? Error)> Solicitar(string foto, float[]? referencia, CancellationToken ct)
    {
        var secreto = configuracion["Vision:Secreto"];
        if (string.IsNullOrEmpty(secreto) || secreto.Length < 32) return (null, Problem("Configure el servicio de visión.", statusCode: 503));
        using var solicitud = new HttpRequestMessage(HttpMethod.Post, "rostro");
        solicitud.Headers.Authorization = new AuthenticationHeaderValue("Bearer", secreto);
        solicitud.Content = JsonContent.Create(new { fotoBase64 = foto, referencia });
        try
        {
            using var cliente = clientes.CreateClient("vision");
            cliente.Timeout = TimeSpan.FromSeconds(30);
            using var respuesta = await cliente.SendAsync(solicitud, ct);
            if (!respuesta.IsSuccessStatusCode)
            {
                string? detalle = null;
                try
                {
                    var err = await respuesta.Content.ReadFromJsonAsync<JsonElement>(ct);
                    if (err.ValueKind == JsonValueKind.Object && err.TryGetProperty("detail", out var d))
                        detalle = d.GetString();
                }
                catch { /* Usar mensaje por defecto */ }
                return (null, Problem(detalle ?? "No se pudo validar el rostro. Mejora la iluminación e inténtalo de nuevo.", statusCode: (int)respuesta.StatusCode));
            }
            return (await respuesta.Content.ReadFromJsonAsync<JsonElement>(ct), null);
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException && !ct.IsCancellationRequested)
        { return (null, Problem("Servicio facial no disponible.", statusCode: 503)); }
    }
}

public static class SesionFacial
{
    public static string Huella(HttpRequest request) => Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
        System.Text.Encoding.UTF8.GetBytes(request.Headers.Authorization.ToString())));
}

public sealed class LimpiezaRostros(IServiceScopeFactory alcances, ILogger<LimpiezaRostros> log) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken ct)
    {
        using var reloj = new PeriodicTimer(TimeSpan.FromHours(1));
        do
        {
            try
            {
                using var alcance = alcances.CreateScope();
                await alcance.ServiceProvider.GetRequiredService<ContextoBaseDatos>().Rostros.IgnoreQueryFilters()
                    .Where(r => r.ExpiraUtc <= DateTimeOffset.UtcNow).ExecuteDeleteAsync(ct);
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested) { return; }
            catch (Exception e) { log.LogWarning(e, "No se pudieron eliminar las referencias faciales vencidas; se reintentará."); }
        } while (await reloj.WaitForNextTickAsync(ct));
    }
}
