begin;

-- 41E2B: infraestructura historica. No se expone una RPC publica de escritura:
-- la integracion atomica con estado_por_turno_mes corresponde a 41E2C.

create table public.eventos_no_disponibles (
  event_id uuid primary key,
  revision_actual bigint not null default 1,
  estado text not null default 'vigente',
  created_at timestamptz not null,
  created_by uuid not null,
  created_by_nombre_snapshot text not null,
  updated_at timestamptz not null,
  updated_by uuid not null,
  updated_by_nombre_snapshot text not null,
  constraint eventos_no_disponibles_revision_positiva check (revision_actual >= 1),
  constraint eventos_no_disponibles_estado_valido check (estado in ('vigente', 'anulado')),
  constraint eventos_no_disponibles_autores_snapshot check (
    btrim(created_by_nombre_snapshot) <> '' and btrim(updated_by_nombre_snapshot) <> ''
  )
);

create table public.eventos_no_disponibles_revisiones (
  event_id uuid not null,
  revision bigint not null,
  operation_id uuid not null,
  tipo_operacion text not null,
  comando_canonico jsonb not null,
  firma_operacion text generated always as (md5(comando_canonico::text)) stored,
  estado text not null,
  fecha date not null,
  turno text not null,
  categoria text not null,
  persona_id text not null,
  persona_nombre_snapshot text not null,
  motivo text not null,
  motivo_etiqueta_snapshot text not null,
  detalle text,
  sector_id text,
  sector_nombre_snapshot text,
  turno_origen text,
  turno_destino text,
  tipo_extra text,
  tipo_cobertura text not null,
  persona_cobertura_id text,
  persona_cobertura_nombre_snapshot text,
  persona_cubierta_id text,
  persona_cubierta_nombre_snapshot text,
  sector_cubierto_id text,
  sector_cubierto_nombre_snapshot text,
  sector_operativo_cobertura_id text,
  sector_operativo_cobertura_nombre_snapshot text,
  extra_id text,
  origen text not null,
  snapshot_id text,
  cierre_id text,
  evento_created_at timestamptz not null,
  evento_created_by uuid not null,
  evento_created_by_nombre_snapshot text not null,
  revision_created_at timestamptz not null,
  revision_created_by uuid not null,
  revision_created_by_nombre_snapshot text not null,
  anulado_at timestamptz,
  anulado_by uuid,
  anulado_by_nombre_snapshot text,
  motivo_anulacion text,
  constraint eventos_no_disponibles_revisiones_pkey primary key (event_id, revision),
  constraint eventos_no_disponibles_revisiones_operation_id_key unique (operation_id),
  constraint eventos_no_disponibles_revisiones_evento_fkey foreign key (event_id)
    references public.eventos_no_disponibles(event_id) on update restrict on delete restrict,
  constraint eventos_no_disponibles_revisiones_revision_positiva check (revision >= 1),
  constraint eventos_no_disponibles_revisiones_tipo_operacion check (tipo_operacion in ('crear', 'corregir', 'anular')),
  constraint eventos_no_disponibles_revisiones_estado check (estado in ('vigente', 'anulado')),
  constraint eventos_no_disponibles_revisiones_turno check (turno in ('manana', 'tarde', 'vespertino', 'noche')),
  constraint eventos_no_disponibles_revisiones_categoria check (categoria in ('enfermero', 'licenciado')),
  constraint eventos_no_disponibles_revisiones_motivo check (motivo in (
    'falta_sin_aviso', 'supervision_autorizo_inasistencia',
    'supervision_solicito_otro_turno', 'donacion_sangre', 'pap',
    'mamografia', 'libre_feriado', 'otro', 'cambio_otro_turno',
    'falta_con_aviso', 'supervision_otro_turno', 'adhesion_paro'
  )),
  constraint eventos_no_disponibles_revisiones_otro_detalle check (
    motivo <> 'otro' or nullif(btrim(detalle), '') is not null
  ),
  constraint eventos_no_disponibles_revisiones_identidad check (
    btrim(persona_id) <> '' and btrim(persona_nombre_snapshot) <> ''
  ),
  constraint eventos_no_disponibles_revisiones_snapshots check (
    btrim(motivo_etiqueta_snapshot) <> '' and
    btrim(evento_created_by_nombre_snapshot) <> '' and
    btrim(revision_created_by_nombre_snapshot) <> ''
  ),
  constraint eventos_no_disponibles_revisiones_tipo_extra check (
    tipo_extra is null or tipo_extra in ('cobertura', 'refuerzo')
  ),
  constraint eventos_no_disponibles_revisiones_tipo_cobertura check (
    tipo_cobertura in ('directa', 'indirecta', 'refuerzo', 'sin_cobertura', 'desconocida')
  ),
  constraint eventos_no_disponibles_revisiones_anulacion check (
    (estado = 'vigente' and anulado_at is null and anulado_by is null and anulado_by_nombre_snapshot is null)
    or
    (estado = 'anulado' and anulado_at is not null and anulado_by is not null
      and nullif(btrim(anulado_by_nombre_snapshot), '') is not null)
  ),
  constraint eventos_no_disponibles_revisiones_cobertura_pareja check (
    (persona_cobertura_id is null) = (persona_cubierta_id is null)
  ),
  constraint eventos_no_disponibles_revisiones_cobertura_coherente check (
    (tipo_extra = 'refuerzo' and persona_cobertura_id is null
      and persona_cubierta_id is null and tipo_cobertura = 'refuerzo')
    or
    (tipo_extra = 'cobertura' and persona_cobertura_id is not null
      and persona_cubierta_id is not null
      and tipo_cobertura in ('directa', 'indirecta', 'desconocida'))
    or
    (tipo_extra is null and persona_cobertura_id is null and persona_cubierta_id is null
      and tipo_cobertura in ('sin_cobertura', 'desconocida'))
  )
);

