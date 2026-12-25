begin;

-- 41E2C3B1: proyección mínima de sólo lectura. La configuración continúa
-- privada y esta función no ofrece ninguna operación de transición.
create or replace function public.consultar_modo_integracion_no_disponibles()
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_actor_id uuid;
  v_modo text;
begin
  v_actor_id := (select auth.uid());
  if v_actor_id is null then
    raise exception using errcode = '42501', message = 'IDENTIDAD_AUTENTICADA_REQUERIDA';
  end if;

  if not exists (
    select 1
    from public.perfiles_usuario p
    where p.user_id = v_actor_id
      and p.activo
  ) then
    raise exception using errcode = '42501', message = 'PERFIL_ACTIVO_REQUERIDO';
  end if;

  v_modo := private.modo_integracion_no_disponibles();
  if v_modo not in ('inactiva', 'activa', 'pausada') then
    raise exception using errcode = 'XX000', message = 'MODO_INTEGRACION_INVALIDO';
  end if;

  return v_modo;
end;
$$;

revoke all on function public.consultar_modo_integracion_no_disponibles()
  from public, anon, authenticated, service_role;
grant execute on function public.consultar_modo_integracion_no_disponibles()
  to authenticated;

comment on function public.consultar_modo_integracion_no_disponibles() is
  'Devuelve sólo el modo de integración a perfiles institucionales autenticados y activos.';

commit;
