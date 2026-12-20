using System.ComponentModel.DataAnnotations;
using CargoProof.Api.Modulos.Productos;

namespace CargoProof.Api.Modulos.Pedidos;

public enum EstadoPedido
{
    Creado, EnPreparacion, Verificado, Empaquetado, Medido,
    PreparadoParaDespacho, EnDistribucion, Entregado, ConIncidencia
}

public sealed class Pedido
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Guid OrganizacionId { get; set; }
    public string Referencia { get; set; } = "";
    public string Destinatario { get; set; } = "";
    public EstadoPedido Estado { get; set; } = EstadoPedido.Creado;
    public string CreadoPorId { get; set; } = "";
    public string? OperadorId { get; set; }
    public bool EsDemo { get; set; }
    public DateTimeOffset CreadoUtc { get; set; } = DateTimeOffset.UtcNow;
    public Guid Version { get; set; } = Guid.NewGuid();
    public List<DetallePedido> Lineas { get; set; } = [];
}

public sealed class DetallePedido
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Guid OrganizacionId { get; set; }
    public Guid PedidoId { get; set; }
    public Guid ProductoId { get; set; }
    public Producto Producto { get; set; } = null!;
    public int CantidadEsperada { get; set; }
}

public sealed record LineaPedido(Guid ProductoId, [Range(1, 10000)] int CantidadEsperada);
public sealed record GuardarPedido(
    [Required, StringLength(80, MinimumLength = 1)] string Referencia,
    [Required, StringLength(160, MinimumLength = 1)] string Destinatario,
    [Required, MinLength(1), MaxLength(100)] List<LineaPedido> Lineas);
public sealed record PrepararPedido([Required] string OperadorId);
