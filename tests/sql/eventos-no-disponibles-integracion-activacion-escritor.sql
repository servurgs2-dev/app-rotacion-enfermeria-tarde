\set ON_ERROR_STOP on
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','44000000-0000-0000-0000-000000000001',true);
update public.estado_por_turno_mes
set data=jsonb_set(data,'{calendario,enfermeros,noDisponibles,2026-06-06}',
  '[{"personaId":"legacy-race","nombre":"Legacy Race","motivo":"falta_con_aviso"}]'::jsonb),
  revision=revision+1
where turno='noche' and mes='2026-06';
select pg_sleep(2);
commit;
