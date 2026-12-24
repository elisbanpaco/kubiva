import secrets
import os
os.environ.setdefault("OPENCV_IO_MAX_IMAGE_PIXELS", "16000000")
from contextlib import asynccontextmanager
from threading import Lock
from typing import Annotated
from uuid import UUID

from fastapi import Depends, FastAPI, Header, HTTPException, Response
from fastapi.responses import StreamingResponse
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import BaseModel, Field, model_validator

from captura.fuente_camara import listar_camaras
from configuracion import Configuracion
from medicion_foto import generar_marcador_png, medir_por_fotos
from motor_inspeccion import MotorInspeccion
from rostro import Rostro


@asynccontextmanager
async def ciclo_vida(app: FastAPI):
    configuracion = Configuracion.desde_entorno()
    app.state.configuracion = configuracion
    lock_detector = Lock()
    app.state.motor = MotorInspeccion(configuracion, lock_detector=lock_detector)
    app.state.motor_personal = MotorInspeccion(
        configuracion,
        detector=app.state.motor.detector,
        lock_detector=lock_detector,
        fps_inferencia=min(2.5, configuracion.fps_inferencia),
    )
    app.state.rostro = Rostro()
    yield
    app.state.motor.detener()
    app.state.motor_personal.detener()


app = FastAPI(title="Kubiva · Visión local", lifespan=ciclo_vida, docs_url=None, redoc_url=None, openapi_url=None)
portador = HTTPBearer(auto_error=False)


def autorizar(credencial: Annotated[HTTPAuthorizationCredentials | None, Depends(portador)]):
    if credencial is None or not secrets.compare_digest(
        credencial.credentials.encode(), app.state.configuracion.secreto.encode()
    ):
        raise HTTPException(401, "Servicio no autorizado.")


class ZonaPersonal(BaseModel):
    id: str = Field(min_length=1, max_length=40)
    nombre: str = Field(min_length=1, max_length=40)
    rect: list[float] = Field(min_length=4, max_length=4)


class IniciarCamara(BaseModel):
    pedidoId: UUID | None = None
    operadorId: str = Field(min_length=1, max_length=100)
    organizacionId: UUID
    roi: list[float] = Field(default_factory=lambda: [0., 0., 1., 1.], min_length=4, max_length=4)
    modo: str = Field(default="inspeccion", pattern="^(inspeccion|carga|personal)$")
    claseCarga: str = Field(default="", max_length=80)
    linea: float = Field(default=.5, ge=.1, le=.9)
    zonas: list[ZonaPersonal] = Field(default_factory=list)
    fuente: str | None = Field(default=None, max_length=64)

    @model_validator(mode="after")
    def validar(self):
        x1, y1, x2, y2 = self.roi
        if not all(0 <= valor <= 1 for valor in self.roi) or x2 <= x1 or y2 <= y1:
            raise ValueError("La región debe ser [izquierda,arriba,derecha,abajo] normalizada y no vacía.")
        return self


def verificar_organizacion(organizacion: Annotated[UUID, Header(alias="X-Organizacion-Id")]):
    try:
        app.state.motor.verificar_organizacion(str(organizacion))
    except ValueError as error:
        raise HTTPException(409, str(error)) from error
    return str(organizacion)


privado = [Depends(autorizar), Depends(verificar_organizacion)]


class SolicitudRostro(BaseModel):
    fotoBase64: str = Field(min_length=10, max_length=2_700_000)
    referencia: list[float] | None = Field(default=None, min_length=128, max_length=128)


@app.post("/rostro", dependencies=[Depends(autorizar)])
def rostro(entrada: SolicitudRostro):
    try:
        return app.state.rostro.extraer(entrada.fotoBase64, entrada.referencia)
    except ValueError as error:
        raise HTTPException(409, str(error)) from error


class SolicitudMedicionFoto(BaseModel):
    fotoSuperiorBase64: str = Field(min_length=10, max_length=5_400_000)
    fotoLateralBase64: str = Field(min_length=10, max_length=5_400_000)
    marcadorCm: float = Field(default=10.0, ge=3.0, le=30.0)


