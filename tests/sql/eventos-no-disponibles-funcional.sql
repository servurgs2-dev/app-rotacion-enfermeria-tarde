begin;

-- Requiere una base local desechable con todas las migraciones aplicadas.
-- Se ejecuta como propietario, pero auth.uid() se fija a un usuario fixture.
do $$
declare
  v_actor constant uuid := '41000000-0000-0000-0000-000000000001';
  v_evento constant uuid := '41000000-0000-0000-0000-000000000101';
  v_operacion_1 constant uuid := '41000000-0000-0000-0000-000000001001';
  v_operacion_2 constant uuid := '41000000-0000-0000-0000-000000001002';
  v_operacion_3 constant uuid := '41000000-0000-0000-0000-000000001003';
  v_resultado jsonb;
  v_datos jsonb := jsonb_build_object(
    'fecha', '2026-12-04', 'turno', 'noche', 'categoria', 'licenciado',
    'personaId', 'persona-41e2b', 'personaNombreSnapshot', 'Persona Fixture',
    'motivo', 'falta_sin_aviso', 'motivoEtiquetaSnapshot', 'Falta sin aviso',
    'sectorId', 'rea-1', 'sectorNombreSnapshot', 'REA 1',
    'tipoCobertura', 'sin_cobertura', 'origen', 'no_disponible_operativo'
  );
