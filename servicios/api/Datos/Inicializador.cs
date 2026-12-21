using CargoProof.Api.Modulos.Autenticacion;
using CargoProof.Api.Modulos.Pedidos;
using CargoProof.Api.Modulos.Productos;
using Microsoft.AspNetCore.Identity;
using Microsoft.EntityFrameworkCore;

namespace CargoProof.Api.Datos;

public static class Inicializador
{
    public static async Task EjecutarAsync(IServiceProvider servicios, IConfiguration configuracion)
    {
        using var alcance = servicios.CreateScope();
        var datos = alcance.ServiceProvider.GetRequiredService<ContextoBaseDatos>();
        if (configuracion.GetValue<bool>("Inicializacion:Migrar"))
            await datos.Database.MigrateAsync();
        var correo = configuracion["Administrador:Correo"];
        var clave = configuracion["Administrador:Clave"];
        if (string.IsNullOrWhiteSpace(correo) || string.IsNullOrWhiteSpace(clave)) return;

        var usuarios = alcance.ServiceProvider.GetRequiredService<UserManager<Usuario>>();
        var roles = alcance.ServiceProvider.GetRequiredService<RoleManager<IdentityRole>>();
        await using var transaccion = await datos.Database.BeginTransactionAsync();
        foreach (var rol in new[] { "administrador", "operario", "repartidor" })
            if (!await roles.RoleExistsAsync(rol)) Comprobar(await roles.CreateAsync(new IdentityRole(rol)));
        var admin = await usuarios.FindByEmailAsync(correo);
        if (admin is null)
        {
            var organizacion = await datos.Organizaciones.SingleOrDefaultAsync();
            if (organizacion is null)
            {
                organizacion = new Organizacion { Nombre = "CargoProof local" };
                datos.Organizaciones.Add(organizacion);
                await datos.SaveChangesAsync();
            }
            admin = new Usuario { UserName = correo, Email = correo, EmailConfirmed = true,
                Nombre = "Administración", OrganizacionId = organizacion.Id };
            Comprobar(await usuarios.CreateAsync(admin, clave));
            Comprobar(await usuarios.AddToRoleAsync(admin, "administrador"));
        }
        if (!await usuarios.IsInRoleAsync(admin, "administrador"))
            throw new InvalidOperationException("La cuenta configurada no es administradora.");
        if (configuracion.GetValue<bool>("Inicializacion:CatalogoDemo") &&
            !await datos.Productos.IgnoreQueryFilters().AnyAsync(x => x.OrganizacionId == admin.OrganizacionId))
        {
            foreach (var (sku, nombre) in new[] { ("DEMO-001", "Botella de demostración"),
                ("DEMO-002", "Lata de demostración"), ("DEMO-003", "Caja de demostración") })
                datos.Productos.Add(new Producto { OrganizacionId = admin.OrganizacionId,
                    Sku = sku, Nombre = nombre, EsDemo = true });
            await datos.SaveChangesAsync();
        }
        await SembrarElectronicaAsync(datos, admin);
        await transaccion.CommitAsync();
    }

    private static async Task SembrarElectronicaAsync(ContextoBaseDatos datos, Usuario admin)
    {
        var orgId = admin.OrganizacionId;
        var catalogoBase = new (string Sku, string Nombre, string? Clase)[]
        {
            ("ELEC-CEL-001", "Smartphone Samsung Galaxy A55", "cell phone"),
            ("ELEC-MOU-001", "Mouse inalámbrico Logitech MX", "mouse"),
            ("ELEC-TEC-001", "Teclado mecánico compacto 65%", "keyboard"),
            ("ELEC-LAP-001", "Laptop Lenovo ThinkPad 14\"", "laptop"),
            ("ELEC-CTR-001", "Control remoto Smart TV / Hub", "remote"),
            ("ELEC-MON-001", "Monitor portátil USB-C 15.6\"", "tv"),
            ("ELEC-REL-001", "Smartwatch deportivo GPS", "clock"),
            ("ELEC-AUD-001", "Audífonos inalámbricos Bluetooth ANC", null),
            ("ELEC-USB-001", "Cable USB-C carga rápida 100W (2m)", null),
            ("ELEC-CAR-001", "Cargador GaN 65W doble puerto", null),
        };

        var existentes = await datos.Productos.IgnoreQueryFilters()
            .Where(x => x.OrganizacionId == orgId)
            .ToDictionaryAsync(x => x.Sku);

        foreach (var (sku, nombre, clase) in catalogoBase)
        {
            if (existentes.ContainsKey(sku)) continue;
            var nuevo = new Producto
            {
                OrganizacionId = orgId,
                Sku = sku,
                Nombre = nombre,
                ClaseReconocible = clase,
                Activo = true,
                EsDemo = false,
            };
            datos.Productos.Add(nuevo);
            existentes[sku] = nuevo;
        }
        await datos.SaveChangesAsync();

        var referenciasExistentes = await datos.Pedidos.IgnoreQueryFilters()
            .Where(x => x.OrganizacionId == orgId)
            .Select(x => x.Referencia)
            .ToHashSetAsync();

        var pedidosBase = new (string Ref, string Destinatario, EstadoPedido Estado, (string Sku, int Cant)[] Lineas)[]
        {
            ("PED-ELEC-001", "Tienda Tech Puno Centro", EstadoPedido.EnPreparacion,
                [("ELEC-CEL-001", 1), ("ELEC-MOU-001", 1)]),
            ("PED-ELEC-002", "Oficina Sistemas UNAP", EstadoPedido.EnPreparacion,
                [("ELEC-MOU-001", 1), ("ELEC-TEC-001", 1)]),
            ("PED-ELEC-003", "Distribuidora Altiplano SAC", EstadoPedido.EnPreparacion,
                [("ELEC-LAP-001", 1), ("ELEC-MOU-001", 1)]),
            ("PED-ELEC-004", "Cliente Juan Quispe", EstadoPedido.EnPreparacion,
                [("ELEC-CEL-001", 2)]),
            ("PED-ELEC-005", "Laboratorio Electrónica Sur", EstadoPedido.Creado,
                [("ELEC-AUD-001", 1), ("ELEC-USB-001", 2), ("ELEC-CAR-001", 1)]),
            ("PED-ELEC-006", "Comercial Andina Tech", EstadoPedido.Creado,
                [("ELEC-MON-001", 1), ("ELEC-CTR-001", 1), ("ELEC-REL-001", 1)]),
        };

        foreach (var (referencia, destinatario, estado, lineas) in pedidosBase)
        {
            if (referenciasExistentes.Contains(referencia)) continue;
            var pedido = new Pedido
            {
                OrganizacionId = orgId,
                Referencia = referencia,
                Destinatario = destinatario,
                Estado = estado,
                CreadoPorId = admin.Id,
                OperadorId = estado == EstadoPedido.EnPreparacion ? admin.Id : null,
                EsDemo = false,
            };
            foreach (var (sku, cant) in lineas)
            {
                if (!existentes.TryGetValue(sku, out var prod)) continue;
                pedido.Lineas.Add(new DetallePedido
                {
                    OrganizacionId = orgId,
                    PedidoId = pedido.Id,
                    ProductoId = prod.Id,
                    CantidadEsperada = cant,
                });
            }
            datos.Pedidos.Add(pedido);
        }
        await datos.SaveChangesAsync();
    }

    private static void Comprobar(IdentityResult resultado)
    {
        if (!resultado.Succeeded) throw new InvalidOperationException(
            string.Join("; ", resultado.Errors.Select(x => $"{x.Code}: {x.Description}")));
    }
}
