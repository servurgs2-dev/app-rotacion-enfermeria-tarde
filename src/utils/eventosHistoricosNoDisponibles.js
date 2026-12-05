import {
  MOTIVOS_NO_DISPONIBLE,
  obtenerEtiquetaMotivoNoDisponible
} from "./noDisponiblesMotivos.js";

export const ESTADOS_EVENTO_NO_DISPONIBLE = Object.freeze({
  VIGENTE: "vigente",
  ANULADO: "anulado"
});

export const TIPOS_COBERTURA_HISTORICA = Object.freeze({
  DIRECTA: "directa",
  INDIRECTA: "indirecta",
  REFUERZO: "refuerzo",
  SIN_COBERTURA: "sin_cobertura",
  DESCONOCIDA: "desconocida"
});

export const POLITICA_MOTIVOS_HISTORICOS_NO_DISPONIBLE = Object.freeze({
  [MOTIVOS_NO_DISPONIBLE.FALTA_SIN_AVISO]: Object.freeze({ nuevaAlta: true, backfill: "confiable" }),
  [MOTIVOS_NO_DISPONIBLE.SUPERVISION_AUTORIZO_INASISTENCIA]: Object.freeze({ nuevaAlta: true, backfill: "confiable" }),
  [MOTIVOS_NO_DISPONIBLE.SUPERVISION_SOLICITO_OTRO_TURNO]: Object.freeze({ nuevaAlta: true, backfill: "confiable" }),
  [MOTIVOS_NO_DISPONIBLE.DONACION_SANGRE]: Object.freeze({ nuevaAlta: true, backfill: "confiable" }),
  [MOTIVOS_NO_DISPONIBLE.PAP]: Object.freeze({ nuevaAlta: true, backfill: "confiable" }),
  [MOTIVOS_NO_DISPONIBLE.MAMOGRAFIA]: Object.freeze({ nuevaAlta: true, backfill: "confiable" }),
  [MOTIVOS_NO_DISPONIBLE.LIBRE_FERIADO]: Object.freeze({ nuevaAlta: true, backfill: "confiable" }),
  [MOTIVOS_NO_DISPONIBLE.OTRO]: Object.freeze({ nuevaAlta: true, backfill: "confiable" }),
  [MOTIVOS_NO_DISPONIBLE.CAMBIO_OTRO_TURNO]: Object.freeze({ nuevaAlta: true, backfill: "confiable", interno: true }),
  [MOTIVOS_NO_DISPONIBLE.FALTA_CON_AVISO]: Object.freeze({ nuevaAlta: false, backfill: "parcial", legacy: true }),
  [MOTIVOS_NO_DISPONIBLE.SUPERVISION_OTRO_TURNO]: Object.freeze({ nuevaAlta: false, backfill: "parcial", legacy: true }),
  [MOTIVOS_NO_DISPONIBLE.ADHESION_PARO]: Object.freeze({ nuevaAlta: false, backfill: "no_automatico", legacy: true, autoridadExterna: "paro" }),
  [MOTIVOS_NO_DISPONIBLE.CERTIFICACION_DIA]: Object.freeze({ nuevaAlta: false, backfill: "no_automatico", autoridadExterna: "certificaciones" })
});

const TURNOS = new Set(["manana", "tarde", "vespertino", "noche"]);
const CATEGORIAS = new Set(["enfermero", "licenciado"]);
const texto = (valor) => String(valor ?? "").trim();
const fechaValida = (valor) => /^\d{4}-\d{2}-\d{2}$/.test(texto(valor));
const enteroPositivo = (valor) => Number.isInteger(valor) && valor > 0;

const serializarCanonico = (valor) => {
  if (Array.isArray(valor)) return `[${valor.map(serializarCanonico).join(",")}]`;
  if (valor && typeof valor === "object") {
    return `{${Object.keys(valor).sort().map(
      (clave) => `${JSON.stringify(clave)}:${serializarCanonico(valor[clave])}`
    ).join(",")}}`;
  }
  return JSON.stringify(valor ?? null);
};

