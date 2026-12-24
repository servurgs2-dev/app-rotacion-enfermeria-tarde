begin;

-- 41E2C2: base transaccional. Se instala INACTIVA y no cambia el flujo
-- publicado hasta que 41E2C4 active expresamente la integracion.

create table private.configuracion_integracion_no_disponibles (
  singleton boolean primary key default true check (singleton),
  modo text not null default 'inactiva'
    check (modo in ('inactiva', 'activa', 'pausada')),
  activada_at timestamptz,
  activada_por_db text,
  actualizada_at timestamptz not null default clock_timestamp(),
  actualizada_por_db text not null default current_user,
  constraint configuracion_integracion_no_disponibles_activacion check (
    (modo = 'inactiva' and activada_at is null and activada_por_db is null)
    or
    (modo in ('activa', 'pausada') and activada_at is not null
      and nullif(btrim(activada_por_db), '') is not null)
  )
);

insert into private.configuracion_integracion_no_disponibles (singleton, modo)
values (true, 'inactiva');

alter table private.configuracion_integracion_no_disponibles enable row level security;
revoke all privileges on table private.configuracion_integracion_no_disponibles
  from public, anon, authenticated, service_role;

create table public.comandos_no_disponibles_conjuntos (
  request_id uuid primary key,
  actor_id uuid not null,
  actor_nombre_snapshot text not null,
  firma_comando text not null,
  resultado jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  constraint comandos_no_disponibles_actor_nombre check (
    nullif(btrim(actor_nombre_snapshot), '') is not null
  ),
  constraint comandos_no_disponibles_firma check (
    firma_comando ~ '^[0-9a-f]{64}$'
  ),
  constraint comandos_no_disponibles_resultado_objeto check (
    jsonb_typeof(resultado) = 'object'
  )
);

create index comandos_no_disponibles_actor_fecha_idx
  on public.comandos_no_disponibles_conjuntos (actor_id, created_at desc);

alter table public.comandos_no_disponibles_conjuntos enable row level security;
revoke all privileges on table public.comandos_no_disponibles_conjuntos
  from public, anon, authenticated, service_role;

create table private.contextos_integracion_no_disponibles (
  request_id uuid primary key,
  transaction_id bigint not null,
  backend_pid integer not null,
  actor_id uuid not null,
  created_at timestamptz not null default clock_timestamp()
);

alter table private.contextos_integracion_no_disponibles enable row level security;
revoke all privileges on table private.contextos_integracion_no_disponibles
  from public, anon, authenticated, service_role;

create or replace function private.modo_integracion_no_disponibles()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select c.modo
  from private.configuracion_integracion_no_disponibles c
  where c.singleton
$$;

create or replace function private.proteger_modo_integracion_no_disponibles()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception using errcode = '55000', message = 'CONFIGURACION_INTEGRACION_NO_ELIMINABLE';
  end if;
  if new.modo is distinct from old.modo then
    -- Drena escritores mensuales anteriores y evita que un cliente antiguo
    -- atraviese el instante de activacion/pausa con el modo ya obsoleto.
    lock table public.estado_por_turno_mes in share row exclusive mode;
  end if;
  if old.modo = 'inactiva' and new.modo not in ('inactiva', 'activa') then
    raise exception using errcode = '22023', message = 'TRANSICION_ACTIVACION_INVALIDA';
  end if;
  if old.modo in ('activa', 'pausada') and new.modo = 'inactiva' then
    raise exception using errcode = '55000', message = 'INTEGRACION_NO_PUEDE_DESACTIVARSE';
  end if;
  if old.modo = 'inactiva' and new.modo = 'activa' then
    new.activada_at := clock_timestamp();
    new.activada_por_db := current_user;
  else
    new.activada_at := old.activada_at;
    new.activada_por_db := old.activada_por_db;
  end if;
  new.actualizada_at := clock_timestamp();
  new.actualizada_por_db := current_user;
  return new;
end;
$$;

create trigger proteger_modo_integracion_no_disponibles
before update or delete on private.configuracion_integracion_no_disponibles
for each row execute function private.proteger_modo_integracion_no_disponibles();

create or replace function private.canonizar_estados_integracion_no_disponibles(p_estados jsonb)
returns jsonb
language sql
immutable
security invoker
set search_path = ''
as $$
  select coalesce(
    jsonb_agg(e.value order by e.value ->> 'mes', e.value ->> 'turno'),
    '[]'::jsonb
  )
  from jsonb_array_elements(coalesce(p_estados, '[]'::jsonb)) e(value)
$$;

create or replace function private.canonizar_eventos_integracion_no_disponibles(p_eventos jsonb)
returns jsonb
language sql
immutable
security invoker
set search_path = ''
as $$
  select coalesce(
    jsonb_agg(e.value order by e.value ->> 'eventId', e.value ->> 'operationId'),
    '[]'::jsonb
  )
  from jsonb_array_elements(coalesce(p_eventos, '[]'::jsonb)) e(value)
$$;

create or replace function private.proyectar_no_disponibles_estado(
  p_turno text,
  p_mes text,
  p_data jsonb
)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_categoria text;
  v_fecha record;
  v_registro record;
  v_extra jsonb;
  v_evento_texto text;
  v_evento uuid;
  v_revision bigint;
  v_resultado jsonb := '[]'::jsonb;
  v_no_disponibles jsonb;
  v_extras jsonb;
