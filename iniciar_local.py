"""Arranque local inteligente: python3 iniciar_local.py [--ip IP_PRIVADA_DE_LA_PC]."""
import argparse
import ipaddress
import os
from pathlib import Path
import secrets
import shutil
import signal
import subprocess
import sys
import time
import urllib.error
import urllib.request

RAIZ = Path(__file__).resolve().parent


def configuracion():
    archivo = RAIZ / ".env"
    if not archivo.exists():
        valores = {
            "POSTGRES_DB": "cargoproof", "POSTGRES_USER": "cargoproof",
            "POSTGRES_PASSWORD": secrets.token_urlsafe(32),
            "Administrador__Correo": "admin@cargoproof.local",
            "Administrador__Clave": "Cp1!" + secrets.token_urlsafe(24),
            "VISION_SECRETO": secrets.token_urlsafe(48),
            "VISION_MANIFIESTO": "", "ROSTRO_YUNET": "", "ROSTRO_SFACE": "",
        }
        with open(archivo, "x", encoding="utf-8", opener=lambda p, flags: os.open(p, flags, 0o600)) as salida:
            salida.write("# Credenciales locales: no compartir ni subir a Git.\n")
            salida.writelines(f"{k}={v}\n" for k, v in valores.items())
        print("Configuración creada en .env (incluye la cuenta inicial).")
    valores = {}
    for linea in archivo.read_text(encoding="utf-8").splitlines():
        if not linea.strip() or linea.lstrip().startswith("#"):
            continue
        clave, separador, valor = linea.partition("=")
        if not separador:
            raise ValueError("Una línea de .env no tiene formato CLAVE=valor.")
        valor = valor.strip()
        if len(valor) >= 2 and valor[0] == valor[-1] and valor[0] in {"'", '"'}:
            valor = valor[1:-1]
        valores[clave.strip()] = valor
    entorno = {**os.environ, **valores}
    if not entorno.get("POSTGRES_PASSWORD") or len(entorno.get("VISION_SECRETO", "")) < 32:
        raise ValueError("Defina POSTGRES_PASSWORD y VISION_SECRETO (32 caracteres mínimo) en .env.")
    entorno["Vision__Secreto"] = entorno["VISION_SECRETO"]
    if not entorno.get("ConnectionStrings__Principal"):
        entorno["ConnectionStrings__Principal"] = (
            f"Host=127.0.0.1;Port=5434;Database={entorno.get('POSTGRES_DB', 'cargoproof')};"
            f"Username={entorno.get('POSTGRES_USER', 'cargoproof')};Password='{entorno['POSTGRES_PASSWORD'].replace(chr(39), chr(39)*2)}'")
    return entorno


def detectar_camara(fuente_actual: str | None) -> str:
    """Detecta automáticamente la cámara USB disponible en Linux (prioriza externa si hay varias)."""
    actual = (fuente_actual or "").strip()
    if os.name != "posix" or not Path("/sys/class/video4linux").exists():
        return actual or "0"
    if actual.startswith("/dev/video") and Path(actual).exists():
        return actual
    nodos = sorted(Path("/sys/class/video4linux").glob("video*"),
                   key=lambda p: int(p.name[5:]) if p.name[5:].isdigit() else 999)
    candidatas = []
    for nodo in nodos:
        dispositivo = f"/dev/{nodo.name}"
        if not Path(dispositivo).exists():
            continue
        indice_archivo = nodo / "index"
        if indice_archivo.exists() and indice_archivo.read_text(encoding="utf-8", errors="ignore").strip() != "0":
            continue
        nombre = (nodo / "name").read_text(encoding="utf-8", errors="ignore").strip() if (nodo / "name").exists() else nodo.name
        candidatas.append((dispositivo, nombre))
    if not candidatas:
        return actual if actual and actual.lower() != "auto" else "0"
    externas = [c for c in candidatas if not any(p in c[1].lower() for p in ("integrated", "built-in", "internal", "laptop"))]
    elegida = externas[-1] if externas else candidatas[0]
    print(f"Cámara detectada automáticamente: {elegida[0]} ({elegida[1]})")
    return elegida[0]


def ejecutar(args, carpeta, entorno):
    programa = shutil.which(args[0])
    if programa is None:
        raise RuntimeError(f"No está instalado {args[0]}.")
    return subprocess.run([programa, *args[1:]], cwd=carpeta, env=entorno, check=True)


def esta_activo(url: str) -> bool:
    try:
        with urllib.request.urlopen(url, timeout=1.5) as respuesta:
            return respuesta.status < 500
    except urllib.error.HTTPError as error:
        return error.code < 500
    except OSError:
        return False


def esperar(url, proceso, segundos=90):
    limite = time.monotonic() + segundos
    while time.monotonic() < limite:
        if proceso.poll() is not None:
            raise RuntimeError(f"El servicio terminó antes de estar listo: {url}")
        if esta_activo(url):
            return
        time.sleep(.5)
    raise RuntimeError(f"El servicio no quedó listo: {url}")


