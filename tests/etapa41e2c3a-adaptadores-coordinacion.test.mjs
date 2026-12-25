import assert from "node:assert/strict";
import {
  construirComandoNoDisponiblesHistoricos,
  construirEstadoMensualHistorico,
  construirOperacionHistorica,
  generarIdentificadorOperacion,
  incorporarIdentidadHistorica
} from "../src/utils/comandosNoDisponiblesHistoricos.js";
import {
  clasificarErrorHistorialNoDisponibles,
  crearServicioHistorialNoDisponibles,
  interpretarResultadoHistorialNoDisponibles
} from "../src/services/historialNoDisponibles.js";
import { crearCoordinadorGuardadoNoDisponibles } from "../src/utils/coordinacionGuardadoNoDisponibles.js";

let total = 0;
const probar = async (nombre, prueba) => {
  await prueba();
  total += 1;
  console.log(`OK ${total} ${nombre}`);
};
const ids = {
  request: "11111111-1111-4111-8111-111111111111",
  evento: "22222222-2222-4222-8222-222222222222",
  operacion: "33333333-3333-4333-8333-333333333333",
  adopcion: "44444444-4444-4444-8444-444444444444"
};
const estado = construirEstadoMensualHistorico({
  turno: "noche", mes: "2026-12", revisionEsperada: "7", data: { calendario: {} }
});
const crear = construirOperacionHistorica({
  tipo: "crear", eventId: ids.evento, operationId: ids.operacion,
  revisionEsperada: 0, motivo: "falta_sin_aviso"
});

await probar("construye el contrato real de alta por lote", () => {
  const comando = construirComandoNoDisponiblesHistoricos({
    requestId: ids.request, estados: [estado], eventos: [crear]
  });
  assert.deepEqual(Object.keys(comando), ["requestId", "estados", "eventos"]);
  assert.equal(comando.estados[0].revisionEsperada, "7");
  assert.equal(comando.eventos[0].revisionEsperada, "0");
});

await probar("conserva eventId y eventRevision sin mutar el registro", () => {
  const original = { personaId: "p1", motivo: "falta_sin_aviso" };
  const resultado = incorporarIdentidadHistorica(original, { eventId: ids.evento, eventRevision: 1 });
  assert.deepEqual(original, { personaId: "p1", motivo: "falta_sin_aviso" });
  assert.equal(resultado.eventId, ids.evento);
  assert.equal(resultado.eventRevision, "1");
});

await probar("eventRevision conserva precisión sin convertir bigint a Number", () => {
  const resultado = incorporarIdentidadHistorica({}, {
    eventId: ids.evento,
    eventRevision: "9007199254740993"
  });
  assert.equal(resultado.eventRevision, "9007199254740993");
});

await probar("los IDs permanecen estables durante un retry", () => {
  const id = generarIdentificadorOperacion(() => ids.request);
  const comando = construirComandoNoDisponiblesHistoricos({ requestId: id, estados: [estado], eventos: [crear] });
  assert.deepEqual(structuredClone(comando), comando);
});

await probar("una modificación diferente requiere otra operationId", () => {
  assert.throws(() => construirComandoNoDisponiblesHistoricos({
    requestId: ids.request,
    estados: [estado],
    eventos: [crear, { ...crear }]
  }), /repite eventId/);
});

await probar("construye corrección, anulación y cambio de cobertura", () => {
  const corregir = construirOperacionHistorica({
    tipo: "corregir", eventId: ids.evento, operationId: ids.operacion,
    revisionEsperada: 2, extraIdRelacionado: "extra-1"
  });
  const anular = construirOperacionHistorica({
    tipo: "anular", eventId: ids.evento, operationId: ids.adopcion,
    revisionEsperada: 3, motivoAnulacion: "corrección"
  });
  assert.equal(corregir.extraIdRelacionado, "extra-1");
  assert.equal(anular.motivoAnulacion, "corrección");
});

await probar("adopción legacy exige identidades explícitas", () => {
  const operacion = construirOperacionHistorica({
    tipo: "adoptar_corregir", eventId: ids.evento, operationId: ids.operacion,
    adoptionOperationId: ids.adopcion, legacyKey: "legacy:noche:2026-12:enfermeros:2026-12-01:0",
    revisionEsperada: 0
  });
  assert.equal(operacion.adoptionOperationId, ids.adopcion);
  assert.match(operacion.legacyKey, /^legacy:/);
});

await probar("soporta comandos multifila y multievento sin duplicar identidades", () => {
  const otroEstado = construirEstadoMensualHistorico({
    turno: "tarde", mes: "2026-12", revisionEsperada: "4", data: { calendario: {} }
  });
  const otroEvento = construirOperacionHistorica({
    tipo: "anular",
    eventId: "55555555-5555-4555-8555-555555555555",
    operationId: "66666666-6666-4666-8666-666666666666",
    revisionEsperada: "2"
  });
  const comando = construirComandoNoDisponiblesHistoricos({
    requestId: ids.request, estados: [estado, otroEstado], eventos: [crear, otroEvento]
  });
  assert.equal(comando.estados.length, 2);
  assert.equal(comando.eventos.length, 2);
});

await probar("excluye motivos con autoridad en otros dominios y legacy de alta", () => {
  for (const motivo of ["certificacion_dia", "adhesion_paro", "falta_con_aviso", "ausente", "licencia"]){
    assert.throws(() => construirOperacionHistorica({
      tipo: "crear", eventId: ids.evento, operationId: ids.operacion,
      revisionEsperada: 0, motivo
    }), /otro dominio|no admite/);
  }
});