export const crearFirmaOperacionHistorica = ({ tipoOperacion, eventId, payload } = {}) =>
  serializarCanonico({ tipoOperacion: texto(tipoOperacion), eventId: texto(eventId), payload });

export const obtenerPoliticaMotivoHistoricoNoDisponible = (motivo) =>
  POLITICA_MOTIVOS_HISTORICOS_NO_DISPONIBLE[motivo] || null;

export const motivoGeneraEventoHistoricoNoDisponible = (
  motivo,
  { permitirLegacy = false } = {}
) => {
  const politica = obtenerPoliticaMotivoHistoricoNoDisponible(motivo);
  if (!politica || politica.autoridadExterna) return false;
  return politica.nuevaAlta || (permitirLegacy && politica.legacy);
};

export const clasificarCoberturaHistorica = ({
  tipoExtra = "",
  personaCoberturaId = "",
  personaCubiertaId = "",
  modalidadOperativa = "",
  sectorCubiertoId = "",
  sectorCubiertoNombre = "",
  sectorOperativoCoberturaId = "",
  sectorOperativoCoberturaNombre = ""
} = {}) => {
  if (tipoExtra === "refuerzo") {
    return { tipoCobertura: TIPOS_COBERTURA_HISTORICA.REFUERZO, vinculoExplicito: false };
  }
  const vinculoExplicito = Boolean(texto(personaCoberturaId) && texto(personaCubiertaId));
  if (!vinculoExplicito && modalidadOperativa === TIPOS_COBERTURA_HISTORICA.SIN_COBERTURA) {
    return { tipoCobertura: TIPOS_COBERTURA_HISTORICA.SIN_COBERTURA, vinculoExplicito: false };
  }
  if (!vinculoExplicito) return {
    tipoCobertura: TIPOS_COBERTURA_HISTORICA.DESCONOCIDA,
    vinculoExplicito: false
  };
  if ([TIPOS_COBERTURA_HISTORICA.DIRECTA, TIPOS_COBERTURA_HISTORICA.INDIRECTA].includes(modalidadOperativa)) {
    return { tipoCobertura: modalidadOperativa, vinculoExplicito: true };
  }
  void sectorCubiertoId;
  void sectorCubiertoNombre;
  void sectorOperativoCoberturaId;
  void sectorOperativoCoberturaNombre;
  return { tipoCobertura: TIPOS_COBERTURA_HISTORICA.DESCONOCIDA, vinculoExplicito: true };
};

const validarCobertura = (datos = {}) => {
  const coberturaId = texto(datos.personaCoberturaId);
  const cubiertaId = texto(datos.personaCubiertaId);
  const hayVinculoParcial = Boolean(coberturaId) !== Boolean(cubiertaId);
  if (hayVinculoParcial) return "La cobertura vinculada exige ambas identidades.";
  const hayVinculo = Boolean(coberturaId && cubiertaId);
  const modalidad = texto(datos.modalidadOperativa);
  if (datos.tipoExtra === "refuerzo" && (hayVinculo || [
    TIPOS_COBERTURA_HISTORICA.DIRECTA,
    TIPOS_COBERTURA_HISTORICA.INDIRECTA
  ].includes(modalidad))) {
    return "Un Extra de refuerzo no puede atribuir una persona cubierta.";
  }
  if (datos.tipoExtra === "cobertura" && !hayVinculo) {
    return "Un Extra de cobertura exige un vínculo explícito.";
  }
  if (hayVinculo && datos.tipoExtra !== "cobertura") {
    return "Las identidades de cobertura exigen tipoExtra cobertura.";
  }
  const modalidades = new Set([
    "",
    TIPOS_COBERTURA_HISTORICA.DIRECTA,
    TIPOS_COBERTURA_HISTORICA.INDIRECTA,
    TIPOS_COBERTURA_HISTORICA.SIN_COBERTURA,
    TIPOS_COBERTURA_HISTORICA.DESCONOCIDA
  ]);
  if (!modalidades.has(modalidad)) return "La modalidad operativa de cobertura no es válida.";
  if ([TIPOS_COBERTURA_HISTORICA.DIRECTA, TIPOS_COBERTURA_HISTORICA.INDIRECTA].includes(modalidad)) {
    if (datos.tipoExtra !== "cobertura" || !coberturaId || !cubiertaId) {
      return "La cobertura operativa exige un vínculo de cobertura explícito.";
    }
  }
  if (modalidad === TIPOS_COBERTURA_HISTORICA.SIN_COBERTURA && (coberturaId || cubiertaId)) {
    return "Un vínculo explícito no puede declararse sin cobertura.";
  }
  return "";
};

