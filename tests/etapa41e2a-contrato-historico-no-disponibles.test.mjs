import assert from "node:assert/strict";
import {
  anularEventoHistoricoNoDisponible,
  buscarRevisionPorOperacion,
  clasificarCoberturaHistorica,
  compararDtoHistorial,
  crearEventoHistoricoNoDisponible,
  crearRevisionEventoHistoricoNoDisponible,
  ESTADOS_EVENTO_NO_DISPONIBLE,
  motivoGeneraEventoHistoricoNoDisponible,
  obtenerClaveDeduplicacionSemantica,
  obtenerPoliticaMotivoHistoricoNoDisponible,
  proyectarAuditoriaEventos,
  proyectarEventoHistoricoADto,
  proyectarEstadoActualEventos,
  TIPOS_COBERTURA_HISTORICA
} from "../src/utils/eventosHistoricosNoDisponibles.js";
import { MOTIVOS_NO_DISPONIBLE } from "../src/utils/noDisponiblesMotivos.js";

let aprobadas = 0;
const probar = (nombre, prueba) => {
  prueba();
  aprobadas += 1;
  console.log(`✓ ${aprobadas} ${nombre}`);
};

const ahora1 = () => "2026-10-25T15:00:00.000Z";
const ahora2 = () => "2026-10-25T16:00:00.000Z";
const base = (cambios = {}) => ({
  eventId: "evt-1",
  operationId: "op-1",
  fecha: "2026-10-25",
  turno: "tarde",
  categoria: "enfermero",
  personaId: "persona-1",
  personaNombreSnapshot: "Ana Díaz",
  motivo: MOTIVOS_NO_DISPONIBLE.FALTA_SIN_AVISO,
  sectorId: "rea_1",
  sectorNombreSnapshot: "REA 1",
  createdBy: "usuario-1",
  createdByNombreSnapshot: "Supervisión",
  ...cambios
});
const crear = (cambios = {}) => crearEventoHistoricoNoDisponible(base(cambios), { ahora: ahora1 });

probar("evento nuevo conserva identidad, revisión y snapshots", () => {
  const { evento, error } = crear();
  assert.equal(error, "");
  assert.equal(evento.eventId, "evt-1");
  assert.equal(evento.revision, 1);
  assert.equal(evento.estado, ESTADOS_EVENTO_NO_DISPONIBLE.VIGENTE);
  assert.equal(evento.fecha, "2026-10-25");
  assert.equal(evento.turno, "tarde");
  assert.equal(evento.categoria, "enfermero");
  assert.equal(evento.personaNombreSnapshot, "Ana Díaz");
  assert.equal(evento.sectorNombreSnapshot, "REA 1");
  assert.equal(evento.createdBy, "usuario-1");
});

probar("corrección conserva eventId, incrementa revisión y no muta anterior", () => {
  const anterior = crear().evento;
  const copia = structuredClone(anterior);
  const { evento, error } = crearRevisionEventoHistoricoNoDisponible({
    eventoActual: anterior,
    cambios: { motivo: MOTIVOS_NO_DISPONIBLE.DONACION_SANGRE },
    revisionEsperada: 1,
    operationId: "op-2",
    updatedBy: "usuario-2"
  }, { ahora: ahora2 });
  assert.equal(error, "");
  assert.equal(evento.eventId, anterior.eventId);
  assert.equal(evento.revision, 2);
  assert.equal(evento.motivo, MOTIVOS_NO_DISPONIBLE.DONACION_SANGRE);
  assert.equal(evento.motivoEtiquetaSnapshot, "Donación de sangre");
  assert.deepEqual(anterior, copia);
});

probar("anulación crea revisión terminal sin borrar datos", () => {
  const anterior = crear().evento;
  const copia = structuredClone(anterior);
  const { evento, error } = anularEventoHistoricoNoDisponible({
    eventoActual: anterior,
    revisionEsperada: 1,
    operationId: "op-anular",
    anuladoBy: "usuario-2",
    motivoAnulacion: "Carga equivocada"
  }, { ahora: ahora2 });
  assert.equal(error, "");
  assert.equal(evento.eventId, anterior.eventId);
  assert.equal(evento.revision, 2);
  assert.equal(evento.estado, ESTADOS_EVENTO_NO_DISPONIBLE.ANULADO);
  assert.equal(evento.personaId, anterior.personaId);
  assert.equal(evento.motivoAnulacion, "Carga equivocada");
  assert.deepEqual(anterior, copia);
});

