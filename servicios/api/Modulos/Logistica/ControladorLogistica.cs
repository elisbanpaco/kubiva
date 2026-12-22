using System.Collections.Concurrent;
using System.ComponentModel.DataAnnotations;
using System.Net.Http.Headers;
using System.Text.Json;
using System.Threading.Channels;
using CargoProof.Api.Datos;
using CargoProof.Api.Modulos.Pedidos;
using CargoProof.Api.TiempoReal;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;

namespace CargoProof.Api.Modulos.Logistica;

public sealed class EstadoOperacion
{
    private readonly ConcurrentDictionary<Guid, bool> _pausado = new();
    public bool EstaPausado(Guid organizacionId) => _pausado.GetValueOrDefault(organizacionId, false);
    public void Definir(Guid organizacionId, bool pausado) => _pausado[organizacionId] = pausado;
}

public sealed record EventoOperacion(string Tipo, string? PedidoId, string? Referencia, string? OperadorId, bool? Pausado);

public sealed class BusEventosOperacion
{
    private readonly ConcurrentDictionary<Guid, ConcurrentDictionary<Guid, Channel<EventoOperacion>>> _suscriptores = new();

    public (Guid Id, ChannelReader<EventoOperacion> Lector) Suscribir(Guid orgId)
    {
        var id = Guid.NewGuid();
        var canal = Channel.CreateBounded<EventoOperacion>(new BoundedChannelOptions(32)
        { FullMode = BoundedChannelFullMode.DropOldest });
        _suscriptores.GetOrAdd(orgId, _ => new())[id] = canal;
        return (id, canal.Reader);
    }

    public void Desuscribir(Guid orgId, Guid id)
    {
        if (_suscriptores.TryGetValue(orgId, out var mapa) && mapa.TryRemove(id, out var canal))
            canal.Writer.TryComplete();
    }

    public void Publicar(Guid orgId, EventoOperacion evento)
    {
        if (_suscriptores.TryGetValue(orgId, out var mapa))
            foreach (var canal in mapa.Values) canal.Writer.TryWrite(evento);
    }
}

public sealed record PuntoTracking(Guid Id, double Latitud, double Longitud, double PrecisionM, DateTimeOffset InstanteUtc);

public sealed class RegistroTrackingTrabajador
{
    private readonly string _carpeta;
    private readonly ConcurrentDictionary<(Guid OrgId, string UsuarioId), List<PuntoTracking>> _puntos = new();
    private static readonly JsonSerializerOptions JsonOpciones = new(JsonSerializerDefaults.Web);

    public RegistroTrackingTrabajador(string carpeta)
    {
        _carpeta = carpeta;
        Directory.CreateDirectory(_carpeta);
    }

    private string RutaArchivo(Guid orgId, string usuarioId)
    {
        var limpio = new string(usuarioId.Where(c => char.IsLetterOrDigit(c) || c is '-' or '_').ToArray());
        return Path.Combine(_carpeta, $"{orgId:N}_{limpio}.json");
    }

    private List<PuntoTracking> ObtenerOCargar(Guid orgId, string usuarioId) =>
        _puntos.GetOrAdd((orgId, usuarioId), _ =>
        {
            var ruta = RutaArchivo(orgId, usuarioId);
            if (!File.Exists(ruta)) return [];
            try
            {
                return JsonSerializer.Deserialize<List<PuntoTracking>>(File.ReadAllText(ruta), JsonOpciones) ?? [];
            }
            catch { return []; }
        });

    public int Agregar(Guid orgId, string usuarioId, IEnumerable<PuntoTracking> lote)
    {
        var lista = ObtenerOCargar(orgId, usuarioId);
        var agregados = 0;
        lock (lista)
        {
            var existentes = lista.Select(x => x.Id).ToHashSet();
            foreach (var p in lote)
            {
                if (!double.IsFinite(p.Latitud) || !double.IsFinite(p.Longitud) || p.Latitud is < -90 or > 90 || p.Longitud is < -180 or > 180)
                    continue;
                if (!double.IsFinite(p.PrecisionM) || p.PrecisionM < 0)
                    continue;
                if (existentes.Add(p.Id)) { lista.Add(p); agregados++; }
            }
            if (lista.Count > 2000) lista.RemoveRange(0, lista.Count - 2000);
            if (agregados > 0)
            {
                try
                {
                    var ruta = RutaArchivo(orgId, usuarioId);
                    var tmp = ruta + ".tmp";
                    File.WriteAllText(tmp, JsonSerializer.Serialize(lista, JsonOpciones));
                    File.Move(tmp, ruta, overwrite: true);
                }
                catch { /* Mantener en memoria si hay bloqueo momentáneo de disco */ }
            }
        }
        return agregados;
    }