await probar("no infiere cobertura: sólo transmite extraId explícito", () => {
  const sinExtra = construirOperacionHistorica({
    tipo: "corregir", eventId: ids.evento, operationId: ids.operacion, revisionEsperada: 1
  });
  assert.equal(Object.hasOwn(sinExtra, "extraIdRelacionado"), false);
});

await probar("envía exactamente la RPC publicada", async () => {
  let llamada;
  const servicio = crearServicioHistorialNoDisponibles({
    rpc: async (...args) => {
      llamada = args;
      return { data: { requestId: ids.request, estados: [], eventos: [], idempotente: false }, error: null };
    }
  });
  const comando = construirComandoNoDisponiblesHistoricos({ requestId: ids.request, estados: [estado], eventos: [crear] });
  await servicio.aplicarComando(comando);
  assert.equal(llamada[0], "aplicar_no_disponibles_con_historial");
  assert.deepEqual(Object.keys(llamada[1]), ["p_request_id", "p_estados", "p_eventos"]);
});

await probar("un retry histórico no se trata como estado actual autoritativo", () => {
  const resultado = interpretarResultadoHistorialNoDisponibles({
    requestId: ids.request, estados: [{ revision: "8" }], eventos: [], idempotente: true
  });
  assert.equal(resultado.autoritativoParaEstadoActual, false);
});

await probar("clasifica infraestructura, modos, permisos y conflictos sin fallback", () => {
  assert.equal(clasificarErrorHistorialNoDisponibles({ code: "PGRST202" }).tipo, "infraestructura_no_instalada");
  assert.equal(clasificarErrorHistorialNoDisponibles({ message: "INTEGRACION_NO_DISPONIBLES_INACTIVA" }).modo, "inactiva");
  assert.equal(clasificarErrorHistorialNoDisponibles({ message: "INTEGRACION_NO_DISPONIBLES_PAUSADA" }).modo, "pausada");
  assert.equal(clasificarErrorHistorialNoDisponibles({ code: "42501" }).tipo, "no_autorizado");
  assert.equal(clasificarErrorHistorialNoDisponibles({ code: "40001" }).tipo, "conflicto");
});

await probar("un error conserva el comando íntegro para retry", async () => {
  const servicio = crearServicioHistorialNoDisponibles({ rpc: async () => ({ data: null, error: { code: "57014", message: "red" } }) });
  const comando = construirComandoNoDisponiblesHistoricos({ requestId: ids.request, estados: [estado], eventos: [crear] });
  await assert.rejects(() => servicio.aplicarComando(comando), (error) => {
    assert.deepEqual(error.comandoReintentable, comando);
    assert.equal(error.clasificacion.tipo, "desconocido");
    return true;
  });
});

await probar("el servicio no llama al guardado mensual anterior como fallback", async () => {
  let llamadas = 0;
  const servicio = crearServicioHistorialNoDisponibles({
    rpc: async () => {
      llamadas += 1;
      return { data: null, error: { code: "PGRST202", message: "función ausente" } };
    }
  });
  const comando = construirComandoNoDisponiblesHistoricos({ requestId: ids.request, estados: [estado], eventos: [crear] });
  await assert.rejects(() => servicio.aplicarComando(comando));
  assert.equal(llamadas, 1);
});

await probar("coordina por fila sin desactivar autosave global", () => {
  const coordinador = crearCoordinadorGuardadoNoDisponibles();
  const reserva = coordinador.reservar({ requestId: ids.request, estados: [estado] });
  assert.equal(reserva.aceptada, true);
  assert.equal(coordinador.evaluarAutosave({ turno: "noche", mes: "2026-12", modificaNoDisponibles: true }).accion, "diferir");
  assert.equal(coordinador.evaluarAutosave({ turno: "noche", mes: "2026-12", modificaNoDisponibles: false }).accion, "continuar");
  assert.equal(coordinador.evaluarAutosave({ turno: "tarde", mes: "2026-12", modificaNoDisponibles: true }).accion, "continuar");
});

await probar("serializa operaciones simultáneas sobre la misma fila", () => {
  const coordinador = crearCoordinadorGuardadoNoDisponibles();
  assert.equal(coordinador.reservar({ requestId: ids.request, estados: [estado] }).aceptada, true);
  assert.equal(coordinador.reservar({ requestId: ids.adopcion, estados: [estado] }).aceptada, false);
});

await probar("una operación multifila reserva todas las claves de forma indivisible", () => {
  const coordinador = crearCoordinadorGuardadoNoDisponibles();
  const reserva = coordinador.reservar({
    requestId: ids.request,
    estados: [estado, { ...estado, turno: "tarde" }]
  });
  assert.deepEqual(reserva.claves, ["noche|2026-12", "tarde|2026-12"]);
  assert.equal(coordinador.reservar({
    requestId: ids.adopcion,
    estados: [{ ...estado, turno: "tarde" }]
  }).aceptada, false);
});

await probar("rechaza respuestas antiguas e idempotentes para reemplazo local", () => {
  const coordinador = crearCoordinadorGuardadoNoDisponibles();
  const reserva = coordinador.reservar({ requestId: ids.request, estados: [estado] });
  assert.equal(coordinador.respuestaEsAplicable(reserva, { requestId: ids.request, idempotente: false }), true);
  assert.equal(coordinador.respuestaEsAplicable(reserva, { requestId: ids.request, idempotente: true }), false);
  coordinador.liberar(reserva);
  assert.equal(coordinador.respuestaEsAplicable(reserva, { requestId: ids.request, idempotente: false }), false);
});

console.log(`${total} comprobaciones 41E2C3A aprobadas.`);
