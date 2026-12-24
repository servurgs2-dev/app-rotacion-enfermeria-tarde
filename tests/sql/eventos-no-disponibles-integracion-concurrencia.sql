\set ON_ERROR_STOP on

-- Runner parametrizable para dos conexiones psql independientes. El harness
-- debe aportar IDs UUID ficticios, turno/mes/fecha, revision_esperada y demora.
begin;
select set_config('request.jwt.claim.sub', :'actor_id', true);

with actual as (
  select data
  from public.estado_por_turno_mes
  where turno = :'turno' and mes = :'mes'
), nuevo as (
  select jsonb_set(
    data,
    array['calendario','enfermeros','noDisponibles',:'fecha'],
    coalesce(data #> array['calendario','enfermeros','noDisponibles',:'fecha'], '[]'::jsonb)
      || jsonb_build_array(jsonb_build_object(
        'eventId', :'event_id',
        'eventRevision', 1,
        'personaId', :'persona_id',
        'nombre', :'persona_nombre',
        'motivo', :'motivo',
        'detalle', nullif(:'detalle',''),
        'sectorOrigen', :'sector'
      )),
    true
  ) data
  from actual
)
select public.aplicar_no_disponibles_con_historial(
  :'request_id'::uuid,
  jsonb_build_array(jsonb_build_object(
    'turno', :'turno',
    'mes', :'mes',
    'revisionEsperada', :'revision_esperada',
    'data', nuevo.data
  )),
  jsonb_build_array(jsonb_build_object(
    'tipo', 'crear',
    'eventId', :'event_id',
    'operationId', :'operation_id',
    'revisionEsperada', 0
  ))
)
from nuevo;

select pg_sleep(:'retener_segundos'::numeric);
commit;