begin
  if p_turno not in ('manana', 'tarde', 'vespertino', 'noche')
    or p_mes !~ '^\d{4}-(0[1-9]|1[0-2])$'
    or jsonb_typeof(p_data) <> 'object' then
    raise exception using errcode = '22023', message = 'ESTADO_MENSUAL_INTEGRACION_INVALIDO';
  end if;

  foreach v_categoria in array array['enfermeros', 'licenciados'] loop
    v_no_disponibles := coalesce(
      p_data #> array['calendario', v_categoria, 'noDisponibles'],
      '{}'::jsonb
    );
    if jsonb_typeof(v_no_disponibles) <> 'object' then
      raise exception using errcode = '22023', message = 'NO_DISPONIBLES_INVALIDO';
    end if;

    for v_fecha in select key, value from jsonb_each(v_no_disponibles) order by key loop
      if v_fecha.key !~ '^\d{4}-\d{2}-\d{2}$' or jsonb_typeof(v_fecha.value) <> 'array' then
        raise exception using errcode = '22023', message = 'FECHA_O_LISTA_NO_DISPONIBLE_INVALIDA';
      end if;
      perform v_fecha.key::date;
      v_extras := coalesce(
        p_data #> array['calendario', v_categoria, 'extras', v_fecha.key],
        '[]'::jsonb
      );
      if jsonb_typeof(v_extras) <> 'array' then
        raise exception using errcode = '22023', message = 'EXTRAS_DIA_INVALIDOS';
      end if;

      for v_registro in
        select value, ordinality::integer - 1 as indice
        from jsonb_array_elements(v_fecha.value) with ordinality
      loop
        if jsonb_typeof(v_registro.value) <> 'object' then
          raise exception using errcode = '22023', message = 'REGISTRO_NO_DISPONIBLE_INVALIDO';
        end if;
        v_evento_texto := nullif(btrim(v_registro.value ->> 'eventId'), '');
        v_evento := null;
        v_revision := null;
        if v_evento_texto is not null then
          begin
            v_evento := v_evento_texto::uuid;
          exception when invalid_text_representation then
            raise exception using errcode = '22023', message = 'EVENT_ID_OPERATIVO_INVALIDO';
          end;
          begin
            v_revision := (v_registro.value ->> 'eventRevision')::bigint;
          exception when invalid_text_representation then
            raise exception using errcode = '22023', message = 'EVENT_REVISION_OPERATIVA_INVALIDA';
          end;
          if v_revision is null or v_revision < 1 then
            raise exception using errcode = '22023', message = 'EVENT_REVISION_OPERATIVA_INVALIDA';
          end if;
        elsif v_registro.value ? 'eventRevision' then
          raise exception using errcode = '22023', message = 'EVENT_REVISION_SIN_EVENT_ID';
        end if;

        select x.value into v_extra
        from jsonb_array_elements(v_extras) x(value)
        where btrim(coalesce(x.value ->> 'id', '')) =
          btrim(coalesce(v_registro.value ->> 'personaCoberturaId', ''))
          and btrim(coalesce(v_registro.value ->> 'personaCoberturaId', '')) <> ''
        limit 1;

        v_resultado := v_resultado || jsonb_build_array(jsonb_build_object(
          'clave', case
            when v_evento is not null then 'event:' || v_evento::text
            else concat_ws(':', 'legacy', p_turno, p_mes, v_categoria, v_fecha.key, v_registro.indice)
          end,
          'eventId', v_evento,
          'eventRevision', v_revision,
          'turno', p_turno,
          'mes', p_mes,
          'categoria', case when v_categoria = 'enfermeros' then 'enfermero' else 'licenciado' end,
          'categoriaJson', v_categoria,
          'fecha', v_fecha.key,
          'indice', v_registro.indice,
          'registro', v_registro.value,
          'extra', v_extra,
          'huella', jsonb_build_object(
            'registro', v_registro.value
              - 'nombre' - 'personaCoberturaNombre'
              - 'sectorNombreSnapshot' - 'personaNombreSnapshot',
            'extra', case when v_extra is null then null else
              v_extra - 'nombre' - 'personaCubiertaNombre'
            end
          )
        ));
        v_extra := null;
      end loop;
    end loop;
  end loop;
  return v_resultado;
end;
$$;

create or replace function private.huella_dominio_no_disponibles(p_turno text, p_mes text, p_data jsonb)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  select coalesce(
    jsonb_agg(jsonb_build_object('clave', x.value -> 'clave', 'huella', x.value -> 'huella')
      order by x.value ->> 'clave'),
    '[]'::jsonb
  )
  from jsonb_array_elements(private.proyectar_no_disponibles_estado(p_turno, p_mes, p_data)) x(value)
$$;

create or replace function private.estado_fuera_integracion_no_disponibles(
  p_turno text,
  p_mes text,
  p_data jsonb,
  p_eventos jsonb,
  p_extra_ids jsonb,
  p_personas jsonb
)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_resultado jsonb := p_data;
  v_item record;
  v_fecha record;
  v_lista jsonb;
  v_persona jsonb;
  v_categoria text;
begin
  -- Quita solamente los registros No Disponible identificados por el comando.
  -- El orden descendente evita desplazar indices al quitar mas de uno del dia.
  for v_item in
    select p.value
    from jsonb_array_elements(
      private.proyectar_no_disponibles_estado(p_turno, p_mes, p_data)
    ) p(value)
    where exists (
      select 1 from jsonb_array_elements(p_eventos) e(value)
      where e.value ->> 'eventId' = p.value ->> 'eventId'
         or (p.value ->> 'eventId' is null
           and e.value ->> 'legacyKey' = p.value ->> 'clave')
    )
    order by p.value ->> 'categoriaJson', p.value ->> 'fecha',
      (p.value ->> 'indice')::integer desc
  loop
    v_resultado := v_resultado #- array[
      'calendario', v_item.value ->> 'categoriaJson', 'noDisponibles',
      v_item.value ->> 'fecha', v_item.value ->> 'indice'
    ];
    v_lista := v_resultado #> array[
      'calendario', v_item.value ->> 'categoriaJson', 'noDisponibles',
      v_item.value ->> 'fecha'
    ];
    if v_lista = '[]'::jsonb then
      v_resultado := v_resultado #- array[
        'calendario', v_item.value ->> 'categoriaJson', 'noDisponibles',
        v_item.value ->> 'fecha'
      ];
    end if;
  end loop;

  -- Los Extras explicitamente vinculados pueden agregarse, corregirse,
  -- desvincularse o pasar a refuerzo dentro de la misma operacion.
  foreach v_categoria in array array['enfermeros', 'licenciados'] loop
    for v_fecha in
      select key, value
      from jsonb_each(coalesce(
        v_resultado #> array['calendario', v_categoria, 'extras'], '{}'::jsonb
      ))
    loop
      v_lista := coalesce((
        select jsonb_agg(x.value order by x.ordinality)
        from jsonb_array_elements(v_fecha.value) with ordinality x(value, ordinality)
        where not exists (
          select 1 from jsonb_array_elements_text(coalesce(p_extra_ids, '[]'::jsonb)) i(id)
          where i.id = btrim(coalesce(x.value ->> 'id', ''))
        )
      ), '[]'::jsonb);
      if v_lista = '[]'::jsonb then
        v_resultado := v_resultado #- array[
          'calendario', v_categoria, 'extras', v_fecha.key
        ];
      else
        v_resultado := jsonb_set(v_resultado,
          array['calendario', v_categoria, 'extras', v_fecha.key], v_lista, false);
      end if;
    end loop;
  end loop;

  -- Crear una indisponibilidad puede invalidar exclusivamente la presencia
  -- de la persona afectada. El contenido resultante se valida aparte.
  for v_persona in select value from jsonb_array_elements(coalesce(p_personas, '[]'::jsonb))
  loop
    v_resultado := v_resultado #- array[
      'calendario', v_persona ->> 'categoriaJson', 'asistenciaDia',
      v_persona ->> 'fecha', 'id:' || (v_persona ->> 'personaId')
    ];
    v_resultado := v_resultado #- array[
      'calendario', v_persona ->> 'categoriaJson', 'asistenciaDia',
      v_persona ->> 'fecha', v_persona ->> 'personaId'
    ];
    if v_resultado #> array[
      'calendario', v_persona ->> 'categoriaJson', 'asistenciaDia',
      v_persona ->> 'fecha'
    ] = '{}'::jsonb then
      v_resultado := v_resultado #- array[
        'calendario', v_persona ->> 'categoriaJson', 'asistenciaDia',
        v_persona ->> 'fecha'
      ];
    end if;
  end loop;
  return v_resultado;