probar("Otro motivo exige detalle y lo congela", () => {
  assert.match(crear({ motivo: MOTIVOS_NO_DISPONIBLE.OTRO }).error, /exige detalle/);
  assert.match(crear({ motivo: MOTIVOS_NO_DISPONIBLE.OTRO, detalle: "   " }).error, /exige detalle/);
  const detalle = crear({ motivo: MOTIVOS_NO_DISPONIBLE.OTRO, detalle: "Trámite personal" }).evento.detalle;
  assert.equal(detalle, "Trámite personal");
});

probar("Certificación, paro moderno y AUSENTE no crean este evento", () => {
  assert.equal(motivoGeneraEventoHistoricoNoDisponible(MOTIVOS_NO_DISPONIBLE.CERTIFICACION_DIA), false);
  assert.equal(motivoGeneraEventoHistoricoNoDisponible(MOTIVOS_NO_DISPONIBLE.ADHESION_PARO), false);
  assert.equal(motivoGeneraEventoHistoricoNoDisponible("ausente"), false);
  assert.match(crear({ motivo: MOTIVOS_NO_DISPONIBLE.CERTIFICACION_DIA }).error, /otro dominio/);
});

probar("motivos legacy son sólo lectura/backfill y nunca alta ordinaria", () => {
  for (const motivo of [MOTIVOS_NO_DISPONIBLE.FALTA_CON_AVISO, MOTIVOS_NO_DISPONIBLE.SUPERVISION_OTRO_TURNO]) {
    assert.equal(obtenerPoliticaMotivoHistoricoNoDisponible(motivo).nuevaAlta, false);
    assert.equal(motivoGeneraEventoHistoricoNoDisponible(motivo), false);
    assert.equal(motivoGeneraEventoHistoricoNoDisponible(motivo, { permitirLegacy: true }), true);
  }
  assert.equal(obtenerPoliticaMotivoHistoricoNoDisponible(MOTIVOS_NO_DISPONIBLE.ADHESION_PARO).backfill, "no_automatico");
});

probar("catálogo histórico incluye exactamente las causas operativas previstas", () => {
  for (const motivo of [
    MOTIVOS_NO_DISPONIBLE.FALTA_SIN_AVISO,
    MOTIVOS_NO_DISPONIBLE.SUPERVISION_AUTORIZO_INASISTENCIA,
    MOTIVOS_NO_DISPONIBLE.SUPERVISION_SOLICITO_OTRO_TURNO,
    MOTIVOS_NO_DISPONIBLE.DONACION_SANGRE,
    MOTIVOS_NO_DISPONIBLE.PAP,
    MOTIVOS_NO_DISPONIBLE.MAMOGRAFIA,
    MOTIVOS_NO_DISPONIBLE.LIBRE_FERIADO,
    MOTIVOS_NO_DISPONIBLE.OTRO,
    MOTIVOS_NO_DISPONIBLE.CAMBIO_OTRO_TURNO
  ]) {
    assert.equal(motivoGeneraEventoHistoricoNoDisponible(motivo), true, motivo);
  }
});

probar("cobertura directa requiere vínculo explícito y sector coincidente", () => {
  const resultado = clasificarCoberturaHistorica({
    tipoExtra: "cobertura",
    personaCoberturaId: "santiago",
    personaCubiertaId: "ana",
    sectorCubiertoId: "rea_1",
    sectorOperativoCoberturaId: "rea_1",
    modalidadOperativa: "directa"
  });
  assert.equal(resultado.tipoCobertura, TIPOS_COBERTURA_HISTORICA.DIRECTA);
  assert.equal(resultado.vinculoExplicito, true);
});

probar("cobertura indirecta sólo se afirma mediante clasificación explícita", () => {
  const resultado = clasificarCoberturaHistorica({
    tipoExtra: "cobertura",
    personaCoberturaId: "santiago",
    personaCubiertaId: "ana",
    sectorCubiertoId: "rea_1",
    sectorOperativoCoberturaId: "sillon_1",
    modalidadOperativa: "indirecta"
  });
  assert.equal(resultado.tipoCobertura, TIPOS_COBERTURA_HISTORICA.INDIRECTA);
});

probar("vínculo sin evidencia operativa queda desconocido, no indirecto inferido", () => {
  const resultado = clasificarCoberturaHistorica({
    tipoExtra: "cobertura",
    personaCoberturaId: "santiago",
    personaCubiertaId: "ana",
    sectorCubiertoId: "rea_1",
    sectorOperativoCoberturaId: "sillon_1"
  });
  assert.equal(resultado.tipoCobertura, TIPOS_COBERTURA_HISTORICA.DESCONOCIDA);
});

