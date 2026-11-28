#!/bin/bash
set -euo pipefail
export LC_ALL=C PATH="/opt/homebrew/opt/postgresql@17/bin:$PATH"
p() { psql -U postgres -p 55433 -h /tmp -v ON_ERROR_STOP=1 -q "$@"; }
p -d postgres -c "drop database if exists creek;" >/dev/null 2>&1 || true
p -d postgres -c "create database creek;"
for r in anon authenticated service_role; do
  p -d postgres -c "do \$\$ begin if not exists (select 1 from pg_roles where rolname='$r') then execute 'create role $r'; end if; end \$\$;"
done
p -d creek -f stub.sql
p -d creek -f migrations/deacon_care.sql
echo "=== MIGRATION APPLIED CLEAN ==="
p -d creek -tAc "select 'table  '||table_name from information_schema.tables where table_schema='private' order by 1"
p -d creek -tAc "select 'func   '||routine_name from information_schema.routines where routine_schema='private' order by 1"
