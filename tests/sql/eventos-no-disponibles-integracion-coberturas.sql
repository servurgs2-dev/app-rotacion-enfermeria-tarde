\set ON_ERROR_STOP on
begin;

do $$
declare
  v_actor constant uuid := '45000000-0000-0000-0000-000000000001';
  v_event constant uuid := '45000000-0000-0000-0000-000000000101';
  v_data jsonb;
  v_result jsonb;
begin
  insert into auth.users(id,instance_id,aud,role,email,encrypted_password,
    raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
  values(v_actor,'00000000-0000-0000-0000-000000000000','authenticated','authenticated',
    'cobertura-c2@example.invalid','','{}','{}',now(),now()) on conflict(id) do nothing;
  insert into public.perfiles_usuario(user_id,usuario,rol,turno,activo)
  values(v_actor,'cobertura_c2','supervision',null,true)
  on conflict(user_id) do update set activo=true,rol='supervision',turno=null;
  perform set_config('request.jwt.claim.sub',v_actor::text,true);

  v_data := jsonb_build_object('personal','[]'::jsonb,'planillas','{}'::jsonb,
    'calendario',jsonb_build_object(
      'enfermeros',jsonb_build_object('noDisponibles','{}'::jsonb,'extras','{}'::jsonb,
        'asistenciaDia','{}'::jsonb,'cierresDia','{}'::jsonb),
      'licenciados',jsonb_build_object('noDisponibles','{}'::jsonb,'extras','{}'::jsonb,
        'asistenciaDia','{}'::jsonb,'cierresDia','{}'::jsonb)),
    'licencias','[]'::jsonb,'certificaciones','[]'::jsonb);
  insert into public.estado_por_turno_mes(turno,mes,data) values('tarde','2026-11',v_data);
  update private.configuracion_integracion_no_disponibles set modo='activa' where singleton;

  select data into v_data from public.estado_por_turno_mes where turno='tarde' and mes='2026-11';
  v_data := jsonb_set(v_data,'{calendario,enfermeros,noDisponibles,2026-11-06}',
    jsonb_build_array(jsonb_build_object(
      'eventId',v_event,'eventRevision',1,'personaId','ausente-c2','nombre','Ausente C2',
      'motivo','cambio_otro_turno','sectorOrigen','REA 1',
      'personaCoberturaId','extra-c2','personaCoberturaNombre','Extra C2',
      'tipoCobertura','indirecta')));
  v_data := jsonb_set(v_data,'{calendario,enfermeros,extras,2026-11-06}',
    jsonb_build_array(jsonb_build_object(
      'id','extra-c2','nombre','Extra C2','tipoExtra','cobertura',
      'personaCubiertaId','ausente-c2','personaCubiertaNombre','Ausente C2',
      'sectorCubiertoNombre','REA 1')));
  v_result := public.aplicar_no_disponibles_con_historial(
    '45000000-0000-0000-0000-000000001001',
    jsonb_build_array(jsonb_build_object('turno','tarde','mes','2026-11',
      'revisionEsperada','1','data',v_data)),
    jsonb_build_array(jsonb_build_object('tipo','crear','eventId',v_event,
      'operationId','45000000-0000-0000-0000-000000002001','revisionEsperada',0)));
  if (select tipo_cobertura from public.eventos_no_disponibles_revisiones
      where event_id=v_event and revision=1) <> 'indirecta' then
    raise exception 'COBERTURA_INDIRECTA_NO_CONSERVADA';
  end if;

  select data into v_data from public.estado_por_turno_mes where turno='tarde' and mes='2026-11';
  v_data := v_data #- '{calendario,enfermeros,noDisponibles,2026-11-06,0,personaCoberturaId}';
  v_data := v_data #- '{calendario,enfermeros,noDisponibles,2026-11-06,0,personaCoberturaNombre}';
  v_data := v_data #- '{calendario,enfermeros,noDisponibles,2026-11-06,0,tipoCobertura}';
  v_data := jsonb_set(v_data,
    '{calendario,enfermeros,noDisponibles,2026-11-06,0,eventRevision}','2');
  v_data := v_data #- '{calendario,enfermeros,extras,2026-11-06,0,personaCubiertaId}';
  v_data := v_data #- '{calendario,enfermeros,extras,2026-11-06,0,personaCubiertaNombre}';
  v_data := v_data #- '{calendario,enfermeros,extras,2026-11-06,0,sectorCubiertoNombre}';
  v_data := jsonb_set(v_data,'{calendario,enfermeros,extras,2026-11-06,0,tipoExtra}',
    '"refuerzo"'::jsonb);
  v_result := public.aplicar_no_disponibles_con_historial(
    '45000000-0000-0000-0000-000000001002',
    jsonb_build_array(jsonb_build_object('turno','tarde','mes','2026-11',
      'revisionEsperada','2','data',v_data)),
    jsonb_build_array(jsonb_build_object('tipo','corregir','eventId',v_event,
      'operationId','45000000-0000-0000-0000-000000002002','revisionEsperada',1,
      'extraIdRelacionado','extra-c2')));
  if not exists(select 1 from public.eventos_no_disponibles_revisiones
    where event_id=v_event and revision=2 and tipo_extra='refuerzo'
      and tipo_cobertura='refuerzo' and persona_cobertura_id is null
      and persona_cubierta_id is null and extra_id='extra-c2') then
    raise exception 'CONVERSION_REFUERZO_NO_CONSERVADA';
  end if;
  raise notice 'EVENTOS_NO_DISPONIBLES_INTEGRACION_COBERTURAS_OK';
end;
$$;
rollback;
