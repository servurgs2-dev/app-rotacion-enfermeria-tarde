\set ON_ERROR_STOP on
begin;
select set_config('request.jwt.claim.sub', :'actor_id', true);

with filas as (
  select turno,mes,data,case when mes=:'mes_a' then :'event_a' else :'event_b' end event_id,
    case when mes=:'mes_a' then :'person_a' else :'person_b' end person_id,
    case when mes=:'mes_a' then :'fecha_a' else :'fecha_b' end fecha
  from public.estado_por_turno_mes
  where turno='noche' and mes in (:'mes_a',:'mes_b')
), estados as (
  select mes,jsonb_build_object('turno',turno,'mes',mes,'revisionEsperada','1','data',
    jsonb_set(data,array['calendario','enfermeros','noDisponibles',fecha],
      jsonb_build_array(jsonb_build_object('eventId',event_id,'eventRevision',1,
        'personaId',person_id,'nombre',person_id,'motivo','pap','detalle',:'label')))) value
  from filas
), eventos as (
  select jsonb_build_object('tipo','crear','eventId',:'event_a','operationId',:'operation_a',
      'revisionEsperada',0) value, 1 orden
  union all
  select jsonb_build_object('tipo','crear','eventId',:'event_b','operationId',:'operation_b',
      'revisionEsperada',0), 2
), comando as (
  select
    (select jsonb_agg(value order by case when :'reverse'='1' then mes end desc,
      case when :'reverse'<>'1' then mes end asc) from estados) estados,
    (select jsonb_agg(value order by case when :'reverse'='1' then orden end desc,
      case when :'reverse'<>'1' then orden end asc) from eventos) eventos
)
select public.aplicar_no_disponibles_con_historial(
  :'request_id'::uuid,estados,eventos) from comando;
select pg_sleep(:'retener_segundos'::numeric);
commit;