const validarBase = (datos = {}, { permitirLegacy = false } = {}) => {
  const {
    eventId,
    operationId,
    fecha,
    turno,
    categoria,
    personaId,
    personaNombreSnapshot,
    motivo,
    detalle,
    createdBy
  } = datos;
  if (!texto(eventId)) return "eventId es obligatorio.";
  if (!texto(operationId)) return "operationId es obligatorio para idempotencia.";
  if (!fechaValida(fecha)) return "fecha debe tener formato YYYY-MM-DD.";
  if (!TURNOS.has(turno)) return "turno no es válido.";
  if (!CATEGORIAS.has(categoria)) return "categoria no es válida.";
  if (!texto(personaId) || !texto(personaNombreSnapshot)) return "La identidad y el nombre snapshot de la persona son obligatorios.";
  if (!motivoGeneraEventoHistoricoNoDisponible(motivo, { permitirLegacy })) {
    return "El motivo pertenece a otro dominio o no admite altas históricas.";
  }
  if (motivo === MOTIVOS_NO_DISPONIBLE.OTRO && !texto(detalle)) {
    return "Otro motivo exige detalle.";
  }
  if (!texto(createdBy)) return "createdBy es obligatorio.";
  const errorCobertura = validarCobertura(datos);
  if (errorCobertura) return errorCobertura;
  return "";
};

const camposCobertura = (datos = {}) => {
  const clasificacion = clasificarCoberturaHistorica(datos);
  const vinculo = clasificacion.vinculoExplicito;
  return {
    tipoExtra: texto(datos.tipoExtra),
    modalidadOperativa: clasificacion.tipoCobertura,
    tipoCobertura: clasificacion.tipoCobertura,
    personaCoberturaId: vinculo ? texto(datos.personaCoberturaId) : "",
    personaCoberturaNombreSnapshot: vinculo ? texto(datos.personaCoberturaNombreSnapshot) : "",
    personaCubiertaId: vinculo ? texto(datos.personaCubiertaId) : "",
    personaCubiertaNombreSnapshot: vinculo ? texto(datos.personaCubiertaNombreSnapshot) : "",
    sectorCubiertoId: texto(datos.sectorCubiertoId),
    sectorCubiertoNombreSnapshot: texto(datos.sectorCubiertoNombreSnapshot || datos.sectorCubiertoNombre),
    sectorOperativoCoberturaId: texto(datos.sectorOperativoCoberturaId),
    sectorOperativoCoberturaNombreSnapshot: texto(
      datos.sectorOperativoCoberturaNombreSnapshot || datos.sectorOperativoCoberturaNombre
    )
  };
};

export const buscarRevisionPorOperacion = (revisiones, operationId) =>
  (Array.isArray(revisiones) ? revisiones : []).find(
    (revision) => texto(revision?.operationId) === texto(operationId)
  ) || null;

const resolverRepeticionOperacion = ({
  revisiones,
  operationId,
  eventId,
  tipoOperacion,
  firmaOperacion
} = {}) => {
  const existente = buscarRevisionPorOperacion(revisiones, operationId);
  if (!existente) return null;
  if (
    texto(existente.eventId) === texto(eventId) &&
    existente.tipoOperacion === tipoOperacion &&
    existente.firmaOperacion === firmaOperacion
  ) {
    return { evento: existente, error: "", idempotente: true, conflicto: false };
  }
  return {
    evento: null,
    error: "operationId ya fue utilizado por otra operación o con otros datos.",
    idempotente: false,
    conflicto: true
  };
};

