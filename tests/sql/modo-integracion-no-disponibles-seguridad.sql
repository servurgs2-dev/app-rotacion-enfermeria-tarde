\set ON_ERROR_STOP on

begin;

do $$
begin
  if exists (
      select 1
      from pg_proc p
      cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
      where p.oid = 'public.consultar_modo_integracion_no_disponibles()'::regprocedure
        and a.grantee = 0
        and a.privilege_type = 'EXECUTE'
    ) or has_function_privilege('anon',
      'public.consultar_modo_integracion_no_disponibles()', 'EXECUTE')
    or has_function_privilege('service_role',
      'public.consultar_modo_integracion_no_disponibles()', 'EXECUTE')
    or not has_function_privilege('authenticated',
      'public.consultar_modo_integracion_no_disponibles()', 'EXECUTE') then
    raise exception 'PRIVILEGIOS_RPC_MODO_INVALIDOS';
  end if;
end;
$$;

insert into auth.users (
  id, instance_id, aud, role, email, encrypted_password,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) values
  ('45000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000000','authenticated','authenticated',
    'modo-activo@example.invalid','','{}','{}',now(),now()),
  ('45000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000000','authenticated','authenticated',
    'modo-inactivo@example.invalid','','{}','{}',now(),now()),
  ('45000000-0000-0000-0000-000000000003',
    '00000000-0000-0000-0000-000000000000','authenticated','authenticated',
    'modo-sin-perfil@example.invalid','','{}','{}',now(),now())
on conflict (id) do nothing;

insert into public.perfiles_usuario (user_id, usuario, rol, turno, activo)
values
  ('45000000-0000-0000-0000-000000000001','modo_activo','enfermeria',null,true),
  ('45000000-0000-0000-0000-000000000002','modo_inactivo','enfermeria',null,false)
on conflict (user_id) do update set activo=excluded.activo;

set local role authenticated;
select set_config('request.jwt.claim.sub','45000000-0000-0000-0000-000000000001',true);
do $$
begin
  if public.consultar_modo_integracion_no_disponibles() <> 'inactiva' then
    raise exception 'MODO_INACTIVO_NO_CONSULTABLE';
  end if;
  begin
    update private.configuracion_integracion_no_disponibles set modo='activa';
    raise exception 'RPC_CONCEDIO_ESCRITURA_CONFIGURACION';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

update private.configuracion_integracion_no_disponibles set modo='activa' where singleton;
set local role authenticated;
select set_config('request.jwt.claim.sub','45000000-0000-0000-0000-000000000001',true);
do $$ begin
  if public.consultar_modo_integracion_no_disponibles() <> 'activa' then
    raise exception 'MODO_ACTIVO_NO_CONSULTABLE';
  end if;
end $$;
reset role;

update private.configuracion_integracion_no_disponibles set modo='pausada' where singleton;
set local role authenticated;
select set_config('request.jwt.claim.sub','45000000-0000-0000-0000-000000000001',true);
do $$ begin
  if public.consultar_modo_integracion_no_disponibles() <> 'pausada' then
    raise exception 'MODO_PAUSADO_NO_CONSULTABLE';
  end if;
end $$;
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub','45000000-0000-0000-0000-000000000002',true);
do $$ begin
  begin
    perform public.consultar_modo_integracion_no_disponibles();
    raise exception 'PERFIL_INACTIVO_AUTORIZADO';
  exception when insufficient_privilege then null;
  end;
end $$;
select set_config('request.jwt.claim.sub','45000000-0000-0000-0000-000000000003',true);
do $$ begin
  begin
    perform public.consultar_modo_integracion_no_disponibles();
    raise exception 'USUARIO_SIN_PERFIL_AUTORIZADO';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub','',true);
do $$ begin
  begin
    perform public.consultar_modo_integracion_no_disponibles();
    raise exception 'IDENTIDAD_NULA_AUTORIZADA';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

set local role anon;
do $$ begin
  begin
    perform public.consultar_modo_integracion_no_disponibles();
    raise exception 'ANON_AUTORIZADO';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

rollback;