probar("ni siquiera sectores coincidentes sustituyen la evidencia operativa explícita", () => {
  const resultado = clasificarCoberturaHistorica({
    tipoExtra: "cobertura",
    personaCoberturaId: "santiago",
    personaCubiertaId: "ana",
    sectorCubiertoId: "rea_1",
    sectorOperativoCoberturaId: "rea_1"
  });
  assert.equal(resultado.tipoCobertura, TIPOS_COBERTURA_HISTORICA.DESCONOCIDA);
});

probar("Extra de refuerzo no atribuye persona cubierta", () => {
  const { evento } = crear({
    tipoExtra: "refuerzo"
  });
  assert.equal(evento.tipoCobertura, TIPOS_COBERTURA_HISTORICA.REFUERZO);
  assert.equal(evento.personaCoberturaId, "");
  assert.equal(evento.personaCubiertaId, "");
});

probar("Cambio con otro turno conserva origen, destino y vínculo", () => {
  const { evento, error } = crear({
    motivo: MOTIVOS_NO_DISPONIBLE.CAMBIO_OTRO_TURNO,
    turnoOrigen: "tarde",
    turnoDestino: "noche",
    tipoExtra: "cobertura",
    personaCoberturaId: "persona-2",
    personaCoberturaNombreSnapshot: "Santiago Aramburu",
    personaCubiertaId: "persona-1",
    personaCubiertaNombreSnapshot: "Ana Díaz",
    modalidadOperativa: "indirecta"
  });
  assert.equal(error, "");
  assert.equal(evento.turnoOrigen, "tarde");
  assert.equal(evento.turnoDestino, "noche");
  assert.equal(evento.tipoCobertura, TIPOS_COBERTURA_HISTORICA.INDIRECTA);
});

probar("Supervisión solicitó otro turno conserva destino sin exigir cobertura", () => {
  const { evento, error } = crear({
    motivo: MOTIVOS_NO_DISPONIBLE.SUPERVISION_SOLICITO_OTRO_TURNO,
    turnoDestino: "noche",
    modalidadOperativa: "sin_cobertura"
  });
  assert.equal(error, "");
  assert.equal(evento.turnoDestino, "noche");
  assert.equal(evento.tipoCobertura, TIPOS_COBERTURA_HISTORICA.SIN_COBERTURA);
});

probar("retry de corrección equivalente devuelve su revisión original", () => {
  const anterior = crear().evento;
  const comando = {
    eventoActual: anterior,
    cambios: { detalle: "retry" },
    revisionEsperada: 1,
    operationId: "op-2",
    updatedBy: "usuario-2"
  };
  const existente = crearRevisionEventoHistoricoNoDisponible(comando, { ahora: ahora2 }).evento;
  const resultado = crearRevisionEventoHistoricoNoDisponible({
    ...comando,
    revisiones: [anterior, existente]
  }, { ahora: () => "2026-10-25T18:00:00.000Z" });
  assert.equal(resultado.idempotente, true);
  assert.equal(resultado.evento, existente);
  assert.equal(buscarRevisionPorOperacion([anterior, existente], "op-2"), existente);
});

probar("optimistic locking rechaza una revisión obsoleta", () => {
  const resultado = crearRevisionEventoHistoricoNoDisponible({
    eventoActual: { ...crear().evento, revision: 2 },
    cambios: { detalle: "tardío" },
    revisionEsperada: 1,
    operationId: "op-tardia",
    updatedBy: "usuario-2"
  });
  assert.equal(resultado.conflicto, true);
  assert.match(resultado.error, /Conflicto/);
});

probar("alta repetida con igual operationId y datos es idempotente", () => {
  const original = crear().evento;
  const retry = crearEventoHistoricoNoDisponible(base(), {
    ahora: ahora2,
    revisiones: [original]
  });
  assert.equal(retry.idempotente, true);
  assert.equal(retry.evento, original);
});

probar("operationId repetido con datos diferentes genera conflicto", () => {
  const original = crear().evento;
  const retry = crearEventoHistoricoNoDisponible(base({ detalle: "otro dato" }), {
    ahora: ahora2,
    revisiones: [original]
  });
  assert.equal(retry.conflicto, true);
  assert.equal(retry.evento, null);
});

probar("operationId no puede reutilizarse para otro evento u operación", () => {
  const original = crear().evento;
  const otroEvento = crearEventoHistoricoNoDisponible(base({ eventId: "evt-2" }), {
    revisiones: [original]
  });
  assert.equal(otroEvento.conflicto, true);
  const otraOperacion = anularEventoHistoricoNoDisponible({
    eventoActual: original,
    revisionEsperada: 1,
    operationId: "op-1",
    anuladoBy: "usuario-2",
    revisiones: [original]
  });
  assert.equal(otraOperacion.conflicto, true);
});