export const crearEventoHistoricoNoDisponible = (datos = {}, {
  ahora = () => new Date().toISOString(),
  revisiones = []
} = {}) => {
  const error = validarBase(datos, { permitirLegacy: datos.origen === "backfill_legacy" });
  if (error) return { evento: null, error };
  const instante = texto(datos.createdAt) || ahora();
  const etiqueta = obtenerEtiquetaMotivoNoDisponible({ motivo: datos.motivo });
  const eventoBase = {
    eventId: texto(datos.eventId),
    operationId: texto(datos.operationId),
    revision: 1,
    estado: ESTADOS_EVENTO_NO_DISPONIBLE.VIGENTE,
    fecha: datos.fecha,
    turno: datos.turno,
    categoria: datos.categoria,
    personaId: texto(datos.personaId),
    personaNombreSnapshot: texto(datos.personaNombreSnapshot),
    motivo: datos.motivo,
    motivoEtiquetaSnapshot: texto(datos.motivoEtiquetaSnapshot) || etiqueta,
    detalle: texto(datos.detalle),
    sectorId: texto(datos.sectorId),
    sectorNombreSnapshot: texto(datos.sectorNombreSnapshot),
    turnoOrigen: texto(datos.turnoOrigen || datos.turno),
    turnoDestino: texto(datos.turnoDestino),
    ...camposCobertura(datos),
    createdAt: instante,
    createdBy: texto(datos.createdBy),
    createdByNombreSnapshot: texto(datos.createdByNombreSnapshot),
    updatedAt: instante,
    updatedBy: texto(datos.createdBy),
    updatedByNombreSnapshot: texto(datos.createdByNombreSnapshot),
    anuladoAt: "",
    anuladoBy: "",
    anuladoByNombreSnapshot: "",
    motivoAnulacion: "",
    origen: texto(datos.origen) || "no_disponible_operativo",
    snapshotId: texto(datos.snapshotId),
    cierreId: texto(datos.cierreId)
  };
  const tipoOperacion = "crear";
  const firmaOperacion = crearFirmaOperacionHistorica({
    tipoOperacion,
    eventId: eventoBase.eventId,
    payload: {
      fecha: eventoBase.fecha,
      turno: eventoBase.turno,
      categoria: eventoBase.categoria,
      personaId: eventoBase.personaId,
      personaNombreSnapshot: eventoBase.personaNombreSnapshot,
      motivo: eventoBase.motivo,
      motivoEtiquetaSnapshot: eventoBase.motivoEtiquetaSnapshot,
      detalle: eventoBase.detalle,
      sectorId: eventoBase.sectorId,
      sectorNombreSnapshot: eventoBase.sectorNombreSnapshot,
      turnoOrigen: eventoBase.turnoOrigen,
      turnoDestino: eventoBase.turnoDestino,
      tipoExtra: eventoBase.tipoExtra,
      tipoCobertura: eventoBase.tipoCobertura,
      personaCoberturaId: eventoBase.personaCoberturaId,
      personaCoberturaNombreSnapshot: eventoBase.personaCoberturaNombreSnapshot,
      personaCubiertaId: eventoBase.personaCubiertaId,
      personaCubiertaNombreSnapshot: eventoBase.personaCubiertaNombreSnapshot,
      sectorCubiertoId: eventoBase.sectorCubiertoId,
      sectorCubiertoNombreSnapshot: eventoBase.sectorCubiertoNombreSnapshot,
      sectorOperativoCoberturaId: eventoBase.sectorOperativoCoberturaId,
      sectorOperativoCoberturaNombreSnapshot: eventoBase.sectorOperativoCoberturaNombreSnapshot,
      createdBy: eventoBase.createdBy,
      createdByNombreSnapshot: eventoBase.createdByNombreSnapshot,
      snapshotId: eventoBase.snapshotId,
      cierreId: eventoBase.cierreId,
      origen: eventoBase.origen
    }
  });
  const repeticion = resolverRepeticionOperacion({
    revisiones,
    operationId: eventoBase.operationId,
    eventId: eventoBase.eventId,
    tipoOperacion,
    firmaOperacion
  });
  if (repeticion) return repeticion;
  return {
    evento: { ...eventoBase, tipoOperacion, firmaOperacion },
    error: "",
    idempotente: false,
    conflicto: false
  };
};

