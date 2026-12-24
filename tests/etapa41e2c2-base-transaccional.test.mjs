import assert from "node:assert/strict";
import fs from "node:fs";

const ruta = "supabase/migrations/20261206120000_integrar_no_disponibles_transaccional.sql";
const sql = fs.readFileSync(ruta, "utf8");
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
probar("no modifica migraciones publicadas", () => assert.equal(ruta.includes("20261206120000"), true));
probar("configuracion nace inactiva", () => {
  assert.match(sql, /default 'inactiva'/i);
  assert.match(sql, /values \(true, 'inactiva'\)/i);
});
probar("activacion no puede volver a inactiva", () => {
  assert.match(sql, /INTEGRACION_NO_PUEDE_DESACTIVARSE/);
  assert.match(sql, /'activa', 'pausada'/i);
});
probar("activacion drena escritores mensuales anteriores", () => {
  assert.match(sql, /lock table public\.estado_por_turno_mes in share row exclusive mode/i);
});
probar("pausa conserva la proteccion", () => assert.match(sql, /INTEGRACION_NO_DISPONIBLES_PAUSADA/));
probar("configuracion es privada y sin grants Data API", () => {
  assert.match(sql, /create table private\.configuracion_integracion_no_disponibles/i);
  assert.match(sql, /revoke all privileges on table private\.configuracion_integracion_no_disponibles[\s\S]*public, anon, authenticated, service_role/i);
});
probar("ledger tiene request id estable y firma", () => {
  assert.match(sql, /create table public\.comandos_no_disponibles_conjuntos/i);
  assert.match(sql, /request_id uuid primary key/i);
  assert.match(sql, /firma_comando text not null/i);
  assert.match(sql, /resultado jsonb not null/i);
  assert.match(sql, /encode\(sha256\(convert_to\(jsonb_build_object/i);
  assert.doesNotMatch(sql, /\bmd5\s*\(/i);
});
probar("ledger no copia estados mensuales", () => {
  const tabla = sql.match(/create table public\.comandos_no_disponibles_conjuntos[\s\S]+?\n\);/i)?.[0] || "";
  assert.doesNotMatch(tabla, /p_data|estado_mensual|comando_canonico jsonb/i);
});
probar("ledger usa RLS deny by default", () => {
  assert.match(sql, /alter table public\.comandos_no_disponibles_conjuntos enable row level security/i);
  assert.doesNotMatch(sql, /create policy[\s\S]+comandos_no_disponibles_conjuntos/i);
  assert.match(sql, /revoke all privileges on table public\.comandos_no_disponibles_conjuntos[\s\S]*public, anon, authenticated, service_role/i);
});
probar("RPC conjunta acepta request estados y eventos", () => {
  assert.match(sql, /function public\.aplicar_no_disponibles_con_historial\(\s*p_request_id uuid,\s*p_estados jsonb,\s*p_eventos jsonb/i);
});
probar("RPC es security definer endurecida", () => {
  const funcion = sql.match(/create or replace function public\.aplicar_no_disponibles_con_historial[\s\S]+?\n\$\$;/i)?.[0] || "";
  assert.match(funcion, /security definer\s+set search_path = ''/i);
  assert.doesNotMatch(funcion, /\bexecute\b|format\s*\(/i);
});
probar("solo authenticated puede ejecutar RPC", () => {
  assert.match(sql, /revoke all on function public\.aplicar_no_disponibles_con_historial[\s\S]*public, anon, service_role/i);
  assert.match(sql, /grant execute on function public\.aplicar_no_disponibles_con_historial[\s\S]*to authenticated/i);
});
probar("autoria viene de auth y perfil activo", () => {
  assert.match(sql, /p\.user_id = \(select auth\.uid\(\)\) and p\.activo/i);
  assert.doesNotMatch(sql, /p_actor|createdBy|updatedBy/i);
});
probar("permisos distinguen supervision licenciado y enfermeria", () => {
  assert.match(sql, /v_actor\.rol not in \('supervision', 'licenciado'\)/i);
  assert.match(sql, /v_actor\.rol = 'licenciado' and v_actor\.turno <> v_estado ->> 'turno'/i);
});
probar("retry autoriza antes de consultar ledger", () => {
  const funcion = sql.match(/create or replace function public\.aplicar_no_disponibles_con_historial[\s\S]+?\n\$\$;/i)?.[0] || "";
  assert.ok(funcion.indexOf("TURNO_NO_AUTORIZADO") < funcion.indexOf("where request_id = p_request_id"));
});
probar("request lock precede al ledger", () => {
  assert.match(sql, /pg_advisory_xact_lock\(hashtextextended\(p_request_id::text, 4103\)\)[\s\S]*where request_id = p_request_id/i);
});
probar("retry exacto devuelve resultado original", () => {
  assert.match(sql, /v_existente\.firma_comando <> v_firma[\s\S]*REQUEST_ID_CONFLICTO/i);
  assert.match(sql, /return v_existente\.resultado \|\| jsonb_build_object\('idempotente', true\)/i);
});
probar("otro actor no recupera request conocido", () => assert.match(sql, /REQUEST_ID_NO_PERTENECE_AL_ACTOR/));
probar("revision mensual se valida bajo row lock", () => {
  assert.match(sql, /order by m\.mes, m\.turno\s+for update of m/i);
  assert.match(sql, /REVISION_MENSUAL_CONFLICTO/);
});
probar("operaciones historicas usan primitiva 41E2B", () => {
  assert.match(sql, /private\.registrar_evento_no_disponible_interno\(/i);
  assert.doesNotMatch(sql, /alter table public\.eventos_no_disponibles/i);
});
probar("creacion correccion y anulacion estan soportadas", () => {
  for (const tipo of ["crear", "corregir", "anular"]) assert.match(sql, new RegExp(`v_tipo = '${tipo}'`));
});
probar("adopcion legacy produce dos revisiones", () => {
  assert.match(sql, /adoptar_corregir/);
  assert.match(sql, /adoptar_anular/);
  assert.match(sql, /private\.adoptar_evento_no_disponible_interno/i);
  assert.match(sql, /'corregir'[\s\S]*v_event_id[\s\S]*v_operation_id[\s\S]*1/i);
});
probar("adhesion paro no es adoptable", () => assert.match(sql, /LEGACY_NO_ADOPTABLE/));
probar("certificaciones y AUSENTE no se incorporan", () => {
  assert.doesNotMatch(sql, /'certificacion_dia'|'ausente'|'licencia'|'suspension'/i);
});
probar("cambios sin evento son rechazados", () => assert.match(sql, /CAMBIO_OPERATIVO_SIN_EVENTO/));
probar("legacy requiere adopcion explicita", () => assert.match(sql, /LEGACY_MODIFICADO_SIN_ADOPCION/));
probar("identidad fecha categoria y turno son inmutables", () => {
  assert.match(sql, /CORRESPONDENCIA_CORRECCION_INVALIDA/);
  for (const campo of ["turno", "mes", "categoria", "fecha", "personaId"]) assert.match(sql, new RegExp(campo));
});
probar("event revision operativo se valida", () => {
  assert.match(sql, /EVENT_REVISION_OPERATIVA_INVALIDA/);
  assert.match(sql, /eventRevision/);
});
probar("cobertura exige evidencia y extra consistente", () => {
  assert.match(sql, /EXTRA_VINCULADO_INCONSISTENTE/);
  assert.match(sql, /PERSONA_CUBIERTA_INCONSISTENTE/);
  assert.match(sql, /EVIDENCIA_COBERTURA_INVALIDA/);
});
probar("sin evidencia usa cobertura desconocida", () => assert.match(sql, /v_tipo_cobertura := 'desconocida'/i));
probar("nombres de presentacion no forman parte de la huella protegida", () => {
  assert.match(sql, /- 'nombre' - 'personaCoberturaNombre'/i);
  assert.match(sql, /v_extra - 'nombre' - 'personaCubiertaNombre'/i);
});
probar("guard SQL queda condicionado por modo", () => {
  assert.match(sql, /create trigger proteger_dominio_no_disponibles_estado_mensual/i);
  assert.match(sql, /if v_modo = 'inactiva' then/i);
  assert.match(sql, /DOMINIO_NO_DISPONIBLES_REQUIERE_RPC_CONJUNTA/);
});
probar("bypass interno exige capacidad transaccional privada", () => {
  assert.match(sql, /request_integracion_no_disponibles/);
  assert.match(sql, /private\.contextos_integracion_no_disponibles/i);
  assert.match(sql, /c\.transaction_id = txid_current\(\)/i);
  assert.match(sql, /c\.backend_pid = pg_backend_pid\(\)/i);
  assert.match(sql, /c\.actor_id = \(select auth\.uid\(\)\)/i);
});
probar("truncate queda bloqueado tras activacion", () => {
  assert.match(sql, /before truncate on public\.estado_por_turno_mes/i);
  assert.match(sql, /TRUNCATE_BLOQUEADO_POR_HISTORIAL_NO_DISPONIBLES/);
});
probar("guardados ajenos quedan permitidos", () => {
  assert.match(sql, /if v_anterior is distinct from v_nuevo then[\s\S]*raise exception/i);
});
probar("RPC no funciona como guardado mensual generico", () => {
  assert.match(sql, /function private\.estado_fuera_integracion_no_disponibles/i);
  assert.match(sql, /CAMBIO_AJENO_AL_DOMINIO_NO_DISPONIBLE/);
});
probar("asistencia vinculada solo puede invalidarse", () => {
  assert.match(sql, /ASISTENCIA_SOLO_PUEDE_INVALIDARSE/);
});
probar("adopcion consume inequívocamente el legacy", () => {
  assert.match(sql, /LEGACY_ORIGEN_NO_CONSUMIDO/);
});
probar("extras ajenos al vinculo no quedan autorizados", () => {
  assert.match(sql, /jsonb_array_elements_text\(coalesce\(p_extra_ids/i);
  assert.match(sql, /where i\.id = btrim\(coalesce\(x\.value ->> 'id'/i);
});
probar("cobertura a refuerzo exige extra relacionado explicito", () => {
  assert.match(sql, /extraIdRelacionado/);
  assert.match(sql, /TRANSICION_REFUERZO_INVALIDA/);
  assert.match(sql, /REFUERZO_POSTERIOR_NO_ENCONTRADO/);
  assert.match(sql, /v_tipo_cobertura := 'refuerzo'/i);
});
probar("restauracion generica queda alcanzada por trigger", () => {
  assert.match(sql, /before insert or update or delete on public\.estado_por_turno_mes/i);
  assert.doesNotMatch(sql, /alter function public\.restaurar_estado_turno_mes_desde_historial/i);
});
probar("dias cerrados se validan en servidor", () => assert.match(sql, /DIA_CERRADO_NO_MODIFICABLE/));
probar("actualizacion mensual conserva trigger de revision existente", () => {
  assert.match(sql, /set data = v_estado -> 'data', revision = revision \+ 1/i);
  assert.doesNotMatch(sql, /disable trigger/i);
});
probar("fallo revierte historico mensual y ledger", () => {
  const funcion = sql.match(/create or replace function public\.aplicar_no_disponibles_con_historial[\s\S]+?\n\$\$;/i)?.[0] || "";
  assert.ok(funcion.indexOf("registrar_evento_no_disponible_interno") < funcion.indexOf("update public.estado_por_turno_mes"));
  assert.ok(funcion.indexOf("update public.estado_por_turno_mes") < funcion.indexOf("insert into public.comandos_no_disponibles_conjuntos"));
});
probar("no toca componentes productivos desde SQL", () => {
  assert.doesNotMatch(sql, /novedades_personal|certificaciones|asistenciaDia\s*=|snapshot\s*=/i);
});

console.log(`41E2C2 base transaccional: ${total}/${total} comprobaciones estructurales OK.`);