end;
$$;

create or replace function private.datos_historicos_desde_proyeccion_no_disponible(
  p_item jsonb,
  p_origen text
)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_registro jsonb := p_item -> 'registro';
  v_extra jsonb := p_item -> 'extra';
  v_cobertura_id text := nullif(btrim(v_registro ->> 'personaCoberturaId'), '');
  v_tipo_extra text;
  v_tipo_cobertura text;
begin
  if v_cobertura_id is not null then
    if v_extra is null or jsonb_typeof(v_extra) <> 'object'
      or nullif(v_extra ->> 'tipoExtra', '') <> 'cobertura' then
      raise exception using errcode = '22023', message = 'EXTRA_VINCULADO_INCONSISTENTE';
    end if;
    if nullif(btrim(v_extra ->> 'personaCubiertaId'), '') is distinct from
      nullif(btrim(v_registro ->> 'personaId'), '') then
      raise exception using errcode = '22023', message = 'PERSONA_CUBIERTA_INCONSISTENTE';
    end if;
    v_tipo_extra := 'cobertura';
    v_tipo_cobertura := coalesce(
      nullif(v_registro ->> 'tipoCobertura', ''),
      nullif(v_registro ->> 'modalidadOperativa', ''),
      'desconocida'
    );
    if v_tipo_cobertura not in ('directa', 'indirecta', 'desconocida') then
      raise exception using errcode = '22023', message = 'EVIDENCIA_COBERTURA_INVALIDA';
    end if;
  else
    if v_extra is not null and jsonb_typeof(v_extra) = 'object'
      and v_extra ->> 'tipoExtra' = 'refuerzo' then
      v_tipo_extra := 'refuerzo';
      v_tipo_cobertura := 'refuerzo';
    else
      v_tipo_extra := null;
      v_tipo_cobertura := 'desconocida';
    end if;
  end if;

  return jsonb_build_object(
    'fecha', p_item ->> 'fecha',
    'turno', p_item ->> 'turno',
    'categoria', p_item ->> 'categoria',
    'personaId', nullif(btrim(v_registro ->> 'personaId'), ''),
    'personaNombreSnapshot', nullif(btrim(v_registro ->> 'nombre'), ''),
    'motivo', nullif(v_registro ->> 'motivo', ''),
    'detalle', nullif(btrim(v_registro ->> 'detalle'), ''),
    'sectorId', null,
    'sectorNombreSnapshot', nullif(btrim(v_registro ->> 'sectorOrigen'), ''),
    'turnoOrigen', p_item ->> 'turno',
    'turnoDestino', nullif(v_registro ->> 'turnoDestino', ''),
    'tipoExtra', v_tipo_extra,
    'tipoCobertura', v_tipo_cobertura,
    'personaCoberturaId', case when v_cobertura_id is null then null
      else coalesce(nullif(btrim(v_extra ->> 'personaId'), ''), v_cobertura_id) end,
    'personaCoberturaNombreSnapshot', case when v_cobertura_id is null then null
      else coalesce(nullif(btrim(v_extra ->> 'nombre'), ''),
        nullif(btrim(v_registro ->> 'personaCoberturaNombre'), '')) end,
    'personaCubiertaId', case when v_cobertura_id is null then null
      else nullif(btrim(v_registro ->> 'personaId'), '') end,
    'personaCubiertaNombreSnapshot', case when v_cobertura_id is null then null
      else nullif(btrim(v_registro ->> 'nombre'), '') end,
    'sectorCubiertoId', null,
    'sectorCubiertoNombreSnapshot', case when v_cobertura_id is null then null
      else nullif(btrim(v_registro ->> 'sectorOrigen'), '') end,
    'sectorOperativoCoberturaId', null,
    'sectorOperativoCoberturaNombreSnapshot',
      nullif(btrim(v_registro ->> 'sectorOperativoCobertura'), ''),
    'extraId', case when v_tipo_extra = 'refuerzo'
      then nullif(btrim(v_extra ->> 'id'), '') else v_cobertura_id end,
    'origen', p_origen,
    'snapshotId', null,
    'cierreId', null
  );
end;
$$;

