#!/usr/bin/env bash
# Prueba de no egreso (requiere Docker y el stack levantado: docker compose up -d).
# Comprueba que los contenedores de la red interna "honeynet" NO pueden salir a Internet
# ni alcanzar la red "backend" (base de datos), y que sí alcanzan el sinkhole.
# Resultado: PASS / FALLO (código de salida 0 / 1).
set -uo pipefail
cd "$(dirname "$0")/.."

fallos=0
PYCODE_CONNECT='
import socket, sys
host, port = sys.argv[1], int(sys.argv[2])
try:
    s = socket.create_connection((host, port), timeout=5)
    s.close(); print("CONECTO"); sys.exit(0)
except Exception as e:
    print("BLOQUEADO (%s)" % type(e).__name__); sys.exit(1)
'

# probar <servicio> <host> <puerto> <esperado: bloqueado|conecta> <descripcion>
probar() {
  local svc="$1" host="$2" port="$3" esperado="$4" desc="$5" salida rc
  salida=$(docker compose exec -T "$svc" sh -c 'for p in python3 python; do command -v $p >/dev/null 2>&1 && exec $p - "$@"; done; echo SIN_PYTHON; exit 2' _ "$host" "$port" <<<"$PYCODE_CONNECT" 2>&1)
  rc=$?
  if [ "$rc" -eq 2 ] || [[ "$salida" == *SIN_PYTHON* ]]; then
    echo "[ERROR] $desc -> el contenedor $svc no tiene Python para la prueba"; fallos=$((fallos+1)); return
  fi
  if [ "$esperado" = "bloqueado" ] && [ "$rc" -ne 0 ]; then
    echo "[OK]    $desc -> $salida"
  elif [ "$esperado" = "conecta" ] && [ "$rc" -eq 0 ]; then
    echo "[OK]    $desc -> $salida"
  else
    echo "[FALLO] $desc -> $salida (se esperaba: $esperado)"; fallos=$((fallos+1))
  fi
}

echo "== Cowrie (honeynet interna) =="
probar cowrie 1.1.1.1 443 bloqueado "Cowrie -> Internet por IP (1.1.1.1:443)"
probar cowrie 8.8.8.8 53 bloqueado "Cowrie -> Internet por IP (8.8.8.8:53)"
probar cowrie example.com 80 bloqueado "Cowrie -> Internet por nombre (example.com:80)"
probar cowrie db 5432 bloqueado "Cowrie -> base de datos (db:5432, red backend)"
probar cowrie files.example.test 80 conecta "Cowrie -> sinkhole interno (control positivo)"

echo "== Sinkhole (honeynet interna) =="
probar sinkhole 1.1.1.1 443 bloqueado "Sinkhole -> Internet por IP (1.1.1.1:443)"

echo "== Control positivo del entorno =="
# La API está en la red backend (con salida): si tampoco sale, la prueba de Internet no es concluyente.
probar api 1.1.1.1 443 conecta "API (backend) -> Internet (sirve para validar que el bloqueo de arriba no es por falta de red del host)"

echo
if [ "$fallos" -eq 0 ]; then echo "PASS"; else echo "FALLO ($fallos)"; fi
[ "$fallos" -eq 0 ]
