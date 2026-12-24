\set ON_ERROR_STOP on

begin;
select set_config('request.jwt.claim.sub', :'actor_id', true);

with actual as (
  select data
  from public.estado_por_turno_mes
  where turno=:'turno' and mes=:'mes'
), nuevo as (
  select case when :'tipo' = 'anular' then
    data #- array['calendario','enfermeros','noDisponibles',:'fecha','0']
  else
    jsonb_set(
      jsonb_set(data,
        array['calendario','enfermeros','noDisponibles',:'fecha','0','detalle'],
        to_jsonb(:'detalle'::text)),
      array['calendario','enfermeros','noDisponibles',:'fecha','0','eventRevision'],
      to_jsonb((:'revision_evento'::bigint + 1)))
  end data
  from actual
)
select public.aplicar_no_disponibles_con_historial(
  :'request_id'::uuid,
  jsonb_build_array(jsonb_build_object(
    'turno',:'turno','mes',:'mes','revisionEsperada',:'revision_mensual','data',nuevo.data)),
  jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
    'tipo',:'tipo','eventId',:'event_id','operationId',:'operation_id',
    'revisionEsperada',:'revision_evento',
    'motivoAnulacion',case when :'tipo'='anular' then :'detalle' else null end
  )))
)
from nuevo;
select pg_sleep(:'retener_segundos'::numeric);
commit;
