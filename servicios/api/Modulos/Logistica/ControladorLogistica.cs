using CargoProof.Api.Datos;
using CargoProof.Api.Modulos.Pedidos;
using CargoProof.Api.TiempoReal;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;

namespace CargoProof.Api.Modulos.Logistica;

[ApiController, Authorize, Route("api/logistica")]
public sealed class ControladorLogistica(ContextoBaseDatos datos, IHubContext<HubOperaciones> hub) : ControllerBase
{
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
        if (entrada.Metodo is not ("arcore_depth" or "cinta_manual") ||
            !new[] { entrada.LargoM, entrada.AnchoM, entrada.AltoM }.All(double.IsFinite))
            return BadRequest("Medición o método no válido.");
        var pedido = await datos.Pedidos.SingleOrDefaultAsync(x => x.Id == id, ct);
        if (pedido is null) return NotFound();
        if (pedido.OperadorId != datos.UsuarioActual) return Forbid();
        if (pedido.Estado is not (EstadoPedido.Verificado or EstadoPedido.Medido)) return Conflict("Primero verifique el pedido.");
        var operacion = await datos.Operaciones.SingleAsync(x => x.Id == id, ct);
        operacion.LargoM = entrada.LargoM; operacion.AnchoM = entrada.AnchoM; operacion.AltoM = entrada.AltoM;
        operacion.MetodoMedicion = entrada.Metodo;
        pedido.Estado = EstadoPedido.Medido;
        await Guardar(pedido, operacion, "paquete.medido", ct);
        return Ok(operacion);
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
