#!/bin/bash
set -uo pipefail
export LC_ALL=C PATH="/opt/homebrew/opt/postgresql@17/bin:$PATH"
p() { psql -U postgres -p 55433 -h /tmp -v ON_ERROR_STOP=1 -q "$@"; }
p -d postgres -c "drop database if exists creekreal;" >/dev/null 2>&1
p -d postgres -c "create database creekreal;"
for r in anon authenticated service_role supabase_auth_admin; do
  p -d postgres -c "do \$\$ begin if not exists (select 1 from pg_roles where rolname='$r') then execute 'create role $r'; end if; end \$\$;"
done
# Supabase gives every project these before any app migration runs.
p -d creekreal <<'PRE'
create extension if not exists pgcrypto;
create schema if not exists auth;
create schema if not exists extensions;
create table if not exists auth.users (
  id uuid primary key default gen_random_uuid(),
  email text, raw_user_meta_data jsonb, created_at timestamptz default now()
);
create or replace function auth.uid() returns uuid language sql stable
  as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
create or replace function auth.role() returns text language sql stable
  as $$ select nullif(current_setting('request.jwt.claim.role', true), '') $$;
grant usage on schema auth to anon, authenticated, service_role;
-- Supabase ships these; they are platform, not app schema.
alter table auth.users add column if not exists is_anonymous boolean not null default false;
alter table auth.users add column if not exists email_confirmed_at timestamptz;
alter table auth.users add column if not exists banned_until timestamptz;
alter table auth.users add column if not exists deleted_at timestamptz;
alter table auth.users add column if not exists last_sign_in_at timestamptz;
alter table auth.users add column if not exists phone text;
alter table auth.users add column if not exists confirmed_at timestamptz;
create schema if not exists storage;
create table if not exists storage.buckets (
  id text primary key, name text, public boolean default false, file_size_limit bigint,
  created_at timestamptz default now()
);
create table if not exists storage.objects (
  id uuid primary key default gen_random_uuid(), bucket_id text references storage.buckets(id),
  name text, owner uuid, metadata jsonb, created_at timestamptz default now()
);
alter table storage.objects enable row level security;
grant usage on schema storage to anon, authenticated, service_role;
-- pg_cron and pg_net are not installable here; the one migration that wants them only
-- creates the extensions, so a no-op stands in and nothing downstream touches them.
create schema if not exists cron;
PRE
echo "--- replaying the church's own migrations ---"
fail=0
for f in real/*.sql; do
  if [[ "$f" == *dispatch_extensions* ]]; then
    echo "  --   $(basename "$f")  (pg_cron / pg_net: platform extensions, skipped)"
    continue
  fi
  if out=$(p -d creekreal -f "$f" 2>&1); then
    echo "  ok   $(basename "$f")"
  else
    echo "  FAIL $(basename "$f")"
    echo "$out" | grep -m2 ERROR | sed 's/^/        /'
    fail=$((fail+1))
  fi
done
echo "  ($fail of 12 failed to replay)"
