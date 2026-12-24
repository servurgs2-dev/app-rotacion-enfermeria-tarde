\set ON_ERROR_STOP on

create or replace function public.fixture_estado_integracion_vacio()
returns jsonb language sql immutable as $$
  select jsonb_build_object(
    'personal', jsonb_build_array(
      jsonb_build_object('id','persona-race-a','nombre','Persona Race A','categoria','enfermero'),
      jsonb_build_object('id','persona-race-b','nombre','Persona Race B','categoria','enfermero')
    ),
    'planillas','{}'::jsonb,
    'calendario',jsonb_build_object(
      'enfermeros',jsonb_build_object('noDisponibles','{}'::jsonb,'extras','{}'::jsonb,
        'asistenciaDia','{}'::jsonb,'cierresDia','{}'::jsonb),
      'licenciados',jsonb_build_object('noDisponibles','{}'::jsonb,'extras','{}'::jsonb,
        'asistenciaDia','{}'::jsonb,'cierresDia','{}'::jsonb)
    ),
    'licencias','[]'::jsonb,'certificaciones','[]'::jsonb
  )
$$;

insert into auth.users(id,instance_id,aud,role,email,encrypted_password,
  raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
('44000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000000',
 'authenticated','authenticated','race-c2-1@example.invalid','','{}','{}',now(),now()),
('44000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000000',
 'authenticated','authenticated','race-c2-2@example.invalid','','{}','{}',now(),now())
on conflict (id) do nothing;

insert into public.perfiles_usuario(user_id,usuario,rol,turno,activo)
values
('44000000-0000-0000-0000-000000000001','race_c2_1','supervision',null,true),
('44000000-0000-0000-0000-000000000002','race_c2_2','supervision',null,true)
on conflict(user_id) do update set usuario=excluded.usuario,rol=excluded.rol,
  turno=excluded.turno,activo=true;

insert into public.estado_por_turno_mes(turno,mes,data)
select 'noche', mes, case when mes = '2026-08' then
  jsonb_set(public.fixture_estado_integracion_vacio(),
    '{calendario,enfermeros,noDisponibles,2026-08-06}',
    '[{"personaId":"legacy-race","nombre":"Legacy Race","motivo":"falta_con_aviso","detalle":"Legacy anulable","sectorOrigen":"REA 1","creadoEn":"2026-08-06T10:00:00Z"}]'::jsonb)
  else public.fixture_estado_integracion_vacio() end
from unnest(array['2026-01','2026-02','2026-03','2026-04','2026-05','2026-06',
  '2026-07','2026-08','2026-09','2026-10','2026-11','2026-12',
  '2027-01','2027-02','2027-03','2027-04','2027-05']) mes
on conflict(turno,mes) do nothing;
