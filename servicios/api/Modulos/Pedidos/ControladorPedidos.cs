using CargoProof.Api.Datos;
using CargoProof.Api.TiempoReal;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;

namespace CargoProof.Api.Modulos.Pedidos;

[ApiController, Authorize, Route("api/pedidos")]
public sealed class ControladorPedidos(ContextoBaseDatos datos, IHubContext<HubOperaciones> hub) : ControllerBase
{
    [HttpGet]
    public async Task<IActionResult> Listar(CancellationToken ct) => Ok(await datos.Pedidos
        .AsNoTracking().Include(x => x.Lineas).ThenInclude(x => x.Producto)
        .OrderByDescending(x => x.CreadoUtc).Take(200).ToListAsync(ct));

    [HttpGet("{id:guid}")]
    public async Task<IActionResult> Obtener(Guid id, CancellationToken ct)
    {
        var pedido = await datos.Pedidos.AsNoTracking().Include(x => x.Lineas).ThenInclude(x => x.Producto)
            .SingleOrDefaultAsync(x => x.Id == id, ct);
        return pedido is null ? NotFound() : Ok(pedido);
    }

    [HttpPost, Authorize(Roles = "administrador,operario")]
    public async Task<IActionResult> Crear(GuardarPedido entrada, CancellationToken ct)
    {
        var error = await Validar(entrada, ct);
        if (error is not null) return BadRequest(error);
        var ids = entrada.Lineas.Select(x => x.ProductoId).ToArray();
        var pedido = new Pedido { OrganizacionId = datos.OrganizacionActual,
            Referencia = entrada.Referencia.Trim(), Destinatario = entrada.Destinatario.Trim(),
            CreadoPorId = datos.UsuarioActual,
            EsDemo = await datos.Productos.AnyAsync(x => ids.Contains(x.Id) && x.EsDemo, ct),
            Lineas = entrada.Lineas.Select(x => new DetallePedido { OrganizacionId = datos.OrganizacionActual,
                ProductoId = x.ProductoId, CantidadEsperada = x.CantidadEsperada }).ToList() };
        datos.Pedidos.Add(pedido);
        datos.Auditar("pedido.creado", pedido.Id);
        await datos.SaveChangesAsync(ct);
        await Notificar(pedido.Id, ct);
        return Created($"/api/pedidos/{pedido.Id}", new { pedido.Id });
    }

    [HttpPut("{id:guid}"), Authorize(Roles = "administrador,operario")]
    public async Task<IActionResult> Actualizar(Guid id, GuardarPedido entrada, CancellationToken ct)
    {
        var pedido = await datos.Pedidos.Include(x => x.Lineas).SingleOrDefaultAsync(x => x.Id == id, ct);
        if (pedido is null) return NotFound();
        if (pedido.Estado != EstadoPedido.Creado) return Conflict("Solo se edita un pedido creado.");
        var error = await Validar(entrada, ct);
        if (error is not null) return BadRequest(error);
        var ids = entrada.Lineas.Select(x => x.ProductoId).ToArray();
        pedido.Referencia = entrada.Referencia.Trim();
        pedido.Destinatario = entrada.Destinatario.Trim();
        pedido.EsDemo = await datos.Productos.AnyAsync(x => ids.Contains(x.Id) && x.EsDemo, ct);
        var lineas = entrada.Lineas.ToDictionary(x => x.ProductoId);
        foreach (var linea in pedido.Lineas.ToList())
        {
            if (lineas.Remove(linea.ProductoId, out var nueva)) linea.CantidadEsperada = nueva.CantidadEsperada;
            else { pedido.Lineas.Remove(linea); datos.DetallesPedido.Remove(linea); }
        }
        foreach (var linea in lineas.Values)
            pedido.Lineas.Add(new DetallePedido { OrganizacionId = datos.OrganizacionActual,
                ProductoId = linea.ProductoId, CantidadEsperada = linea.CantidadEsperada });
        pedido.Version = Guid.NewGuid();
        datos.Auditar("pedido.actualizado", id);
        await datos.SaveChangesAsync(ct);
        await Notificar(id, ct);
        return NoContent();
    }

    [HttpDelete("{id:guid}"), Authorize(Roles = "administrador")]
    public async Task<IActionResult> Eliminar(Guid id, CancellationToken ct)
    {
        var pedido = await datos.Pedidos.SingleOrDefaultAsync(x => x.Id == id, ct);
        if (pedido is null) return NotFound();
        if (pedido.Estado != EstadoPedido.Creado) return Conflict("Solo se elimina un pedido creado.");
        datos.Pedidos.Remove(pedido);
        datos.Auditar("pedido.eliminado", id);
        await datos.SaveChangesAsync(ct);
        await Notificar(id, ct);
        return NoContent();
    }

    [HttpPost("{id:guid}/preparar"), Authorize(Roles = "administrador,operario")]
    public async Task<IActionResult> Preparar(Guid id, PrepararPedido entrada, CancellationToken ct)
    {
        var pedido = await datos.Pedidos.SingleOrDefaultAsync(x => x.Id == id, ct);
        if (pedido is null) return NotFound();
        if (pedido.Estado != EstadoPedido.Creado) return Conflict("El pedido ya salió del estado creado.");
        if (!User.IsInRole("administrador") && entrada.OperadorId != datos.UsuarioActual) return Forbid();
        var operador = await datos.Users.SingleOrDefaultAsync(x => x.Id == entrada.OperadorId
            && x.OrganizacionId == datos.OrganizacionActual, ct);
        if (operador is null) return BadRequest("Operador no disponible en esta organización.");
        var roles = await (from ur in datos.UserRoles join rol in datos.Roles on ur.RoleId equals rol.Id
                           where ur.UserId == operador.Id select rol.Name).ToListAsync(ct);
        if (!roles.Any(x => x is "operario" or "administrador")) return BadRequest("Cuenta sin función de operario.");
        pedido.OperadorId = operador.Id;
        pedido.Estado = EstadoPedido.EnPreparacion;
        pedido.Version = Guid.NewGuid();
        datos.Auditar("pedido.preparacion_iniciada", id);
        await datos.SaveChangesAsync(ct);
        await Notificar(id, ct);
        return Ok(new { pedido.Id, pedido.Estado });
    }

    private async Task<string?> Validar(GuardarPedido entrada, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(entrada.Referencia) || string.IsNullOrWhiteSpace(entrada.Destinatario))
            return "Referencia y destinatario son obligatorios.";
        var ids = entrada.Lineas.Select(x => x.ProductoId).Distinct().ToArray();
        if (ids.Length != entrada.Lineas.Count) return "No repita productos en las líneas.";
        if (await datos.Productos.CountAsync(x => ids.Contains(x.Id) && x.Activo, ct) != ids.Length)
            return "Hay productos inactivos o ajenos a esta organización.";
        return null;
    }

    private Task Notificar(Guid id, CancellationToken ct) => hub.Clients.Group(datos.OrganizacionActual.ToString())
        .SendAsync("pedidoActualizado", new { id }, ct);
}
