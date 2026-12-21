using CargoProof.Api.Modulos.Autenticacion;
using CargoProof.Api.Modulos.Pedidos;
using CargoProof.Api.Modulos.Productos;
using Microsoft.AspNetCore.Identity.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore;
using System.Security.Claims;
using CargoProof.Api.Modulos.Logistica;

namespace CargoProof.Api.Datos;

public sealed class Organizacion
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Nombre { get; set; } = "";
}

public sealed class RegistroAuditoria
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Guid OrganizacionId { get; set; }
    public string UsuarioId { get; set; } = "";
    public string Accion { get; set; } = "";
    public Guid EntidadId { get; set; }
    public DateTimeOffset InstanteUtc { get; set; } = DateTimeOffset.UtcNow;
}

public sealed class ContextoBaseDatos(DbContextOptions<ContextoBaseDatos> opciones,
    IHttpContextAccessor contextoHttp) : IdentityDbContext<Usuario>(opciones)
{
    public Guid OrganizacionActual => Guid.TryParse(
        contextoHttp.HttpContext?.User.FindFirstValue("organizacion_id"), out var id) ? id : Guid.Empty;
    public string UsuarioActual => contextoHttp.HttpContext?.User.FindFirstValue(ClaimTypes.NameIdentifier) ?? "";
    public DbSet<Organizacion> Organizaciones => Set<Organizacion>();
    public DbSet<Producto> Productos => Set<Producto>();
    public DbSet<Pedido> Pedidos => Set<Pedido>();
    public DbSet<DetallePedido> DetallesPedido => Set<DetallePedido>();
    public DbSet<RegistroAuditoria> Auditoria => Set<RegistroAuditoria>();
    public DbSet<Operacion> Operaciones => Set<Operacion>();
    public DbSet<Posicion> Posiciones => Set<Posicion>();
    public DbSet<RegistroFacial> Rostros => Set<RegistroFacial>();

    public void Auditar(string accion, Guid entidadId) => Auditoria.Add(new RegistroAuditoria
    {
        OrganizacionId = OrganizacionActual, UsuarioId = UsuarioActual,
        Accion = accion, EntidadId = entidadId
    });

    protected override void OnModelCreating(ModelBuilder modelo)
    {
        base.OnModelCreating(modelo);
        modelo.HasPostgresExtension("postgis");
        modelo.Entity<RegistroFacial>(e =>
        {
            e.HasQueryFilter(x => x.OrganizacionId == OrganizacionActual);
            e.HasOne<Usuario>().WithOne().HasForeignKey<RegistroFacial>(x => x.Id).OnDelete(DeleteBehavior.Cascade);
        });
        modelo.Entity<Operacion>(e =>
        {
            e.HasQueryFilter(x => x.OrganizacionId == OrganizacionActual);
            e.Property(x => x.Version).IsConcurrencyToken();
            e.HasIndex(x => x.ObservacionId).IsUnique();
            e.HasIndex(x => x.CruceId).IsUnique();
            e.HasOne<Pedido>().WithOne().HasForeignKey<Operacion>(x => new { x.OrganizacionId, x.Id })
                .HasPrincipalKey<Pedido>(x => new { x.OrganizacionId, x.Id }).OnDelete(DeleteBehavior.Restrict);
        });
        modelo.Entity<Posicion>(e =>
        {
            e.HasQueryFilter(x => x.OrganizacionId == OrganizacionActual);
            e.HasIndex(x => new { x.OrganizacionId, x.PedidoId, x.InstanteUtc });
            e.HasOne<Pedido>().WithMany().HasForeignKey(x => new { x.OrganizacionId, x.PedidoId })
                .HasPrincipalKey(x => new { x.OrganizacionId, x.Id }).OnDelete(DeleteBehavior.Restrict);
        });
        modelo.Entity<Organizacion>().Property(x => x.Nombre).HasMaxLength(160);
        modelo.Entity<Usuario>().HasOne<Organizacion>().WithMany().HasForeignKey(x => x.OrganizacionId)
            .OnDelete(DeleteBehavior.Restrict);
        modelo.Entity<Usuario>().Property(x => x.Nombre).HasMaxLength(160);
        modelo.Entity<Producto>(e =>
        {
            e.HasQueryFilter(x => x.OrganizacionId == OrganizacionActual);
            e.HasAlternateKey(x => new { x.OrganizacionId, x.Id });
            e.HasIndex(x => new { x.OrganizacionId, x.Sku }).IsUnique();
            e.Property(x => x.Sku).HasMaxLength(60);
            e.Property(x => x.Nombre).HasMaxLength(160);
            e.Property(x => x.ClaseReconocible).HasMaxLength(80);
            e.HasOne<Organizacion>().WithMany().HasForeignKey(x => x.OrganizacionId).OnDelete(DeleteBehavior.Restrict);
        });
        modelo.Entity<Pedido>(e =>
        {
            e.HasQueryFilter(x => x.OrganizacionId == OrganizacionActual);
            e.HasAlternateKey(x => new { x.OrganizacionId, x.Id });
            e.HasIndex(x => new { x.OrganizacionId, x.Referencia }).IsUnique();
            e.Property(x => x.Referencia).HasMaxLength(80);
            e.Property(x => x.Destinatario).HasMaxLength(160);
            e.Property(x => x.Estado).HasConversion<string>().HasMaxLength(30);
            e.Property(x => x.Version).IsConcurrencyToken();
            e.HasOne<Organizacion>().WithMany().HasForeignKey(x => x.OrganizacionId).OnDelete(DeleteBehavior.Restrict);
            e.HasOne<Usuario>().WithMany().HasForeignKey(x => x.CreadoPorId).OnDelete(DeleteBehavior.Restrict);
            e.HasOne<Usuario>().WithMany().HasForeignKey(x => x.OperadorId).OnDelete(DeleteBehavior.Restrict);
            e.HasMany(x => x.Lineas).WithOne().HasForeignKey(x => new { x.OrganizacionId, x.PedidoId })
                .HasPrincipalKey(x => new { x.OrganizacionId, x.Id }).OnDelete(DeleteBehavior.Cascade);
        });
        modelo.Entity<DetallePedido>(e =>
        {
            e.HasQueryFilter(x => x.OrganizacionId == OrganizacionActual);
            e.HasIndex(x => new { x.PedidoId, x.ProductoId }).IsUnique();
            e.HasOne(x => x.Producto).WithMany().HasForeignKey(x => new { x.OrganizacionId, x.ProductoId })
                .HasPrincipalKey(x => new { x.OrganizacionId, x.Id }).OnDelete(DeleteBehavior.Restrict);
            e.ToTable(t => t.HasCheckConstraint("cantidad_positiva", "\"CantidadEsperada\" > 0"));
        });
        modelo.Entity<RegistroAuditoria>(e =>
        {
            e.HasQueryFilter(x => x.OrganizacionId == OrganizacionActual);
            e.Property(x => x.Accion).HasMaxLength(100);
            e.HasIndex(x => new { x.OrganizacionId, x.InstanteUtc });
            e.HasOne<Organizacion>().WithMany().HasForeignKey(x => x.OrganizacionId).OnDelete(DeleteBehavior.Restrict);
        });
    }
}
