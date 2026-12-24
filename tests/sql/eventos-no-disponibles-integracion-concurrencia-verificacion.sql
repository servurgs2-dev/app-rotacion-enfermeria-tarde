\set ON_ERROR_STOP on
do $$
begin
  -- A: un lote completo gano y el otro se revirtio; ambas filas avanzaron juntas.
  if (select count(*) from public.eventos_no_disponibles where event_id between
      '49000000-0000-0000-0000-000000000101' and '49000000-0000-0000-0000-000000000104')<>2
    or (select count(*) from public.comandos_no_disponibles_conjuntos where request_id in
      ('49000000-0000-0000-0000-000000001001','49000000-0000-0000-0000-000000001002'))<>1
    or exists(select 1 from public.estado_por_turno_mes where turno='noche'
      and mes in ('2026-10','2026-11') and revision<>2) then
    raise exception 'INTEGRIDAD_LOTES_ORDEN_INVERSO';
  end if;

  -- B: exactamente un lote parcialmente solapado fue atomico. La fila compartida
  -- y una sola fila lateral avanzaron, nunca una fraccion del lote perdedor.
  if (select count(*) from public.eventos_no_disponibles where event_id between
      '49000000-0000-0000-0000-000000000111' and '49000000-0000-0000-0000-000000000114')<>2
    or (select count(*) from public.comandos_no_disponibles_conjuntos where request_id in
      ('49000000-0000-0000-0000-000000001011','49000000-0000-0000-0000-000000001012'))<>1
    or (select revision from public.estado_por_turno_mes where turno='noche' and mes='2027-01')<>2
    or (select sum(revision) from public.estado_por_turno_mes where turno='noche'
      and mes in ('2026-12','2027-01','2027-02'))<>5 then
    raise exception 'INTEGRIDAD_LOTES_PARCIALMENTE_COINCIDENTES';
  end if;

  -- G: operationId globalmente compartido entre filas independientes produce
  -- un unico evento, un ledger y un unico avance mensual.
  if (select count(*) from public.eventos_no_disponibles where event_id in
      ('49000000-0000-0000-0000-000000000121','49000000-0000-0000-0000-000000000122'))<>1
    or (select count(*) from public.comandos_no_disponibles_conjuntos where request_id in
      ('49000000-0000-0000-0000-000000001021','49000000-0000-0000-0000-000000001022'))<>1
    or (select sum(revision) from public.estado_por_turno_mes where turno='noche'
      and mes in ('2027-03','2027-04'))<>3
    or (select count(*) from public.eventos_no_disponibles_revisiones
      where operation_id='49000000-0000-0000-0000-000000002021')<>1
    or exists(select 1 from private.contextos_integracion_no_disponibles) then
    raise exception 'INTEGRIDAD_OPERATION_ID_CONCURRENTE';
  end if;
  raise notice 'VALIDACION_CONCURRENCIA_FINAL_OK';
end;
$$;