begin
  if to_regclass('public.eventos_no_disponibles') is null then
    raise exception 'MIGRACION_41E2B_NO_APLICADA';
  end if;

  insert into auth.users (id, instance_id, aud, role, email, encrypted_password,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  values (v_actor, '00000000-0000-0000-0000-000000000000', 'authenticated',
    'authenticated', 'fixture-41e2b@example.invalid', '', '{}'::jsonb, '{}'::jsonb,
    now(), now())
  on conflict (id) do nothing;
  insert into public.perfiles_usuario (user_id, usuario, rol, turno, activo)
  values (v_actor, 'fixture_41e2b', 'supervision', null, true)
  on conflict (user_id) do update set activo = true, rol = 'supervision', turno = null;
  perform set_config('request.jwt.claim.sub', v_actor::text, true);

  v_resultado := private.registrar_evento_no_disponible_interno(
    'crear', v_evento, v_operacion_1, 0, v_datos, null);
  if (v_resultado ->> 'revision')::int <> 1 or v_resultado ->> 'estado' <> 'vigente' then
    raise exception 'CREACION_VALIDA';
  end if;
  if (select count(*) from public.eventos_no_disponibles_revisiones where event_id = v_evento) <> 1 then
    raise exception 'REVISION_INICIAL_IGUAL_UNO';
  end if;

  -- Retry exacto: conserva la revision original.
  v_resultado := private.registrar_evento_no_disponible_interno(
    'crear', v_evento, v_operacion_1, 0, v_datos, null);
  if not (v_resultado ->> 'idempotente')::boolean or (v_resultado ->> 'revision')::int <> 1 then
    raise exception 'RETRY_CREACION';
  end if;

  v_datos := v_datos || jsonb_build_object('motivo', 'otro',
    'motivoEtiquetaSnapshot', 'Otro motivo', 'detalle', 'Aclaracion corregida');
  v_resultado := private.registrar_evento_no_disponible_interno(
    'corregir', v_evento, v_operacion_2, 1, v_datos, null);
  if (v_resultado ->> 'revision')::int <> 2 then raise exception 'CORRECCION_VALIDA'; end if;
  if (select created_by from public.eventos_no_disponibles where event_id = v_evento)
    is distinct from v_actor then raise exception 'AUTORIA_ORIGINAL_CONSERVADA'; end if;
  if (select evento_created_at = (select created_at from public.eventos_no_disponibles
        where event_id = v_evento)
      from public.eventos_no_disponibles_revisiones
      where event_id = v_evento and revision = 2) is not true then
    raise exception 'CREATED_AT_CONSERVADO';
  end if;
  v_resultado := private.registrar_evento_no_disponible_interno(
    'corregir', v_evento, v_operacion_2, 1, v_datos, null);
  if not (v_resultado ->> 'idempotente')::boolean or (v_resultado ->> 'revision')::int <> 2 then
    raise exception 'RETRY_CORRECCION';
  end if;

  v_resultado := private.registrar_evento_no_disponible_interno(
    'anular', v_evento, v_operacion_3, 2, null, 'Carga equivocada');
  if (v_resultado ->> 'revision')::int <> 3 or v_resultado ->> 'estado' <> 'anulado' then
    raise exception 'ANULACION_VALIDA';
  end if;
  if (select count(*) from public.eventos_no_disponibles_revisiones where event_id = v_evento) <> 3 then
    raise exception 'ANULACION_CONSERVA_REVISIONES';
  end if;
  v_resultado := private.registrar_evento_no_disponible_interno(
    'anular', v_evento, v_operacion_3, 2, null, 'Carga equivocada');
  if not (v_resultado ->> 'idempotente')::boolean or (v_resultado ->> 'revision')::int <> 3 then
    raise exception 'RETRY_ANULACION';
  end if;
  begin
    perform private.registrar_evento_no_disponible_interno(
      'anular', v_evento, '41000000-0000-0000-0000-000000001013', 3, null, 'Otra anulacion');
    raise exception 'SEGUNDA_ANULACION_DIFERENTE_ACEPTADA';
  exception when object_not_in_prerequisite_state then null;
  end;

  -- Retry antiguo luego de revisiones posteriores devuelve revision 1, no la actual.
  v_resultado := private.registrar_evento_no_disponible_interno(
    'crear', v_evento, v_operacion_1, 0,
    jsonb_build_object(
      'fecha', '2026-12-04', 'turno', 'noche', 'categoria', 'licenciado',
      'personaId', 'persona-41e2b', 'personaNombreSnapshot', 'Persona Fixture',
      'motivo', 'falta_sin_aviso', 'motivoEtiquetaSnapshot', 'Falta sin aviso',
      'sectorId', 'rea-1', 'sectorNombreSnapshot', 'REA 1',
      'tipoCobertura', 'sin_cobertura', 'origen', 'no_disponible_operativo'
    ), null);
  if (v_resultado ->> 'revision')::int <> 1 then raise exception 'RETRY_ANTIGUO'; end if;

  begin
    perform private.registrar_evento_no_disponible_interno(
      'corregir', v_evento, '41000000-0000-0000-0000-000000001004', 2, v_datos, null);
    raise exception 'EVENTO_ANULADO_DEBIO_RECHAZARSE';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    perform private.registrar_evento_no_disponible_interno(
      'crear', v_evento, v_operacion_1, 0, v_datos, null);
    raise exception 'OPERATION_ID_CONFLICTO_NO_DETECTADO';
  exception when unique_violation then null;
  end;
  begin
    perform private.registrar_evento_no_disponible_interno(
      'crear', '41000000-0000-0000-0000-000000000109', v_operacion_1, 0, v_datos, null);
    raise exception 'OPERATION_ID_OTRO_EVENTO_NO_DETECTADO';
  exception when unique_violation then null;
  end;
  begin
    perform private.registrar_evento_no_disponible_interno(
      'anular', v_evento, v_operacion_1, 3, null, null);
    raise exception 'OPERATION_ID_OTRO_TIPO_NO_DETECTADO';
  exception when unique_violation then null;
  end;
  begin
    update public.eventos_no_disponibles_revisiones set detalle = 'mutado'
      where event_id = v_evento and revision = 1;
    raise exception 'REVISION_HISTORICA_INMUTABLE_NO_DETECTADA';
  exception when object_not_in_prerequisite_state then null;
  end;

  -- Validaciones persistentes independientes del frontend.
  begin
    perform private.registrar_evento_no_disponible_interno(
      'crear', '41000000-0000-0000-0000-000000000102',
      '41000000-0000-0000-0000-000000001005', 0,
      v_datos || jsonb_build_object('tipoExtra', 'refuerzo',
        'tipoCobertura', 'directa', 'personaCoberturaId', 'x', 'personaCubiertaId', 'y'), null);
    raise exception 'COBERTURA_CONTRADICTORIA_NO_DETECTADA';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform private.registrar_evento_no_disponible_interno(
      'crear', '41000000-0000-0000-0000-000000000106',
      '41000000-0000-0000-0000-000000001010', 0,
      v_datos || jsonb_build_object('motivo', 'falta_con_aviso',
        'motivoEtiquetaSnapshot', 'Falta con aviso'), null);
    raise exception 'MOTIVO_LEGACY_ALTA_NO_RECHAZADO';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform private.registrar_evento_no_disponible_interno(
      'crear', '41000000-0000-0000-0000-000000000103',
      '41000000-0000-0000-0000-000000001006', 0,
      v_datos || jsonb_build_object('motivo', 'otro', 'detalle', '   '), null);
    raise exception 'OTRO_EXIGE_DETALLE_NO_DETECTADO';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform private.registrar_evento_no_disponible_interno(
      'crear', '41000000-0000-0000-0000-000000000104',
      '41000000-0000-0000-0000-000000001007', 0,
      v_datos || jsonb_build_object('motivo', 'certificacion_dia'), null);
    raise exception 'DOMINIO_AJENO_NO_RECHAZADO';
  exception when invalid_parameter_value then null;
  end;

  -- Conflicto optimistic locking sobre un evento vigente independiente.
  v_datos := v_datos || jsonb_build_object('motivo', 'donacion_sangre',
    'motivoEtiquetaSnapshot', 'Donacion de sangre', 'detalle', null);
  perform private.registrar_evento_no_disponible_interno(
    'crear', '41000000-0000-0000-0000-000000000105',
    '41000000-0000-0000-0000-000000001008', 0, v_datos, null);
  perform private.registrar_evento_no_disponible_interno(
    'crear', '41000000-0000-0000-0000-000000000108',
    '41000000-0000-0000-0000-000000001108', 0,
    v_datos || jsonb_build_object('turno', 'tarde'), null);
  begin
    perform private.registrar_evento_no_disponible_interno(
      'corregir', '41000000-0000-0000-0000-000000000105',
      '41000000-0000-0000-0000-000000001009', 9, v_datos, null);
    raise exception 'REVISION_CONFLICTO_NO_DETECTADO';
  exception when serialization_failure then null;
  end;

  -- Un Licenciado no puede apropiarse de un evento ajeno cambiando el turno
  -- enviado en la correccion: se autoriza primero contra el turno vigente.
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  values ('41000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
    'fixture-41e2b-lic@example.invalid', '', '{}'::jsonb, '{}'::jsonb, now(), now())
  on conflict (id) do nothing;
  insert into public.perfiles_usuario (user_id, usuario, rol, turno, activo)
  values ('41000000-0000-0000-0000-000000000002', 'licenciado_tarde_41e2b',
    'licenciado', 'tarde', true)
  on conflict (user_id) do update set activo = true, rol = 'licenciado', turno = 'tarde';
  perform set_config('request.jwt.claim.sub', '41000000-0000-0000-0000-000000000002', true);
  begin
    perform private.registrar_evento_no_disponible_interno(
      'corregir', '41000000-0000-0000-0000-000000000105',
      '41000000-0000-0000-0000-000000001011', 1,
      v_datos || jsonb_build_object('turno', 'tarde'), null);
    raise exception 'AUTORIZACION_TURNO_HISTORICO_NO_DETECTADA';
  exception when insufficient_privilege then null;
  end;
  begin
    perform private.registrar_evento_no_disponible_interno(
      'corregir', '41000000-0000-0000-0000-000000000108',
      '41000000-0000-0000-0000-000000001014', 1,
      v_datos || jsonb_build_object('turno', 'noche'), null);
    raise exception 'AUTORIZACION_TURNO_NUEVO_NO_DETECTADA';
  exception when insufficient_privilege then null;
  end;

  update public.perfiles_usuario set activo = false
    where user_id = '41000000-0000-0000-0000-000000000002';
  begin
    perform private.registrar_evento_no_disponible_interno(
      'crear', '41000000-0000-0000-0000-000000000107',
      '41000000-0000-0000-0000-000000001012', 0,
      v_datos || jsonb_build_object('turno', 'tarde'), null);
    raise exception 'PERFIL_INACTIVO_NO_RECHAZADO';
  exception when insufficient_privilege then null;
  end;

  insert into auth.users (id, instance_id, aud, role, email, encrypted_password,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  values ('41000000-0000-0000-0000-000000000003',
    '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
    'fixture-41e2b-sin-perfil@example.invalid', '', '{}'::jsonb, '{}'::jsonb, now(), now())
  on conflict (id) do nothing;
  perform set_config('request.jwt.claim.sub', '41000000-0000-0000-0000-000000000003', true);
  begin
    perform private.registrar_evento_no_disponible_interno(
      'crear', '41000000-0000-0000-0000-000000000107',
      '41000000-0000-0000-0000-000000001015', 0,
      v_datos || jsonb_build_object('turno', 'tarde'), null);
    raise exception 'PERFIL_INEXISTENTE_NO_RECHAZADO';
  exception when insufficient_privilege then null;
  end;

  -- Paridad real con 41E2A: cobertura, codigos, turnos opcionales y eventos
  -- independientes de una misma persona.
  perform set_config('request.jwt.claim.sub', v_actor::text, true);
  perform private.registrar_evento_no_disponible_interno(
    'crear', '41000000-0000-0000-0000-000000000110',
    '41000000-0000-0000-0000-000000001110', 0,
    jsonb_build_object(
      'fecha', '2026-10-25', 'turno', 'tarde', 'categoria', 'enfermero',
      'personaId', 'cobertura-directa', 'personaNombreSnapshot', 'Cobertura Directa',
      'motivo', 'cambio_otro_turno', 'tipoExtra', 'cobertura',
      'modalidadOperativa', 'directa', 'personaCoberturaId', 'extra-directa',
      'personaCoberturaNombreSnapshot', 'Extra Directa',
      'personaCubiertaId', 'cobertura-directa',
      'personaCubiertaNombreSnapshot', 'Cobertura Directa'), null);
  if (select tipo_cobertura from public.eventos_no_disponibles_revisiones
      where event_id = '41000000-0000-0000-0000-000000000110' and revision = 1) <> 'directa' then
    raise exception 'COBERTURA_DIRECTA';
  end if;
  perform private.registrar_evento_no_disponible_interno(
    'corregir', '41000000-0000-0000-0000-000000000110',
    '41000000-0000-0000-0000-000000001117', 1,
    jsonb_build_object(
      'fecha', '2026-10-25', 'turno', 'tarde', 'categoria', 'enfermero',
      'personaId', 'cobertura-directa', 'personaNombreSnapshot', 'Cobertura Directa',
      'motivo', 'cambio_otro_turno', 'tipoExtra', 'refuerzo'), null);
  if (select count(*) from public.eventos_no_disponibles_revisiones
      where event_id = '41000000-0000-0000-0000-000000000110') <> 2
    or (select tipo_cobertura from public.eventos_no_disponibles_revisiones
      where event_id = '41000000-0000-0000-0000-000000000110' and revision = 1) <> 'directa'
    or (select tipo_cobertura from public.eventos_no_disponibles_revisiones
      where event_id = '41000000-0000-0000-0000-000000000110' and revision = 2) <> 'refuerzo' then
    raise exception 'COBERTURA_HISTORICA_AL_ROMPER_VINCULO';
  end if;

  perform private.registrar_evento_no_disponible_interno(
    'crear', '41000000-0000-0000-0000-000000000111',
    '41000000-0000-0000-0000-000000001111', 0,
    jsonb_build_object(
      'fecha', '2026-10-25', 'turno', 'tarde', 'categoria', 'enfermero',
      'personaId', 'cobertura-indirecta', 'personaNombreSnapshot', 'Cobertura Indirecta',
      'motivo', 'cambio_otro_turno', 'tipoExtra', 'cobertura',
      'modalidadOperativa', 'indirecta', 'personaCoberturaId', 'extra-indirecta',
      'personaCubiertaId', 'cobertura-indirecta'), null);
  if (select tipo_cobertura from public.eventos_no_disponibles_revisiones
      where event_id = '41000000-0000-0000-0000-000000000111' and revision = 1) <> 'indirecta' then
    raise exception 'COBERTURA_INDIRECTA';
  end if;

  perform private.registrar_evento_no_disponible_interno(
    'crear', '41000000-0000-0000-0000-000000000112',
    '41000000-0000-0000-0000-000000001112', 0,
    jsonb_build_object(
      'fecha', '2026-10-25', 'turno', 'tarde', 'categoria', 'enfermero',
      'personaId', 'refuerzo', 'personaNombreSnapshot', 'Extra Refuerzo',
      'motivo', 'falta_sin_aviso', 'tipoExtra', 'refuerzo'), null);
  if (select tipo_cobertura from public.eventos_no_disponibles_revisiones
      where event_id = '41000000-0000-0000-0000-000000000112' and revision = 1) <> 'refuerzo' then
    raise exception 'COBERTURA_REFUERZO';
  end if;

  perform private.registrar_evento_no_disponible_interno(
    'crear', '41000000-0000-0000-0000-000000000113',
    '41000000-0000-0000-0000-000000001113', 0,
    jsonb_build_object(
      'fecha', '2026-10-25', 'turno', 'tarde', 'categoria', 'enfermero',
      'personaId', 'sin-cobertura', 'personaNombreSnapshot', 'Sin Cobertura',
      'motivo', 'supervision_solicito_otro_turno',
      'modalidadOperativa', 'sin_cobertura'), null);
  if (select tipo_cobertura from public.eventos_no_disponibles_revisiones
      where event_id = '41000000-0000-0000-0000-000000000113' and revision = 1) <> 'sin_cobertura' then
    raise exception 'SIN_COBERTURA';
  end if;
  -- turnoDestino es opcional exactamente como en 41E2A.
  if (select turno_destino from public.eventos_no_disponibles_revisiones
      where event_id = '41000000-0000-0000-0000-000000000113' and revision = 1) is not null then
    raise exception 'TURNO_DESTINO_OPCIONAL';
  end if;

  perform private.registrar_evento_no_disponible_interno(
    'crear', '41000000-0000-0000-0000-000000000114',
    '41000000-0000-0000-0000-000000001114', 0,
    jsonb_build_object(
      'fecha', '2026-10-25', 'turno', 'tarde', 'categoria', 'enfermero',
      'personaId', 'desconocida', 'personaNombreSnapshot', 'Cobertura Desconocida',
      'motivo', 'falta_sin_aviso'), null);
  if (select tipo_cobertura from public.eventos_no_disponibles_revisiones
      where event_id = '41000000-0000-0000-0000-000000000114' and revision = 1) <> 'desconocida' then
    raise exception 'COBERTURA_DESCONOCIDA';
  end if;
  if (select fecha from public.eventos_no_disponibles_revisiones
      where event_id = '41000000-0000-0000-0000-000000000114' and revision = 1) <> date '2026-10-25' then
    raise exception 'FECHA_OPERATIVA_INDEPENDIENTE';
  end if;

  -- Dos hechos de la misma persona son independientes porque la identidad es event_id.
  perform private.registrar_evento_no_disponible_interno(
    'crear', '41000000-0000-0000-0000-000000000115',
    '41000000-0000-0000-0000-000000001115', 0,
    jsonb_build_object(
      'fecha', '2026-10-26', 'turno', 'tarde', 'categoria', 'enfermero',
      'personaId', 'desconocida', 'personaNombreSnapshot', 'Nombre Congelado',
      'motivo', 'donacion_sangre'), null);
  if (select count(*) from public.eventos_no_disponibles_revisiones
      where persona_id = 'desconocida') <> 2 then
    raise exception 'EVENTOS_PERSONA_INDEPENDIENTES';
  end if;
  if (select persona_nombre_snapshot from public.eventos_no_disponibles_revisiones
      where event_id = '41000000-0000-0000-0000-000000000115' and revision = 1) <> 'Nombre Congelado' then
    raise exception 'SNAPSHOT_NOMBRE';
  end if;

  begin
    perform private.registrar_evento_no_disponible_interno(
      'crear', '41000000-0000-0000-0000-000000000116',
      '41000000-0000-0000-0000-000000001116', 0,
      jsonb_build_object(
        'fecha', '2026-10-25', 'turno', 'TARDE', 'categoria', 'enfermero',
        'personaId', 'codigo', 'personaNombreSnapshot', 'Codigo',
        'motivo', 'falta_sin_aviso'), null);
    raise exception 'CODIGO_CANONICO_NO_RECHAZADO';
  exception when invalid_parameter_value then null;
  end;

  raise notice 'EVENTOS_NO_DISPONIBLES_FUNCIONAL_OK';
end;
$$;

rollback;