create or replace function private.adoptar_evento_no_disponible_interno(
  p_event_id uuid,
  p_operation_id uuid,
  p_datos jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor record;
  v_datos jsonb;
  v_comando jsonb;
  v_existente public.eventos_no_disponibles_revisiones%rowtype;
  v_ahora timestamptz := clock_timestamp();
begin
  if p_event_id is null or p_operation_id is null then
    raise exception using errcode = '22023', message = 'ADOPCION_INVALIDA';
  end if;
  v_datos := private.normalizar_datos_evento_no_disponible(coalesce(p_datos, '{}'::jsonb));
  if (v_datos ->> 'origen') <> 'adopcion_legacy'
    or (v_datos ->> 'motivo') in ('adhesion_paro') then
    raise exception using errcode = '22023', message = 'LEGACY_NO_ADOPTABLE';
  end if;
  perform private.validar_datos_evento_no_disponible(v_datos, true);
  select * into v_actor
  from private.actor_eventos_no_disponibles(v_datos ->> 'turno');

  perform pg_advisory_xact_lock(hashtextextended(p_operation_id::text, 4102));
  select * into v_existente
  from public.eventos_no_disponibles_revisiones
  where operation_id = p_operation_id;

  v_comando := jsonb_build_object(
    'tipoOperacion', 'crear',
    'eventId', p_event_id::text,
    'revisionEsperada', 0,
    'actorId', v_actor.actor_id::text,
    'datos', v_datos,
    'motivoAnulacion', null
  );
  if found then
    if v_existente.event_id = p_event_id
      and v_existente.tipo_operacion = 'crear'
      and v_existente.comando_canonico = v_comando then
      return jsonb_build_object('eventId', p_event_id, 'revision', 1,
        'estado', 'vigente', 'idempotente', true);
    end if;
    raise exception using errcode = '23505', message = 'OPERATION_ID_CONFLICTO';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_event_id::text, 4102));
  if exists (select 1 from public.eventos_no_disponibles where event_id = p_event_id) then
    raise exception using errcode = '23505', message = 'EVENT_ID_YA_EXISTE';
  end if;

  insert into public.eventos_no_disponibles (
    event_id, revision_actual, estado, created_at, created_by,
    created_by_nombre_snapshot, updated_at, updated_by, updated_by_nombre_snapshot
  ) values (
    p_event_id, 1, 'vigente', v_ahora, v_actor.actor_id,
    v_actor.actor_nombre, v_ahora, v_actor.actor_id, v_actor.actor_nombre
  );

  insert into public.eventos_no_disponibles_revisiones (
    event_id, revision, operation_id, tipo_operacion, comando_canonico,
    estado, fecha, turno, categoria, persona_id, persona_nombre_snapshot,
    motivo, motivo_etiqueta_snapshot, detalle, sector_id, sector_nombre_snapshot,
    turno_origen, turno_destino, tipo_extra, tipo_cobertura,
    persona_cobertura_id, persona_cobertura_nombre_snapshot,
    persona_cubierta_id, persona_cubierta_nombre_snapshot,
    sector_cubierto_id, sector_cubierto_nombre_snapshot,
    sector_operativo_cobertura_id, sector_operativo_cobertura_nombre_snapshot,
    extra_id, origen, snapshot_id, cierre_id,
    evento_created_at, evento_created_by, evento_created_by_nombre_snapshot,
    revision_created_at, revision_created_by, revision_created_by_nombre_snapshot,
    anulado_at, anulado_by, anulado_by_nombre_snapshot, motivo_anulacion
  ) values (
    p_event_id, 1, p_operation_id, 'crear', v_comando,
    'vigente', (v_datos ->> 'fecha')::date, v_datos ->> 'turno', v_datos ->> 'categoria',
    v_datos ->> 'personaId', v_datos ->> 'personaNombreSnapshot',
    v_datos ->> 'motivo', v_datos ->> 'motivoEtiquetaSnapshot', v_datos ->> 'detalle',
    v_datos ->> 'sectorId', v_datos ->> 'sectorNombreSnapshot',
    v_datos ->> 'turnoOrigen', v_datos ->> 'turnoDestino',
    v_datos ->> 'tipoExtra', v_datos ->> 'tipoCobertura',
    v_datos ->> 'personaCoberturaId', v_datos ->> 'personaCoberturaNombreSnapshot',
    v_datos ->> 'personaCubiertaId', v_datos ->> 'personaCubiertaNombreSnapshot',
    v_datos ->> 'sectorCubiertoId', v_datos ->> 'sectorCubiertoNombreSnapshot',
    v_datos ->> 'sectorOperativoCoberturaId', v_datos ->> 'sectorOperativoCoberturaNombreSnapshot',
    v_datos ->> 'extraId', v_datos ->> 'origen', v_datos ->> 'snapshotId', v_datos ->> 'cierreId',
    v_ahora, v_actor.actor_id, v_actor.actor_nombre,
    v_ahora, v_actor.actor_id, v_actor.actor_nombre,
    null, null, null, null
  );

  return jsonb_build_object('eventId', p_event_id, 'revision', 1,
    'estado', 'vigente', 'idempotente', false);
end;
$$;

create or replace function private.es_escritura_interna_no_disponibles()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from private.contextos_integracion_no_disponibles c
    where c.request_id::text =
        current_setting('app_urgencias.request_integracion_no_disponibles', true)
      and c.transaction_id = txid_current()
      and c.backend_pid = pg_backend_pid()
      and c.actor_id = (select auth.uid())
  )
$$;

create or replace function private.proteger_dominio_no_disponibles_estado_mensual()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_modo text := private.modo_integracion_no_disponibles();
  v_anterior jsonb;
  v_nuevo jsonb;
begin
  if v_modo = 'inactiva' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if private.es_escritura_interna_no_disponibles() then
    return case when tg_op = 'DELETE' then old else new end;
  end if;

  if tg_op = 'INSERT' then
    v_nuevo := private.huella_dominio_no_disponibles(new.turno, new.mes, new.data);
    if v_nuevo <> '[]'::jsonb then
      raise exception using errcode = '42501', message = 'DOMINIO_NO_DISPONIBLES_REQUIERE_RPC_CONJUNTA';
    end if;
    return new;
  end if;
  if tg_op = 'DELETE' then
    v_anterior := private.huella_dominio_no_disponibles(old.turno, old.mes, old.data);
    if v_anterior <> '[]'::jsonb then
      raise exception using errcode = '42501', message = 'DOMINIO_NO_DISPONIBLES_REQUIERE_RPC_CONJUNTA';
    end if;
    return old;
  end if;

  v_anterior := private.huella_dominio_no_disponibles(old.turno, old.mes, old.data);
  v_nuevo := private.huella_dominio_no_disponibles(new.turno, new.mes, new.data);
  if v_anterior is distinct from v_nuevo then
    raise exception using errcode = '42501', message = 'DOMINIO_NO_DISPONIBLES_REQUIERE_RPC_CONJUNTA';
  end if;
  return new;
end;
$$;

create trigger proteger_dominio_no_disponibles_estado_mensual
before insert or update or delete on public.estado_por_turno_mes
for each row execute function private.proteger_dominio_no_disponibles_estado_mensual();

create or replace function private.impedir_truncate_estado_mensual_activo()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if private.modo_integracion_no_disponibles() <> 'inactiva' then
    raise exception using errcode = '42501', message = 'TRUNCATE_BLOQUEADO_POR_HISTORIAL_NO_DISPONIBLES';
  end if;
  return null;
end;
$$;

create trigger impedir_truncate_estado_mensual_activo
before truncate on public.estado_por_turno_mes
for each statement execute function private.impedir_truncate_estado_mensual_activo();