alter table public.eventos_no_disponibles
  add constraint eventos_no_disponibles_revision_actual_fkey
  foreign key (event_id, revision_actual)
  references public.eventos_no_disponibles_revisiones(event_id, revision)
  deferrable initially deferred;

create index eventos_no_disponibles_estado_idx
  on public.eventos_no_disponibles (estado, updated_at desc);
create index eventos_no_disponibles_revisiones_fecha_turno_idx
  on public.eventos_no_disponibles_revisiones (fecha desc, turno, categoria);
create index eventos_no_disponibles_revisiones_persona_fecha_idx
  on public.eventos_no_disponibles_revisiones (persona_id, fecha desc);
create index eventos_no_disponibles_revisiones_motivo_fecha_idx
  on public.eventos_no_disponibles_revisiones (motivo, fecha desc);
create index eventos_no_disponibles_revisiones_cobertura_idx
  on public.eventos_no_disponibles_revisiones (persona_cobertura_id, fecha desc)
  where persona_cobertura_id is not null;

create or replace function private.impedir_mutacion_revision_no_disponible()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  raise exception using errcode = '55000', message = 'REVISION_HISTORICA_INMUTABLE';
end;
$$;

create trigger impedir_update_delete_revision_no_disponible
before update or delete on public.eventos_no_disponibles_revisiones
for each row execute function private.impedir_mutacion_revision_no_disponible();

create or replace function private.proteger_cabecera_evento_no_disponible()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception using errcode = '55000', message = 'EVENTO_HISTORICO_NO_ELIMINABLE';
  end if;
  if new.event_id is distinct from old.event_id
    or new.created_at is distinct from old.created_at
    or new.created_by is distinct from old.created_by
    or new.created_by_nombre_snapshot is distinct from old.created_by_nombre_snapshot then
    raise exception using errcode = '55000', message = 'IDENTIDAD_EVENTO_INMUTABLE';
  end if;
  if old.estado = 'anulado' and new.estado is distinct from 'anulado' then
    raise exception using errcode = '55000', message = 'EVENTO_ANULADO_NO_REACTIVABLE';
  end if;
  if new.revision_actual is distinct from old.revision_actual + 1 then
    raise exception using errcode = '40001', message = 'REVISION_NO_CONSECUTIVA';
  end if;
  return new;
