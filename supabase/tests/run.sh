#!/usr/bin/env bash
# Applies the Supabase stub, all migrations and the seed to an empty Postgres
# database, then runs the access-rule tests. Usage: DATABASE_URL=postgres://... ./run.sh
set -euo pipefail
cd "$(dirname "$0")/.."
: "${DATABASE_URL:?set DATABASE_URL to an empty Postgres 15+ database}"
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -f tests/supabase_stub.sql
for f in migrations/*.sql; do
  echo "applying $f"
  psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -f "$f"
done
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -f seed.sql
for t in tests/*_test.sql; do
  echo "running $t"
  psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -o /dev/null -f "$t"
done

# Upgrade: build a single-company DEV Group database with the migrations from before
# Digitell, then apply the rest and check DEV Group moves in as business one.
UPGRADE_URL="${DATABASE_URL%/*}/devtest_upgrade"
psql "$DATABASE_URL" -q -c 'drop database if exists devtest_upgrade' -c 'create database devtest_upgrade'
psql "$UPGRADE_URL" -v ON_ERROR_STOP=1 -q -f tests/supabase_stub.sql
for f in migrations/*.sql; do
  if [[ "$(basename "$f")" > "20261129" ]]; then continue; fi
  psql "$UPGRADE_URL" -v ON_ERROR_STOP=1 -q -f "$f"
done
psql "$UPGRADE_URL" -v ON_ERROR_STOP=1 -q -f tests/upgrade/legacy_seed.sql
psql "$UPGRADE_URL" -v ON_ERROR_STOP=1 -q -o /dev/null -f tests/upgrade/legacy_data.sql
for f in migrations/*.sql; do
  if [[ "$(basename "$f")" < "20261129" ]]; then continue; fi
  echo "upgrading with $f"
  psql "$UPGRADE_URL" -v ON_ERROR_STOP=1 -q -f "$f"
done
echo "running upgrade check"
psql "$UPGRADE_URL" -v ON_ERROR_STOP=1 -q -o /dev/null -f tests/upgrade/check.sql
psql "$DATABASE_URL" -q -c 'drop database devtest_upgrade'
echo "all database tests passed"