export const crearRevisionEventoHistoricoNoDisponible = ({
  eventoActual,
  cambios = {},
  revisionEsperada,
  operationId,
  updatedBy,
  updatedByNombreSnapshot = "",
  revisiones = []
} = {}, { ahora = () => new Date().toISOString() } = {}) => {
  const tipoOperacion = "corregir";
  const firmaOperacion = crearFirmaOperacionHistorica({
    tipoOperacion,
    eventId: eventoActual?.eventId,
    payload: {
      revisionEsperada,
      cambios,
      updatedBy: texto(updatedBy),
      updatedByNombreSnapshot: texto(updatedByNombreSnapshot)
    }
  });
  const repeticion = resolverRepeticionOperacion({
    revisiones,
    operationId,
    eventId: eventoActual?.eventId,
    tipoOperacion,
    firmaOperacion
  });
  if (repeticion) return repeticion;
  if (!eventoActual || eventoActual.estado !== ESTADOS_EVENTO_NO_DISPONIBLE.VIGENTE) {
    return { evento: null, error: "Sólo puede corregirse un evento vigente." };
  }
  if (!enteroPositivo(revisionEsperada) || revisionEsperada !== eventoActual.revision) {
    return { evento: null, error: "Conflicto de revisión.", conflicto: true };
  }
  if (!texto(operationId) || !texto(updatedBy)) {
    return { evento: null, error: "operationId y updatedBy son obligatorios." };
  }
  const candidato = {
    ...eventoActual,
    ...cambios,
    eventId: eventoActual.eventId,
    operationId: texto(operationId),
    tipoOperacion,
    firmaOperacion,
    revision: eventoActual.revision + 1,
    estado: ESTADOS_EVENTO_NO_DISPONIBLE.VIGENTE,
    createdAt: eventoActual.createdAt,
    createdBy: eventoActual.createdBy,
    createdByNombreSnapshot: eventoActual.createdByNombreSnapshot,
    updatedAt: ahora(),
    updatedBy: texto(updatedBy),
    updatedByNombreSnapshot: texto(updatedByNombreSnapshot),
    anuladoAt: "",
    anuladoBy: "",
    anuladoByNombreSnapshot: "",
    motivoAnulacion: ""
  };
  if (Object.hasOwn(cambios, "motivo") && !Object.hasOwn(cambios, "motivoEtiquetaSnapshot")) {
    candidato.motivoEtiquetaSnapshot = obtenerEtiquetaMotivoNoDisponible({ motivo: candidato.motivo });
  }
  const error = validarBase(candidato, { permitirLegacy: candidato.origen === "backfill_legacy" });
  if (error) return { evento: null, error };
  return { evento: { ...candidato, ...camposCobertura(candidato) }, error: "", idempotente: false };
};

export const anularEventoHistoricoNoDisponible = ({
  eventoActual,
  revisionEsperada,
  operationId,
  anuladoBy,
  anuladoByNombreSnapshot = "",
  motivoAnulacion = "",
  revisiones = []
} = {}, { ahora = () => new Date().toISOString() } = {}) => {
  const tipoOperacion = "anular";
  const firmaOperacion = crearFirmaOperacionHistorica({
    tipoOperacion,
    eventId: eventoActual?.eventId,
    payload: {
      revisionEsperada,
      anuladoBy: texto(anuladoBy),
      anuladoByNombreSnapshot: texto(anuladoByNombreSnapshot),
      motivoAnulacion: texto(motivoAnulacion)
    }
  });
  const repeticion = resolverRepeticionOperacion({
    revisiones,
    operationId,
    eventId: eventoActual?.eventId,
    tipoOperacion,
    firmaOperacion
  });
  if (repeticion) return repeticion;
  if (!eventoActual || eventoActual.estado !== ESTADOS_EVENTO_NO_DISPONIBLE.VIGENTE) {
    return { evento: null, error: "Sólo puede anularse un evento vigente." };
  }
  if (revisionEsperada !== eventoActual.revision) {
    return { evento: null, error: "Conflicto de revisión.", conflicto: true };
  }
  if (!texto(operationId) || !texto(anuladoBy)) {
    return { evento: null, error: "operationId y anuladoBy son obligatorios." };
  }
  const instante = ahora();
  return {
    evento: {
      ...eventoActual,
      operationId: texto(operationId),
      tipoOperacion,
      firmaOperacion,
      revision: eventoActual.revision + 1,
      estado: ESTADOS_EVENTO_NO_DISPONIBLE.ANULADO,
      updatedAt: instante,
      updatedBy: texto(anuladoBy),
      updatedByNombreSnapshot: texto(anuladoByNombreSnapshot),
      anuladoAt: instante,
      anuladoBy: texto(anuladoBy),
      anuladoByNombreSnapshot: texto(anuladoByNombreSnapshot),
      motivoAnulacion: texto(motivoAnulacion)
    },
    error: "",
    idempotente: false
  };
};

