\set ON_ERROR_STOP on

begin;
select set_config('request.jwt.claim.sub', :'actor_id', true);
select private.registrar_evento_no_disponible_interno(
  :'tipo_operacion',
  :'event_id'::uuid,
  :'operation_id'::uuid,
  :'revision_esperada'::bigint,
  case when :'sin_datos'::boolean then null else jsonb_strip_nulls(jsonb_build_object(
    'fecha', :'fecha',
    'turno', :'turno',
    'categoria', :'categoria',
    'personaId', :'persona_id',
    'personaNombreSnapshot', :'persona_nombre',
    'motivo', :'motivo',
    'detalle', nullif(:'detalle', ''),
    'tipoExtra', nullif(:'tipo_extra', ''),
    'modalidadOperativa', nullif(:'modalidad', ''),
    'personaCoberturaId', nullif(:'persona_cobertura_id', ''),
    'personaCubiertaId', nullif(:'persona_cubierta_id', '')
  )) end,
  nullif(:'motivo_anulacion', '')
);
select pg_sleep(:'retener_segundos'::numeric);
commit;
