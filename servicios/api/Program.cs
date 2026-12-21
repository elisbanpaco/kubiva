using CargoProof.Api.Datos;
using CargoProof.Api.Modulos.Autenticacion;
using CargoProof.Api.TiempoReal;
using Microsoft.AspNetCore.Identity;
using Microsoft.EntityFrameworkCore;
using Npgsql;
using System.Text.Json.Serialization;
using System.Threading.RateLimiting;
using Microsoft.AspNetCore.RateLimiting;
using Microsoft.AspNetCore.DataProtection;

var builder = WebApplication.CreateBuilder(args);
builder.Services.AddProblemDetails();
builder.Services.AddHttpContextAccessor();
var almacenamiento = builder.Configuration["Almacenamiento:Ruta"];
var carpetaClaves = Path.Combine(Path.GetFullPath(string.IsNullOrWhiteSpace(almacenamiento)
    ? Path.Combine(builder.Environment.ContentRootPath, "..", "..", "datos_privados") : almacenamiento), "claves");
if (OperatingSystem.IsWindows()) Directory.CreateDirectory(carpetaClaves);
else Directory.CreateDirectory(carpetaClaves, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
builder.Services.AddDataProtection().SetApplicationName("CargoProof")
    .PersistKeysToFileSystem(new DirectoryInfo(carpetaClaves));
builder.Services.AddDbContext<ContextoBaseDatos>(opciones => opciones.UseNpgsql(
    builder.Configuration.GetConnectionString("Principal") ??
    "Host=127.0.0.1;Port=5434;Database=cargoproof;Username=cargoproof"));
builder.Services.AddIdentityApiEndpoints<Usuario>(opciones =>
{
    opciones.User.RequireUniqueEmail = true;
    opciones.Password.RequiredLength = 12;
    opciones.Lockout.MaxFailedAccessAttempts = 5;
}).AddRoles<IdentityRole>().AddEntityFrameworkStores<ContextoBaseDatos>()
  .AddClaimsPrincipalFactory<ClaimsUsuario>();
builder.Services.ConfigureApplicationCookie(opciones =>
{
    opciones.Cookie.Name = "cargoproof.sesion";
    opciones.Cookie.HttpOnly = true;
    opciones.Cookie.SameSite = SameSiteMode.Strict;
    opciones.Cookie.SecurePolicy = builder.Environment.IsDevelopment()
        ? CookieSecurePolicy.SameAsRequest : CookieSecurePolicy.Always;
});
builder.Services.AddAntiforgery(opciones =>
{
    opciones.HeaderName = "X-CSRF-TOKEN";
    opciones.Cookie.SameSite = SameSiteMode.Strict;
    opciones.Cookie.SecurePolicy = builder.Environment.IsDevelopment()
        ? CookieSecurePolicy.SameAsRequest : CookieSecurePolicy.Always;
});
builder.Services.AddAuthorization();
builder.Services.AddHostedService<LimpiezaRostros>();
builder.Services.AddHttpClient("vision", cliente =>
{
    cliente.BaseAddress = new Uri(builder.Configuration["Vision:Url"] ?? "http://127.0.0.1:8001/");
    cliente.Timeout = TimeSpan.FromSeconds(8);
});
builder.Services.AddRateLimiter(opciones =>
{
    opciones.RejectionStatusCode = 429;
    opciones.AddPolicy("autenticacion", contexto => RateLimitPartition.GetFixedWindowLimiter(
        contexto.Connection.RemoteIpAddress?.ToString() ?? "local", _ => new FixedWindowRateLimiterOptions
        { PermitLimit = 10, Window = TimeSpan.FromMinutes(1), QueueLimit = 0 }));
    opciones.AddPolicy("previsualizacion", contexto => RateLimitPartition.GetFixedWindowLimiter(
        contexto.User.FindFirst(System.Security.Claims.ClaimTypes.NameIdentifier)?.Value ?? "anonimo",
        _ => new FixedWindowRateLimiterOptions { PermitLimit = 6, Window = TimeSpan.FromSeconds(1), QueueLimit = 0 }));
});
builder.Services.AddSignalR();
builder.Services.AddControllers().AddJsonOptions(o =>
    o.JsonSerializerOptions.Converters.Add(new JsonStringEnumConverter()));
var app = builder.Build();
app.UseExceptionHandler();
app.Use(async (contexto, siguiente) =>
{
    // El alta de Identity no asigna organización/rol: usar únicamente el alta controlada.
    if (contexto.Request.Path.StartsWithSegments("/api/autenticacion/register"))
    {
        contexto.Response.StatusCode = 404;
        return;
    }
    try { await siguiente(); }
    catch (DbUpdateConcurrencyException)
    {
        await Results.Problem("El registro cambió. Actualice antes de volver a guardar.", statusCode: 409).ExecuteAsync(contexto);
    }
    catch (DbUpdateException e) when (e.InnerException is PostgresException { SqlState: "23505" or "23503" })
    {
        await Results.Problem("Referencia duplicada o registro relacionado no disponible.", statusCode: 409).ExecuteAsync(contexto);
    }
});
app.UseAuthentication();
app.UseAuthorization();
app.UseRateLimiter();
app.Use(async (contexto, siguiente) =>
{
    var ruta = contexto.Request.Path;
    if (contexto.User.Identity?.IsAuthenticated == true
        && contexto.Request.Headers.Authorization.ToString().StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase)
        && (ruta.StartsWithSegments("/api/pedidos") || ruta.StartsWithSegments("/api/logistica") || ruta.StartsWithSegments("/api/vision")))
    {
        try
        {
            var protector = contexto.RequestServices.GetRequiredService<IDataProtectionProvider>().CreateProtector("rostro.sesion.v1");
            var prueba = System.Text.Json.JsonSerializer.Deserialize<PruebaFacial>(protector.Unprotect(contexto.Request.Headers["X-Verificacion-Facial"].ToString()));
            if (prueba is null || prueba.ExpiraUtc <= DateTimeOffset.UtcNow || prueba.Sesion != SesionFacial.Huella(contexto.Request)
                || prueba.UsuarioId != contexto.User.FindFirst(System.Security.Claims.ClaimTypes.NameIdentifier)?.Value)
                throw new System.Security.Cryptography.CryptographicException();
            var datos = contexto.RequestServices.GetRequiredService<ContextoBaseDatos>();
            if (!await datos.Rostros.AnyAsync(r => r.Id == prueba.UsuarioId && r.ConsentimientoUtc == prueba.EnroladoUtc
                && r.ExpiraUtc > DateTimeOffset.UtcNow, contexto.RequestAborted))
                throw new System.Security.Cryptography.CryptographicException();
        }
        catch (Exception e) when (e is System.Security.Cryptography.CryptographicException or System.Text.Json.JsonException or ArgumentException)
        {
            await Results.Problem("Verifique su rostro para utilizar la sesión móvil.", statusCode: 403).ExecuteAsync(contexto);
            return;
        }
    }
    await siguiente();
});
app.Use(async (contexto, siguiente) =>
{
    if (!HttpMethods.IsGet(contexto.Request.Method) && !HttpMethods.IsHead(contexto.Request.Method)
        && !HttpMethods.IsOptions(contexto.Request.Method)
        && !contexto.Request.Headers.Authorization.ToString().StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase)
        && !(contexto.Request.Path == "/api/autenticacion/login" && contexto.Request.Query["useCookies"] == "false"))
    {
        var origen = contexto.Request.Headers.Origin.ToString();
        if (!string.IsNullOrEmpty(origen) && !string.Equals(origen,
            app.Configuration["Web:Origen"], StringComparison.OrdinalIgnoreCase))
        {
            contexto.Response.StatusCode = 403;
            return;
        }
        try
        {
            await contexto.RequestServices.GetRequiredService<Microsoft.AspNetCore.Antiforgery.IAntiforgery>()
                .ValidateRequestAsync(contexto);
        }
        catch (Microsoft.AspNetCore.Antiforgery.AntiforgeryValidationException)
        {
            await Results.Problem("Falta el token de protección del formulario. Actualice la página.", statusCode: 400)
                .ExecuteAsync(contexto);
            return;
        }
    }
    await siguiente();
});
app.MapGet("/salud", () => Results.Ok(new { servicio = "CargoProof API", estado = "activo" }));
app.MapGet("/salud/listo", async (ContextoBaseDatos datos, CancellationToken ct) =>
{
    if (!await datos.Database.CanConnectAsync(ct))
        return Results.Problem("PostgreSQL no está disponible.", statusCode: 503);
    return (await datos.Database.GetPendingMigrationsAsync(ct)).Any()
        ? Results.Problem("Falta aplicar migraciones de la base de datos.", statusCode: 503)
        : Results.Ok(new { estado = "listo" });
});
app.MapGroup("/api/autenticacion").RequireRateLimiting("autenticacion").MapIdentityApi<Usuario>();
app.MapControllers();
app.MapHub<HubOperaciones>("/hubs/operaciones");
await Inicializador.EjecutarAsync(app.Services, app.Configuration);
app.Run();
