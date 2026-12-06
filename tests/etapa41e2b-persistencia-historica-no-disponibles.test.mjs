import assert from "node:assert/strict";
import fs from "node:fs";

const ruta = "supabase/migrations/20261204120000_crear_eventos_historicos_no_disponibles.sql";
const sql = fs.readFileSync(ruta, "utf8");
const funcional = fs.readFileSync("tests/sql/eventos-no-disponibles-funcional.sql", "utf8");
const seguridad = fs.readFileSync("tests/sql/eventos-no-disponibles-seguridad.sql", "utf8");
let total = 0;
const probar = (nombre, prueba) => {
  prueba();
  total += 1;
  console.log(`OK ${total} ${nombre}`);
};

probar("migracion nueva y transaccional", () => {
  assert.match(sql, /^begin;/i);
  assert.match(sql, /commit;\s*$/i);
});
probar("modelo separado en cabecera y revisiones", () => {
  assert.match(sql, /create table public\.eventos_no_disponibles \(/i);
  assert.match(sql, /create table public\.eventos_no_disponibles_revisiones \(/i);
});
probar("identidad estable y PK de revision", () => {
  assert.match(sql, /event_id uuid primary key/i);
  assert.match(sql, /primary key \(event_id, revision\)/i);
});
probar("operation_id es unico global", () => assert.match(sql, /unique \(operation_id\)/i));
probar("cabecera apunta a revision propia existente", () => assert.match(sql,
  /foreign key \(event_id, revision_actual\)[\s\S]*references public\.eventos_no_disponibles_revisiones\(event_id, revision\)[\s\S]*deferrable initially deferred/i));
probar("revisiones apuntan a cabecera sin cascada", () => {
  assert.match(sql, /references public\.eventos_no_disponibles\(event_id\) on update restrict on delete restrict/i);
  assert.doesNotMatch(sql, /on delete cascade/i);
});
probar("revisiones son append-only", () => {
  assert.match(sql, /before update or delete on public\.eventos_no_disponibles_revisiones/i);
  assert.match(sql, /REVISION_HISTORICA_INMUTABLE/);
});
probar("cabecera no se elimina ni reactiva", () => {
  assert.match(sql, /EVENTO_HISTORICO_NO_ELIMINABLE/);
  assert.match(sql, /EVENTO_ANULADO_NO_REACTIVABLE/);
});
probar("revision consecutiva protegida", () => {
  assert.match(sql, /new\.revision_actual is distinct from old\.revision_actual \+ 1/i);
  assert.match(sql, /v_revision := v_cabecera\.revision_actual \+ 1/i);
});
probar("estados y operaciones cerrados", () => {
  assert.match(sql, /estado in \('vigente', 'anulado'\)/i);
  assert.match(sql, /tipo_operacion in \('crear', 'corregir', 'anular'\)/i);
});
probar("motivos de alta de 41E2A", () => {
  for (const motivo of ["falta_sin_aviso", "supervision_autorizo_inasistencia", "supervision_solicito_otro_turno", "donacion_sangre", "pap", "mamografia", "libre_feriado", "otro", "cambio_otro_turno"]) {
    assert.match(sql, new RegExp(`'${motivo}'`));
  }
});
probar("legacy queda modelado pero no se habilita backfill en 41E2B", () => {
  for (const motivo of ["falta_con_aviso", "supervision_otro_turno", "adhesion_paro"]) assert.match(sql, new RegExp(`'${motivo}'`));
  assert.match(sql, /p_permitir_legacy and v_motivo in/i);
  assert.match(sql, /validar_datos_evento_no_disponible\(v_datos, false\)/i);
});
probar("otros dominios no son motivos aceptados", () => {
  for (const ajeno of ["certificacion_dia", "licencia", "suspension", "ausente"]) assert.doesNotMatch(sql, new RegExp(`'${ajeno}'`, "i"));
});
probar("otro exige detalle no blanco", () => {
  assert.match(sql, /motivo <> 'otro' or nullif\(btrim\(detalle\), ''\) is not null/i);
  assert.match(sql, /OTRO_EXIGE_DETALLE/);
});
probar("turno destino conserva la flexibilidad exacta de 41E2A", () => {
  assert.doesNotMatch(sql, /TURNO_DESTINO_REQUERIDO|TURNOS_CONTEXTO_INVALIDOS/);
  assert.match(sql, /'turnoDestino', nullif\(btrim\(p_datos ->> 'turnoDestino'\), ''\)/i);
});
probar("codigos canonicos no aceptan casing alternativo", () => {
  assert.match(sql, /'turno', nullif\(p_datos ->> 'turno', ''\)/i);
  assert.doesNotMatch(sql, /'turno', lower\(/i);
});
probar("datos criticos usan columnas tipadas", () => {
  for (const fragmento of ["fecha date", "turno text", "categoria text", "persona_id text", "motivo text", "tipo_cobertura text"]) assert.match(sql, new RegExp(fragmento, "i"));
});
probar("snapshots y referencias de cierre quedan historicos", () => {
  for (const campo of ["persona_nombre_snapshot", "motivo_etiqueta_snapshot", "sector_nombre_snapshot", "persona_cobertura_nombre_snapshot", "persona_cubierta_nombre_snapshot", "snapshot_id", "cierre_id"]) assert.match(sql, new RegExp(campo, "i"));
});
probar("etiqueta del motivo se resuelve en servidor", () => {
  assert.match(sql, /when 'falta_sin_aviso' then 'Falta sin aviso'/i);
  assert.match(sql, /when 'cambio_otro_turno' then 'Cambio con otro turno'/i);
});
probar("cobertura estricta distingue cinco modalidades", () => {
  for (const tipo of ["directa", "indirecta", "refuerzo", "sin_cobertura", "desconocida"]) assert.match(sql, new RegExp(`'${tipo}'`));
  assert.match(sql, /COBERTURA_VINCULO_INCOMPLETO/);
  assert.match(sql, /REFUERZO_NO_ADMITE_PERSONA_CUBIERTA/);
  assert.match(sql, /COBERTURA_CONTRADICTORIA/);
});
probar("refuerzo y modalidad operativa mantienen paridad con 41E2A", () => {
  assert.match(sql, /when nullif\(p_datos ->> 'tipoExtra', ''\) = 'refuerzo'[\s\S]*then 'refuerzo'/i);
  assert.match(sql, /nullif\(p_datos ->> 'modalidadOperativa', ''\)/i);
});
probar("firma canonica se calcula en servidor y compara JSON canonico", () => {
  assert.match(sql, /comando_canonico jsonb not null/i);
  assert.match(sql, /generated always as \(md5\(comando_canonico::text\)\) stored/i);
  assert.match(sql, /v_existente\.comando_canonico = v_comando/i);
});
probar("firma incluye actor tipo evento revision y datos", () => {
  for (const clave of ["tipoOperacion", "eventId", "revisionEsperada", "actorId", "datos", "motivoAnulacion"]) assert.match(sql, new RegExp(`'${clave}'`));
});
probar("idempotencia retorna la revision original", () => {
  assert.match(sql, /where operation_id = p_operation_id/i);
  assert.match(sql, /'revision', v_existente\.revision/i);
  assert.match(sql, /'idempotente', true/i);
});
probar("reutilizacion conflictiva de operation_id se rechaza", () => assert.match(sql, /OPERATION_ID_CONFLICTO/));
probar("advisory lock protege operation y evento", () => {
  assert.equal((sql.match(/pg_advisory_xact_lock/g) || []).length, 3);
  assert.match(sql, /hashtextextended\(p_operation_id::text, 4102\)/i);
  assert.match(sql, /hashtextextended\(p_event_id::text, 4102\)/i);
});
probar("optimistic locking ocurre bajo row lock", () => {
  assert.match(sql, /where event_id = p_event_id\s+for update/i);
  assert.match(sql, /p_revision_esperada <> v_cabecera\.revision_actual/i);
  assert.match(sql, /REVISION_CONFLICTO/);
});
probar("creacion, revision y cabecera son atomicas", () => {
  assert.match(sql, /^begin;/i);
  assert.match(sql, /insert into public\.eventos_no_disponibles \(/i);
  assert.match(sql, /insert into public\.eventos_no_disponibles_revisiones \(/i);
  assert.match(sql, /update public\.eventos_no_disponibles/i);
});
probar("autoria deriva de auth y perfil activo", () => {
  assert.match(sql, /auth\.uid\(\)/i);
  assert.match(sql, /from public\.perfiles_usuario/i);
  assert.match(sql, /p\.activo/i);
  assert.doesNotMatch(sql, /p_(created_by|updated_by|anulado_by|actor)/i);
});
probar("roles de escritura interna siguen permisos institucionales", () => {
  assert.match(sql, /p\.rol = 'supervision'/i);
  assert.match(sql, /p\.rol = 'licenciado' and p\.turno = p_turno/i);
  assert.match(sql, /PERMISO_HISTORICO_NO_DISPONIBLE_REQUERIDO/);
});
probar("correccion se autoriza contra turno actual y turno nuevo", () => {
  assert.match(sql, /case when p_tipo_operacion = 'crear' then v_datos ->> 'turno' else v_actual\.turno end/i);
  assert.match(sql, /p_tipo_operacion = 'corregir'[\s\S]*v_datos ->> 'turno'[\s\S]*v_actual\.turno[\s\S]*actor_eventos_no_disponibles\(v_datos ->> 'turno'\)/i);
});
probar("timestamps son de servidor", () => assert.match(sql, /clock_timestamp\(\)/i));
probar("funcion interna es SECURITY DEFINER endurecida", () => {
  const funcion = sql.match(/create or replace function private\.registrar_evento_no_disponible_interno[\s\S]+?\n\$\$;/i)?.[0] || "";
  assert.match(funcion, /security definer\s+set search_path = ''/i);
  assert.doesNotMatch(funcion, /execute\s+format|\bexecute\b/i);
});
probar("no existe RPC publica de escritura", () => {
  assert.doesNotMatch(sql, /create or replace function public\.(crear|corregir|anular|registrar)_evento_no_disponible/i);
});
probar("RLS queda habilitada y sin policies permisivas", () => {
  assert.equal((sql.match(/enable row level security/g) || []).length, 2);
  assert.doesNotMatch(sql, /create policy/i);
});
probar("todos los roles Data API quedan sin acceso de tabla", () => {
  assert.equal((sql.match(/revoke all privileges on table public\.eventos_no_disponibles/g) || []).length, 2);
  for (const rol of ["public", "anon", "authenticated", "service_role"]) assert.match(sql, new RegExp(`from public, anon, authenticated, service_role`));
  assert.doesNotMatch(sql, /grant (select|insert|update|delete|all)[\s\S]+eventos_no_disponibles/i);
});
probar("funciones internas no son ejecutables por Data API", () => {
  assert.match(sql, /revoke all on function private\.registrar_evento_no_disponible_interno[\s\S]*from public, anon, authenticated, service_role/i);
  assert.doesNotMatch(sql, /grant execute on function private\./i);
});
probar("indices soportan filtros futuros sin duplicar PK y UNIQUE", () => {
  for (const indice of ["estado_idx", "fecha_turno_idx", "persona_fecha_idx", "motivo_fecha_idx", "cobertura_idx"]) assert.match(sql, new RegExp(indice));
  assert.doesNotMatch(sql, /create index[^;]+operation_id/i);
});
probar("scripts SQL son transaccionales y dejan rollback", () => {
  for (const script of [funcional, seguridad]) {
    assert.match(script, /^begin;/i);
    assert.match(script, /rollback;\s*$/i);
  }
});
probar("funcional cubre ciclo, retries, conflictos e inmutabilidad", () => {
  for (const marca of ["CREACION_VALIDA", "CORRECCION_VALIDA", "ANULACION_VALIDA", "RETRY_ANTIGUO", "RETRY_CORRECCION", "RETRY_ANULACION", "OPERATION_ID_CONFLICTO", "OPERATION_ID_OTRO_EVENTO", "OPERATION_ID_OTRO_TIPO", "REVISION_CONFLICTO", "REVISION_HISTORICA_INMUTABLE", "COBERTURA_CONTRADICTORIA", "AUTORIZACION_TURNO_HISTORICO_NO_DETECTADA", "AUTORIZACION_TURNO_NUEVO_NO_DETECTADA", "PERFIL_INACTIVO_NO_RECHAZADO", "PERFIL_INEXISTENTE_NO_RECHAZADO", "COBERTURA_DIRECTA", "COBERTURA_INDIRECTA", "COBERTURA_REFUERZO", "SIN_COBERTURA", "COBERTURA_DESCONOCIDA", "COBERTURA_HISTORICA_AL_ROMPER_VINCULO", "TURNO_DESTINO_OPCIONAL", "EVENTOS_PERSONA_INDEPENDIENTES", "CODIGO_CANONICO_NO_RECHAZADO"]) assert.match(funcional, new RegExp(marca));
});
probar("seguridad prueba roles efectivos y privilegios", () => {
  for (const marca of ["ANON_SIN_LECTURA", "AUTH_SIN_LECTURA", "AUTH_SIN_ESCRITURA", "AUTH_SIN_EXECUTE_INTERNO", "SERVICE_ROLE_SIN_ACCESO_CONCEDIDO", "IDENTIDAD_NULA_NO_RECHAZADA", "RLS_HABILITADA", "SIN_POLICIES"]) assert.match(seguridad, new RegExp(marca));
});
probar("no hay consumidores productivos ni cambios de otros dominios", () => {
  const consumidores = fs.readFileSync("src/utils/eventosHistoricosNoDisponibles.js", "utf8");
  assert.doesNotMatch(sql, /(insert into|update|delete from|alter table)\s+public\.(estado_por_turno_mes|novedades_personal|certificaciones|asistencia)/i);
  assert.ok(consumidores.length > 0);
});

console.log(`41E2B persistencia historica: ${total}/${total} comprobaciones estructurales OK.`);