end;
$$;

create trigger proteger_cabecera_evento_no_disponible
before update or delete on public.eventos_no_disponibles
for each row execute function private.proteger_cabecera_evento_no_disponible();

create or replace function private.normalizar_datos_evento_no_disponible(p_datos jsonb)
returns jsonb
language sql
immutable
security invoker
set search_path = ''
as $$
  select jsonb_build_object(
    'fecha', nullif(btrim(p_datos ->> 'fecha'), ''),
    'turno', nullif(p_datos ->> 'turno', ''),
    'categoria', nullif(p_datos ->> 'categoria', ''),
    'personaId', nullif(btrim(p_datos ->> 'personaId'), ''),
    'personaNombreSnapshot', nullif(btrim(p_datos ->> 'personaNombreSnapshot'), ''),
    'motivo', nullif(p_datos ->> 'motivo', ''),
    'motivoEtiquetaSnapshot', case lower(nullif(btrim(p_datos ->> 'motivo'), ''))
      when 'falta_sin_aviso' then 'Falta sin aviso'
      when 'supervision_autorizo_inasistencia' then 'Supervisión autorizó inasistencia'
      when 'supervision_solicito_otro_turno' then 'Supervisión solicitó otro turno'
      when 'donacion_sangre' then 'Donación de sangre'
      when 'pap' then 'PAP'
      when 'mamografia' then 'Mamografía'
      when 'libre_feriado' then 'Libre por feriado'
      when 'otro' then 'Otro motivo'
      when 'cambio_otro_turno' then 'Cambio con otro turno'
      when 'falta_con_aviso' then 'Falta con aviso'
      when 'supervision_otro_turno' then 'Supervisión solicitó otro turno'
      when 'adhesion_paro' then 'Adhesión a paro'
      else null
    end,
    'detalle', nullif(btrim(p_datos ->> 'detalle'), ''),
    'sectorId', nullif(btrim(p_datos ->> 'sectorId'), ''),
    'sectorNombreSnapshot', nullif(btrim(p_datos ->> 'sectorNombreSnapshot'), ''),
    'turnoOrigen', coalesce(
      nullif(btrim(p_datos ->> 'turnoOrigen'), ''),
      nullif(p_datos ->> 'turno', '')
    ),
    'turnoDestino', nullif(btrim(p_datos ->> 'turnoDestino'), ''),
    'tipoExtra', nullif(p_datos ->> 'tipoExtra', ''),
    'tipoCobertura', case
      when nullif(p_datos ->> 'tipoExtra', '') = 'refuerzo'
        and nullif(p_datos ->> 'modalidadOperativa', '') is null
        and nullif(p_datos ->> 'tipoCobertura', '') is null then 'refuerzo'
      else coalesce(
        nullif(p_datos ->> 'tipoCobertura', ''),
        nullif(p_datos ->> 'modalidadOperativa', ''),
        'desconocida'
      )
    end,
    'personaCoberturaId', nullif(btrim(p_datos ->> 'personaCoberturaId'), ''),
    'personaCoberturaNombreSnapshot', nullif(btrim(p_datos ->> 'personaCoberturaNombreSnapshot'), ''),
    'personaCubiertaId', nullif(btrim(p_datos ->> 'personaCubiertaId'), ''),
    'personaCubiertaNombreSnapshot', nullif(btrim(p_datos ->> 'personaCubiertaNombreSnapshot'), ''),
    'sectorCubiertoId', nullif(btrim(p_datos ->> 'sectorCubiertoId'), ''),
    'sectorCubiertoNombreSnapshot', nullif(btrim(p_datos ->> 'sectorCubiertoNombreSnapshot'), ''),
    'sectorOperativoCoberturaId', nullif(btrim(p_datos ->> 'sectorOperativoCoberturaId'), ''),
    'sectorOperativoCoberturaNombreSnapshot', nullif(btrim(p_datos ->> 'sectorOperativoCoberturaNombreSnapshot'), ''),
    'extraId', nullif(btrim(p_datos ->> 'extraId'), ''),
    'origen', coalesce(nullif(btrim(p_datos ->> 'origen'), ''), 'no_disponible_operativo'),
    'snapshotId', nullif(btrim(p_datos ->> 'snapshotId'), ''),
    'cierreId', nullif(btrim(p_datos ->> 'cierreId'), '')
  );
