begin;

-- Requiere laboratorio desechable, bootstrap Supabase compatible, migraciones
-- previas, 41E2B y 41E2C2. Todo se revierte al finalizar.
create or replace function pg_temp.estado_41e2c2(p_legacy boolean default false)
returns jsonb language sql as $$
  select jsonb_build_object(
    'personal', jsonb_build_array(
      jsonb_build_object('id', 'persona-c2', 'nombre', 'Persona C2', 'categoria', 'enfermero'),
      jsonb_build_object('id', 'cobertura-c2', 'nombre', 'Cobertura C2', 'categoria', 'enfermero')
    ),
    'planillas', jsonb_build_object(),
    'calendario', jsonb_build_object(
      'enfermeros', jsonb_build_object(
        'noDisponibles', case when p_legacy then jsonb_build_object(
          '2026-12-06', jsonb_build_array(jsonb_build_object(
            'personaId', 'persona-c2', 'nombre', 'Persona C2',
            'motivo', 'falta_con_aviso', 'detalle', 'Dato legacy',
            'sectorOrigen', 'REA 1', 'creadoEn', '2026-12-06T10:00:00Z'
          ))
        ) else '{}'::jsonb end,
        'extras', '{}'::jsonb,
        'asistenciaDia', '{}'::jsonb,
        'cierresDia', '{}'::jsonb
      ),
      'licenciados', jsonb_build_object(
        'noDisponibles', '{}'::jsonb, 'extras', '{}'::jsonb,
        'asistenciaDia', '{}'::jsonb, 'cierresDia', '{}'::jsonb
      )
    ),
    'licencias', '[]'::jsonb,
    'certificaciones', '[]'::jsonb
  )
$$;

