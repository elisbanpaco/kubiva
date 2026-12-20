using System.ComponentModel.DataAnnotations;

namespace CargoProof.Api.Modulos.Productos;

public sealed class Producto
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Guid OrganizacionId { get; set; }
    public string Sku { get; set; } = "";
    public string Nombre { get; set; } = "";
    public string? ClaseReconocible { get; set; }
    public bool EsDemo { get; set; }
    public bool Activo { get; set; } = true;
    public DateTimeOffset CreadoUtc { get; set; } = DateTimeOffset.UtcNow;
}

public sealed record GuardarProducto(
    [Required, StringLength(60, MinimumLength = 1)] string Sku,
    [Required, StringLength(160, MinimumLength = 1)] string Nombre,
    [StringLength(80)] string? ClaseReconocible,
    bool EsDemo = false);