@app.post("/medir-foto", dependencies=[Depends(autorizar)])
def medir_foto(entrada: SolicitudMedicionFoto):
    try:
        return medir_por_fotos(entrada.fotoSuperiorBase64, entrada.fotoLateralBase64, entrada.marcadorCm)
    except ValueError as error:
        raise HTTPException(409, str(error)) from error


@app.get("/medir-foto/marcador", dependencies=[Depends(autorizar)])
def marcador_aruco():
    try:
        return Response(generar_marcador_png(), media_type="image/png", headers={"Cache-Control": "public, max-age=3600"})
    except ValueError as error:
        raise HTTPException(500, str(error)) from error


@app.get("/salud")
def salud():
    return {"servicio": "Kubiva visión", "estado": "activo"}


@app.get("/camaras", dependencies=[Depends(autorizar)])
def camaras():
    return {
        "camaras": listar_camaras(),
        "predeterminada": app.state.configuracion.fuente,
    }


@app.get("/estado", dependencies=privado)
def estado(organizacion: Annotated[str, Depends(verificar_organizacion)]):
    try:
        return app.state.motor.estado(organizacion)
    except ValueError as error:
        raise HTTPException(409, str(error)) from error


def _verificar_camara_libre(otro_motor: MotorInspeccion, fuente_solicitada: str | None, predeterminada: str):
    elegida = (fuente_solicitada or "").strip() or predeterminada
    estado_otro = otro_motor.camara.estado()
    if estado_otro["activa"] and estado_otro.get("fuente") == elegida:
        raise ValueError(
            f"La cámara {elegida} ya está en uso en el otro módulo. Seleccione una cámara diferente."
        )


@app.post("/camara/iniciar", dependencies=privado)
def iniciar(entrada: IniciarCamara, organizacion: Annotated[str, Depends(verificar_organizacion)]):
    if str(entrada.organizacionId) != organizacion:
        raise HTTPException(403, "Organización del comando no coincide.")
    try:
        _verificar_camara_libre(app.state.motor_personal, entrada.fuente, app.state.configuracion.fuente)
        if entrada.modo == "carga" and (app.state.motor.detector is None
                or entrada.claseCarga not in app.state.motor.detector.modelo.clases):
            raise ValueError("El modelo debe reconocer la clase de caja seleccionada.")
        return app.state.motor.iniciar(entrada.roi, {
            "pedidoId": None if entrada.pedidoId is None else str(entrada.pedidoId),
            "operadorId": entrada.operadorId, "organizacionId": organizacion,
            "modo": entrada.modo, "claseCarga": entrada.claseCarga, "linea": entrada.linea,
            "zonas": [z.model_dump() for z in entrada.zonas]}, fuente=entrada.fuente)
    except ValueError as error:
        raise HTTPException(409, str(error)) from error


@app.post("/camara/detener", dependencies=privado)
def detener(organizacion: Annotated[str, Depends(verificar_organizacion)]):
    try:
        app.state.motor.detener(organizacion)
        return {"estado": "detenida"}
    except ValueError as error:
        raise HTTPException(409, str(error)) from error


@app.get("/camara/fotograma", dependencies=privado)
def fotograma(organizacion: Annotated[str, Depends(verificar_organizacion)]):
    try:
        return Response(app.state.motor.fotograma(organizacion), media_type="image/jpeg", headers={"Cache-Control": "no-store"})
    except ValueError as error:
        raise HTTPException(409, str(error)) from error


@app.get("/camara/stream", dependencies=privado)
def stream(organizacion: Annotated[str, Depends(verificar_organizacion)], vista: str = "ambos"):
    if vista not in {"ambos", "calor", "trayectorias", "crudo"}:
        vista = "ambos"
    try:
        app.state.motor.verificar_organizacion(organizacion)
        return StreamingResponse(
            app.state.motor.generar_mjpeg(organizacion, vista=vista),
            media_type="multipart/x-mixed-replace; boundary=frame",
            headers={"Cache-Control": "no-store", "X-Accel-Buffering": "no"},
        )
    except ValueError as error:
        raise HTTPException(409, str(error)) from error


