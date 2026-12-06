begin;

do $$
declare
  v_rls_cabecera boolean;
  v_rls_revisiones boolean;
begin
  select relrowsecurity into v_rls_cabecera from pg_class
    where oid = 'public.eventos_no_disponibles'::regclass;
  select relrowsecurity into v_rls_revisiones from pg_class
    where oid = 'public.eventos_no_disponibles_revisiones'::regclass;
  if not v_rls_cabecera or not v_rls_revisiones then raise exception 'RLS_HABILITADA'; end if;
  if exists (select 1 from pg_policies where schemaname = 'public'
    and tablename in ('eventos_no_disponibles', 'eventos_no_disponibles_revisiones')) then
    raise exception 'SIN_POLICIES';
  end if;
  if has_table_privilege('anon', 'public.eventos_no_disponibles', 'SELECT')
    or has_table_privilege('anon', 'public.eventos_no_disponibles_revisiones', 'SELECT') then
    raise exception 'ANON_SIN_LECTURA';
  end if;
  if has_table_privilege('authenticated', 'public.eventos_no_disponibles', 'SELECT')
    or has_table_privilege('authenticated', 'public.eventos_no_disponibles_revisiones', 'SELECT') then
    raise exception 'AUTH_SIN_LECTURA';
  end if;
  if has_table_privilege('authenticated', 'public.eventos_no_disponibles', 'INSERT,UPDATE,DELETE')
    or has_table_privilege('authenticated', 'public.eventos_no_disponibles_revisiones', 'INSERT,UPDATE,DELETE') then
    raise exception 'AUTH_SIN_ESCRITURA';
  end if;
  if has_table_privilege('service_role', 'public.eventos_no_disponibles', 'SELECT,INSERT,UPDATE,DELETE')
    or has_table_privilege('service_role', 'public.eventos_no_disponibles_revisiones', 'SELECT,INSERT,UPDATE,DELETE') then
    raise exception 'SERVICE_ROLE_SIN_ACCESO_CONCEDIDO';
  end if;
  if has_function_privilege('authenticated',
    'private.registrar_evento_no_disponible_interno(text,uuid,uuid,bigint,jsonb,text)', 'EXECUTE') then
    raise exception 'AUTH_SIN_EXECUTE_INTERNO';
  end if;
  if has_function_privilege('anon',
    'private.registrar_evento_no_disponible_interno(text,uuid,uuid,bigint,jsonb,text)', 'EXECUTE') then
    raise exception 'ANON_SIN_EXECUTE_INTERNO';
  end if;
  raise notice 'EVENTOS_NO_DISPONIBLES_SEGURIDAD_OK';
end;
$$;

set local role authenticated;
do $$
begin
  begin
    perform count(*) from public.eventos_no_disponibles;
    raise exception 'AUTH_SIN_LECTURA_NO_DETECTADA';
  exception when insufficient_privilege then null;
  end;
  begin
    perform private.registrar_evento_no_disponible_interno(
      'crear', '41000000-0000-0000-0000-000000000201',
      '41000000-0000-0000-0000-000000002001', 0, '{}'::jsonb, null);
    raise exception 'AUTH_SIN_EXECUTE_INTERNO_NO_DETECTADO';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

set local role anon;
do $$
begin
  begin
    perform count(*) from public.eventos_no_disponibles_revisiones;
    raise exception 'ANON_SIN_LECTURA_NO_DETECTADA';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

set local role service_role;
do $$
begin
  begin
    perform count(*) from public.eventos_no_disponibles;
    raise exception 'SERVICE_ROLE_SIN_LECTURA_NO_DETECTADA';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

-- Incluso el propietario que invoque la primitiva debe aportar una identidad
-- autenticada y un perfil institucional activo. Este script se ejecuta en una
-- conexion dedicada sin claims JWT configurados.
do $$
begin
  begin
    perform private.registrar_evento_no_disponible_interno(
      'crear', '41000000-0000-0000-0000-000000000202',
      '41000000-0000-0000-0000-000000002002', 0,
      jsonb_build_object(
        'fecha', '2026-12-04', 'turno', 'noche', 'categoria', 'enfermero',
        'personaId', 'seguridad', 'personaNombreSnapshot', 'Seguridad',
        'motivo', 'falta_sin_aviso', 'tipoCobertura', 'desconocida'
      ), null);
    raise exception 'IDENTIDAD_NULA_NO_RECHAZADA';
  exception when insufficient_privilege then null;
  end;
end;
$$;

rollback;
