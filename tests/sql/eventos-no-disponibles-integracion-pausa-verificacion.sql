\set ON_ERROR_STOP on
select set_config('request.jwt.claim.sub','44000000-0000-0000-0000-000000000001',false);

do $$
declare
  v_data jsonb;
begin
  if private.modo_integracion_no_disponibles()<>'pausada' then
    raise exception 'PAUSA_NO_CONFIRMADA';
  end if;
  -- El runner ya repitio el comando byte por byte. Debe conservar una unica
  -- revision historica de correccion, un ledger y la revision mensual vigente.
  select data into v_data from public.estado_por_turno_mes
  where turno='noche' and mes='2027-05';
  if (select revision from public.estado_por_turno_mes
      where turno='noche' and mes='2027-05')<>3
    or (select revision_actual from public.eventos_no_disponibles
      where event_id='48000000-0000-0000-0000-000000000101')<>2
    or (select count(*) from public.eventos_no_disponibles_revisiones
      where event_id='48000000-0000-0000-0000-000000000101')<>2
    or (select count(*) from public.comandos_no_disponibles_conjuntos
      where request_id='48000000-0000-0000-0000-000000001002')<>1 then
    raise exception 'RETRY_CONFIRMADO_NO_RECUPERABLE_EN_PAUSA';
  end if;
  -- Una operacion nueva posterior a la pausa no puede entrar.
  begin
    perform public.aplicar_no_disponibles_con_historial(
      '48000000-0000-0000-0000-000000001003',
      jsonb_build_array(jsonb_build_object('turno','noche','mes','2027-05',
        'revisionEsperada','3','data',v_data)),
      jsonb_build_array(jsonb_build_object('tipo','corregir',
        'eventId','48000000-0000-0000-0000-000000000101',
        'operationId','48000000-0000-0000-0000-000000002003','revisionEsperada',2)));
    raise exception 'PAUSA_ACEPTO_OPERACION_NUEVA';
  exception when object_not_in_prerequisite_state then null;
  end;
  if exists(select 1 from public.comandos_no_disponibles_conjuntos
    where request_id='48000000-0000-0000-0000-000000001003') then
    raise exception 'PAUSA_RESERVO_REQUEST_RECHAZADO';
  end if;
  raise notice 'PAUSA_CONCURRENTE_Y_RETRY_OK';
end;
$$;
