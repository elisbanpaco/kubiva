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
public sealed record LoginFacial([Required, EmailAddress] string Email, [Required, MaxLength(2700000)] string FotoBase64, bool Consentimiento);
public sealed record PruebaFacial(string UsuarioId, string Sesion, DateTimeOffset ExpiraUtc, DateTimeOffset EnroladoUtc);

[ApiController, Authorize, EnableRateLimiting("autenticacion"), Route("api/rostro")]
public sealed class ControladorRostro(ContextoBaseDatos datos, IHttpClientFactory clientes,
    IConfiguration configuracion, IDataProtectionProvider proteccion,
    UserManager<Usuario> usuarios, SignInManager<Usuario> acceso) : ControllerBase
{
    [AllowAnonymous, HttpPost("login")]
    public async Task<IActionResult> IniciarConRostro(LoginFacial entrada, CancellationToken ct)
    {
        if (!entrada.Consentimiento) return BadRequest("Confirme el uso de su fotografía para iniciar sesión.");
        var usuario = await usuarios.FindByEmailAsync(entrada.Email.Trim());
        if (usuario is null) return Unauthorized("No existe una cuenta registrada con ese correo.");
        if (await usuarios.IsLockedOutAsync(usuario))
            return Unauthorized("La cuenta está bloqueada temporalmente por varios intentos fallidos.");

        var registro = await datos.Rostros.IgnoreQueryFilters()
            .SingleOrDefaultAsync(r => r.Id == usuario.Id && r.ExpiraUtc > DateTimeOffset.UtcNow, ct);
        if (registro is null)
            return Conflict("Esta cuenta aún no tiene rostro enrolado. Inicia sesión con correo y contraseña o solicita enrolamiento.");

        var referencia = JsonSerializer.Deserialize<float[]>(
            proteccion.CreateProtector("rostro.referencia.v1").Unprotect(registro.DescriptorProtegido));
        var resultado = await Solicitar(entrada.FotoBase64, referencia, ct);
        if (resultado.Error is not null) return resultado.Error;

        if (!resultado.Datos!.Value.GetProperty("coincide").GetBoolean())
        {
            await usuarios.AccessFailedAsync(usuario);
            return Unauthorized("El rostro no coincide con el usuario indicado.");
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

    [HttpGet("estado")]
    public async Task<IActionResult> Estado(CancellationToken ct) => Ok(new
    { enrolado = await datos.Rostros.AnyAsync(r => r.Id == datos.UsuarioActual && r.ExpiraUtc > DateTimeOffset.UtcNow, ct),
      limitacion = "Sin prueba de vida; uso supervisado. Referencia retenida hasta 90 días o revocación." });

    [HttpPost("enrolar/{usuarioId}"), Authorize(Roles = "administrador")]
    public async Task<IActionResult> Enrolar(string usuarioId, FotoRostro entrada, CancellationToken ct)
    {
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
            if (!respuesta.IsSuccessStatusCode) return (null, Problem("No se pudo comparar el rostro. Revise foto, modelos y servicio de visión.", statusCode: 409));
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