    public List<PuntoTracking> Listar(Guid orgId, string usuarioId, DateTimeOffset? desdeUtc = null)
    {
        var lista = ObtenerOCargar(orgId, usuarioId);
        lock (lista)
        {
            IEnumerable<PuntoTracking> consulta = lista;
            if (desdeUtc.HasValue) consulta = consulta.Where(x => x.InstanteUtc >= desdeUtc.Value);
            return consulta.OrderBy(x => x.InstanteUtc).ToList();
        }
    }
}

public sealed record CambioPausa(bool Pausado);
public sealed record SolicitudMedicionFoto(
    [Required, MaxLength(5400000)] string FotoSuperiorBase64,
    [Required, MaxLength(5400000)] string FotoLateralBase64,
    [Range(3, 30)] double MarcadorCm = 10.0);

[ApiController, Authorize, Route("api/logistica")]
public sealed class ControladorLogistica(ContextoBaseDatos datos, IHubContext<HubOperaciones> hub,
    EstadoOperacion estado, BusEventosOperacion eventos, RegistroTrackingTrabajador tracking,
    IHttpClientFactory clientes, IConfiguration configuracion) : ControllerBase
{
    private static readonly JsonSerializerOptions JsonOpciones = new(JsonSerializerDefaults.Web);

    [HttpGet("pausa")]
    public IActionResult ObtenerPausa() => Ok(new { pausado = estado.EstaPausado(datos.OrganizacionActual) });

    [HttpPost("pausa"), Authorize(Roles = "administrador")]
    public async Task<IActionResult> CambiarPausa(CambioPausa entrada, CancellationToken ct)
    {
        estado.Definir(datos.OrganizacionActual, entrada.Pausado);
        datos.Auditar(entrada.Pausado ? "operacion.pausada" : "operacion.reanudada", datos.OrganizacionActual);
        await datos.SaveChangesAsync(ct);
        eventos.Publicar(datos.OrganizacionActual, new EventoOperacion("pausa_actualizada", null, null, null, entrada.Pausado));
        return Ok(new { pausado = entrada.Pausado });
    }

    [HttpGet("eventos")]
    public async Task Eventos(CancellationToken ct)
    {
        Response.Headers.ContentType = "text/event-stream";
        Response.Headers.CacheControl = "no-cache";
        Response.Headers["X-Accel-Buffering"] = "no";
        var orgId = datos.OrganizacionActual;
        var (id, lector) = eventos.Suscribir(orgId);
        try
        {
            var inicial = JsonSerializer.Serialize(new EventoOperacion("conectado", null, null, null, estado.EstaPausado(orgId)), JsonOpciones);
            await Response.WriteAsync($"data: {inicial}\n\n", ct);
            await Response.Body.FlushAsync(ct);
            await foreach (var ev in lector.ReadAllAsync(ct))
            {
                var payload = JsonSerializer.Serialize(ev, JsonOpciones);
                await Response.WriteAsync($"data: {payload}\n\n", ct);
                await Response.Body.FlushAsync(ct);
            }
        }
        catch (OperationCanceledException) { }
        finally { eventos.Desuscribir(orgId, id); }
    }

    [HttpPost("tracking")]
    public IActionResult RegistrarTracking(PuntoTracking[] lote)
    {
        if (estado.EstaPausado(datos.OrganizacionActual)) return Ok(new { aceptadas = 0, pausado = true });
        if (lote.Length > 100) return BadRequest("Máximo 100 puntos por lote.");
        var aceptadas = tracking.Agregar(datos.OrganizacionActual, datos.UsuarioActual, lote);
        return Ok(new { aceptadas, pausado = false });
    }

    [HttpGet("tracking/{usuarioId}"), Authorize(Roles = "administrador,operario")]
    public IActionResult ObtenerTracking(string usuarioId, [FromQuery] int? horas) =>
        Ok(tracking.Listar(datos.OrganizacionActual, usuarioId,
            horas is > 0 and <= 168 ? DateTimeOffset.UtcNow.AddHours(-horas.Value) : null));

    [HttpGet]
    public async Task<IActionResult> Listar(CancellationToken ct) => Ok(await datos.Operaciones.AsNoTracking().Take(200).ToListAsync(ct));

    [HttpGet("{id:guid}/evidencia")]
    public async Task<IActionResult> Evidencia(Guid id, CancellationToken ct)
    {
        var foto = await datos.Operaciones.Where(x => x.Id == id).Select(x => x.Foto).SingleOrDefaultAsync(ct);
        Response.Headers.CacheControl = "no-store";
        return foto is null ? NotFound() : File(foto, "image/jpeg");
    }

    [HttpPost("{id:guid}/medicion"), Authorize(Roles = "administrador,operario")]
    public async Task<IActionResult> Medir(Guid id, Medicion entrada, CancellationToken ct)
    {
        if (entrada.Metodo is not ("arcore_depth" or "cinta_manual" or "foto_aruco") ||
            !new[] { entrada.LargoM, entrada.AnchoM, entrada.AltoM }.All(double.IsFinite))
            return BadRequest("Medición o método no válido.");
        var pedido = await datos.Pedidos.SingleOrDefaultAsync(x => x.Id == id, ct);
        if (pedido is null) return NotFound();
        if (pedido.OperadorId != datos.UsuarioActual && !User.IsInRole("administrador")) return Forbid();
        if (pedido.Estado is not (EstadoPedido.Verificado or EstadoPedido.Medido)) return Conflict("Primero verifique el pedido.");
        var operacion = await datos.Operaciones.SingleOrDefaultAsync(x => x.Id == id, ct);
        if (operacion is null)
        {
            operacion = new Operacion { Id = id, OrganizacionId = datos.OrganizacionActual };
            datos.Operaciones.Add(operacion);
        }
        operacion.LargoM = entrada.LargoM; operacion.AnchoM = entrada.AnchoM; operacion.AltoM = entrada.AltoM;
        operacion.MetodoMedicion = entrada.Metodo;
        pedido.Estado = EstadoPedido.Medido;
        await Guardar(pedido, operacion, "paquete.medido", ct);
        return Ok(operacion);
    }

    [HttpPost("{id:guid}/medicion-foto"), Authorize(Roles = "administrador,operario")]
    public async Task<IActionResult> MedirConFoto(Guid id, SolicitudMedicionFoto entrada, CancellationToken ct)
    {
        var pedido = await datos.Pedidos.SingleOrDefaultAsync(x => x.Id == id, ct);
        if (pedido is null) return NotFound();
        if (pedido.OperadorId != datos.UsuarioActual && !User.IsInRole("administrador")) return Forbid();
        if (pedido.Estado is not (EstadoPedido.Verificado or EstadoPedido.Medido)) return Conflict("Primero verifique el pedido.");

        var secreto = configuracion["Vision:Secreto"];
        if (string.IsNullOrWhiteSpace(secreto) || secreto.Length < 32)
            return Problem("Configure el servicio de visión antes de medir con foto.", statusCode: 503);

        using var solicitud = new HttpRequestMessage(HttpMethod.Post, "medir-foto");
        solicitud.Headers.Authorization = new AuthenticationHeaderValue("Bearer", secreto);
        solicitud.Content = JsonContent.Create(new
        {
            fotoSuperiorBase64 = entrada.FotoSuperiorBase64,
            fotoLateralBase64 = entrada.FotoLateralBase64,
            marcadorCm = entrada.MarcadorCm,
        });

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
                catch { }
                return Problem(detalle ?? "No se pudo calcular la medida desde las fotos.", statusCode: (int)respuesta.StatusCode);
            }

            var medido = await respuesta.Content.ReadFromJsonAsync<JsonElement>(ct);
            var largoM = medido.GetProperty("largoM").GetDouble();
            var anchoM = medido.GetProperty("anchoM").GetDouble();
            var altoM = medido.GetProperty("altoM").GetDouble();

            var operacion = await datos.Operaciones.SingleOrDefaultAsync(x => x.Id == id, ct);
            if (operacion is null)
            {
                operacion = new Operacion { Id = id, OrganizacionId = datos.OrganizacionActual };
                datos.Operaciones.Add(operacion);
            }
            operacion.LargoM = largoM; operacion.AnchoM = anchoM; operacion.AltoM = altoM;
            operacion.MetodoMedicion = "foto_aruco";
            pedido.Estado = EstadoPedido.Medido;
            await Guardar(pedido, operacion, "paquete.medido_foto", ct);
            return Ok(operacion);
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException && !ct.IsCancellationRequested)
        {
            return Problem("Servicio de visión no disponible para medición por foto.", statusCode: 503);
        }
    }

    [HttpGet("marcador-aruco")]
    public async Task<IActionResult> MarcadorAruco(CancellationToken ct)
    {
        var secreto = configuracion["Vision:Secreto"];
        if (string.IsNullOrWhiteSpace(secreto) || secreto.Length < 32)
            return Problem("Servicio de visión no configurado.", statusCode: 503);
        using var solicitud = new HttpRequestMessage(HttpMethod.Get, "medir-foto/marcador");
        solicitud.Headers.Authorization = new AuthenticationHeaderValue("Bearer", secreto);
        try
        {
            using var respuesta = await clientes.CreateClient("vision").SendAsync(solicitud, ct);
            if (!respuesta.IsSuccessStatusCode) return Problem("No se pudo generar el marcador.", statusCode: 502);
            return File(await respuesta.Content.ReadAsByteArrayAsync(ct), "image/png", "marcador-aruco-10cm.png");
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException && !ct.IsCancellationRequested)
        {
            return Problem("Servicio de visión no disponible.", statusCode: 503);
        }
    }

    [HttpPost("plan"), Authorize(Roles = "administrador,operario")]
    public async Task<IActionResult> Planificar(SolicitudPlan entrada, CancellationToken ct)
    {
        if (!new[] { entrada.LargoM, entrada.AnchoM, entrada.AltoM }.All(double.IsFinite)
            || entrada.Pedidos.Distinct().Count() != entrada.Pedidos.Length) return BadRequest("Espacio o selección no válidos.");
        var cajas = await (from op in datos.Operaciones join p in datos.Pedidos on op.Id equals p.Id
            where entrada.Pedidos.Contains(p.Id) && p.Estado == EstadoPedido.Medido
                && op.LargoM != null && op.AnchoM != null && op.AltoM != null
            select new Caja(op.Id, op.LargoM!.Value, op.AnchoM!.Value, op.AltoM!.Value)).ToListAsync(ct);
        if (cajas.Count != entrada.Pedidos.Length) return Conflict("Seleccione únicamente pedidos medidos de su organización.");
        var plan = Planificador.Calcular(entrada, cajas);
        return Ok(new { plan.Colocadas, plan.NoColocadas, criterio = "Provisional, sin apilamiento ni validación de peso." });
    }

    [HttpPost("{id:guid}/despachar"), Authorize(Roles = "administrador,operario")]
    public async Task<IActionResult> Despachar(Guid id, Despacho entrada, CancellationToken ct)
    {
        var pedido = await datos.Pedidos.SingleOrDefaultAsync(x => x.Id == id, ct);
        if (pedido is null) return NotFound();
        if (!User.IsInRole("administrador") && pedido.OperadorId != datos.UsuarioActual) return Forbid();
        var op = await datos.Operaciones.SingleOrDefaultAsync(x => x.Id == id, ct);
        if (pedido.Estado != EstadoPedido.PreparadoParaDespacho || op?.CargadoUtc is null)
            return Conflict("Registre primero el cruce visual de carga.");
        var repartidor = await (from u in datos.Users join ur in datos.UserRoles on u.Id equals ur.UserId
            join r in datos.Roles on ur.RoleId equals r.Id
            where u.Id == entrada.RepartidorId && u.OrganizacionId == datos.OrganizacionActual
                && (r.Name == "repartidor" || r.Name == "administrador") select u.Id).AnyAsync(ct);
        if (!repartidor) return BadRequest("Repartidor no disponible.");
        op.RepartidorId = entrada.RepartidorId; op.DespachadoUtc = DateTimeOffset.UtcNow;
        pedido.Estado = EstadoPedido.EnDistribucion;
        await Guardar(pedido, op, "envio.despachado", ct);
        return Ok(op);
    }

    [HttpGet("repartidores")]
    public async Task<IActionResult> Repartidores(CancellationToken ct) => Ok(await (
        from u in datos.Users join ur in datos.UserRoles on u.Id equals ur.UserId join r in datos.Roles on ur.RoleId equals r.Id
        where u.OrganizacionId == datos.OrganizacionActual && (r.Name == "repartidor" || r.Name == "administrador")
        select new { u.Id, u.Nombre }).Distinct().ToListAsync(ct));

    [HttpPost("{id:guid}/posiciones"), Authorize(Roles = "administrador,repartidor")]
    public async Task<IActionResult> RegistrarPosiciones(Guid id, [FromBody] PuntoGps[] puntos, CancellationToken ct)
    {
        if (puntos.Length is < 1 or > 100 || puntos.Select(x => x.Id).Distinct().Count() != puntos.Length)
            return BadRequest("Envíe de 1 a 100 posiciones distintas.");
        var pedido = await datos.Pedidos.SingleOrDefaultAsync(x => x.Id == id, ct);
        var op = await datos.Operaciones.SingleOrDefaultAsync(x => x.Id == id, ct);
        if (pedido is null || op is null) return NotFound();
        if (op.RepartidorId != datos.UsuarioActual) return Forbid();
        if (op.DespachadoUtc is null) return Conflict("El envío no ha sido despachado.");
        var ahora = DateTimeOffset.UtcNow;
        if (puntos.Any(p => p.Id == Guid.Empty || !double.IsFinite(p.Latitud) || Math.Abs(p.Latitud) > 90
            || !double.IsFinite(p.Longitud) || Math.Abs(p.Longitud) > 180 || !double.IsFinite(p.PrecisionM)
            || p.PrecisionM is < 0 or > 1000 || p.InstanteUtc < op.DespachadoUtc || p.InstanteUtc > ahora.AddMinutes(2)
            || op.FinalizadoUtc != null && p.InstanteUtc > op.FinalizadoUtc)) return BadRequest("Coordenada, precisión o fecha no válida.");
        // La fila del envío serializa reintentos para conservar idempotencia incluso con solicitudes simultáneas.
        await using var tx = await datos.Database.BeginTransactionAsync(ct);
        op.Version = Guid.NewGuid();
        await datos.SaveChangesAsync(ct);
        var ids = puntos.Select(p => p.Id).ToArray();
        var existentes = await datos.Posiciones.IgnoreQueryFilters().Where(p => ids.Contains(p.Id)).AsNoTracking().ToListAsync(ct);
        if (existentes.Any(p => p.PedidoId != id || p.OrganizacionId != datos.OrganizacionActual))
            return Conflict("Identificador de posición ya utilizado.");
        if (existentes.Any(p => { var recibido = puntos.Single(x => x.Id == p.Id); return recibido.Latitud != p.Latitud
            || recibido.Longitud != p.Longitud || recibido.PrecisionM != p.PrecisionM || recibido.InstanteUtc != p.InstanteUtc; }))
            return Conflict("Un reintento no puede modificar una posición existente.");
        var recibidos = existentes.Select(p => p.Id).ToHashSet();
        foreach (var p in puntos.Where(p => !recibidos.Contains(p.Id))) datos.Posiciones.Add(new Posicion
        { Id = p.Id, OrganizacionId = datos.OrganizacionActual, PedidoId = id, Latitud = p.Latitud,
            Longitud = p.Longitud, PrecisionM = p.PrecisionM, InstanteUtc = p.InstanteUtc.ToUniversalTime() });
        await datos.SaveChangesAsync(ct); await tx.CommitAsync(ct);
        await hub.Clients.Group(datos.OrganizacionActual.ToString()).SendAsync("posicionActualizada", new { id }, ct);
        return Ok(new { aceptadas = puntos.Length });
    }

    [HttpGet("{id:guid}/posiciones")]
    public async Task<IActionResult> Posiciones(Guid id, CancellationToken ct) => Ok(await datos.Posiciones.AsNoTracking()
        .Where(p => p.PedidoId == id).OrderByDescending(p => p.InstanteUtc).Take(2000).OrderBy(p => p.InstanteUtc).ToListAsync(ct));

    [HttpPost("{id:guid}/finalizar"), Authorize(Roles = "administrador,repartidor")]
    public async Task<IActionResult> Finalizar(Guid id, Finalizar entrada, CancellationToken ct)
    {
        if (entrada.Resultado is not ("entregado" or "incidencia")
            || entrada.Resultado == "incidencia" && string.IsNullOrWhiteSpace(entrada.Motivo)) return BadRequest("Indique resultado y motivo de incidencia.");
        var pedido = await datos.Pedidos.SingleOrDefaultAsync(x => x.Id == id, ct);
        var op = await datos.Operaciones.SingleOrDefaultAsync(x => x.Id == id, ct);
        if (pedido is null || op is null) return NotFound();
        if (op.RepartidorId != datos.UsuarioActual) return Forbid();
        if (pedido.Estado != EstadoPedido.EnDistribucion) return Conflict("El envío no está en distribución.");
        pedido.Estado = entrada.Resultado == "entregado" ? EstadoPedido.Entregado : EstadoPedido.ConIncidencia;
        op.Incidencia = entrada.Motivo?.Trim(); op.FinalizadoUtc = DateTimeOffset.UtcNow;
        await Guardar(pedido, op, "envio." + entrada.Resultado, ct);
        return Ok(op);
    }

    private async Task Guardar(Pedido pedido, Operacion op, string accion, CancellationToken ct)
    {
        pedido.Version = Guid.NewGuid(); op.Version = Guid.NewGuid(); datos.Auditar(accion, pedido.Id);
        await datos.SaveChangesAsync(ct);
        await hub.Clients.Group(datos.OrganizacionActual.ToString()).SendAsync("pedidoActualizado", new { pedido.Id }, ct);
    }
}
