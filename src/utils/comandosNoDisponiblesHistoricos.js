import { motivoGeneraEventoHistoricoNoDisponible } from "./eventosHistoricosNoDisponibles.js";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const MES = /^\d{4}-(0[1-9]|1[0-2])$/;
const TURNOS = new Set(["manana", "tarde", "vespertino", "noche"]);
const TIPOS = new Set([
  "crear",
  "corregir",
  "anular",
  "adoptar_corregir",
  "adoptar_anular"
]);
const ADOPCIONES = new Set(["adoptar_corregir", "adoptar_anular"]);

const clonar = (valor) => structuredClone(valor);
const texto = (valor) => String(valor ?? "").trim();
const revision = (valor, { cero = true } = {}) => {
  const normalizada = texto(valor).replace(/^0+(?=\d)/, "");
  if (!/^\d+$/.test(normalizada) || (!cero && normalizada === "0")) {
    throw new TypeError("La revisión esperada no es válida.");
  }
  return normalizada;
};

export const generarIdentificadorOperacion = (generarUuid = () => crypto.randomUUID()) => {
  const identificador = texto(generarUuid());
  if (!UUID.test(identificador)) throw new TypeError("El identificador debe ser UUID.");
  return identificador.toLowerCase();
};

export const incorporarIdentidadHistorica = (registro, { eventId, eventRevision }) => {
  if (!registro || typeof registro !== "object" || Array.isArray(registro)) {
    throw new TypeError("El No Disponible debe ser un objeto.");
  }
  const id = texto(eventId);
  if (!UUID.test(id)) throw new TypeError("eventId debe ser UUID.");
  return {
    ...clonar(registro),
    eventId: id.toLowerCase(),
    eventRevision: revision(eventRevision, { cero: false })
  };
};

export const construirEstadoMensualHistorico = ({ turno, mes, revisionEsperada, data }) => {
  const turnoNormalizado = texto(turno);
  if (!TURNOS.has(turnoNormalizado)) throw new RangeError("El turno mensual no es válido.");
  if (!MES.test(texto(mes))) throw new TypeError("El mes debe tener formato YYYY-MM.");
  if (!data || typeof data !== "object" || Array.isArray(data)) {
    throw new TypeError("El estado mensual debe ser un objeto.");
  }
  return {
    turno: turnoNormalizado,
    mes: texto(mes),
    revisionEsperada: revision(revisionEsperada),
    data: clonar(data)
  };
};

export const construirOperacionHistorica = ({
  tipo,
  eventId,
  operationId,
  revisionEsperada,
  adoptionOperationId,
  legacyKey,
  motivoAnulacion,
  extraIdRelacionado,
  motivo
}) => {
  const tipoNormalizado = texto(tipo);
  if (!TIPOS.has(tipoNormalizado)) throw new RangeError("El tipo de operación no es válido.");
  const evento = texto(eventId);
  const operacion = texto(operationId);
  if (!UUID.test(evento) || !UUID.test(operacion)) {
    throw new TypeError("eventId y operationId deben ser UUID.");
  }
  const esAdopcion = ADOPCIONES.has(tipoNormalizado);
  const revisionNormalizada = revision(revisionEsperada);
  if ((tipoNormalizado === "crear" || esAdopcion) && revisionNormalizada !== "0") {
    throw new RangeError("Las altas y adopciones deben partir de revisión cero.");
  }
  if (["corregir", "anular"].includes(tipoNormalizado) && revisionNormalizada === "0") {
    throw new RangeError("La operación requiere una revisión histórica existente.");
  }
  if (tipoNormalizado === "crear" && !motivoGeneraEventoHistoricoNoDisponible(motivo)) {
    throw new RangeError("El motivo pertenece a otro dominio o no admite alta histórica.");
  }

  const resultado = {
    tipo: tipoNormalizado,
    eventId: evento.toLowerCase(),
    operationId: operacion.toLowerCase(),
    revisionEsperada: revisionNormalizada
  };
  if (esAdopcion) {
    const adopcion = texto(adoptionOperationId);
    if (!UUID.test(adopcion) || !texto(legacyKey)) {
      throw new TypeError("La adopción requiere adoptionOperationId UUID y legacyKey.");
    }
    resultado.adoptionOperationId = adopcion.toLowerCase();
    resultado.legacyKey = texto(legacyKey);
  }
  if (["anular", "adoptar_anular"].includes(tipoNormalizado) && motivoAnulacion != null) {
    resultado.motivoAnulacion = texto(motivoAnulacion) || null;
  }
  if (extraIdRelacionado != null) {
    const extra = texto(extraIdRelacionado);
    if (!extra || tipoNormalizado !== "corregir") {
      throw new TypeError("extraIdRelacionado sólo corresponde a una corrección válida.");
    }
    resultado.extraIdRelacionado = extra;
  }
  return resultado;
};

export const construirComandoNoDisponiblesHistoricos = ({ requestId, estados, eventos }) => {
  const solicitud = texto(requestId);
  if (!UUID.test(solicitud)) throw new TypeError("requestId debe ser UUID.");
  if (!Array.isArray(estados) || !estados.length || !Array.isArray(eventos) || !eventos.length) {
    throw new TypeError("El comando requiere estados y eventos.");
  }
  const claves = new Set();
  const eventosIds = new Set();
  const operacionesIds = new Set();
  estados.forEach((estado) => {
    const clave = `${estado.turno}|${estado.mes}`;
    if (claves.has(clave)) throw new RangeError("El comando repite una fila mensual.");
    claves.add(clave);
  });
  eventos.forEach((evento) => {
    if (eventosIds.has(evento.eventId)) throw new RangeError("El comando repite eventId.");
    eventosIds.add(evento.eventId);
    for (const id of [evento.operationId, evento.adoptionOperationId].filter(Boolean)) {
      if (operacionesIds.has(id)) throw new RangeError("El comando repite un ID de operación.");
      operacionesIds.add(id);
    }
  });
  return {
    requestId: solicitud.toLowerCase(),
    estados: estados.map(clonar),
    eventos: eventos.map(clonar)
  };
};
