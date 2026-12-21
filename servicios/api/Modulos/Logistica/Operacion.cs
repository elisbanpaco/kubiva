using System.ComponentModel.DataAnnotations;
using System.Text.Json.Serialization;

namespace CargoProof.Api.Modulos.Logistica;

// shortcut: una caja por pedido en el MVP, separar paquetes cuando un pedido requiera varias cajas.
public sealed class Operacion
{
    public Guid Id { get; set; }
    public Guid OrganizacionId { get; set; }
    public Guid Version { get; set; } = Guid.NewGuid();
    public Guid? ObservacionId { get; set; }
    public DateTimeOffset? InspeccionUtc { get; set; }
    public string? ResultadoInspeccion { get; set; }
    [JsonIgnore] public byte[]? Foto { get; set; }
    public double? LargoM { get; set; }
    public double? AnchoM { get; set; }
    public double? AltoM { get; set; }
    public string? MetodoMedicion { get; set; }
    public string? RepartidorId { get; set; }
    public Guid? CruceId { get; set; }
    public DateTimeOffset? CargadoUtc { get; set; }
    public DateTimeOffset? DespachadoUtc { get; set; }
    public DateTimeOffset? FinalizadoUtc { get; set; }
    public string? Incidencia { get; set; }
}

public sealed class Posicion
{
    public Guid Id { get; set; }
    public Guid OrganizacionId { get; set; }
    public Guid PedidoId { get; set; }
    public double Latitud { get; set; }
    public double Longitud { get; set; }
    public double PrecisionM { get; set; }
    public DateTimeOffset InstanteUtc { get; set; }
}

public sealed record Medicion([Range(0.01, 10)] double LargoM, [Range(0.01, 10)] double AnchoM,
    [Range(0.01, 10)] double AltoM, [Required] string Metodo);
public sealed record Despacho([Required] string RepartidorId);
public sealed record Finalizar([Required] string Resultado, [StringLength(1000)] string? Motivo);
public sealed record PuntoGps(Guid Id, double Latitud, double Longitud, double PrecisionM, DateTimeOffset InstanteUtc);
public sealed record SolicitudPlan([Range(0.1, 20)] double LargoM, [Range(0.1, 5)] double AnchoM,
    [Range(0.1, 5)] double AltoM, [Required, MinLength(1), MaxLength(100)] Guid[] Pedidos);
public sealed record Caja(Guid Id, double LargoM, double AnchoM, double AltoM);
public sealed record Colocacion(Guid Id, double X, double Y, double Z, double LargoM, double AnchoM, double AltoM);

public static class Planificador
{
    // Filas sobre el piso: no se apilan cajas sin conocer su resistencia.
    public static (List<Colocacion> Colocadas, List<Guid> NoColocadas) Calcular(SolicitudPlan espacio, IEnumerable<Caja> cajas)
    {
        List<Colocacion> colocadas = [];
        List<Guid> pendientes = [];
        double x = 0, y = 0, fondoFila = 0;
        foreach (var caja in cajas.OrderByDescending(c => c.LargoM * c.AnchoM).ThenBy(c => c.Id))
        {
            var opciones = new[] { (L: caja.LargoM, A: caja.AnchoM), (L: caja.AnchoM, A: caja.LargoM) };
            var orientacion = opciones.FirstOrDefault(o => x + o.L <= espacio.LargoM + 1e-9
                && y + Math.Max(fondoFila, o.A) <= espacio.AnchoM + 1e-9 && caja.AltoM <= espacio.AltoM);
            if (orientacion == default)
            {
                var nuevaY = y + fondoFila;
                orientacion = opciones.FirstOrDefault(o => o.L <= espacio.LargoM + 1e-9
                    && nuevaY + o.A <= espacio.AnchoM + 1e-9 && caja.AltoM <= espacio.AltoM);
                if (orientacion == default) { pendientes.Add(caja.Id); continue; }
                x = 0; y = nuevaY; fondoFila = 0;
            }
            colocadas.Add(new(caja.Id, x, y, 0, orientacion.L, orientacion.A, caja.AltoM));
            x += orientacion.L;
            fondoFila = Math.Max(fondoFila, orientacion.A);
        }
        return (colocadas, pendientes);
    }
}
