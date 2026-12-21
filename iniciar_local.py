"""Arranque local: python iniciar_local.py [--ip IP_PRIVADA_DE_LA_PC]."""
import argparse
import ipaddress
import os
from pathlib import Path
import secrets
import shutil
import subprocess
import sys
import time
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


def ejecutar(args, carpeta, entorno):
    programa = shutil.which(args[0])
    if programa is None:
        raise RuntimeError(f"No está instalado {args[0]}.")
    return subprocess.run([programa, *args[1:]], cwd=carpeta, env=entorno, check=True)


def esperar(url, proceso, segundos=90):
    limite = time.monotonic() + segundos
    while time.monotonic() < limite:
        if proceso.poll() is not None:
            raise RuntimeError(f"El servicio terminó antes de estar listo: {url}")
        try:
            with urllib.request.urlopen(url, timeout=2) as respuesta:
                if respuesta.status == 200:
                    return
        except OSError:
            pass
        time.sleep(.5)
    raise RuntimeError(f"El servicio no quedó listo: {url}")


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
    entorno.update({"ASPNETCORE_ENVIRONMENT": "Development", "Inicializacion__Migrar": "true",
        "Web__Origen": f"http://{ip}:3000", "AllowedHosts": f"localhost;127.0.0.1;{ip}",
        "ASPNETCORE_URLS": ";".join(dict.fromkeys(["http://127.0.0.1:5050", f"http://{ip}:5050"])),
        "Vision__Url": "http://127.0.0.1:8001/", "API_ORIGEN": "http://127.0.0.1:5050"})
    ejecutar(["docker", "--context", "default", "compose", "up", "-d", "--wait", "base-datos"], RAIZ, entorno)
    ejecutar(["dotnet", "build", "servicios/api", "--nologo"], RAIZ, entorno)
    ejecutar(["uv", "sync", "--frozen"], RAIZ / "servicios/vision", entorno)
    ejecutar(["pnpm", "install", "--frozen-lockfile"], RAIZ / "aplicaciones/web", entorno)
    ejecutar(["pnpm", "build"], RAIZ / "aplicaciones/web", entorno)
    runtime_local = RAIZ / ".herramientas/dotnet" / ("dotnet.exe" if os.name == "nt" else "dotnet")
    runtime = str(runtime_local) if runtime_local.exists() else shutil.which("dotnet")
    procesos = []
    try:
        for comando, carpeta, salud in [
            ([runtime, "bin/Debug/net10.0/CargoProof.Api.dll"], "servicios/api", "http://127.0.0.1:5050/salud/listo"),
            ([shutil.which("uv"), "run", "--frozen", "uvicorn", "main:app", "--host", "127.0.0.1", "--port", "8001", "--workers", "1"], "servicios/vision", "http://127.0.0.1:8001/salud"),
            ([shutil.which("pnpm"), "exec", "next", "start", "--hostname", str(ip)], "aplicaciones/web", f"http://{ip}:3000"),
        ]:
            proceso = subprocess.Popen(comando, cwd=RAIZ / carpeta, env=entorno)
            procesos.append(proceso)
            esperar(salud, proceso)
        print(f"Web: http://{ip}:3000 · API móvil: http://{ip}:5050 · Ctrl+C para detener servicios.")
        while all(p.poll() is None for p in procesos):
            time.sleep(1)
        raise RuntimeError("Un servicio terminó; revise su salida.")
    finally:
        for proceso in reversed(procesos):
            proceso.terminate()
        for proceso in procesos:
            try:
                proceso.wait(timeout=10)
            except subprocess.TimeoutExpired:
                proceso.kill()


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("Servicios detenidos. PostgreSQL y sus datos se conservan.")
    except (ValueError, RuntimeError, subprocess.CalledProcessError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
