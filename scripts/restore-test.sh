#!/usr/bin/env bash
# Prueba de restauración (requiere Docker y el stack levantado con datos: ./scripts/smoke.sh).
# Hace un volcado de la base, lo restaura en una base temporal y compara los conteos de
# las tablas de telemetría y alertas. Mide el tiempo de restauración. Resultado: PASS / FALLO.
set -euo pipefail
cd "$(dirname "$0")/.."
DB="${POSTGRES_DB:-honeypot}"
SCRATCH="restore_test"
DUMP="$(mktemp -t honeypot-dump.XXXXXX)"
trap 'rm -f "$DUMP"; docker compose exec -T db psql -U postgres -d postgres -qc "DROP DATABASE IF EXISTS $SCRATCH" >/dev/null 2>&1 || true' EXIT
psql_db() { docker compose exec -T db psql -U postgres -d "$1" -At -c "$2"; }
TABLAS=(sensores sesiones intentos_login comandos_ejecutados evaluaciones_asi alertas_seguridad alertas_historial usuarios accesos_log)

echo "[1/4] Volcado de $DB (formato custom)…"
t0=$(date +%s)
docker compose exec -T db pg_dump -U postgres -Fc -d "$DB" > "$DUMP"
echo "      tamaño: $(wc -c < "$DUMP") bytes, $(( $(date +%s) - t0 )) s"

echo "[2/4] Restaurando en la base temporal $SCRATCH…"
docker compose exec -T db psql -U postgres -d postgres -qc "DROP DATABASE IF EXISTS $SCRATCH"
docker compose exec -T db psql -U postgres -d postgres -qc "CREATE DATABASE $SCRATCH"
t1=$(date +%s)
docker compose exec -T db pg_restore -U postgres -d "$SCRATCH" --no-owner --no-privileges --exit-on-error < "$DUMP"
echo "      restauración: $(( $(date +%s) - t1 )) s"

echo "[3/4] Comparando conteos (original vs restaurada)…"
fallos=0; total=0
for t in "${TABLAS[@]}"; do
  a=$(psql_db "$DB" "SELECT count(*) FROM honeypot.$t" 2>/dev/null || echo "N/D")
  b=$(psql_db "$SCRATCH" "SELECT count(*) FROM honeypot.$t" 2>/dev/null || echo "N/D")
  if [ "$a" = "$b" ] && [ "$a" != "N/D" ]; then est="OK"; else est="FALLO"; fallos=$((fallos+1)); fi
  total=$((total + ${a//N\/D/0}))
  printf "      %-22s original=%-8s restaurada=%-8s %s\n" "$t" "$a" "$b" "$est"
done

echo "[4/4] Resultado"
if [ "$total" -eq 0 ]; then echo "AVISO: la base está vacía; cargá datos (./scripts/smoke.sh) y repetí."; exit 2; fi
if [ "$fallos" -eq 0 ]; then echo "PASS"; else echo "FALLO ($fallos tablas con diferencias)"; exit 1; fi