probar("retry de corrección encuentra la revisión original aunque haya posteriores", () => {
  const r1 = crear().evento;
  const comando = {
    eventoActual: r1,
    cambios: { detalle: "primera corrección" },
    revisionEsperada: 1,
    operationId: "op-2",
    updatedBy: "usuario-2"
  };
  const r2 = crearRevisionEventoHistoricoNoDisponible(comando, { ahora: ahora2 }).evento;
  const r3 = crearRevisionEventoHistoricoNoDisponible({
    eventoActual: r2,
    cambios: { detalle: "segunda corrección" },
    revisionEsperada: 2,
    operationId: "op-3",
    updatedBy: "usuario-3"
  }).evento;
  const retry = crearRevisionEventoHistoricoNoDisponible({
    ...comando,
    eventoActual: r3,
    revisiones: [r1, r2, r3]
  });
  assert.equal(retry.idempotente, true);
  assert.equal(retry.evento, r2);
});

probar("evento anulado no se corrige ni se reactiva", () => {
  const r1 = crear().evento;
  const anulado = anularEventoHistoricoNoDisponible({
    eventoActual: r1,
    revisionEsperada: 1,
    operationId: "op-anular",
    anuladoBy: "usuario-2"
  }).evento;
  const correccion = crearRevisionEventoHistoricoNoDisponible({
    eventoActual: anulado,
    cambios: { detalle: "reactivar" },
    revisionEsperada: 2,
    operationId: "op-reactivar",
    updatedBy: "usuario-2"
  });
  assert.match(correccion.error, /vigente/);
  assert.equal(correccion.evento, null);
});

probar("segunda anulación sólo es retry si coincide la operación", () => {
  const r1 = crear().evento;
  const comando = {
    eventoActual: r1,
    revisionEsperada: 1,
    operationId: "op-anular",
    anuladoBy: "usuario-2",
    motivoAnulacion: "Duplicado"
  };
  const r2 = anularEventoHistoricoNoDisponible(comando, { ahora: ahora2 }).evento;
  const retry = anularEventoHistoricoNoDisponible({
    ...comando,
    eventoActual: r2,
    revisiones: [r1, r2]
  });
  assert.equal(retry.idempotente, true);
  assert.equal(retry.evento, r2);
  const distinta = anularEventoHistoricoNoDisponible({
    ...comando,
    eventoActual: r2,
    motivoAnulacion: "Otro motivo",
    revisiones: [r1, r2]
  });
  assert.equal(distinta.conflicto, true);
});

probar("corrección no altera identidad, creación ni revisión anterior", () => {
  const r1 = crear().evento;
  const copia = structuredClone(r1);
  const r2 = crearRevisionEventoHistoricoNoDisponible({
    eventoActual: r1,
    cambios: {
      eventId: "otro-evento",
      createdAt: "2099-01-01T00:00:00.000Z",
      createdBy: "otro-autor",
      personaNombreSnapshot: "Nombre corregido"
    },
    revisionEsperada: 1,
    operationId: "op-2",
    updatedBy: "usuario-2"
  }).evento;
  assert.equal(r2.eventId, r1.eventId);
  assert.equal(r2.createdAt, r1.createdAt);
  assert.equal(r2.createdBy, r1.createdBy);
  assert.deepEqual(r1, copia);
  assert.equal(r2.personaNombreSnapshot, "Nombre corregido");
});

probar("cobertura contradictoria se rechaza y ausencia de evidencia queda desconocida", () => {
  assert.match(crear({
    tipoExtra: "refuerzo",
    personaCoberturaId: "extra-1",
    personaCubiertaId: "persona-1"
  }).error, /refuerzo/);
  assert.match(crear({
    tipoExtra: "cobertura",
    personaCoberturaId: "extra-1",
    modalidadOperativa: "directa"
  }).error, /ambas identidades/);
  assert.match(crear({
    personaCoberturaId: "extra-1",
    personaCubiertaId: "persona-1"
  }).error, /tipoExtra cobertura/);
  assert.equal(crear().evento.tipoCobertura, TIPOS_COBERTURA_HISTORICA.DESCONOCIDA);
  assert.equal(
    crear({ modalidadOperativa: "sin_cobertura" }).evento.tipoCobertura,
    TIPOS_COBERTURA_HISTORICA.SIN_COBERTURA
  );
});

