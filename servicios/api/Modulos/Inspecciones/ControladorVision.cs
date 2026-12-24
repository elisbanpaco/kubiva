using System.ComponentModel.DataAnnotations;
using System.Net.Http.Headers;
using CargoProof.Api.Datos;
using CargoProof.Api.Modulos.Pedidos;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using Microsoft.EntityFrameworkCore;
using System.Text.Json;
using CargoProof.Api.Modulos.Logistica;

namespace CargoProof.Api.Modulos.Inspecciones;

public sealed record ZonaPersonalDto(
    [Required, StringLength(40, MinimumLength = 1)] string Id,
    [Required, StringLength(40, MinimumLength = 1)] string Nombre,
    [Required, MinLength(4), MaxLength(4)] double[] Rect);
public sealed record IniciarPersonalEstacion(List<ZonaPersonalDto>? Zonas = null, string? Fuente = null);
public sealed record ActualizarZonasPersonal(List<ZonaPersonalDto> Zonas);

public sealed record IniciarEstacion(Guid PedidoId, [Required, MinLength(4), MaxLength(4)] double[] Roi,
    string Modo = "inspeccion", string ClaseCarga = "", double Linea = .5, string? Fuente = null);
public sealed record ConfirmarEstacion(Guid PedidoId, bool ContenidoVisible);

