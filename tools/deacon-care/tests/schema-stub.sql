create extension if not exists pgcrypto;
create schema private;
create schema auth;
create table auth.users (id uuid primary key default gen_random_uuid());
create table public.app_connections (
  id uuid primary key default gen_random_uuid(),
  first_name text,
  last_name text,
  phone text
);
create table public.app_submission_tasks (
  id uuid primary key default gen_random_uuid(),
  kind text not null,
  registration_id uuid references public.app_connections(id),
  status text not null default 'new',
  guest_removed_at timestamptz,
  created_at timestamptz not null default now()
);
create or replace function private.current_staff_role() returns text
  language sql stable as $$ select current_setting('creek.role', true) $$;