$$;

create or replace function private.validar_datos_evento_no_disponible(
  p_datos jsonb,
  p_permitir_legacy boolean default false
)
returns void
language plpgsql
immutable
security invoker
set search_path = ''
as $$
declare
  v_motivo text := p_datos ->> 'motivo';
  v_tipo_extra text := p_datos ->> 'tipoExtra';
  v_tipo_cobertura text := p_datos ->> 'tipoCobertura';
  v_cobertura text := p_datos ->> 'personaCoberturaId';
  v_cubierta text := p_datos ->> 'personaCubiertaId';
begin
  if (p_datos ->> 'fecha') is null or (p_datos ->> 'fecha') !~ '^\d{4}-\d{2}-\d{2}$' then
    raise exception using errcode = '22023', message = 'FECHA_INVALIDA';
  end if;
  perform (p_datos ->> 'fecha')::date;
  if (p_datos ->> 'turno') not in ('manana', 'tarde', 'vespertino', 'noche') then
    raise exception using errcode = '22023', message = 'TURNO_INVALIDO';
  end if;
  if (p_datos ->> 'categoria') not in ('enfermero', 'licenciado') then
    raise exception using errcode = '22023', message = 'CATEGORIA_INVALIDA';
  end if;
  if v_motivo not in (
    'falta_sin_aviso', 'supervision_autorizo_inasistencia',
    'supervision_solicito_otro_turno', 'donacion_sangre', 'pap',
    'mamografia', 'libre_feriado', 'otro', 'cambio_otro_turno'
  ) and not (p_permitir_legacy and v_motivo in (
    'falta_con_aviso', 'supervision_otro_turno', 'adhesion_paro'
  )) then
    raise exception using errcode = '22023', message = 'MOTIVO_NO_ADMITE_EVENTO_HISTORICO';
  end if;
  if (p_datos ->> 'personaId') is null or (p_datos ->> 'personaNombreSnapshot') is null
    or (p_datos ->> 'motivoEtiquetaSnapshot') is null then
    raise exception using errcode = '23502', message = 'IDENTIDAD_O_SNAPSHOT_INCOMPLETO';
  end if;
  if v_motivo = 'otro' and (p_datos ->> 'detalle') is null then
    raise exception using errcode = '22023', message = 'OTRO_EXIGE_DETALLE';
  end if;
  if (v_cobertura is null) <> (v_cubierta is null) then
    raise exception using errcode = '22023', message = 'COBERTURA_VINCULO_INCOMPLETO';
  end if;
  if v_tipo_extra = 'refuerzo' and (v_cobertura is not null or v_cubierta is not null
    or v_tipo_cobertura <> 'refuerzo') then
    raise exception using errcode = '22023', message = 'REFUERZO_NO_ADMITE_PERSONA_CUBIERTA';
  end if;
  if v_tipo_extra = 'cobertura' and (v_cobertura is null or v_cubierta is null
    or v_tipo_cobertura not in ('directa', 'indirecta', 'desconocida')) then
    raise exception using errcode = '22023', message = 'COBERTURA_CONTRADICTORIA';
  end if;
  if v_tipo_extra is null and (v_cobertura is not null or v_cubierta is not null
    or v_tipo_cobertura not in ('sin_cobertura', 'desconocida')) then
    raise exception using errcode = '22023', message = 'COBERTURA_CONTRADICTORIA';
  end if;
  if v_tipo_extra not in ('cobertura', 'refuerzo') and v_tipo_extra is not null then
    raise exception using errcode = '22023', message = 'TIPO_EXTRA_INVALIDO';
  end if;