create or replace function public.aplicar_no_disponibles_con_historial(
  p_request_id uuid,
  p_estados jsonb,
  p_eventos jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor record;
  v_estado jsonb;
  v_evento jsonb;
  v_fila public.estado_por_turno_mes%rowtype;
  v_antes jsonb := '[]'::jsonb;
  v_despues jsonb := '[]'::jsonb;
  v_item_antes jsonb;
  v_item_despues jsonb;
  v_existente public.comandos_no_disponibles_conjuntos%rowtype;
  v_estados_canonicos jsonb;
  v_eventos_canonicos jsonb;
  v_firma text;
  v_resultados_eventos jsonb := '[]'::jsonb;
  v_resultados_estados jsonb := '[]'::jsonb;
  v_resultado_evento jsonb;
  v_resultado jsonb;
  v_tipo text;
  v_event_id uuid;
  v_operation_id uuid;
  v_adopcion_operation_id uuid;
  v_revision_esperada bigint;
  v_legacy_key text;
  v_datos jsonb;
  v_modo text;
  v_cantidad integer;
  v_extra_ids jsonb := '[]'::jsonb;
  v_personas_afectadas jsonb := '[]'::jsonb;
  v_extra_relacionado text;
  v_extra_posterior jsonb;
begin
  if p_request_id is null
    or jsonb_typeof(p_estados) <> 'array'
    or jsonb_typeof(p_eventos) <> 'array'
    or jsonb_array_length(p_estados) < 1
    or jsonb_array_length(p_eventos) < 1 then
    raise exception using errcode = '22023', message = 'COMANDO_CONJUNTO_INVALIDO';
  end if;

  select p.user_id, p.usuario, p.rol, p.turno into v_actor
  from public.perfiles_usuario p
  where p.user_id = (select auth.uid()) and p.activo;
  if not found then
    raise exception using errcode = '42501', message = 'PERFIL_ACTIVO_REQUERIDO';
  end if;
  if v_actor.rol not in ('supervision', 'licenciado') then
    raise exception using errcode = '42501', message = 'PERMISO_ESCRITURA_REQUERIDO';
  end if;

  v_estados_canonicos := private.canonizar_estados_integracion_no_disponibles(p_estados);
  v_eventos_canonicos := private.canonizar_eventos_integracion_no_disponibles(p_eventos);

  -- Incluso un retry debe volver a validar el alcance actual antes de revelar
  -- el resultado historico confirmado.
  for v_estado in
    select value from jsonb_array_elements(v_estados_canonicos)
  loop
    if (v_estado ->> 'turno') not in ('manana', 'tarde', 'vespertino', 'noche')
      or (v_estado ->> 'mes') !~ '^\d{4}-(0[1-9]|1[0-2])$'
      or jsonb_typeof(v_estado -> 'data') <> 'object'
      or (v_estado ->> 'revisionEsperada') !~ '^\d+$' then
      raise exception using errcode = '22023', message = 'ESTADO_MENSUAL_COMANDO_INVALIDO';
    end if;
    if v_actor.rol = 'licenciado' and v_actor.turno <> v_estado ->> 'turno' then
      raise exception using errcode = '42501', message = 'TURNO_NO_AUTORIZADO';
    end if;
  end loop;

  v_firma := encode(sha256(convert_to(jsonb_build_object(
    'requestId', p_request_id,
    'actorId', v_actor.user_id,
    'estados', v_estados_canonicos,
    'eventos', v_eventos_canonicos
  )::text, 'UTF8')), 'hex');

  perform pg_advisory_xact_lock(hashtextextended(p_request_id::text, 4103));
  select * into v_existente
  from public.comandos_no_disponibles_conjuntos
  where request_id = p_request_id;
  if found then
    if v_existente.actor_id <> v_actor.user_id then
      raise exception using errcode = '42501', message = 'REQUEST_ID_NO_PERTENECE_AL_ACTOR';
    end if;
    if v_existente.firma_comando <> v_firma then
      raise exception using errcode = '23505', message = 'REQUEST_ID_CONFLICTO';
    end if;
    return v_existente.resultado || jsonb_build_object('idempotente', true);
  end if;

  v_modo := private.modo_integracion_no_disponibles();
  if v_modo = 'inactiva' then
    raise exception using errcode = '55000', message = 'INTEGRACION_NO_DISPONIBLES_INACTIVA';
  elsif v_modo = 'pausada' then
    raise exception using errcode = '55000', message = 'INTEGRACION_NO_DISPONIBLES_PAUSADA';
  end if;

  select count(*) into v_cantidad
  from (
    select e.value ->> 'turno', e.value ->> 'mes'
    from jsonb_array_elements(p_estados) e(value)
    group by e.value ->> 'turno', e.value ->> 'mes'
  ) s;
  if v_cantidad <> jsonb_array_length(p_estados) then
    raise exception using errcode = '22023', message = 'ESTADOS_MENSUALES_DUPLICADOS';
  end if;

  select count(*) into v_cantidad
  from (
    select e.value ->> 'eventId'
    from jsonb_array_elements(p_eventos) e(value)
    group by e.value ->> 'eventId'
  ) s;
  if v_cantidad <> jsonb_array_length(p_eventos) then
    raise exception using errcode = '22023', message = 'EVENTOS_DUPLICADOS_EN_COMANDO';
  end if;

  select count(*) into v_cantidad
  from (
    select identificador
    from (
      select e.value ->> 'operationId' identificador
      from jsonb_array_elements(p_eventos) e(value)
      union all
      select e.value ->> 'adoptionOperationId' identificador
      from jsonb_array_elements(p_eventos) e(value)
      where e.value ->> 'tipo' in ('adoptar_corregir', 'adoptar_anular')
    ) ids
    group by identificador
  ) unicos;
  if v_cantidad <> jsonb_array_length(p_eventos) + (
    select count(*) from jsonb_array_elements(p_eventos) e(value)
    where e.value ->> 'tipo' in ('adoptar_corregir', 'adoptar_anular')
  ) then
    raise exception using errcode = '22023', message = 'OPERATION_IDS_DUPLICADOS_EN_COMANDO';
  end if;

  -- Locks mensuales deterministas antes de ingresar a los locks historicos 41E2B.
  for v_fila in
    select m.*
    from public.estado_por_turno_mes m
    join jsonb_array_elements(p_estados) e(value)
      on m.turno = e.value ->> 'turno' and m.mes = e.value ->> 'mes'
    order by m.mes, m.turno
    for update of m
  loop
    null;
  end loop;

  for v_estado in
    select value from jsonb_array_elements(v_estados_canonicos)
  loop
    if (v_estado ->> 'turno') not in ('manana', 'tarde', 'vespertino', 'noche')
      or (v_estado ->> 'mes') !~ '^\d{4}-(0[1-9]|1[0-2])$'
      or jsonb_typeof(v_estado -> 'data') <> 'object'
      or (v_estado ->> 'revisionEsperada') !~ '^\d+$' then
      raise exception using errcode = '22023', message = 'ESTADO_MENSUAL_COMANDO_INVALIDO';
    end if;
    if v_actor.rol = 'licenciado' and v_actor.turno <> v_estado ->> 'turno' then
      raise exception using errcode = '42501', message = 'TURNO_NO_AUTORIZADO';
    end if;
    select * into v_fila
    from public.estado_por_turno_mes
    where turno = v_estado ->> 'turno' and mes = v_estado ->> 'mes'
    for update;
    if not found then
      raise exception using errcode = 'P0002', message = 'ESTADO_MENSUAL_NO_ENCONTRADO';
    end if;
    if v_fila.revision <> (v_estado ->> 'revisionEsperada')::bigint then
      raise exception using errcode = '40001', message = 'REVISION_MENSUAL_CONFLICTO';
    end if;
    v_antes := v_antes || private.proyectar_no_disponibles_estado(
      v_fila.turno, v_fila.mes, v_fila.data
    );
    v_despues := v_despues || private.proyectar_no_disponibles_estado(
      v_fila.turno, v_fila.mes, v_estado -> 'data'
    );
  end loop;

  -- Todo cambio eventizado debe tener exactamente un comando.
  if exists (
    with a as (
      select value ->> 'eventId' id, value -> 'huella' huella
      from jsonb_array_elements(v_antes) where value ->> 'eventId' is not null
    ), d as (
      select value ->> 'eventId' id, value -> 'huella' huella
      from jsonb_array_elements(v_despues) where value ->> 'eventId' is not null
    ), cambios as (
      select coalesce(a.id, d.id) id from a full join d using (id)
      where a.huella is distinct from d.huella
    )
    select 1 from cambios c
    where not exists (
      select 1 from jsonb_array_elements(p_eventos) e(value)
      where e.value ->> 'eventId' = c.id
    )
  ) then
    raise exception using errcode = '22023', message = 'CAMBIO_OPERATIVO_SIN_EVENTO';
  end if;

  -- Un legacy no puede aparecer, desaparecer o cambiar salvo adopcion explicita.
  if exists (
    with a as (
      select value ->> 'clave' clave, value -> 'huella' huella
      from jsonb_array_elements(v_antes) where value ->> 'eventId' is null
    ), d as (
      select value ->> 'clave' clave, value -> 'huella' huella
      from jsonb_array_elements(v_despues) where value ->> 'eventId' is null
    ), cambios as (
      select coalesce(a.clave, d.clave) clave, a.huella anterior, d.huella posterior
      from a full join d using (clave) where a.huella is distinct from d.huella
    )
    select 1 from cambios c
    where c.posterior is not null
       or not exists (
         select 1 from jsonb_array_elements(p_eventos) e(value)
         where e.value ->> 'tipo' in ('adoptar_corregir', 'adoptar_anular')
           and e.value ->> 'legacyKey' = c.clave
       )
  ) then
    raise exception using errcode = '22023', message = 'LEGACY_MODIFICADO_SIN_ADOPCION';
  end if;

  select coalesce(jsonb_agg(distinct id), '[]'::jsonb) into v_extra_ids
  from (
    select to_jsonb(nullif(btrim(coalesce(x.value #>> '{extra,id}',
      x.value #>> '{registro,personaCoberturaId}')), '')) id
    from jsonb_array_elements(v_antes || v_despues) x(value)
    where exists (
      select 1 from jsonb_array_elements(v_eventos_canonicos) e(value)
      where e.value ->> 'eventId' = x.value ->> 'eventId'
         or (x.value ->> 'eventId' is null
           and e.value ->> 'legacyKey' = x.value ->> 'clave')
    )
  ) ids where id <> 'null'::jsonb;

  select coalesce(jsonb_agg(distinct jsonb_build_object(
    'categoriaJson', x.value ->> 'categoriaJson',
    'fecha', x.value ->> 'fecha',
    'personaId', x.value #>> '{registro,personaId}'
  )), '[]'::jsonb) into v_personas_afectadas
  from jsonb_array_elements(v_antes || v_despues) x(value)
  where exists (
    select 1 from jsonb_array_elements(v_eventos_canonicos) e(value)
    where e.value ->> 'eventId' = x.value ->> 'eventId'
       or (x.value ->> 'eventId' is null
         and e.value ->> 'legacyKey' = x.value ->> 'clave')
  );

  -- La RPC no es un guardado mensual generico: fuera de No Disponibles,
  -- sus Extras vinculados y la invalidacion de presencia, el estado debe ser
  -- byte-semantically equivalente al confirmado por el servidor.
  for v_estado in select value from jsonb_array_elements(v_estados_canonicos)
  loop
    select * into v_fila from public.estado_por_turno_mes
    where turno = v_estado ->> 'turno' and mes = v_estado ->> 'mes';
    if private.estado_fuera_integracion_no_disponibles(
      v_fila.turno, v_fila.mes, v_fila.data, v_eventos_canonicos,
      v_extra_ids, v_personas_afectadas
    ) is distinct from private.estado_fuera_integracion_no_disponibles(
      v_fila.turno, v_fila.mes, v_estado -> 'data', v_eventos_canonicos,
      v_extra_ids, v_personas_afectadas
    ) then
      raise exception using errcode = '42501', message = 'CAMBIO_AJENO_AL_DOMINIO_NO_DISPONIBLE';
    end if;
    for v_item_despues in
      select value from jsonb_array_elements(v_personas_afectadas)
      where left(value ->> 'fecha', 7) = v_fila.mes
    loop
      if (
        v_fila.data #> array['calendario', v_item_despues ->> 'categoriaJson',
          'asistenciaDia', v_item_despues ->> 'fecha',
          'id:' || (v_item_despues ->> 'personaId')]
      ) is distinct from (
        (v_estado -> 'data') #> array['calendario', v_item_despues ->> 'categoriaJson',
          'asistenciaDia', v_item_despues ->> 'fecha',
          'id:' || (v_item_despues ->> 'personaId')]
      ) and (
        (v_estado -> 'data') #> array['calendario', v_item_despues ->> 'categoriaJson',
          'asistenciaDia', v_item_despues ->> 'fecha',
          'id:' || (v_item_despues ->> 'personaId')]
      ) is not null then
        raise exception using errcode = '42501', message = 'ASISTENCIA_SOLO_PUEDE_INVALIDARSE';
      end if;
      if (
        v_fila.data #> array['calendario', v_item_despues ->> 'categoriaJson',
          'asistenciaDia', v_item_despues ->> 'fecha', v_item_despues ->> 'personaId']
      ) is distinct from (
        (v_estado -> 'data') #> array['calendario', v_item_despues ->> 'categoriaJson',
          'asistenciaDia', v_item_despues ->> 'fecha', v_item_despues ->> 'personaId']
      ) and (
        (v_estado -> 'data') #> array['calendario', v_item_despues ->> 'categoriaJson',
          'asistenciaDia', v_item_despues ->> 'fecha', v_item_despues ->> 'personaId']
      ) is not null then
        raise exception using errcode = '42501', message = 'ASISTENCIA_SOLO_PUEDE_INVALIDARSE';
      end if;
    end loop;
  end loop;

  for v_evento in
    select value from jsonb_array_elements(v_eventos_canonicos)
    order by value ->> 'eventId'
  loop
    begin
      v_event_id := (v_evento ->> 'eventId')::uuid;
      v_operation_id := (v_evento ->> 'operationId')::uuid;
      v_revision_esperada := (v_evento ->> 'revisionEsperada')::bigint;
    exception when invalid_text_representation then
      raise exception using errcode = '22023', message = 'IDENTIFICADORES_EVENTO_INVALIDOS';
    end;
    v_tipo := v_evento ->> 'tipo';
    v_extra_relacionado := nullif(btrim(v_evento ->> 'extraIdRelacionado'), '');
    v_extra_posterior := null;
    v_legacy_key := nullif(v_evento ->> 'legacyKey', '');
    v_item_antes := null;
    v_item_despues := null;
    select value into v_item_antes from jsonb_array_elements(v_antes)
      where value ->> 'eventId' = v_event_id::text limit 1;
    select value into v_item_despues from jsonb_array_elements(v_despues)
      where value ->> 'eventId' = v_event_id::text limit 1;

    if v_tipo = 'crear' then
      if v_revision_esperada <> 0 or v_item_antes is not null or v_item_despues is null
        or (v_item_despues ->> 'eventRevision')::bigint <> 1 then
        raise exception using errcode = '22023', message = 'CORRESPONDENCIA_CREACION_INVALIDA';
      end if;
      v_datos := private.datos_historicos_desde_proyeccion_no_disponible(
        v_item_despues, 'no_disponible_operativo'
      );
      v_resultado_evento := private.registrar_evento_no_disponible_interno(
        'crear', v_event_id, v_operation_id, 0, v_datos, null
      );
    elsif v_tipo = 'corregir' then
      if v_item_antes is null or v_item_despues is null
        or v_item_antes -> 'huella' = v_item_despues -> 'huella'
        or (v_item_antes ->> 'eventRevision')::bigint <> v_revision_esperada
        or (v_item_despues ->> 'eventRevision')::bigint <> v_revision_esperada + 1
        or (v_item_antes ->> 'turno', v_item_antes ->> 'mes',
            v_item_antes ->> 'categoria', v_item_antes ->> 'fecha',
            v_item_antes #>> '{registro,personaId}') is distinct from
           (v_item_despues ->> 'turno', v_item_despues ->> 'mes',
            v_item_despues ->> 'categoria', v_item_despues ->> 'fecha',
            v_item_despues #>> '{registro,personaId}') then
        raise exception using errcode = '22023', message = 'CORRESPONDENCIA_CORRECCION_INVALIDA';
      end if;
      if v_extra_relacionado is not null then
        if v_item_antes #>> '{extra,id}' is distinct from v_extra_relacionado
          or nullif(btrim(v_item_despues #>> '{registro,personaCoberturaId}'), '') is not null then
          raise exception using errcode = '22023', message = 'TRANSICION_REFUERZO_INVALIDA';
        end if;
        select x.value into v_extra_posterior
        from jsonb_array_elements(v_estados_canonicos) s(value)
        cross join lateral jsonb_array_elements(coalesce(
          s.value #> array['data','calendario',v_item_despues ->> 'categoriaJson',
            'extras',v_item_despues ->> 'fecha'], '[]'::jsonb
        )) x(value)
        where s.value ->> 'turno' = v_item_despues ->> 'turno'
          and s.value ->> 'mes' = v_item_despues ->> 'mes'
          and x.value ->> 'id' = v_extra_relacionado
          and x.value ->> 'tipoExtra' = 'refuerzo'
        limit 1;
        if v_extra_posterior is null then
          raise exception using errcode = '22023', message = 'REFUERZO_POSTERIOR_NO_ENCONTRADO';
        end if;
        v_item_despues := jsonb_set(v_item_despues,'{extra}',v_extra_posterior,true);
      end if;
      v_datos := private.datos_historicos_desde_proyeccion_no_disponible(
        v_item_despues, 'no_disponible_operativo'
      );
      v_resultado_evento := private.registrar_evento_no_disponible_interno(
        'corregir', v_event_id, v_operation_id, v_revision_esperada, v_datos, null
      );
    elsif v_tipo = 'anular' then
      if v_item_antes is null or v_item_despues is not null
        or (v_item_antes ->> 'eventRevision')::bigint <> v_revision_esperada then
        raise exception using errcode = '22023', message = 'CORRESPONDENCIA_ANULACION_INVALIDA';
      end if;
      v_resultado_evento := private.registrar_evento_no_disponible_interno(
        'anular', v_event_id, v_operation_id, v_revision_esperada, null,
        v_evento ->> 'motivoAnulacion'
      );
    elsif v_tipo in ('adoptar_corregir', 'adoptar_anular') then
      if v_revision_esperada <> 0 or v_legacy_key is null then
        raise exception using errcode = '22023', message = 'ADOPCION_COMANDO_INVALIDO';
      end if;
      select value into v_item_antes from jsonb_array_elements(v_antes)
        where value ->> 'clave' = v_legacy_key and value ->> 'eventId' is null limit 1;
      if v_item_antes is null then
        raise exception using errcode = '22023', message = 'LEGACY_ORIGEN_NO_ENCONTRADO';
      end if;
      if exists (
        select 1 from jsonb_array_elements(v_despues) x(value)
        where x.value ->> 'eventId' is null
          and x.value -> 'huella' = v_item_antes -> 'huella'
      ) then
        raise exception using errcode = '22023', message = 'LEGACY_ORIGEN_NO_CONSUMIDO';
      end if;
      begin
        v_adopcion_operation_id := (v_evento ->> 'adoptionOperationId')::uuid;
      exception when invalid_text_representation then
        raise exception using errcode = '22023', message = 'ADOPTION_OPERATION_ID_INVALIDO';
      end;
      v_datos := private.datos_historicos_desde_proyeccion_no_disponible(
        v_item_antes, 'adopcion_legacy'
      );
      perform private.adoptar_evento_no_disponible_interno(
        v_event_id, v_adopcion_operation_id, v_datos
      );
      if v_tipo = 'adoptar_corregir' then
        select value into v_item_despues from jsonb_array_elements(v_despues)
          where value ->> 'eventId' = v_event_id::text limit 1;
        if v_item_despues is null or (v_item_despues ->> 'eventRevision')::bigint <> 2
          or (v_item_antes ->> 'turno', v_item_antes ->> 'mes',
              v_item_antes ->> 'categoria', v_item_antes ->> 'fecha',
              v_item_antes #>> '{registro,personaId}') is distinct from
             (v_item_despues ->> 'turno', v_item_despues ->> 'mes',
              v_item_despues ->> 'categoria', v_item_despues ->> 'fecha',
              v_item_despues #>> '{registro,personaId}') then
          raise exception using errcode = '22023', message = 'ADOPCION_CORRECCION_INVALIDA';
        end if;
        v_datos := private.datos_historicos_desde_proyeccion_no_disponible(
          v_item_despues, 'no_disponible_operativo'
        );
        v_resultado_evento := private.registrar_evento_no_disponible_interno(
          'corregir', v_event_id, v_operation_id, 1, v_datos, null
        );
      else
        if exists (select 1 from jsonb_array_elements(v_despues)
          where value ->> 'eventId' = v_event_id::text) then
          raise exception using errcode = '22023', message = 'ADOPCION_ANULACION_INVALIDA';
        end if;
        v_resultado_evento := private.registrar_evento_no_disponible_interno(
          'anular', v_event_id, v_operation_id, 1, null,
          v_evento ->> 'motivoAnulacion'
        );
      end if;
    else
      raise exception using errcode = '22023', message = 'TIPO_OPERACION_CONJUNTA_INVALIDO';
    end if;

    -- Los dias cerrados no admiten ninguna mutacion historica-operativa.
    if coalesce((
      select f.data #>> array['calendario',
        coalesce(v_item_antes, v_item_despues) ->> 'categoriaJson',
        'cierresDia', coalesce(v_item_antes, v_item_despues) ->> 'fecha', 'estado']
      from public.estado_por_turno_mes f
      where f.turno = coalesce(v_item_antes, v_item_despues) ->> 'turno'
        and f.mes = coalesce(v_item_antes, v_item_despues) ->> 'mes'
    ), '') = 'cerrado' then
      raise exception using errcode = '55000', message = 'DIA_CERRADO_NO_MODIFICABLE';
    end if;
    v_resultados_eventos := v_resultados_eventos || jsonb_build_array(v_resultado_evento);
  end loop;

  insert into private.contextos_integracion_no_disponibles (
    request_id, transaction_id, backend_pid, actor_id
  ) values (
    p_request_id, txid_current(), pg_backend_pid(), v_actor.user_id
  );
  perform set_config('app_urgencias.request_integracion_no_disponibles', p_request_id::text, true);
  for v_estado in
    select value from jsonb_array_elements(v_estados_canonicos)
  loop
    update public.estado_por_turno_mes
    set data = v_estado -> 'data', revision = revision + 1
    where turno = v_estado ->> 'turno'
      and mes = v_estado ->> 'mes'
      and revision = (v_estado ->> 'revisionEsperada')::bigint
    returning * into v_fila;
    if not found then
      raise exception using errcode = '40001', message = 'REVISION_MENSUAL_CONFLICTO';
    end if;
    v_resultados_estados := v_resultados_estados || jsonb_build_array(jsonb_build_object(
      'turno', v_fila.turno, 'mes', v_fila.mes,
      'revision', v_fila.revision::text, 'updatedAt', v_fila.updated_at
    ));
  end loop;
  delete from private.contextos_integracion_no_disponibles
  where request_id = p_request_id
    and transaction_id = txid_current()
    and backend_pid = pg_backend_pid();

  v_resultado := jsonb_build_object(
    'requestId', p_request_id,
    'estados', v_resultados_estados,
    'eventos', v_resultados_eventos,
    'idempotente', false,
    'confirmadoAt', clock_timestamp()
  );
  insert into public.comandos_no_disponibles_conjuntos (
    request_id, actor_id, actor_nombre_snapshot, firma_comando, resultado
  ) values (
    p_request_id, v_actor.user_id, v_actor.usuario, v_firma, v_resultado
  );
  return v_resultado;
end;
$$;

revoke all on function private.modo_integracion_no_disponibles()
  from public, anon, authenticated, service_role;
revoke all on function private.proteger_modo_integracion_no_disponibles()
  from public, anon, authenticated, service_role;
revoke all on function private.canonizar_estados_integracion_no_disponibles(jsonb)
  from public, anon, authenticated, service_role;
revoke all on function private.canonizar_eventos_integracion_no_disponibles(jsonb)
  from public, anon, authenticated, service_role;
revoke all on function private.proyectar_no_disponibles_estado(text, text, jsonb)
  from public, anon, authenticated, service_role;
revoke all on function private.huella_dominio_no_disponibles(text, text, jsonb)
  from public, anon, authenticated, service_role;
revoke all on function private.estado_fuera_integracion_no_disponibles(
  text, text, jsonb, jsonb, jsonb, jsonb
) from public, anon, authenticated, service_role;
revoke all on function private.datos_historicos_desde_proyeccion_no_disponible(jsonb, text)
  from public, anon, authenticated, service_role;
revoke all on function private.adoptar_evento_no_disponible_interno(uuid, uuid, jsonb)
  from public, anon, authenticated, service_role;
revoke all on function private.es_escritura_interna_no_disponibles()
  from public, anon, authenticated, service_role;
revoke all on function private.proteger_dominio_no_disponibles_estado_mensual()
  from public, anon, authenticated, service_role;
revoke all on function private.impedir_truncate_estado_mensual_activo()
  from public, anon, authenticated, service_role;

revoke all on function public.aplicar_no_disponibles_con_historial(uuid, jsonb, jsonb)
  from public, anon, service_role;
grant execute on function public.aplicar_no_disponibles_con_historial(uuid, jsonb, jsonb)
  to authenticated;

comment on table public.comandos_no_disponibles_conjuntos is
  'Ledger idempotente minimo por requestId; no conserva copias completas del estado mensual.';
comment on table private.configuracion_integracion_no_disponibles is
  'Activacion irreversible: inactiva -> activa; activa <-> pausada. 41E2C2 la instala inactiva.';
comment on table private.contextos_integracion_no_disponibles is
  'Capacidad transaccional efimera: GUC, request, txid, backend y actor deben coincidir.';
comment on function public.aplicar_no_disponibles_con_historial(uuid, jsonb, jsonb) is
  'RPC atomica por lote. Rechaza nuevas operaciones mientras la integracion este inactiva o pausada.';

commit;