def detener_procesos(procesos):
    for proceso in reversed(procesos):
        if proceso.poll() is not None:
            continue
        try:
            if os.name == "posix":
                os.killpg(proceso.pid, signal.SIGTERM)
            else:
                proceso.terminate()
        except ProcessLookupError:
            pass
    for proceso in procesos:
        try:
            proceso.wait(timeout=10)
        except subprocess.TimeoutExpired:
            try:
                if os.name == "posix":
                    os.killpg(proceso.pid, signal.SIGKILL)
                else:
                    proceso.kill()
            except ProcessLookupError:
                pass


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ip", default="127.0.0.1", help="IP privada de la PC, para conectar el teléfono")
    parser.add_argument("--preparar", action="store_true", help="Solo crear o validar .env")
    args = parser.parse_args()
    ip = ipaddress.ip_address(args.ip)
    if ip.version != 4 or not ip.is_private or ip.is_unspecified:
        parser.error("Use la dirección IPv4 privada de la PC.")
    entorno = configuracion()
    if args.preparar:
        print("Configuración local lista. Revise modelos y credenciales en .env.")
        return
    entorno["VISION_FUENTE"] = detectar_camara(entorno.get("VISION_FUENTE"))
    entorno.update({"ASPNETCORE_ENVIRONMENT": "Development", "Inicializacion__Migrar": "true",
        "Web__Origen": f"http://{ip}:3000", "AllowedHosts": f"localhost;127.0.0.1;{ip}",
        "ASPNETCORE_URLS": ";".join(dict.fromkeys(["http://127.0.0.1:5050", f"http://{ip}:5050"])),
        "Vision__Url": "http://127.0.0.1:8001/", "API_ORIGEN": "http://127.0.0.1:5050"})

    # Siempre usa Docker Engine (contexto default), nunca Docker Desktop; si ya está activo, no reinicia.
    ejecutar(["docker", "--context", "default", "compose", "up", "-d", "--wait", "base-datos"], RAIZ, entorno)

    runtime_local = RAIZ / ".herramientas/dotnet" / ("dotnet.exe" if os.name == "nt" else "dotnet")
    runtime = str(runtime_local) if runtime_local.exists() else shutil.which("dotnet")
    uvicorn_venv = RAIZ / "servicios/vision/.venv" / ("Scripts/uvicorn.exe" if os.name == "nt" else "bin/uvicorn")
    comando_vision = (
        [str(uvicorn_venv), "main:app", "--host", "127.0.0.1", "--port", "8001", "--workers", "1"]
        if uvicorn_venv.exists()
        else [shutil.which("uv"), "run", "--frozen", "uvicorn", "main:app", "--host", "127.0.0.1", "--port", "8001", "--workers", "1"]
    )
    pasos_vision = [] if uvicorn_venv.exists() else [lambda: ejecutar(["uv", "sync", "--frozen"], RAIZ / "servicios/vision", entorno)]

    # Iniciar Visión primero para que rostro e inspección respondan desde el primer segundo de la API.
    servicios = [
        ("Visión", ["http://127.0.0.1:8001/salud"],
         pasos_vision, comando_vision, "servicios/vision", "http://127.0.0.1:8001/salud"),
        ("API", ["http://127.0.0.1:5050/salud/listo"],
         [lambda: ejecutar(["dotnet", "build", "servicios/api", "--nologo"], RAIZ, entorno)],
         [runtime, "bin/Debug/net10.0/CargoProof.Api.dll"], "servicios/api", "http://127.0.0.1:5050/salud/listo"),
        ("Web", [f"http://{ip}:3000", "http://127.0.0.1:3000"],
         [lambda: ejecutar(["pnpm", "install", "--frozen-lockfile"], RAIZ / "aplicaciones/web", entorno),
          lambda: ejecutar(["pnpm", "build"], RAIZ / "aplicaciones/web", entorno)],
         [shutil.which("pnpm"), "exec", "next", "start", "--hostname", str(ip)],
         "aplicaciones/web", f"http://{ip}:3000"),
    ]

    procesos = []
    signal.signal(signal.SIGTERM, lambda *_: (_ for _ in ()).throw(KeyboardInterrupt()))
    try:
        for nombre, comprobaciones, pasos_previos, comando, carpeta, salud in servicios:
            activo = next((url for url in comprobaciones if esta_activo(url)), None)
            if activo:
                print(f"{nombre} ya activa ({activo}); se reutiliza.")
                continue
            for paso in pasos_previos:
                paso()
            proceso = subprocess.Popen(comando, cwd=RAIZ / carpeta, env=entorno, start_new_session=(os.name == "posix"))
            procesos.append(proceso)
            esperar(salud, proceso)
        print(f"Web: http://{ip}:3000 · API móvil: http://{ip}:5050")
        if not procesos:
            print("Todos los servicios ya estaban activos.")
            return
        print("Ctrl+C para detener API, Visión y Web (Docker PostgreSQL sigue activo).")
        while all(p.poll() is None for p in procesos):
            time.sleep(1)
        raise RuntimeError("Un servicio terminó; revise su salida.")
    finally:
        detener_procesos(procesos)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("API, Visión y Web detenidos limpiamente. Docker PostgreSQL se conserva.")
    except (ValueError, RuntimeError, subprocess.CalledProcessError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