do $$
declare
  v_actor constant uuid := '42000000-0000-0000-0000-000000000001';
  v_evento constant uuid := '42000000-0000-0000-0000-000000000101';
  v_request_1 constant uuid := '42000000-0000-0000-0000-000000001001';
  v_request_2 constant uuid := '42000000-0000-0000-0000-000000001002';
  v_request_3 constant uuid := '42000000-0000-0000-0000-000000001003';
  v_request_4 constant uuid := '42000000-0000-0000-0000-000000001004';
  v_request_5 constant uuid := '42000000-0000-0000-0000-000000001005';
  v_operation_1 constant uuid := '42000000-0000-0000-0000-000000002001';
  v_operation_2 constant uuid := '42000000-0000-0000-0000-000000002002';
  v_operation_3 constant uuid := '42000000-0000-0000-0000-000000002003';
  v_evento_legacy constant uuid := '42000000-0000-0000-0000-000000000102';
  v_operation_adopcion constant uuid := '42000000-0000-0000-0000-000000002004';
  v_operation_legacy constant uuid := '42000000-0000-0000-0000-000000002005';
  v_operation_4 constant uuid := '42000000-0000-0000-0000-000000002006';
  v_data jsonb;
  v_estados jsonb;
  v_eventos jsonb;
  v_resultado jsonb;
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  values (v_actor, '00000000-0000-0000-0000-000000000000', 'authenticated',
    'authenticated', 'fixture-c2@example.invalid', '', '{}'::jsonb, '{}'::jsonb,
    now(), now()) on conflict (id) do nothing;
  insert into public.perfiles_usuario (user_id, usuario, rol, turno, activo)
  values (v_actor, 'fixture_c2', 'supervision', null, true)
  on conflict (user_id) do update set activo = true, rol = 'supervision', turno = null;
  perform set_config('request.jwt.claim.sub', v_actor::text, true);

  insert into public.estado_por_turno_mes (turno, mes, data)
  values ('noche', '2026-12', pg_temp.estado_41e2c2(true));

  -- La infraestructura instalada no cambia el flujo anterior.
  update public.estado_por_turno_mes
  set data = jsonb_set(data, '{licencias}', '[{"id":"antes-activacion"}]'::jsonb),
      revision = revision + 1
  where turno = 'noche' and mes = '2026-12';
  if private.modo_integracion_no_disponibles() <> 'inactiva' then
    raise exception 'INTEGRACION_DESACTIVADA_POR_DEFECTO';
  end if;
  update private.configuracion_integracion_no_disponibles set modo = 'activa' where singleton;

  select data into v_data from public.estado_por_turno_mes
  where turno = 'noche' and mes = '2026-12';
  v_data := jsonb_set(v_data, '{calendario,enfermeros,noDisponibles,2026-12-06}',
    coalesce(v_data #> '{calendario,enfermeros,noDisponibles,2026-12-06}', '[]'::jsonb)
    || jsonb_build_array(jsonb_build_object(
      'eventId', v_evento, 'eventRevision', 1,
      'personaId', 'persona-c2', 'nombre', 'Persona C2',
      'motivo', 'falta_sin_aviso', 'detalle', 'Creacion conjunta',
      'sectorOrigen', 'REA 1', 'personaCoberturaId', null
    )), true);
  v_estados := jsonb_build_array(jsonb_build_object(
    'turno', 'noche', 'mes', '2026-12', 'revisionEsperada', '2', 'data', v_data));
  v_eventos := jsonb_build_array(jsonb_build_object(
    'tipo', 'crear', 'eventId', v_evento, 'operationId', v_operation_1,
    'revisionEsperada', 0));
  v_resultado := public.aplicar_no_disponibles_con_historial(v_request_1, v_estados, v_eventos);
  if (v_resultado #>> '{eventos,0,revision}')::int <> 1
    or (select revision from public.estado_por_turno_mes where turno='noche' and mes='2026-12') <> 3 then
    raise exception 'CREACION_CONJUNTA';
  end if;
  if (select count(*) from public.comandos_no_disponibles_conjuntos where request_id=v_request_1) <> 1 then
    raise exception 'LEDGER_CONFIRMADO';
  end if;

  -- Retry exacto no evalua nuevamente la revision mensual obsoleta.
  v_resultado := public.aplicar_no_disponibles_con_historial(v_request_1, v_estados, v_eventos);
  if not (v_resultado ->> 'idempotente')::boolean
    or (select count(*) from public.eventos_no_disponibles_revisiones where event_id=v_evento) <> 1 then
    raise exception 'RETRY_EXACTO';
  end if;
  begin
    perform public.aplicar_no_disponibles_con_historial(
      v_request_1, v_estados,
      jsonb_set(v_eventos, '{0,operationId}', to_jsonb(v_operation_2::text)));
    raise exception 'REQUEST_ID_CONFLICTIVO_ACEPTADO';
  exception when unique_violation then null;
  end;

  select data into v_data from public.estado_por_turno_mes
  where turno='noche' and mes='2026-12';

  v_data := jsonb_set(v_data,
    '{calendario,enfermeros,noDisponibles,2026-12-06,1,detalle}',
    to_jsonb('Correccion conjunta'::text));
  v_data := jsonb_set(v_data,
    '{calendario,enfermeros,noDisponibles,2026-12-06,1,eventRevision}', '2'::jsonb);
  v_estados := jsonb_build_array(jsonb_build_object(
    'turno','noche','mes','2026-12','revisionEsperada','3','data',v_data));
  v_eventos := jsonb_build_array(jsonb_build_object(
    'tipo','corregir','eventId',v_evento,'operationId',v_operation_2,
    'revisionEsperada',1));
  v_resultado := public.aplicar_no_disponibles_con_historial(v_request_2,v_estados,v_eventos);
  if (v_resultado #>> '{eventos,0,revision}')::int <> 2 then
    raise exception 'CORRECCION_CONJUNTA';
  end if;

  select data into v_data from public.estado_por_turno_mes
  where turno='noche' and mes='2026-12';
  v_data := v_data #- array[
    'calendario','enfermeros','noDisponibles','2026-12-06','1'
  ];
  v_estados := jsonb_build_array(jsonb_build_object(
    'turno','noche','mes','2026-12','revisionEsperada','4','data',v_data));
  v_eventos := jsonb_build_array(jsonb_build_object(
    'tipo','anular','eventId',v_evento,'operationId',v_operation_3,
    'revisionEsperada',2,'motivoAnulacion','Carga equivocada'));
  v_resultado := public.aplicar_no_disponibles_con_historial(v_request_3,v_estados,v_eventos);
  if (v_resultado #>> '{eventos,0,estado}') <> 'anulado'
    or (select count(*) from public.eventos_no_disponibles_revisiones where event_id=v_evento) <> 3 then
    raise exception 'ANULACION_CONJUNTA';
  end if;

  -- Guardado ajeno al dominio sigue permitido una vez activa.
  update public.estado_por_turno_mes
  set data=jsonb_set(data,'{licencias}','[{"id":"permitida"}]'::jsonb), revision=revision+1
  where turno='noche' and mes='2026-12';

  -- Un registro anterior se adopta sin inventar autoria original: revision 1
  -- observada por el servidor y revision 2 con la correccion actual.
  select data into v_data from public.estado_por_turno_mes
  where turno='noche' and mes='2026-12';
  v_data := jsonb_set(v_data,
    '{calendario,enfermeros,noDisponibles,2026-12-06,0}',
    jsonb_build_object(
      'eventId',v_evento_legacy,'eventRevision',2,
      'personaId','persona-c2','nombre','Persona C2',
      'motivo','supervision_autorizo_inasistencia',
      'detalle','Corregido al adoptar','sectorOrigen','REA 1'
    ));
  v_estados := jsonb_build_array(jsonb_build_object(
    'turno','noche','mes','2026-12','revisionEsperada','6','data',v_data));
  v_eventos := jsonb_build_array(jsonb_build_object(
    'tipo','adoptar_corregir','eventId',v_evento_legacy,
    'operationId',v_operation_legacy,
    'adoptionOperationId',v_operation_adopcion,
    'legacyKey','legacy:noche:2026-12:enfermeros:2026-12-06:0',
    'revisionEsperada',0));
  v_resultado := public.aplicar_no_disponibles_con_historial(
    v_request_4,v_estados,v_eventos);
  if (v_resultado #>> '{eventos,0,revision}')::int <> 2
    or (select count(*) from public.eventos_no_disponibles_revisiones
      where event_id=v_evento_legacy) <> 2 then
    raise exception 'ADOPCION_LEGACY_DOS_REVISIONES';
  end if;

  -- La RPC no puede aprovechar su SECURITY DEFINER para cambiar licencias u
  -- otros dominios del documento mensual junto con una correccion valida.
  select data into v_data from public.estado_por_turno_mes
  where turno='noche' and mes='2026-12';
  v_data := jsonb_set(v_data,'{licencias}','[{"id":"inyeccion"}]'::jsonb);
  v_data := jsonb_set(v_data,
    '{calendario,enfermeros,noDisponibles,2026-12-06,0,detalle}',
    to_jsonb('Intento ajeno'::text));
  v_data := jsonb_set(v_data,
    '{calendario,enfermeros,noDisponibles,2026-12-06,0,eventRevision}','3'::jsonb);
  v_estados := jsonb_build_array(jsonb_build_object(
    'turno','noche','mes','2026-12','revisionEsperada','7','data',v_data));
  v_eventos := jsonb_build_array(jsonb_build_object(
    'tipo','corregir','eventId',v_evento_legacy,'operationId',v_operation_4,
    'revisionEsperada',2));
  begin
    perform public.aplicar_no_disponibles_con_historial(v_request_5,v_estados,v_eventos);
    raise exception 'RPC_GENERICA_ACEPTO_DOMINIO_AJENO';
  exception when insufficient_privilege then null;
  end;
  if (select revision_actual from public.eventos_no_disponibles
      where event_id=v_evento_legacy) <> 2
    or (select revision from public.estado_por_turno_mes
      where turno='noche' and mes='2026-12') <> 7 then
    raise exception 'RPC_GENERICA_NO_REIRTIO_TODO';
  end if;

  update private.configuracion_integracion_no_disponibles set modo='pausada' where singleton;
  -- Un retry confirmado sigue disponible durante contingencia.
  v_resultado := public.aplicar_no_disponibles_con_historial(
    v_request_4,
    jsonb_build_array(jsonb_build_object('turno','noche','mes','2026-12',
      'revisionEsperada','6','data',(
        select h.data from public.historial_estado_turno_mes h
        where h.turno='noche' and h.mes='2026-12' and h.revision=7
      ))),
    jsonb_build_array(jsonb_build_object(
      'tipo','adoptar_corregir','eventId',v_evento_legacy,
      'operationId',v_operation_legacy,'adoptionOperationId',v_operation_adopcion,
      'legacyKey','legacy:noche:2026-12:enfermeros:2026-12-06:0','revisionEsperada',0))
  );
  if not (v_resultado ->> 'idempotente')::boolean then
    raise exception 'RETRY_PAUSADO_NO_RECUPERADO';
  end if;
  begin
    perform public.aplicar_no_disponibles_con_historial(v_request_5,v_estados,v_eventos);
    raise exception 'PAUSA_ACEPTO_OPERACION_NUEVA';
  exception when object_not_in_prerequisite_state then null;
  end;
  update private.configuracion_integracion_no_disponibles set modo='activa' where singleton;
  begin
    update private.configuracion_integracion_no_disponibles set modo='inactiva' where singleton;
    raise exception 'ACTIVACION_REVERSIBLE';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    delete from private.configuracion_integracion_no_disponibles where singleton;
    raise exception 'CONFIGURACION_ELIMINABLE';
  exception when object_not_in_prerequisite_state then null;
  end;

  -- Un bypass directo queda bloqueado y no reserva ledger ni historial.
  begin
    update public.estado_por_turno_mes
    set data=jsonb_set(data,'{calendario,enfermeros,noDisponibles,2026-12-07}',
      '[{"personaId":"persona-c2","nombre":"Persona C2","motivo":"pap"}]'::jsonb),
      revision=revision+1
    where turno='noche' and mes='2026-12';
    raise exception 'BYPASS_DIRECTO_NO_BLOQUEADO';
  exception when insufficient_privilege then null;
  end;

  if (select count(*) from public.comandos_no_disponibles_conjuntos) <> 4 then
    raise exception 'ROLLBACK_NO_DEJA_LEDGER_PARCIAL';
  end if;
  raise notice 'EVENTOS_NO_DISPONIBLES_INTEGRACION_FUNCIONAL_OK';
end;
$$;

rollback;
