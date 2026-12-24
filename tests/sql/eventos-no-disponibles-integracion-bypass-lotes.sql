\set ON_ERROR_STOP on
begin;

create or replace function pg_temp.estado_c2()
returns jsonb language sql as $$
select jsonb_build_object('personal','[]'::jsonb,'planillas','{}'::jsonb,
  'calendario',jsonb_build_object(
    'enfermeros',jsonb_build_object('noDisponibles','{}'::jsonb,'extras','{}'::jsonb,
      'asistenciaDia','{}'::jsonb,'cierresDia','{}'::jsonb),
    'licenciados',jsonb_build_object('noDisponibles','{}'::jsonb,'extras','{}'::jsonb,
      'asistenciaDia','{}'::jsonb,'cierresDia','{}'::jsonb)),
  'licencias','[]'::jsonb,'certificaciones','[]'::jsonb)
$$;

do $$
declare
  v_actor constant uuid := '46000000-0000-0000-0000-000000000001';
  v_data jsonb;
  v_data_2 jsonb;
  v_historial bigint;
  v_result jsonb;
begin
  insert into auth.users(id,instance_id,aud,role,email,encrypted_password,
    raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
  values(v_actor,'00000000-0000-0000-0000-000000000000','authenticated','authenticated',
    'bypass-c2@example.invalid','','{}','{}',now(),now()) on conflict(id) do nothing;
  insert into public.perfiles_usuario(user_id,usuario,rol,turno,activo)
  values(v_actor,'bypass_c2','supervision',null,true)
  on conflict(user_id) do update set activo=true,rol='supervision',turno=null;
  perform set_config('request.jwt.claim.sub',v_actor::text,true);

  insert into public.estado_por_turno_mes(turno,mes,data)
  values('manana','2026-08',pg_temp.estado_c2()),('tarde','2026-08',pg_temp.estado_c2()),
    ('vespertino','2026-08',pg_temp.estado_c2());
  select id into v_historial from public.historial_estado_turno_mes
  where turno='manana' and mes='2026-08' and revision=1;

  -- Inactiva conserva el flujo anterior y no crea evento administrativo.
  select data into v_data from public.estado_por_turno_mes where turno='manana' and mes='2026-08';
  v_data:=jsonb_set(v_data,'{calendario,enfermeros,noDisponibles,2026-08-06}',
    '[{"personaId":"legacy-bypass","nombre":"Legacy","motivo":"falta_con_aviso"}]');
  perform public.guardar_estado_turno_mes_si_revision('manana','2026-08',v_data,1);
  if exists(select 1 from public.eventos_no_disponibles) then
    raise exception 'INACTIVA_CREO_HISTORIAL';
  end if;
  update private.configuracion_integracion_no_disponibles set modo='activa' where singleton;

  -- CAS, upsert, sustitucion, delete, truncate y restauracion no pueden omitir historial.
  begin
    perform public.guardar_estado_turno_mes_si_revision('manana','2026-08',
      jsonb_set(v_data,'{calendario,enfermeros,noDisponibles,2026-08-07}',
        '[{"personaId":"x","motivo":"pap"}]'),2);
    raise exception 'CAS_BYPASS'; exception when insufficient_privilege then null;
  end;
  begin
    insert into public.estado_por_turno_mes(turno,mes,data) values('manana','2026-08',
      jsonb_set(v_data,'{calendario,enfermeros,noDisponibles,2026-08-07}',
        '[{"personaId":"x","motivo":"pap"}]'))
    on conflict(turno,mes) do update set data=excluded.data,
      revision=public.estado_por_turno_mes.revision+1;
    raise exception 'UPSERT_BYPASS'; exception when insufficient_privilege then null;
  end;
  begin
    delete from public.estado_por_turno_mes where turno='manana' and mes='2026-08';
    raise exception 'DELETE_BYPASS'; exception when insufficient_privilege then null;
  end;
  begin
    truncate public.estado_por_turno_mes;
    raise exception 'TRUNCATE_BYPASS'; exception when insufficient_privilege then null;
  end;
  begin
    perform public.restaurar_estado_turno_mes_desde_historial(v_historial,2);
    raise exception 'RESTAURACION_BYPASS'; exception when insufficient_privilege then null;
  end;

  -- Cambios ajenos siguen admitidos con la proteccion activa y pausada.
  perform public.guardar_estado_turno_mes_si_revision('manana','2026-08',
    jsonb_set(v_data,'{licencias}','[{"id":"legitima"}]'),2);
  update private.configuracion_integracion_no_disponibles set modo='pausada' where singleton;
  select data into v_data from public.estado_por_turno_mes where turno='manana' and mes='2026-08';
  perform public.guardar_estado_turno_mes_si_revision('manana','2026-08',
    jsonb_set(v_data,'{certificaciones}','[{"id":"legitima"}]'),3);
  begin
    update public.estado_por_turno_mes set data=data #- '{calendario,enfermeros,noDisponibles,2026-08-06}',
      revision=revision+1 where turno='manana' and mes='2026-08';
    raise exception 'PAUSA_REABRIO_BYPASS'; exception when insufficient_privilege then null;
  end;
  update private.configuracion_integracion_no_disponibles set modo='activa' where singleton;

  -- Lote multifila y multievento, con entrada inversa al orden de locks.
  select data into v_data from public.estado_por_turno_mes where turno='tarde' and mes='2026-08';
  select data into v_data_2 from public.estado_por_turno_mes where turno='vespertino' and mes='2026-08';
  v_data:=jsonb_set(v_data,'{calendario,enfermeros,noDisponibles,2026-08-08}',
    '[{"eventId":"46000000-0000-0000-0000-000000000101","eventRevision":1,"personaId":"multi-a","nombre":"Multi A","motivo":"pap"}]');
  v_data_2:=jsonb_set(v_data_2,'{calendario,enfermeros,noDisponibles,2026-08-08}',
    '[{"eventId":"46000000-0000-0000-0000-000000000102","eventRevision":1,"personaId":"multi-b","nombre":"Multi B","motivo":"mamografia"}]');
  v_result:=public.aplicar_no_disponibles_con_historial(
    '46000000-0000-0000-0000-000000001001',
    jsonb_build_array(
      jsonb_build_object('turno','vespertino','mes','2026-08','revisionEsperada','1','data',v_data_2),
      jsonb_build_object('turno','tarde','mes','2026-08','revisionEsperada','1','data',v_data)),
    jsonb_build_array(
      jsonb_build_object('tipo','crear','eventId','46000000-0000-0000-0000-000000000102',
        'operationId','46000000-0000-0000-0000-000000002002','revisionEsperada',0),
      jsonb_build_object('tipo','crear','eventId','46000000-0000-0000-0000-000000000101',
        'operationId','46000000-0000-0000-0000-000000002001','revisionEsperada',0)));
  if jsonb_array_length(v_result->'estados')<>2 or jsonb_array_length(v_result->'eventos')<>2
    or (select count(*) from public.eventos_no_disponibles where event_id in(
      '46000000-0000-0000-0000-000000000101','46000000-0000-0000-0000-000000000102'))<>2 then
    raise exception 'LOTE_MULTIFILA_MULTIEVENTO';
  end if;

  -- Un día cerrado rechaza y revierte; reabrirlo no crea revisión por sí solo.
  select data into v_data from public.estado_por_turno_mes where turno='tarde' and mes='2026-08';
  v_data:=jsonb_set(v_data,'{calendario,enfermeros,cierresDia,2026-08-09}',
    '{"estado":"cerrado"}');
  update public.estado_por_turno_mes set data=v_data,revision=revision+1
    where turno='tarde' and mes='2026-08';
  select data into v_data from public.estado_por_turno_mes where turno='tarde' and mes='2026-08';
  v_data:=jsonb_set(v_data,'{calendario,enfermeros,noDisponibles,2026-08-09}',
    '[{"eventId":"46000000-0000-0000-0000-000000000103","eventRevision":1,"personaId":"cerrada","nombre":"Cerrada","motivo":"pap"}]');
  begin
    perform public.aplicar_no_disponibles_con_historial(
      '46000000-0000-0000-0000-000000001003',
      jsonb_build_array(jsonb_build_object('turno','tarde','mes','2026-08','revisionEsperada','3','data',v_data)),
      jsonb_build_array(jsonb_build_object('tipo','crear','eventId','46000000-0000-0000-0000-000000000103',
        'operationId','46000000-0000-0000-0000-000000002003','revisionEsperada',0)));
    raise exception 'DIA_CERRADO_ACEPTO'; exception when object_not_in_prerequisite_state then null;
  end;
  if exists(select 1 from public.eventos_no_disponibles where event_id='46000000-0000-0000-0000-000000000103')
    or exists(select 1 from public.comandos_no_disponibles_conjuntos where request_id='46000000-0000-0000-0000-000000001003') then
    raise exception 'DIA_CERRADO_NO_REIRTIO';
  end if;

  raise notice 'EVENTOS_NO_DISPONIBLES_INTEGRACION_BYPASS_LOTES_OK';
end;
$$;
rollback;