end;
$$;

create or replace function private.actor_eventos_no_disponibles(p_turno text)
returns table(actor_id uuid, actor_nombre text, actor_rol text)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_actor uuid := (select auth.uid());
begin
  if v_actor is null then
    raise exception using errcode = '42501', message = 'IDENTIDAD_AUTENTICADA_REQUERIDA';
  end if;
  return query
  select p.user_id, p.usuario, p.rol
  from public.perfiles_usuario p
  where p.user_id = v_actor
    and p.activo
    and (p.rol = 'supervision' or (p.rol = 'licenciado' and p.turno = p_turno));
  if not found then
    raise exception using errcode = '42501', message = 'PERMISO_HISTORICO_NO_DISPONIBLE_REQUERIDO';
  end if;
end;
$$;

create or replace function private.registrar_evento_no_disponible_interno(
  p_tipo_operacion text,
  p_event_id uuid,
  p_operation_id uuid,
  p_revision_esperada bigint,
  p_datos jsonb default null,
  p_motivo_anulacion text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor record;
  v_cabecera public.eventos_no_disponibles%rowtype;
  v_actual public.eventos_no_disponibles_revisiones%rowtype;
  v_existente public.eventos_no_disponibles_revisiones%rowtype;
  v_datos jsonb;
  v_comando jsonb;
  v_revision bigint;
  v_ahora timestamptz := clock_timestamp();
  v_estado text;
  v_anulado_at timestamptz;
  v_anulado_by uuid;
  v_anulado_nombre text;
begin
  if p_tipo_operacion not in ('crear', 'corregir', 'anular')
    or p_event_id is null or p_operation_id is null then
    raise exception using errcode = '22023', message = 'COMANDO_HISTORICO_INVALIDO';
  end if;

  -- Un operation_id se serializa antes de consultar: dos retries concurrentes
  -- nunca pueden insertar dos revisiones.
  perform pg_advisory_xact_lock(hashtextextended(p_operation_id::text, 4102));

  select * into v_existente
  from public.eventos_no_disponibles_revisiones
  where operation_id = p_operation_id;
  if found and (
    v_existente.event_id <> p_event_id
    or v_existente.tipo_operacion <> p_tipo_operacion
  ) then
    raise exception using errcode = '23505', message = 'OPERATION_ID_CONFLICTO';
  end if;

  if p_tipo_operacion <> 'crear' then
    perform pg_advisory_xact_lock(hashtextextended(p_event_id::text, 4102));
    select * into v_cabecera
    from public.eventos_no_disponibles
    where event_id = p_event_id
    for update;
    if not found then
      raise exception using errcode = 'P0002', message = 'EVENTO_NO_ENCONTRADO';
    end if;
    select * into v_actual
    from public.eventos_no_disponibles_revisiones
    where event_id = p_event_id and revision = v_cabecera.revision_actual;
  end if;

  if p_tipo_operacion = 'anular' then
    v_datos := jsonb_build_object(
      'fecha', v_actual.fecha::text, 'turno', v_actual.turno,
      'categoria', v_actual.categoria, 'personaId', v_actual.persona_id,
      'personaNombreSnapshot', v_actual.persona_nombre_snapshot,
      'motivo', v_actual.motivo, 'motivoEtiquetaSnapshot', v_actual.motivo_etiqueta_snapshot,
      'detalle', v_actual.detalle, 'sectorId', v_actual.sector_id,
      'sectorNombreSnapshot', v_actual.sector_nombre_snapshot,
      'turnoOrigen', v_actual.turno_origen, 'turnoDestino', v_actual.turno_destino,
      'tipoExtra', v_actual.tipo_extra, 'tipoCobertura', v_actual.tipo_cobertura,
      'personaCoberturaId', v_actual.persona_cobertura_id,
      'personaCoberturaNombreSnapshot', v_actual.persona_cobertura_nombre_snapshot,
      'personaCubiertaId', v_actual.persona_cubierta_id,
      'personaCubiertaNombreSnapshot', v_actual.persona_cubierta_nombre_snapshot,
      'sectorCubiertoId', v_actual.sector_cubierto_id,
      'sectorCubiertoNombreSnapshot', v_actual.sector_cubierto_nombre_snapshot,
      'sectorOperativoCoberturaId', v_actual.sector_operativo_cobertura_id,
      'sectorOperativoCoberturaNombreSnapshot', v_actual.sector_operativo_cobertura_nombre_snapshot,
      'extraId', v_actual.extra_id, 'origen', v_actual.origen,
      'snapshotId', v_actual.snapshot_id, 'cierreId', v_actual.cierre_id
    );
  else
    v_datos := private.normalizar_datos_evento_no_disponible(coalesce(p_datos, '{}'::jsonb));
    -- 41E2B no habilita backfill. Los valores legacy permanecen admitidos por
    -- el modelo para una importacion futura, pero esta primitiva los rechaza.
    perform private.validar_datos_evento_no_disponible(v_datos, false);
  end if;

  select * into v_actor from private.actor_eventos_no_disponibles(
    case when p_tipo_operacion = 'crear' then v_datos ->> 'turno' else v_actual.turno end
  );
  if p_tipo_operacion = 'corregir' and (v_datos ->> 'turno') is distinct from v_actual.turno then
    -- Una correccion de turno exige autorizacion tanto sobre el turno historico
    -- actual como sobre el nuevo; no puede apropiarse moviendo el evento.
    perform 1 from private.actor_eventos_no_disponibles(v_datos ->> 'turno');
  end if;
  v_comando := jsonb_build_object(
    'tipoOperacion', p_tipo_operacion,
    'eventId', p_event_id::text,
    'revisionEsperada', p_revision_esperada,
    'actorId', v_actor.actor_id::text,
    'datos', v_datos,
    'motivoAnulacion', nullif(btrim(p_motivo_anulacion), '')
  );

  select * into v_existente
  from public.eventos_no_disponibles_revisiones
  where operation_id = p_operation_id;
  if found then
    if v_existente.event_id = p_event_id
      and v_existente.tipo_operacion = p_tipo_operacion
      and v_existente.comando_canonico = v_comando then
      return jsonb_build_object(
        'eventId', v_existente.event_id, 'revision', v_existente.revision,
        'estado', v_existente.estado, 'idempotente', true
      );
    end if;
    raise exception using errcode = '23505', message = 'OPERATION_ID_CONFLICTO';
  end if;

  if p_tipo_operacion = 'crear' then
    perform pg_advisory_xact_lock(hashtextextended(p_event_id::text, 4102));
    if p_revision_esperada is distinct from 0 then
      raise exception using errcode = '22023', message = 'REVISION_CREACION_DEBE_SER_CERO';
    end if;
    if exists (select 1 from public.eventos_no_disponibles where event_id = p_event_id) then
      raise exception using errcode = '23505', message = 'EVENT_ID_YA_EXISTE';
    end if;
    v_revision := 1;
    v_estado := 'vigente';
    insert into public.eventos_no_disponibles (
      event_id, revision_actual, estado, created_at, created_by,
      created_by_nombre_snapshot, updated_at, updated_by, updated_by_nombre_snapshot
    ) values (
      p_event_id, 1, v_estado, v_ahora, v_actor.actor_id,
      v_actor.actor_nombre, v_ahora, v_actor.actor_id, v_actor.actor_nombre
    );
    select * into v_cabecera from public.eventos_no_disponibles where event_id = p_event_id;
  else
    if v_cabecera.estado = 'anulado' then
      raise exception using errcode = '55000', message = 'EVENTO_ANULADO_NO_MODIFICABLE';
    end if;
    if p_revision_esperada is null or p_revision_esperada <> v_cabecera.revision_actual then
      raise exception using errcode = '40001', message = 'REVISION_CONFLICTO';
    end if;
    v_revision := v_cabecera.revision_actual + 1;
    v_estado := case when p_tipo_operacion = 'anular' then 'anulado' else 'vigente' end;
  end if;

  if p_tipo_operacion = 'anular' then
    v_anulado_at := v_ahora;
    v_anulado_by := v_actor.actor_id;
    v_anulado_nombre := v_actor.actor_nombre;
  end if;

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
    p_event_id, v_revision, p_operation_id, p_tipo_operacion, v_comando,
    v_estado, (v_datos ->> 'fecha')::date, v_datos ->> 'turno', v_datos ->> 'categoria',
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
    v_cabecera.created_at, v_cabecera.created_by, v_cabecera.created_by_nombre_snapshot,
    v_ahora, v_actor.actor_id, v_actor.actor_nombre,
    v_anulado_at, v_anulado_by, v_anulado_nombre, nullif(btrim(p_motivo_anulacion), '')
  );

  if p_tipo_operacion <> 'crear' then
    update public.eventos_no_disponibles
    set revision_actual = v_revision,
        estado = v_estado,
        updated_at = v_ahora,
        updated_by = v_actor.actor_id,
        updated_by_nombre_snapshot = v_actor.actor_nombre
    where event_id = p_event_id;
  end if;

  return jsonb_build_object(
    'eventId', p_event_id, 'revision', v_revision,
    'estado', v_estado, 'idempotente', false
  );