probar("convertir cobertura vinculada a refuerzo conserva la revisión histórica", () => {
  const r1 = crear({
    tipoExtra: "cobertura",
    personaCoberturaId: "extra-1",
    personaCoberturaNombreSnapshot: "Santiago",
    personaCubiertaId: "persona-1",
    personaCubiertaNombreSnapshot: "Ana",
    modalidadOperativa: "indirecta"
  }).evento;
  const copia = structuredClone(r1);
  const r2 = crearRevisionEventoHistoricoNoDisponible({
    eventoActual: r1,
    cambios: {
      tipoExtra: "refuerzo",
      modalidadOperativa: "",
      personaCoberturaId: "",
      personaCoberturaNombreSnapshot: "",
      personaCubiertaId: "",
      personaCubiertaNombreSnapshot: ""
    },
    revisionEsperada: 1,
    operationId: "op-refuerzo",
    updatedBy: "usuario-2"
  }).evento;
  assert.equal(r2.tipoCobertura, TIPOS_COBERTURA_HISTORICA.REFUERZO);
  assert.equal(r2.personaCoberturaId, "");
  assert.deepEqual(r1, copia);
  assert.equal(r1.personaCoberturaId, "extra-1");
});

probar("DTO unificado conserva snapshots y cobertura estructurada", () => {
  const evento = crear({
    tipoExtra: "cobertura",
    personaCoberturaId: "persona-2",
    personaCoberturaNombreSnapshot: "Santiago Aramburu",
    personaCubiertaId: "persona-1",
    personaCubiertaNombreSnapshot: "Ana Díaz",
    sectorCubiertoId: "rea_1",
    sectorCubiertoNombreSnapshot: "REA 1",
    modalidadOperativa: "indirecta"
  }).evento;
  const dto = proyectarEventoHistoricoADto(evento);
  assert.equal(dto.tipo, "no_disponible");
  assert.equal(dto.persona.nombre, "Ana Díaz");
  assert.equal(dto.cobertura.persona.nombre, "Santiago Aramburu");
  assert.equal(dto.cobertura.tipo, "indirecta");
});

probar("deduplicación usa autoridad e ID, nunca texto visible", () => {
  assert.equal(
    obtenerClaveDeduplicacionSemantica({ tipo: "no_disponible", eventId: "evt-1", motivo: "texto A" }),
    obtenerClaveDeduplicacionSemantica({ tipo: "no_disponible", eventId: "evt-1", motivo: "texto B" })
  );
  assert.notEqual(
    obtenerClaveDeduplicacionSemantica({ tipo: "certificacion", id: "cert-1" }),
    obtenerClaveDeduplicacionSemantica({ tipo: "no_disponible", eventId: "evt-1" })
  );
  assert.notEqual(
    obtenerClaveDeduplicacionSemantica({ tipo: "no_disponible", eventId: "evt-1", personaId: "persona-1" }),
    obtenerClaveDeduplicacionSemantica({ tipo: "no_disponible", eventId: "evt-2", personaId: "persona-1" })
  );
});

probar("estado actual deduplica revisiones y auditoría conserva todas", () => {
  const r1 = crear().evento;
  const r2 = crearRevisionEventoHistoricoNoDisponible({
    eventoActual: r1,
    cambios: { detalle: "corregido" },
    revisionEsperada: 1,
    operationId: "op-2",
    updatedBy: "usuario-2"
  }).evento;
  const estado = proyectarEstadoActualEventos([r1, r2]);
  const auditoria = proyectarAuditoriaEventos([r2, r1]);
  assert.equal(estado.length, 1);
  assert.equal(estado[0].revision, 2);
  assert.deepEqual(auditoria.map((item) => item.revision), [1, 2]);
});

probar("ordenamiento es fecha, turno, categoría y persona", () => {
  const lista = [
    { id: "evt-3", fecha: "2026-10-26", turno: "tarde", categoria: "enfermero", persona: { nombre: "Ana" } },
    { id: "evt-2", fecha: "2026-10-25", turno: "tarde", categoria: "enfermero", persona: { nombre: "Berta" } },
    { id: "evt-1", fecha: "2026-10-25", turno: "tarde", categoria: "enfermero", persona: { nombre: "Ana" } },
    { id: "evt-0", fecha: "2026-10-25", turno: "tarde", categoria: "enfermero", persona: { nombre: "Ana" } }
  ].sort(compararDtoHistorial);
  assert.deepEqual(lista.map((item) => item.id), ["evt-0", "evt-1", "evt-2", "evt-3"]);
});

console.log(`\n${aprobadas} comprobaciones del contrato histórico No Disponible aprobadas.`);
