using Microsoft.AspNetCore.Identity;
using Microsoft.Extensions.Options;
using System.Security.Claims;

namespace CargoProof.Api.Modulos.Autenticacion;

public sealed class Usuario : IdentityUser
{
    public Guid OrganizacionId { get; set; }
    public string Nombre { get; set; } = "";
}

public sealed class ClaimsUsuario(UserManager<Usuario> usuarios, RoleManager<IdentityRole> roles,
    IOptions<IdentityOptions> opciones) : UserClaimsPrincipalFactory<Usuario, IdentityRole>(usuarios, roles, opciones)
{
    protected override async Task<ClaimsIdentity> GenerateClaimsAsync(Usuario usuario)
    {
        var identidad = await base.GenerateClaimsAsync(usuario);
        identidad.AddClaim(new Claim("organizacion_id", usuario.OrganizacionId.ToString()));
        return identidad;
    }
}