end;
$$;

alter table public.eventos_no_disponibles enable row level security;
alter table public.eventos_no_disponibles_revisiones enable row level security;

-- Deny-by-default: 41E2B no aprueba aun una matriz de lectura administrativa
-- ni una escritura desacoplada del estado mensual.
revoke all privileges on table public.eventos_no_disponibles
  from public, anon, authenticated, service_role;
revoke all privileges on table public.eventos_no_disponibles_revisiones
  from public, anon, authenticated, service_role;

revoke all on function private.impedir_mutacion_revision_no_disponible()
  from public, anon, authenticated, service_role;
revoke all on function private.proteger_cabecera_evento_no_disponible()
  from public, anon, authenticated, service_role;
revoke all on function private.normalizar_datos_evento_no_disponible(jsonb)
  from public, anon, authenticated, service_role;
revoke all on function private.validar_datos_evento_no_disponible(jsonb, boolean)
  from public, anon, authenticated, service_role;
revoke all on function private.actor_eventos_no_disponibles(text)
  from public, anon, authenticated, service_role;
revoke all on function private.registrar_evento_no_disponible_interno(text, uuid, uuid, bigint, jsonb, text)
  from public, anon, authenticated, service_role;

comment on table public.eventos_no_disponibles is
  'Identidad estable y puntero a la revision actual del historial administrativo de No Disponibles.';
comment on table public.eventos_no_disponibles_revisiones is
  'Revisiones append-only. Sin acceso Data API en 41E2B; la escritura conjunta se habilitara en 41E2C.';
comment on function private.registrar_evento_no_disponible_interno(text, uuid, uuid, bigint, jsonb, text) is
  'Primitiva interna transaccional; no constituye una RPC productiva independiente.';

commit;
