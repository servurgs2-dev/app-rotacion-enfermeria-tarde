\set ON_ERROR_STOP on

-- Evidencia real para reapertura/correccion, adopcion/anulacion, rollback
-- multievento y retry antiguo de la RPC conjunta.
do $$
declare
  v_actor constant uuid := '44000000-0000-0000-0000-000000000001';
  v_event constant uuid := '47000000-0000-0000-0000-000000000101';
  v_request_create constant uuid := '47000000-0000-0000-0000-000000001001';
  v_request_fix constant uuid := '47000000-0000-0000-0000-000000001002';
  v_op_create constant uuid := '47000000-0000-0000-0000-000000002001';
  v_op_fix constant uuid := '47000000-0000-0000-0000-000000002002';
  v_data jsonb;
  v_create_states jsonb;
  v_create_events jsonb;
  v_result jsonb;
  v_hist_before bigint;
begin
  perform set_config('request.jwt.claim.sub',v_actor::text,true);

  -- D: alta, cierre con snapshot, reapertura sin revision y correccion posterior.
  raise notice 'CIERRE_VALIDACION_D_ALTA';
  select data into v_data from public.estado_por_turno_mes
  where turno='noche' and mes='2026-07';
  v_data:=jsonb_set(v_data,'{calendario,enfermeros,noDisponibles,2026-07-06}',
    jsonb_build_array(jsonb_build_object('eventId',v_event,'eventRevision',1,
      'personaId','persona-race-a','nombre','Persona Race A','motivo','pap',
      'detalle','Antes del cierre','sectorOrigen','REA 1')));
  v_create_states:=jsonb_build_array(jsonb_build_object('turno','noche','mes','2026-07',
    'revisionEsperada','1','data',v_data));
  v_create_events:=jsonb_build_array(jsonb_build_object('tipo','crear','eventId',v_event,
    'operationId',v_op_create,'revisionEsperada',0));
  perform public.aplicar_no_disponibles_con_historial(
    v_request_create,v_create_states,v_create_events);

  update public.estado_por_turno_mes
  set data=jsonb_set(data,'{calendario,enfermeros,cierresDia,2026-07-06}',
      '{"estado":"cerrado","snapshotId":"snapshot-original-470"}'::jsonb),
      revision=revision+1
  where turno='noche' and mes='2026-07';
  select count(*) into v_hist_before from public.eventos_no_disponibles_revisiones
  where event_id=v_event;
  update public.estado_por_turno_mes
  set data=jsonb_set(data,'{calendario,enfermeros,cierresDia,2026-07-06,estado}',
      '"abierto"'::jsonb), revision=revision+1
  where turno='noche' and mes='2026-07';
  if (select count(*) from public.eventos_no_disponibles_revisiones where event_id=v_event)
      <> v_hist_before then
    raise exception 'REAPERTURA_CREO_REVISION_AUTOMATICA';
  end if;
  select data into v_data from public.estado_por_turno_mes
  where turno='noche' and mes='2026-07';
  v_data:=jsonb_set(v_data,
    '{calendario,enfermeros,noDisponibles,2026-07-06,0,detalle}',
    '"Corregido despues de reapertura"'::jsonb);
  v_data:=jsonb_set(v_data,
    '{calendario,enfermeros,noDisponibles,2026-07-06,0,eventRevision}','2'::jsonb);
  v_result:=public.aplicar_no_disponibles_con_historial(
    v_request_fix,
    jsonb_build_array(jsonb_build_object('turno','noche','mes','2026-07',
      'revisionEsperada','4','data',v_data)),
    jsonb_build_array(jsonb_build_object('tipo','corregir','eventId',v_event,
      'operationId',v_op_fix,'revisionEsperada',1)));
  raise notice 'CIERRE_VALIDACION_D_CORRECCION_OK';
  if (v_result #>> '{eventos,0,revision}')::int<>2
    or (select data #>> '{calendario,enfermeros,cierresDia,2026-07-06,snapshotId}'
        from public.estado_por_turno_mes where turno='noche' and mes='2026-07')
       <> 'snapshot-original-470' then
    raise exception 'REAPERTURA_CORRECCION_O_SNAPSHOT_INVALIDO';
  end if;

  -- G: retry antiguo devuelve revision 1, sin presentar el estado vigente como antiguo.
  raise notice 'CIERRE_VALIDACION_G_RETRY';
  v_result:=public.aplicar_no_disponibles_con_historial(
    v_request_create,v_create_states,v_create_events);
  if not (v_result->>'idempotente')::boolean
    or (v_result #>> '{eventos,0,revision}')::int<>1
    or (select revision_actual from public.eventos_no_disponibles where event_id=v_event)<>2
    or (select data #>> '{calendario,enfermeros,noDisponibles,2026-07-06,0,detalle}'
        from public.estado_por_turno_mes where turno='noche' and mes='2026-07')
       <> 'Corregido despues de reapertura' then
    raise exception 'RETRY_ANTIGUO_CONFUNDIO_ESTADO_VIGENTE';
  end if;
  raise notice 'CIERRE_VALIDACION_G_RETRY_OK';

  -- E: adopcion legacy seguida directamente de anulacion.
  raise notice 'CIERRE_VALIDACION_E_ADOPCION_ANULACION';
  select data into v_data from public.estado_por_turno_mes
  where turno='noche' and mes='2026-08';
  v_data:=v_data #- '{calendario,enfermeros,noDisponibles,2026-08-06}';
  v_result:=public.aplicar_no_disponibles_con_historial(
    '47000000-0000-0000-0000-000000001010',
    jsonb_build_array(jsonb_build_object('turno','noche','mes','2026-08',
      'revisionEsperada','1','data',v_data)),
    jsonb_build_array(jsonb_build_object('tipo','adoptar_anular',
      'eventId','47000000-0000-0000-0000-000000000110',
      'operationId','47000000-0000-0000-0000-000000002011',
      'adoptionOperationId','47000000-0000-0000-0000-000000002010',
      'legacyKey','legacy:noche:2026-08:enfermeros:2026-08-06:0',
      'revisionEsperada',0,'motivoAnulacion','Correccion administrativa')));
  if (select count(*) from public.eventos_no_disponibles_revisiones
      where event_id='47000000-0000-0000-0000-000000000110')<>2
    or not exists(select 1 from public.eventos_no_disponibles_revisiones
      where event_id='47000000-0000-0000-0000-000000000110' and revision=1
        and origen='adopcion_legacy' and evento_created_by=v_actor
        and revision_created_by=v_actor and evento_created_at is not null
        and revision_created_at is not null)
    or not exists(select 1 from public.eventos_no_disponibles_revisiones
      where event_id='47000000-0000-0000-0000-000000000110' and revision=2
        and estado='anulado' and revision_created_by=v_actor
        and revision_created_at is not null and anulado_by=v_actor and anulado_at is not null)
    or jsonb_array_length(coalesce((select data #>
      '{calendario,enfermeros,noDisponibles,2026-08-06}'
      from public.estado_por_turno_mes where turno='noche' and mes='2026-08'),'[]'))<>0 then
    raise exception 'ADOPCION_ANULACION_INVALIDA';
  end if;
  raise notice 'CIERRE_VALIDACION_E_ADOPCION_ANULACION_OK';
end;
$$;
-- F: una secuencia de prueba prueba que INSERT de revision ocurrio antes del fallo;
-- nextval no se revierte, pero todas las tablas transaccionales si deben revertirse.
create sequence pg_temp.revisiones_observadas;
create or replace function pg_temp.observar_revision_lote()
returns trigger language plpgsql as $$
begin
  if new.event_id in ('47000000-0000-0000-0000-000000000201'::uuid,
      '47000000-0000-0000-0000-000000000202'::uuid) then
    perform nextval('pg_temp.revisiones_observadas');
  end if;
  return new;
end;
$$;
create trigger observar_revision_lote
after insert on public.eventos_no_disponibles_revisiones
for each row execute function pg_temp.observar_revision_lote();

do $$
declare
  v_data jsonb;
  v_rev bigint;
  v_hist bigint;
begin
  perform set_config('request.jwt.claim.sub','44000000-0000-0000-0000-000000000001',true);
  update public.estado_por_turno_mes
  set data=jsonb_set(data,'{calendario,enfermeros,cierresDia,2026-09-07}',
    '{"estado":"cerrado","snapshotId":"rollback-snapshot"}'::jsonb),
    revision=revision+1
  where turno='noche' and mes='2026-09';
  select revision,(select count(*) from public.historial_estado_turno_mes
      where turno='noche' and mes='2026-09') into v_rev,v_hist
  from public.estado_por_turno_mes where turno='noche' and mes='2026-09';
  select data into v_data from public.estado_por_turno_mes
  where turno='noche' and mes='2026-09';
  v_data:=jsonb_set(v_data,'{calendario,enfermeros,noDisponibles,2026-09-06}',
    '[{"eventId":"47000000-0000-0000-0000-000000000201","eventRevision":1,"personaId":"persona-race-a","nombre":"Persona Race A","motivo":"pap"}]');
  v_data:=jsonb_set(v_data,'{calendario,enfermeros,noDisponibles,2026-09-07}',
    '[{"eventId":"47000000-0000-0000-0000-000000000202","eventRevision":1,"personaId":"persona-race-b","nombre":"Persona Race B","motivo":"mamografia"}]');
  begin
    perform public.aplicar_no_disponibles_con_historial(
      '47000000-0000-0000-0000-000000001020',
      jsonb_build_array(jsonb_build_object('turno','noche','mes','2026-09',
        'revisionEsperada',v_rev::text,'data',v_data)),
      jsonb_build_array(
        jsonb_build_object('tipo','crear','eventId','47000000-0000-0000-0000-000000000201',
          'operationId','47000000-0000-0000-0000-000000002020','revisionEsperada',0),
        jsonb_build_object('tipo','crear','eventId','47000000-0000-0000-0000-000000000202',
          'operationId','47000000-0000-0000-0000-000000002021','revisionEsperada',0)));
    raise exception 'LOTE_PARCIAL_NO_FALLO';
  exception when object_not_in_prerequisite_state then null;
  end;
  if currval('pg_temp.revisiones_observadas')<1 then
    raise exception 'PRIMERA_OPERACION_NO_LLEGO_A_EJECUTARSE';
  end if;
  if exists(select 1 from public.eventos_no_disponibles
      where event_id in ('47000000-0000-0000-0000-000000000201','47000000-0000-0000-0000-000000000202'))
    or exists(select 1 from public.eventos_no_disponibles_revisiones
      where event_id in ('47000000-0000-0000-0000-000000000201','47000000-0000-0000-0000-000000000202'))
    or exists(select 1 from public.comandos_no_disponibles_conjuntos
      where request_id='47000000-0000-0000-0000-000000001020')
    or exists(select 1 from private.contextos_integracion_no_disponibles)
    or (select revision from public.estado_por_turno_mes
      where turno='noche' and mes='2026-09')<>v_rev
    or (select count(*) from public.historial_estado_turno_mes
      where turno='noche' and mes='2026-09')<>v_hist then
    raise exception 'ROLLBACK_LOTE_PARCIAL_INCOMPLETO';
  end if;
  raise notice 'VALIDACIONES_CIERRE_SECUENCIALES_OK';
end;
$$;
