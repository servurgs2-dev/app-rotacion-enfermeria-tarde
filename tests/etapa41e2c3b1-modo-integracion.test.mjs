import assert from "node:assert/strict";
import fs from "node:fs";
import {
  crearServicioHistorialNoDisponibles,
  interpretarErrorConsultaModoNoDisponibles,
  interpretarModoIntegracionNoDisponibles
} from "../src/services/historialNoDisponibles.js";

const ruta = "supabase/migrations/20261225120000_consultar_modo_integracion_no_disponibles.sql";
const sql = fs.readFileSync(ruta, "utf8");
let total = 0;
const probar = async (nombre, prueba) => {
  await prueba();
  total += 1;
  console.log(`OK ${total} ${nombre}`);
};

await probar("la migración es nueva, atómica y no modifica la publicada", () => {
  assert.match(sql, /^begin;/i);
  assert.match(sql, /commit;\s*$/i);
  assert.match(sql, /create or replace function public\.consultar_modo_integracion_no_disponibles\(\)/i);
  assert.doesNotMatch(sql, /create table|alter table|insert into|update\s+private\.configuracion|delete from/i);
});

await probar("la RPC devuelve exclusivamente el modo como text", () => {
  assert.match(sql, /returns text/i);
  assert.match(sql, /v_modo not in \('inactiva', 'activa', 'pausada'\)/i);
  assert.match(sql, /return v_modo/i);
});

await probar("valida auth uid y perfil institucional activo", () => {
  assert.match(sql, /v_actor_id := \(select auth\.uid\(\)\)/i);
  assert.match(sql, /IDENTIDAD_AUTENTICADA_REQUERIDA/);
  assert.match(sql, /from public\.perfiles_usuario p[\s\S]*p\.user_id = v_actor_id[\s\S]*p\.activo/i);
  assert.match(sql, /PERFIL_ACTIVO_REQUERIDO/);
});

await probar("SECURITY DEFINER está endurecida y reutiliza la autoridad privada", () => {
  assert.match(sql, /security definer[\s\S]*set search_path = ''/i);
  assert.match(sql, /private\.modo_integracion_no_disponibles\(\)/i);
  assert.doesNotMatch(sql, /security invoker/i);
});

await probar("sólo authenticated recibe EXECUTE", () => {
  assert.match(sql, /revoke all on function public\.consultar_modo_integracion_no_disponibles\(\)[\s\S]*from public, anon, authenticated, service_role/i);
  assert.match(sql, /grant execute on function public\.consultar_modo_integracion_no_disponibles\(\)[\s\S]*to authenticated/i);
  assert.doesNotMatch(sql, /grant execute[\s\S]*to (?:public|anon|service_role)/i);
});

for (const modo of ["inactiva", "activa", "pausada"]) {
  await probar(`interpreta el modo ${modo} confirmado por servidor`, () => {
    assert.deepEqual(interpretarModoIntegracionNoDisponibles(modo), {
      estado: "confirmado", modo, causa: null
    });
  });
}

await probar("una respuesta inválida queda desconocida, nunca inactiva", () => {
  assert.deepEqual(interpretarModoIntegracionNoDisponibles({ modo: "inactiva" }), {
    estado: "desconocido", modo: null, causa: "respuesta_invalida"
  });
});

await probar("distingue infraestructura ausente", () => {
  assert.deepEqual(
    interpretarErrorConsultaModoNoDisponibles({ code: "PGRST202" }),
    { estado: "infraestructura_no_instalada", modo: null, causa: "PGRST202" }
  );
});

await probar("distingue usuario no autorizado", () => {
  const resultado = interpretarErrorConsultaModoNoDisponibles({
    code: "42501", message: "PERFIL_ACTIVO_REQUERIDO"
  });
  assert.equal(resultado.estado, "no_autorizado");
  assert.equal(resultado.modo, null);
});

await probar("red y schema cache no se convierten en modo inactivo", () => {
  for (const error of [
    { code: "57014", message: "timeout" },
    { code: "PGRST204", message: "schema cache" },
    { message: "Failed to fetch" }
  ]) {
    const resultado = interpretarErrorConsultaModoNoDisponibles(error);
    assert.equal(resultado.estado, "desconocido");
    assert.equal(resultado.modo, null);
    assert.equal(resultado.causa, "error_tecnico");
  }
});

await probar("el servicio invoca sólo la RPC de lectura sin parámetros", async () => {
  const llamadas = [];
  const servicio = crearServicioHistorialNoDisponibles({
    rpc: async (...argumentos) => {
      llamadas.push(argumentos);
      return { data: "activa", error: null };
    }
  });
  assert.deepEqual(await servicio.consultarModo(), {
    estado: "confirmado", modo: "activa", causa: null
  });
  assert.deepEqual(llamadas, [["consultar_modo_integracion_no_disponibles"]]);
});

await probar("la consulta informativa no llama al guardado mensual como fallback", async () => {
  let llamadas = 0;
  const servicio = crearServicioHistorialNoDisponibles({
    rpc: async () => {
      llamadas += 1;
      return { data: null, error: { code: "PGRST202" } };
    }
  });
  const resultado = await servicio.consultarModo();
  assert.equal(resultado.estado, "infraestructura_no_instalada");
  assert.equal(llamadas, 1);
});

console.log(`${total} comprobaciones 41E2C3B1 aprobadas.`);
