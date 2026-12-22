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
                organizacion = new Organizacion { Nombre = "Kubiva local" };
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
        await SembrarCatalogoCocoAsync(datos, admin);
        await transaccion.CommitAsync();
    }

    private static async Task SembrarCatalogoCocoAsync(ContextoBaseDatos datos, Usuario admin)
    {
        var orgId = admin.OrganizacionId;

        // Limpiar pedido y SKUs antiguos que no existen en el modelo YOLOX-s COCO.
        var skusObsoletos = new[] { "ELEC-AUD-001", "ELEC-USB-001", "ELEC-CAR-001" };
        var pedidoObsoleto = await datos.Pedidos.IgnoreQueryFilters()
            .Include(x => x.Lineas)
            .SingleOrDefaultAsync(x => x.OrganizacionId == orgId && x.Referencia == "PED-ELEC-005");
        if (pedidoObsoleto is { Estado: EstadoPedido.Creado })
        {
            datos.Pedidos.Remove(pedidoObsoleto);
            await datos.SaveChangesAsync();
        }
        var productosObsoletos = await datos.Productos.IgnoreQueryFilters()
            .Where(x => x.OrganizacionId == orgId && skusObsoletos.Contains(x.Sku))
            .ToListAsync();
        foreach (var obsoleto in productosObsoletos)
        {
            var enUso = await datos.DetallesPedido.IgnoreQueryFilters().AnyAsync(d => d.ProductoId == obsoleto.Id);
            if (enUso) obsoleto.Activo = false;
            else datos.Productos.Remove(obsoleto);
        }
        if (productosObsoletos.Count > 0) await datos.SaveChangesAsync();

        // Todos los productos sembrados corresponden 1:1 a clases reales de YOLOX-s (COCO 2017).
        var catalogoBase = new (string Sku, string Nombre, string Clase)[]
        {
            // Tecnología y escritorio
            ("ELEC-CEL-001", "Smartphone Samsung Galaxy A55", "cell phone"),
            ("ELEC-MOU-001", "Mouse inalámbrico Logitech MX", "mouse"),
            ("ELEC-TEC-001", "Teclado mecánico compacto 65%", "keyboard"),
            ("ELEC-LAP-001", "Laptop Lenovo ThinkPad 14\"", "laptop"),
            ("ELEC-CTR-001", "Control remoto Smart TV", "remote"),
            ("ELEC-MON-001", "Monitor portátil USB-C 15.6\"", "tv"),
            ("ELEC-REL-001", "Reloj de escritorio digital", "clock"),
            // Librería, oficina y accesorios
            ("OFIC-TIJ-001", "Tijera metálica de oficina", "scissors"),
            ("OFIC-LIB-001", "Libro / Cuaderno empastado", "book"),
            ("OFIC-MOC-001", "Mochila ejecutiva impermeable", "backpack"),
            ("OFIC-BOL-001", "Bolso de mano organizador", "handbag"),
            ("OFIC-PAR-001", "Paraguas plegable compacto", "umbrella"),
            // Hogar, bebidas y bazar
            ("HOG-BOT-001", "Botella de agua / bebida 600 ml", "bottle"),
            ("HOG-TAZ-001", "Taza cerámica / vaso térmico", "cup"),
            ("HOG-BOL-001", "Tazón / Bowl de cocina", "bowl"),
            ("HOG-TEN-001", "Tenedor de acero inoxidable", "fork"),
            ("HOG-CUC-001", "Cuchara de acero inoxidable", "spoon"),
            ("HOG-CUH-001", "Cuchillo de mesa inoxidable", "knife"),
            ("HOG-CEP-001", "Cepillo dental ergonómico", "toothbrush"),
            ("HOG-PEL-001", "Peluche de regalo clásico", "teddy bear"),
            // Frutas / abarrotes (muy alta precisión en COCO)
            ("FRUT-MAN-001", "Manzana roja fresca", "apple"),
            ("FRUT-PLA-001", "Plátano de seda", "banana"),
            ("FRUT-NAR-001", "Naranja de mesa", "orange"),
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
            ("PED-OFIC-001", "Librería y Papelería Central", EstadoPedido.EnPreparacion,
                [("OFIC-TIJ-001", 1), ("OFIC-LIB-001", 1), ("HOG-BOT-001", 1)]),
            ("PED-HOG-001", "Bazar Comercial Andino", EstadoPedido.EnPreparacion,
                [("HOG-BOT-001", 1), ("HOG-TAZ-001", 1)]),
            ("PED-FRUT-001", "Minimarket Plaza Sur", EstadoPedido.Creado,
                [("FRUT-MAN-001", 1), ("FRUT-PLA-001", 1), ("HOG-BOT-001", 1)]),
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
