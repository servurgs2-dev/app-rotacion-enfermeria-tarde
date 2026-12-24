\set ON_ERROR_STOP on

begin;

do $$
begin
  if not (select relrowsecurity from pg_class
    where oid = 'public.comandos_no_disponibles_conjuntos'::regclass) then
    raise exception 'LEDGER_RLS_NO_HABILITADA';
  end if;
  if not (select relrowsecurity from pg_class
    where oid = 'private.configuracion_integracion_no_disponibles'::regclass) then
    raise exception 'CONFIGURACION_RLS_NO_HABILITADA';
  end if;
  if exists (select 1 from pg_policies
    where schemaname in ('public', 'private')
      and tablename in ('comandos_no_disponibles_conjuntos',
        'configuracion_integracion_no_disponibles')) then
    raise exception 'TABLAS_NUEVAS_DEBEN_SER_DENY_BY_DEFAULT';
  end if;
  if has_table_privilege('anon', 'public.comandos_no_disponibles_conjuntos',
      'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
    or has_table_privilege('authenticated', 'public.comandos_no_disponibles_conjuntos',
      'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
    or has_table_privilege('service_role', 'public.comandos_no_disponibles_conjuntos',
      'SELECT,INSERT,UPDATE,DELETE,TRUNCATE') then
    raise exception 'LEDGER_TIENE_PRIVILEGIOS_DIRECTOS';
  end if;
  if has_table_privilege('anon', 'private.configuracion_integracion_no_disponibles',
      'SELECT,INSERT,UPDATE,DELETE')
    or has_table_privilege('authenticated', 'private.configuracion_integracion_no_disponibles',
      'SELECT,INSERT,UPDATE,DELETE')
    or has_table_privilege('service_role', 'private.configuracion_integracion_no_disponibles',
      'SELECT,INSERT,UPDATE,DELETE') then
    raise exception 'CONFIGURACION_TIENE_PRIVILEGIOS_DIRECTOS';
  end if;
  if has_table_privilege('anon', 'private.contextos_integracion_no_disponibles',
      'SELECT,INSERT,UPDATE,DELETE')
    or has_table_privilege('authenticated', 'private.contextos_integracion_no_disponibles',
      'SELECT,INSERT,UPDATE,DELETE')
    or has_table_privilege('service_role', 'private.contextos_integracion_no_disponibles',
      'SELECT,INSERT,UPDATE,DELETE') then
    raise exception 'CONTEXTO_TRANSACCIONAL_TIENE_PRIVILEGIOS_DIRECTOS';
  end if;
  if has_function_privilege('anon',
      'public.aplicar_no_disponibles_con_historial(uuid,jsonb,jsonb)', 'EXECUTE')
    or has_function_privilege('service_role',
      'public.aplicar_no_disponibles_con_historial(uuid,jsonb,jsonb)', 'EXECUTE')
    or not has_function_privilege('authenticated',
      'public.aplicar_no_disponibles_con_historial(uuid,jsonb,jsonb)', 'EXECUTE') then
    raise exception 'EXECUTE_RPC_PUBLICA_INVALIDO';
  end if;
  if has_function_privilege('authenticated',
      'private.adoptar_evento_no_disponible_interno(uuid,uuid,jsonb)', 'EXECUTE')
    or has_function_privilege('authenticated',
      'private.estado_fuera_integracion_no_disponibles(text,text,jsonb,jsonb,jsonb,jsonb)',
      'EXECUTE') then
    raise exception 'FUNCION_INTERNA_EXPUESTA';
  end if;
end;
$$;

do $$
declare
  v_actor_1 constant uuid := '43000000-0000-0000-0000-000000000001';
  v_actor_2 constant uuid := '43000000-0000-0000-0000-000000000002';
  v_request constant uuid := '43000000-0000-0000-0000-000000001001';
  v_data jsonb := jsonb_build_object(
    'calendario', jsonb_build_object(
      'enfermeros', jsonb_build_object('noDisponibles','{}'::jsonb,'extras','{}'::jsonb,
        'asistenciaDia','{}'::jsonb,'cierresDia','{}'::jsonb),
      'licenciados', jsonb_build_object('noDisponibles','{}'::jsonb,'extras','{}'::jsonb,
        'asistenciaDia','{}'::jsonb,'cierresDia','{}'::jsonb)
    )
  );
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  values
    (v_actor_1,'00000000-0000-0000-0000-000000000000','authenticated','authenticated',
      'seguridad-c2-1@example.invalid','','{}','{}',now(),now()),
    (v_actor_2,'00000000-0000-0000-0000-000000000000','authenticated','authenticated',
      'seguridad-c2-2@example.invalid','','{}','{}',now(),now())
  on conflict (id) do nothing;
  insert into public.perfiles_usuario (user_id, usuario, rol, turno, activo)
  values
    (v_actor_1,'seguridad_c2_1','licenciado','noche',true),
    (v_actor_2,'seguridad_c2_2','supervision',null,true)
  on conflict (user_id) do update set activo=excluded.activo, rol=excluded.rol,
    turno=excluded.turno;
  insert into public.estado_por_turno_mes(turno,mes,data)
  values ('noche','2026-12',v_data) on conflict (turno,mes) do nothing;
  insert into public.comandos_no_disponibles_conjuntos(
    request_id,actor_id,actor_nombre_snapshot,firma_comando,resultado)
  values (v_request,v_actor_1,'seguridad_c2_1',repeat('a',64),
    jsonb_build_object('requestId',v_request,'secreto','no_revelar'));
end;
$$;

-- Los roles Data API carecen de acceso directo, aunque conozcan los IDs.
set local role authenticated;
select set_config('request.jwt.claim.sub',
  '43000000-0000-0000-0000-000000000001', true);
do $$
begin
  begin
    perform resultado from public.comandos_no_disponibles_conjuntos
    where request_id='43000000-0000-0000-0000-000000001001';
    raise exception 'AUTH_LEYO_LEDGER_DIRECTAMENTE';
  exception when insufficient_privilege then null;
  end;
  begin
    update private.configuracion_integracion_no_disponibles set modo='activa';
    raise exception 'AUTH_ACTIVO_INTEGRACION';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.estado_por_turno_mes
    set data=jsonb_set(data,'{calendario,enfermeros,noDisponibles,2026-12-06}',
      '[{"personaId":"x","motivo":"pap"}]'::jsonb), revision=revision+1
    where turno='noche' and mes='2026-12';
    -- Mientras esta inactiva, el comportamiento publicado debe continuar.
  exception when others then
    raise exception 'MODO_INACTIVO_ALTERO_FLUJO_EXISTENTE: %', sqlerrm;
  end;
end;
$$;
reset role;

update private.configuracion_integracion_no_disponibles set modo='activa' where singleton;
set local role authenticated;
select set_config('request.jwt.claim.sub',
  '43000000-0000-0000-0000-000000000001', true);
select set_config('app_urgencias.request_integracion_no_disponibles',
  '43000000-0000-0000-0000-000000001999', true);
do $$
begin
  begin
    update public.estado_por_turno_mes
    set data=jsonb_set(data,'{calendario,enfermeros,noDisponibles,2026-12-07}',
      '[{"personaId":"x","motivo":"pap"}]'::jsonb), revision=revision+1
    where turno='noche' and mes='2026-12';
    raise exception 'GUC_FALSIFICADO_ELUDIO_TRIGGER';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

-- Ni una identidad nula ni otro actor pueden recuperar resultados por requestId.
set local role authenticated;
select set_config('request.jwt.claim.sub','',true);
do $$
begin
  begin
    perform public.aplicar_no_disponibles_con_historial(
      '43000000-0000-0000-0000-000000001001',
      '[{"turno":"noche","mes":"2026-12","revisionEsperada":"1","data":{}}]',
      '[{"tipo":"crear","eventId":"43000000-0000-0000-0000-000000000101","operationId":"43000000-0000-0000-0000-000000002001","revisionEsperada":0}]');
    raise exception 'IDENTIDAD_NULA_AUTORIZADA';
  exception when insufficient_privilege then null;
  end;
end;
$$;
select set_config('request.jwt.claim.sub',
  '43000000-0000-0000-0000-000000000002',true);
do $$
begin
  begin
    perform public.aplicar_no_disponibles_con_historial(
      '43000000-0000-0000-0000-000000001001',
      jsonb_build_array(jsonb_build_object('turno','noche','mes','2026-12',
        'revisionEsperada','1','data','{}'::jsonb)),
      jsonb_build_array(jsonb_build_object('tipo','crear','eventId',
        '43000000-0000-0000-0000-000000000101','operationId',
        '43000000-0000-0000-0000-000000002001','revisionEsperada',0)));
    raise exception 'ACTOR_AJENO_RECUPERO_REQUEST';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

do $$ begin raise notice 'EVENTOS_NO_DISPONIBLES_INTEGRACION_SEGURIDAD_OK'; end $$;
rollback;
