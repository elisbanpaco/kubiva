using System.ComponentModel.DataAnnotations;
using System.Net.Http.Headers;
using CargoProof.Api.Datos;
using CargoProof.Api.Modulos.Pedidos;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using Microsoft.EntityFrameworkCore;

namespace CargoProof.Api.Modulos.Inspecciones;

public sealed record IniciarEstacion(Guid PedidoId, [Required, MinLength(4), MaxLength(4)] double[] Roi);

[ApiController, Authorize(Roles = "administrador,operario"), Route("api/vision")]
public sealed class ControladorVision(ContextoBaseDatos datos, IHttpClientFactory clientes, IConfiguration configuracion) : ControllerBase
{
    [HttpGet("estado")]
    public Task<IActionResult> Estado(CancellationToken ct) => Solicitar(HttpMethod.Get, "estado", null, ct);

    [HttpGet("observacion")]
    public Task<IActionResult> Observacion(CancellationToken ct) => Solicitar(HttpMethod.Get, "observacion", null, ct);

    [HttpGet("fotograma"), EnableRateLimiting("previsualizacion")]
    public Task<IActionResult> Fotograma(CancellationToken ct) => Solicitar(HttpMethod.Get, "camara/fotograma", null, ct);

    [HttpPost("iniciar")]
    public async Task<IActionResult> Iniciar(IniciarEstacion entrada, CancellationToken ct)
    {
        if (entrada.Roi.Any(x => !double.IsFinite(x) || x < 0 || x > 1)
            || entrada.Roi[2] <= entrada.Roi[0] || entrada.Roi[3] <= entrada.Roi[1])
            return BadRequest("Región normalizada no válida.");
        var pedido = await datos.Pedidos.SingleOrDefaultAsync(x => x.Id == entrada.PedidoId, ct);
        if (pedido is null) return NotFound();
        if (pedido.Estado != EstadoPedido.EnPreparacion) return Conflict("Inicie primero la preparación del pedido.");
        if (pedido.OperadorId != datos.UsuarioActual) return Conflict("La cuenta debe ser el responsable seleccionado del pedido.");
        var resultado = await Solicitar(HttpMethod.Post, "camara/iniciar", new
        {
            entrada.PedidoId, operadorId = datos.UsuarioActual, organizacionId = datos.OrganizacionActual, entrada.Roi
        }, ct);
        if (resultado is ContentResult { StatusCode: >= 200 and < 300 })
        {
            datos.Auditar("estacion.captura_solicitada", pedido.Id);
            await datos.SaveChangesAsync(ct);
        }
        return resultado;
    }

    [HttpPost("detener")]
    public async Task<IActionResult> Detener(CancellationToken ct)
    {
        var resultado = await Solicitar(HttpMethod.Post, "camara/detener", new { }, ct);
        if (resultado is ContentResult { StatusCode: >= 200 and < 300 })
        {
            datos.Auditar("estacion.captura_detenida", Guid.Empty);
            await datos.SaveChangesAsync(ct);
        }
        return resultado;
    }

    private async Task<IActionResult> Solicitar(HttpMethod metodo, string ruta, object? cuerpo, CancellationToken ct)
    {
        var secreto = configuracion["Vision:Secreto"];
        if (string.IsNullOrWhiteSpace(secreto) || secreto.Length < 32)
            return Problem("Configure el secreto interno de visión antes de usar la estación.", statusCode: 503);
        using var solicitud = new HttpRequestMessage(metodo, ruta);
        solicitud.Headers.Authorization = new AuthenticationHeaderValue("Bearer", secreto);
        solicitud.Headers.Add("X-Organizacion-Id", datos.OrganizacionActual.ToString());
        if (cuerpo is not null) solicitud.Content = JsonContent.Create(cuerpo);
        try
        {
            using var respuesta = await clientes.CreateClient("vision").SendAsync(solicitud, HttpCompletionOption.ResponseHeadersRead, ct);
            await respuesta.Content.LoadIntoBufferAsync(1_100_000, ct);
            Response.Headers.CacheControl = "no-store";
            if (respuesta.IsSuccessStatusCode && respuesta.Content.Headers.ContentType?.MediaType == "image/jpeg")
                return File(await respuesta.Content.ReadAsByteArrayAsync(ct), "image/jpeg");
            if (respuesta.Content.Headers.ContentType?.MediaType != "application/json")
                return Problem("El motor de visión devolvió una respuesta incompatible.", statusCode: 502);
            return new ContentResult { Content = await respuesta.Content.ReadAsStringAsync(ct),
                ContentType = "application/json", StatusCode = (int)respuesta.StatusCode };
        }
        catch (Exception error) when (error is HttpRequestException || error is TaskCanceledException && !ct.IsCancellationRequested)
        {
            return Problem("Motor de visión no disponible. Revise proceso, URL y secreto interno.", statusCode: 503);
        }
    }
}
