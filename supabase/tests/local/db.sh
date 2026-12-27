# Sourced by the local scripts: a throw-away Postgres 17 (pgvector) in Docker, with the Supabase stubs.
# It only ever talks to the container it starts: nothing here can reach a real database.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUPABASE="$(cd "$HERE/../.." && pwd)"
BOX="dawai-localdb-$$"

q() { docker exec -i "$BOX" psql -X -q -v ON_ERROR_STOP=1 -U postgres -d postgres "$@"; }

db_start() {
  docker run -d --rm --name "$BOX" -e POSTGRES_PASSWORD=local pgvector/pgvector:pg17 -c max_connections=200 >/dev/null
  trap 'docker rm -f "$BOX" >/dev/null 2>&1' EXIT
  # The image restarts once while initialising: wait for the final server (it listens on TCP, the first does not).
  until docker exec "$BOX" pg_isready -q -h 127.0.0.1; do sleep 0.3; done
  q < "$HERE/stubs.sql" >/dev/null
}

# db_migrate FIRST LAST (001 070), each file in one transaction like the SQL Editor. 011 was never applied (PLAN.md).
db_migrate() {
  local f n out
  for f in "$SUPABASE"/migrations/*.sql; do
    n="$(basename "$f" | cut -c1-3)"
    [[ "$n" < "$1" || "$n" > "$2" || "$n" == 011 ]] && continue
    out="$(q -1 < "$f" 2>&1)" || { echo "MIGRATION FAILED: $(basename "$f")"; grep -m3 -A3 ERROR <<<"$out"; exit 1; }
  done
}