[ApiController, Authorize(Roles = "administrador,operario"), Route("api/vision")]
public sealed class ControladorVision(ContextoBaseDatos datos, IHttpClientFactory clientes, IConfiguration configuracion,
    EstadoOperacion estado, BusEventosOperacion eventos) : ControllerBase
{
    [HttpGet("camaras")]
    public Task<IActionResult> Camaras(CancellationToken ct) => Solicitar(HttpMethod.Get, "camaras", null, ct);

    [HttpGet("estado")]
    public Task<IActionResult> Estado(CancellationToken ct) => Solicitar(HttpMethod.Get, "estado", null, ct);

    [HttpGet("observacion")]
    public Task<IActionResult> Observacion(CancellationToken ct) => Solicitar(HttpMethod.Get, "observacion", null, ct);

    [HttpGet("fotograma"), EnableRateLimiting("previsualizacion")]
    public Task<IActionResult> Fotograma(CancellationToken ct) => Solicitar(HttpMethod.Get, "camara/fotograma", null, ct);

    [HttpGet("stream")]
    public Task Stream([FromQuery] string vista = "ambos", CancellationToken ct = default)
    {
        var vistaValida = vista is "ambos" or "calor" or "trayectorias" or "crudo" ? vista : "ambos";
        return TransmitirStreamAsync($"camara/stream?vista={vistaValida}", ct);
    }

    [HttpGet("personal/stream"), Authorize(Roles = "administrador")]
    public Task StreamPersonal([FromQuery] string vista = "ambos", CancellationToken ct = default)
    {
        var vistaValida = vista is "ambos" or "calor" or "trayectorias" or "crudo" ? vista : "ambos";
        return TransmitirStreamAsync($"personal/stream?vista={vistaValida}", ct);
    }

    private async Task TransmitirStreamAsync(string ruta, CancellationToken ct)
    {
        var secreto = configuracion["Vision:Secreto"];
        if (string.IsNullOrWhiteSpace(secreto) || secreto.Length < 32)
        {
            Response.StatusCode = 503;
            return;
        }
        using var solicitud = new HttpRequestMessage(HttpMethod.Get, ruta);
        solicitud.Headers.Authorization = new AuthenticationHeaderValue("Bearer", secreto);
        solicitud.Headers.Add("X-Organizacion-Id", datos.OrganizacionActual.ToString());
        try
        {
            using var respuesta = await clientes.CreateClient("vision-stream")
                .SendAsync(solicitud, HttpCompletionOption.ResponseHeadersRead, ct);
            if (!respuesta.IsSuccessStatusCode)
            {
                Response.StatusCode = (int)respuesta.StatusCode;
                return;
            }
            Response.StatusCode = 200;
            Response.ContentType = respuesta.Content.Headers.ContentType?.ToString()
                ?? "multipart/x-mixed-replace; boundary=frame";
            Response.Headers.CacheControl = "no-store";
            Response.Headers["X-Accel-Buffering"] = "no";
            await using var origen = await respuesta.Content.ReadAsStreamAsync(ct);
            var buffer = new byte[16 * 1024];
            int leidos;
            while ((leidos = await origen.ReadAsync(buffer.AsMemory(0, buffer.Length), ct)) > 0)
            {
                await Response.Body.WriteAsync(buffer.AsMemory(0, leidos), ct);
                await Response.Body.FlushAsync(ct);
            }
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            // Cliente web cerró la vista o detuvo la cámara.
        }
        catch (HttpRequestException)
        {
            if (!Response.HasStarted) Response.StatusCode = 503;
        }
    }

    [HttpPost("iniciar")]
    public async Task<IActionResult> Iniciar(IniciarEstacion entrada, CancellationToken ct)
    {
        if (estado.EstaPausado(datos.OrganizacionActual))
            return Conflict("Operación en pausa (receso). Reanúdela desde el panel para iniciar la detección.");
        if (entrada.Roi.Any(x => !double.IsFinite(x) || x < 0 || x > 1)
            || entrada.Roi[2] <= entrada.Roi[0] || entrada.Roi[3] <= entrada.Roi[1])
            return BadRequest("Región normalizada no válida.");
        var pedido = await datos.Pedidos.SingleOrDefaultAsync(x => x.Id == entrada.PedidoId, ct);
        if (pedido is null) return NotFound();
        if (entrada.Modo is not ("inspeccion" or "carga") || !double.IsFinite(entrada.Linea) || entrada.Linea is < .1 or > .9)
            return BadRequest("Modo o línea no válidos.");
        if (entrada.Modo == "inspeccion" && pedido.Estado != EstadoPedido.EnPreparacion
            || entrada.Modo == "carga" && pedido.Estado != EstadoPedido.Medido)
            return Conflict("La inspección requiere preparación; la carga requiere un pedido medido.");
        if (pedido.OperadorId != datos.UsuarioActual && !User.IsInRole("administrador"))
            return Conflict("La cuenta debe ser el responsable seleccionado del pedido o administrador.");
        var resultado = await Solicitar(HttpMethod.Post, "camara/iniciar", new
        {
            entrada.PedidoId, operadorId = datos.UsuarioActual, organizacionId = datos.OrganizacionActual,
            entrada.Roi, entrada.Modo, entrada.ClaseCarga, entrada.Linea, fuente = entrada.Fuente
        }, ct);
        if (resultado is ContentResult { StatusCode: >= 200 and < 300 })
        {
            datos.Auditar("estacion.captura_solicitada", pedido.Id);
            await datos.SaveChangesAsync(ct);
        }
        return resultado;
    }

    [HttpPost("confirmar")]
    public async Task<IActionResult> Confirmar(ConfirmarEstacion entrada, CancellationToken ct)
    {
        if (estado.EstaPausado(datos.OrganizacionActual))
            return Conflict("Operación en pausa (receso). Reanúdela para registrar evidencias.");
        var pedido = await datos.Pedidos.Include(x => x.Lineas).ThenInclude(x => x.Producto)
            .SingleOrDefaultAsync(x => x.Id == entrada.PedidoId, ct);
        if (pedido is null) return NotFound();
        if (pedido.OperadorId != datos.UsuarioActual && !User.IsInRole("administrador")) return Forbid();
        if (pedido.Estado is not (EstadoPedido.EnPreparacion or EstadoPedido.Medido)) return Conflict("Estado no válido para confirmar la estación.");
        var respuesta = await Solicitar(HttpMethod.Get, "evidencia", null, ct);
        if (respuesta is not ContentResult { StatusCode: 200 } contenido) return respuesta;
        using var documento = JsonDocument.Parse(contenido.Content!);
        var raiz = documento.RootElement;
        var obs = raiz.GetProperty("observacion");
        if (obs.GetProperty("pedidoId").GetGuid() != pedido.Id
            || obs.GetProperty("organizacionId").GetGuid() != datos.OrganizacionActual
            || obs.GetProperty("operadorId").GetString() != datos.UsuarioActual) return Conflict("La estación pertenece a otro contexto.");
        var fecha = obs.GetProperty("instanteUtc").GetDateTimeOffset();
        if ((DateTimeOffset.UtcNow - fecha).TotalSeconds is < -2 or > 3
            || obs.GetProperty("esDemo").GetBoolean() || pedido.EsDemo) return Conflict("Se requiere evidencia real y reciente.");
        var op = await datos.Operaciones.SingleOrDefaultAsync(x => x.Id == pedido.Id, ct);
        var carga = pedido.Estado == EstadoPedido.Medido;
        if (obs.GetProperty("modo").GetString() != (carga ? "carga" : "inspeccion")) return Conflict("Modo de estación incorrecto.");
        if (carga)
        {
            if (op is null || obs.GetProperty("bloqueado").GetBoolean()
                || obs.GetProperty("neto").GetInt32() != 1 || obs.GetProperty("ambiguo").GetBoolean()
                || !obs.GetProperty("cantidades").TryGetProperty(obs.GetProperty("claseCarga").GetString()!, out var cantidad)
                || cantidad.GetInt32() != 1)
                return Conflict("Muestre una sola caja, crúcela de izquierda a derecha y manténgala visible.");
            op.CruceId = obs.GetProperty("cruces").EnumerateArray().Last().GetProperty("id").GetGuid();
            op.CargadoUtc = DateTimeOffset.UtcNow;
            pedido.Estado = EstadoPedido.PreparadoParaDespacho;
        }
        else
        {
            if (!entrada.ContenidoVisible) return BadRequest("Confirme que todos los productos están separados y visibles.");
            if (!obs.GetProperty("estable").GetBoolean() || obs.GetProperty("ambiguo").GetBoolean())
                return Conflict("Espere una escena estable y sin ambigüedad.");
            if (pedido.Lineas.Any(x => string.IsNullOrWhiteSpace(x.Producto.ClaseReconocible))
                || pedido.Lineas.GroupBy(x => x.Producto.ClaseReconocible).Any(g => g.Count() > 1))
                return Conflict("Cada producto debe tener una clase distinta reconocible por el modelo.");
            var esperado = pedido.Lineas.ToDictionary(x => x.Producto.ClaseReconocible!, x => x.CantidadEsperada);
            var observado = obs.GetProperty("cantidades").EnumerateObject().ToDictionary(x => x.Name, x => x.Value.GetInt32());
            var coincide = esperado.Count == observado.Count && esperado.All(x => observado.GetValueOrDefault(x.Key) == x.Value);
            op ??= new Operacion { Id = pedido.Id, OrganizacionId = datos.OrganizacionActual };
            if (datos.Entry(op).State == EntityState.Detached) datos.Operaciones.Add(op);
            op.ObservacionId = obs.GetProperty("id").GetGuid(); op.InspeccionUtc = fecha;
            op.ResultadoInspeccion = obs.GetRawText();
            op.Foto = Convert.FromBase64String(raiz.GetProperty("fotoBase64").GetString()!);
            if (coincide) pedido.Estado = EstadoPedido.Verificado;
        }
        pedido.Version = Guid.NewGuid(); op!.Version = Guid.NewGuid();
        datos.Auditar(carga ? "paquete.cargado" : "inspeccion.registrada", pedido.Id);
        await datos.SaveChangesAsync(ct);
        if (!carga && pedido.Estado == EstadoPedido.Verificado)
            eventos.Publicar(datos.OrganizacionActual,
                new EventoOperacion("pedido_verificado", pedido.Id.ToString(), pedido.Referencia, pedido.OperadorId, null));
        return Ok(new { pedido.Id, pedido.Estado, mensaje = carga ? "Carga registrada." :
            pedido.Estado == EstadoPedido.Verificado ? "Pedido verificado con evidencia." : "Discrepancia guardada; corrija el contenido y repita." });
    }

    [HttpGet("personal/estado"), Authorize(Roles = "administrador")]
    public Task<IActionResult> EstadoPersonal(CancellationToken ct) => Solicitar(HttpMethod.Get, "personal/estado", null, ct);

    [HttpGet("personal/observacion"), Authorize(Roles = "administrador")]
    public Task<IActionResult> ObservacionPersonal(CancellationToken ct) => Solicitar(HttpMethod.Get, "personal/observacion", null, ct);

    [HttpPost("personal/iniciar"), Authorize(Roles = "administrador")]
    public async Task<IActionResult> IniciarPersonal(IniciarPersonalEstacion? entrada, CancellationToken ct)
    {
        if (estado.EstaPausado(datos.OrganizacionActual))
            return Conflict("Operación en pausa (receso). Reanúdela para iniciar el tracking de personal.");
        var zonas = entrada?.Zonas ?? [];
        var resultado = await Solicitar(HttpMethod.Post, "personal/iniciar", new
        {
            pedidoId = (Guid?)null,
            operadorId = datos.UsuarioActual,
            organizacionId = datos.OrganizacionActual,
            roi = new[] { 0.0, 0.0, 1.0, 1.0 },
            modo = "personal",
            claseCarga = "",
            linea = 0.5,
            zonas = zonas.Select(z => new { id = z.Id, nombre = z.Nombre, rect = z.Rect }).ToArray(),
            fuente = entrada?.Fuente
        }, ct);
        if (resultado is ContentResult { StatusCode: >= 200 and < 300 })
        {
            datos.Auditar("estacion.personal_iniciado", Guid.Empty);
            await datos.SaveChangesAsync(ct);
        }
        return resultado;
    }

    [HttpPost("personal/detener"), Authorize(Roles = "administrador")]
    public async Task<IActionResult> DetenerPersonal(CancellationToken ct)
    {
        var resultado = await Solicitar(HttpMethod.Post, "personal/detener", new { }, ct);
        if (resultado is ContentResult { StatusCode: >= 200 and < 300 })
        {
            datos.Auditar("estacion.personal_detenido", Guid.Empty);
            await datos.SaveChangesAsync(ct);
        }
        return resultado;
    }

    [HttpPost("personal/zonas"), Authorize(Roles = "administrador")]
    public Task<IActionResult> ActualizarZonasPersonal(ActualizarZonasPersonal entrada, CancellationToken ct) =>
        Solicitar(HttpMethod.Post, "personal/zonas", new
        {
            zonas = entrada.Zonas.Select(z => new { id = z.Id, nombre = z.Nombre, rect = z.Rect }).ToArray()
        }, ct);

    [HttpPost("personal/reiniciar"), Authorize(Roles = "administrador")]
    public Task<IActionResult> ReiniciarPersonal(CancellationToken ct) =>
        Solicitar(HttpMethod.Post, "personal/reiniciar", new { }, ct);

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
            await respuesta.Content.LoadIntoBufferAsync(1_600_000, ct);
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
