using CargoProof.Api.Datos;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace CargoProof.Api.Modulos.Productos;

[ApiController, Authorize, Route("api/productos")]
public sealed class ControladorProductos(ContextoBaseDatos datos) : ControllerBase
{
    [HttpGet]
    public async Task<IActionResult> Listar(CancellationToken ct) => Ok(await datos.Productos
        .AsNoTracking().OrderBy(x => x.Sku).Take(500).ToListAsync(ct));

    [HttpPost, Authorize(Roles = "administrador")]
    public async Task<IActionResult> Crear(GuardarProducto entrada, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(entrada.Sku) || string.IsNullOrWhiteSpace(entrada.Nombre))
            return BadRequest("SKU y nombre son obligatorios.");
        var producto = new Producto { OrganizacionId = datos.OrganizacionActual,
            Sku = entrada.Sku.Trim().ToUpperInvariant(), Nombre = entrada.Nombre.Trim(),
            ClaseReconocible = NormalizarClase(entrada.ClaseReconocible), EsDemo = entrada.EsDemo };
        datos.Productos.Add(producto);
        datos.Auditar("producto.creado", producto.Id);
        await datos.SaveChangesAsync(ct);
        return Created($"/api/productos/{producto.Id}", producto);
    }

    [HttpPut("{id:guid}"), Authorize(Roles = "administrador")]
    public async Task<IActionResult> Actualizar(Guid id, GuardarProducto entrada, CancellationToken ct)
    {
        var producto = await datos.Productos.SingleOrDefaultAsync(x => x.Id == id, ct);
        if (producto is null) return NotFound();
        if (await datos.DetallesPedido.AnyAsync(x => x.ProductoId == id, ct))
            return Conflict("El producto ya tiene pedidos; conserve su identidad y cree otro SKU si cambió.");
        if (string.IsNullOrWhiteSpace(entrada.Sku) || string.IsNullOrWhiteSpace(entrada.Nombre))
            return BadRequest("SKU y nombre son obligatorios.");
        producto.Sku = entrada.Sku.Trim().ToUpperInvariant();
        producto.Nombre = entrada.Nombre.Trim();
        producto.ClaseReconocible = NormalizarClase(entrada.ClaseReconocible);
        producto.EsDemo = entrada.EsDemo;
        datos.Auditar("producto.actualizado", id);
        await datos.SaveChangesAsync(ct);
        return Ok(producto);
    }

    [HttpDelete("{id:guid}"), Authorize(Roles = "administrador")]
    public async Task<IActionResult> Desactivar(Guid id, CancellationToken ct)
    {
        var producto = await datos.Productos.SingleOrDefaultAsync(x => x.Id == id, ct);
        if (producto is null) return NotFound();
        producto.Activo = false;
        datos.Auditar("producto.desactivado", id);
        await datos.SaveChangesAsync(ct);
        return NoContent();
    }

    private static string? NormalizarClase(string? clase) =>
        string.IsNullOrWhiteSpace(clase) ? null : clase.Trim();
}
