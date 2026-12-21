using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace CargoProof.Api.Datos.Migraciones
{
    /// <inheritdoc />
    public partial class FlujoLogistico : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "Operaciones",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    OrganizacionId = table.Column<Guid>(type: "uuid", nullable: false),
                    Version = table.Column<Guid>(type: "uuid", nullable: false),
                    ObservacionId = table.Column<Guid>(type: "uuid", nullable: true),
                    InspeccionUtc = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    ResultadoInspeccion = table.Column<string>(type: "text", nullable: true),
                    Foto = table.Column<byte[]>(type: "bytea", nullable: true),
                    LargoM = table.Column<double>(type: "double precision", nullable: true),
                    AnchoM = table.Column<double>(type: "double precision", nullable: true),
                    AltoM = table.Column<double>(type: "double precision", nullable: true),
                    MetodoMedicion = table.Column<string>(type: "text", nullable: true),
                    RepartidorId = table.Column<string>(type: "text", nullable: true),
                    CruceId = table.Column<Guid>(type: "uuid", nullable: true),
                    CargadoUtc = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    DespachadoUtc = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    FinalizadoUtc = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    Incidencia = table.Column<string>(type: "text", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Operaciones", x => x.Id);
                    table.ForeignKey(
                        name: "FK_Operaciones_Pedidos_OrganizacionId_Id",
                        columns: x => new { x.OrganizacionId, x.Id },
                        principalTable: "Pedidos",
                        principalColumns: new[] { "OrganizacionId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "Posiciones",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    OrganizacionId = table.Column<Guid>(type: "uuid", nullable: false),
                    PedidoId = table.Column<Guid>(type: "uuid", nullable: false),
                    Latitud = table.Column<double>(type: "double precision", nullable: false),
                    Longitud = table.Column<double>(type: "double precision", nullable: false),
                    PrecisionM = table.Column<double>(type: "double precision", nullable: false),
                    InstanteUtc = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Posiciones", x => x.Id);
                    table.ForeignKey(
                        name: "FK_Posiciones_Pedidos_OrganizacionId_PedidoId",
                        columns: x => new { x.OrganizacionId, x.PedidoId },
                        principalTable: "Pedidos",
                        principalColumns: new[] { "OrganizacionId", "Id" },
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "Rostros",
                columns: table => new
                {
                    Id = table.Column<string>(type: "text", nullable: false),
                    OrganizacionId = table.Column<Guid>(type: "uuid", nullable: false),
                    DescriptorProtegido = table.Column<string>(type: "text", nullable: false),
                    ConsentimientoUtc = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    ExpiraUtc = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Rostros", x => x.Id);
                    table.ForeignKey(
                        name: "FK_Rostros_AspNetUsers_Id",
                        column: x => x.Id,
                        principalTable: "AspNetUsers",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "IX_Operaciones_CruceId",
                table: "Operaciones",
                column: "CruceId",
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_Operaciones_ObservacionId",
                table: "Operaciones",
                column: "ObservacionId",
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_Operaciones_OrganizacionId_Id",
                table: "Operaciones",
                columns: new[] { "OrganizacionId", "Id" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_Posiciones_OrganizacionId_PedidoId_InstanteUtc",
                table: "Posiciones",
                columns: new[] { "OrganizacionId", "PedidoId", "InstanteUtc" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "Operaciones");

            migrationBuilder.DropTable(
                name: "Posiciones");

            migrationBuilder.DropTable(
                name: "Rostros");
        }
    }
}