class ActualizarZonasPersonal(BaseModel):
    zonas: list[ZonaPersonal] = Field(default_factory=list)


@app.get("/personal/estado", dependencies=[Depends(autorizar)])
def estado_personal(organizacion: Annotated[UUID, Header(alias="X-Organizacion-Id")]):
    try:
        return app.state.motor_personal.estado(str(organizacion))
    except ValueError as error:
        raise HTTPException(409, str(error)) from error


@app.post("/personal/iniciar", dependencies=[Depends(autorizar)])
def iniciar_personal(entrada: IniciarCamara, organizacion: Annotated[UUID, Header(alias="X-Organizacion-Id")]):
    org = str(organizacion)
    if str(entrada.organizacionId) != org:
        raise HTTPException(403, "Organización del comando no coincide.")
    try:
        _verificar_camara_libre(app.state.motor, entrada.fuente, app.state.configuracion.fuente)
        return app.state.motor_personal.iniciar(
            [0.0, 0.0, 1.0, 1.0],
            {
                "pedidoId": None,
                "operadorId": entrada.operadorId,
                "organizacionId": org,
                "modo": "personal",
                "claseCarga": "",
                "linea": 0.5,
                "zonas": [z.model_dump() for z in entrada.zonas],
            },
            fuente=entrada.fuente,
        )
    except ValueError as error:
        raise HTTPException(409, str(error)) from error


@app.post("/personal/detener", dependencies=[Depends(autorizar)])
def detener_personal(organizacion: Annotated[UUID, Header(alias="X-Organizacion-Id")]):
    try:
        app.state.motor_personal.detener(str(organizacion))
        return {"estado": "detenida"}
    except ValueError as error:
        raise HTTPException(409, str(error)) from error


@app.get("/personal/observacion", dependencies=[Depends(autorizar)])
def observacion_personal(organizacion: Annotated[UUID, Header(alias="X-Organizacion-Id")]):
    try:
        return app.state.motor_personal.observacion(str(organizacion))
    except ValueError as error:
        raise HTTPException(409, str(error)) from error


@app.get("/personal/stream", dependencies=[Depends(autorizar)])
def stream_personal(organizacion: Annotated[UUID, Header(alias="X-Organizacion-Id")], vista: str = "ambos"):
    if vista not in {"ambos", "calor", "trayectorias", "crudo"}:
        vista = "ambos"
    org = str(organizacion)
    try:
        app.state.motor_personal.verificar_organizacion(org)
        return StreamingResponse(
            app.state.motor_personal.generar_mjpeg(org, fps_objetivo=15.0, vista=vista),
            media_type="multipart/x-mixed-replace; boundary=frame",
            headers={"Cache-Control": "no-store", "X-Accel-Buffering": "no"},
        )
    except ValueError as error:
        raise HTTPException(409, str(error)) from error


@app.post("/personal/zonas", dependencies=[Depends(autorizar)])
def actualizar_zonas_personal(entrada: ActualizarZonasPersonal, organizacion: Annotated[UUID, Header(alias="X-Organizacion-Id")]):
    try:
        app.state.motor_personal.actualizar_zonas_personal(str(organizacion), [z.model_dump() for z in entrada.zonas])
        return {"ok": True}
    except ValueError as error:
        raise HTTPException(409, str(error)) from error


@app.post("/personal/reiniciar", dependencies=[Depends(autorizar)])
def reiniciar_personal(organizacion: Annotated[UUID, Header(alias="X-Organizacion-Id")]):
    try:
        app.state.motor_personal.reiniciar_personal(str(organizacion))
        return {"ok": True}
    except ValueError as error:
        raise HTTPException(409, str(error)) from error


@app.get("/observacion", dependencies=privado)
def observacion(organizacion: Annotated[str, Depends(verificar_organizacion)]):
    try:
        return app.state.motor.observacion(organizacion)
    except ValueError as error:
        raise HTTPException(409, str(error)) from error


@app.get("/evidencia", dependencies=privado)
def evidencia(organizacion: Annotated[str, Depends(verificar_organizacion)]):
    try:
        return app.state.motor.evidencia(organizacion)
    except ValueError as error:
        raise HTTPException(409, str(error)) from error
