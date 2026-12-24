\set ON_ERROR_STOP on

-- Dependencia legacy preexistente en producción antes del historial local de
-- migraciones. Se crea únicamente en el laboratorio para poder aplicar sin
-- alteraciones la migración real 20260721 de permisos y RLS.
create table public.estado_por_mes (
  mes text primary key,
  data jsonb not null,
  updated_at timestamptz not null default now()
);
