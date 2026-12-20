using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.SignalR;

namespace CargoProof.Api.TiempoReal;

[Authorize]
public sealed class HubOperaciones : Hub
{
    public override async Task OnConnectedAsync()
    {
        if (!Guid.TryParse(Context.User?.FindFirst("organizacion_id")?.Value, out var id) || id == Guid.Empty)
        {
            Context.Abort();
            return;
        }
        await Groups.AddToGroupAsync(Context.ConnectionId, id.ToString());
        await base.OnConnectedAsync();
    }
}
