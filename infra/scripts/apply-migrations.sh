#!/usr/bin/env bash
# Aplica los scripts SQL en orden, registra la version y no repite lo ya aplicado.
set -euo pipefail

SERVER="${SQL_SERVER:-localhost,1433}"
USER="${SQL_USER:-sa}"
PASSWORD="${SQL_PASSWORD:?Define SQL_PASSWORD}"
DATABASE="${SQL_DATABASE:-gerocargo}"
DB_DIR="${DB_DIR:-$(cd "$(dirname "$0")/../../db" && pwd)}"

if command -v sqlcmd >/dev/null 2>&1; then
  SQLCMD="sqlcmd"
elif [ -x /opt/mssql-tools18/bin/sqlcmd ]; then
  SQLCMD="/opt/mssql-tools18/bin/sqlcmd"
else
  echo "No se encontro sqlcmd. Instala mssql-tools18 o usa: docker compose exec sqlserver bash" >&2
  exit 1
fi

run_sql() {
  $SQLCMD -S "$SERVER" -U "$USER" -P "$PASSWORD" -C -b -l 30 "$@"
}

echo "==> Verificando conexion a $SERVER"
run_sql -Q "SELECT @@VERSION" -h -1 -W | head -1

echo "==> Comprobando prerequisitos"
FTS=$(run_sql -d master -Q "SET NOCOUNT ON; SELECT CAST(SERVERPROPERTY('IsFullTextInstalled') AS INT)" -h -1 -W | tr -d '[:space:]')
if [ "$FTS" != "1" ]; then
  echo "    Aviso: la busqueda de texto completo no esta instalada."
  echo "    Los indices de texto se omiten. El buscador global usara LIKE."
  export SKIP_FULLTEXT=1
fi

echo "==> Aplicando scripts desde $DB_DIR"
applied=0
skipped=0

for file in $(ls "$DB_DIR"/*.sql | sort); do
  name=$(basename "$file")
  version="${name%%_*}"

  already=$(run_sql -d "$DATABASE" -h -1 -W \
    -Q "SET NOCOUNT ON; IF OBJECT_ID('dbo.schema_migrations') IS NULL SELECT 0 ELSE SELECT COUNT(*) FROM dbo.schema_migrations WHERE version='$version'" \
    2>/dev/null | tr -d '[:space:]' || echo "0")

  if [ "$already" = "1" ]; then
    echo "    [ya aplicado] $name"
    skipped=$((skipped + 1))
    continue
  fi

  echo "    [aplicando]   $name"
  start=$(date +%s%3N)

  if [ "$version" = "01" ]; then
    run_sql -d master -i "$file"
  else
    run_sql -d "$DATABASE" -i "$file"
  fi

  duration=$(( $(date +%s%3N) - start ))

  run_sql -d "$DATABASE" -Q "
    IF OBJECT_ID('dbo.schema_migrations') IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM dbo.schema_migrations WHERE version='$version')
      INSERT INTO dbo.schema_migrations (version, name, duration_ms)
      VALUES ('$version', N'$name', $duration);" >/dev/null 2>&1 || true

  applied=$((applied + 1))
done

echo "==> $applied aplicados, $skipped omitidos"

echo "==> Verificacion de aislamiento"
run_sql -d "$DATABASE" -Q "EXEC sec.sp_test_isolation"

echo "==> Validacion de integridad"
run_sql -d "$DATABASE" -Q "EXEC dbo.sp_validate_database @fail_on_error = 0"

echo "==> Listo. Version del esquema:"
run_sql -d "$DATABASE" -h -1 -W -Q "SET NOCOUNT ON; SELECT MAX(version) FROM dbo.schema_migrations"
