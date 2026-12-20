using CargoProof.Api.Modulos.Autenticacion;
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
        await transaccion.CommitAsync();
    }

    private static void Comprobar(IdentityResult resultado)
    {
        if (!resultado.Succeeded) throw new InvalidOperationException(
            string.Join("; ", resultado.Errors.Select(x => $"{x.Code}: {x.Description}")));
    }
}