export const proyectarEventoHistoricoADto = (evento) => ({
  id: evento?.eventId || "",
  revision: evento?.revision || 0,
  fecha: evento?.fecha || "",
  turno: evento?.turno || "",
  categoria: evento?.categoria || "",
  persona: {
    id: evento?.personaId || "",
    nombre: evento?.personaNombreSnapshot || ""
  },
  tipo: "no_disponible",
  motivo: evento?.motivo || "",
  motivoEtiqueta: evento?.motivoEtiquetaSnapshot || "",
  detalle: evento?.detalle || "",
  sector: {
    id: evento?.sectorId || "",
    nombre: evento?.sectorNombreSnapshot || ""
  },
  estado: evento?.estado || "",
  origen: evento?.origen || "",
  cobertura: {
    persona: evento?.personaCoberturaId ? {
      id: evento.personaCoberturaId,
      nombre: evento.personaCoberturaNombreSnapshot || ""
    } : null,
    personaCubierta: evento?.personaCubiertaId ? {
      id: evento.personaCubiertaId,
      nombre: evento.personaCubiertaNombreSnapshot || ""
    } : null,
    sector: {
      id: evento?.sectorCubiertoId || "",
      nombre: evento?.sectorCubiertoNombreSnapshot || ""
    },
    tipo: evento?.tipoCobertura || TIPOS_COBERTURA_HISTORICA.SIN_COBERTURA
  }
});

export const obtenerClaveDeduplicacionSemantica = (item = {}) => {
  if (item.eventId || item.id) return `${item.tipo || "evento"}:${item.eventId || item.id}`;
  if (item.snapshotId) return `snapshot:${item.snapshotId}:${item.origenId || ""}`;
  return "";
};

export const compararDtoHistorial = (a, b) =>
  texto(a?.fecha).localeCompare(texto(b?.fecha)) ||
  texto(a?.turno).localeCompare(texto(b?.turno)) ||
  texto(a?.categoria).localeCompare(texto(b?.categoria)) ||
  texto(a?.persona?.nombre).localeCompare(texto(b?.persona?.nombre), "es") ||
  texto(a?.id || a?.eventId).localeCompare(texto(b?.id || b?.eventId)) ||
  Number(a?.revision || 0) - Number(b?.revision || 0);

export const proyectarEstadoActualEventos = (revisiones = []) => {
  const ultimas = new Map();
  (Array.isArray(revisiones) ? revisiones : []).forEach((revision) => {
    const eventId = texto(revision?.eventId);
    if (!eventId || !enteroPositivo(revision?.revision)) return;
    const anterior = ultimas.get(eventId);
    if (!anterior || revision.revision > anterior.revision) ultimas.set(eventId, revision);
  });
  return [...ultimas.values()].map(proyectarEventoHistoricoADto).sort(compararDtoHistorial);
};

export const proyectarAuditoriaEventos = (revisiones = []) =>
  (Array.isArray(revisiones) ? revisiones : [])
    .filter((revision) => texto(revision?.eventId) && enteroPositivo(revision?.revision))
    .map(proyectarEventoHistoricoADto)
    .sort(compararDtoHistorial);
