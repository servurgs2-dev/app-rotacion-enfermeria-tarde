const MENSAJES_MODO = Object.freeze({
  INTEGRACION_NO_DISPONIBLES_INACTIVA: "inactiva",
  INTEGRACION_NO_DISPONIBLES_PAUSADA: "pausada"
});

const MENSAJES_CONFLICTO = new Set([
  "REQUEST_ID_CONFLICTO",
  "REVISION_MENSUAL_CONFLICTO",
  "REVISION_CONFLICTO",
  "OPERATION_ID_CONFLICTO"
]);

const textoError = (error) => String(error?.message ?? error?.details ?? "").trim();
const MODOS_VALIDOS = new Set(["inactiva", "activa", "pausada"]);

export const clasificarErrorHistorialNoDisponibles = (error) => {
  const mensaje = textoError(error);
  if (MENSAJES_MODO[mensaje]) return { tipo: "modo", modo: MENSAJES_MODO[mensaje] };
  if (MENSAJES_CONFLICTO.has(mensaje) || error?.code === "40001" || error?.code === "23505") {
    return { tipo: "conflicto", codigo: mensaje || error?.code };
  }
  if (error?.code === "PGRST202" || error?.code === "42883") {
    return { tipo: "infraestructura_no_instalada", codigo: error.code };
  }
  if (error?.code === "42501") return { tipo: "no_autorizado", codigo: mensaje || error.code };
  return { tipo: "desconocido", codigo: mensaje || error?.code || "ERROR_DESCONOCIDO" };
};

export const interpretarResultadoHistorialNoDisponibles = (data) => {
  const contenido = Array.isArray(data) ? data[0] : data;
  if (!contenido || typeof contenido !== "object" || !contenido.requestId) {
    throw new Error("La RPC histórica devolvió una respuesta inválida.");
  }
  return {
    requestId: String(contenido.requestId),
    estados: Array.isArray(contenido.estados) ? structuredClone(contenido.estados) : [],
    eventos: Array.isArray(contenido.eventos) ? structuredClone(contenido.eventos) : [],
    idempotente: contenido.idempotente === true,
    confirmadoAt: contenido.confirmadoAt ?? null,
    autoritativoParaEstadoActual: contenido.idempotente !== true
  };
};

export const interpretarModoIntegracionNoDisponibles = (data) => {
  const contenido = Array.isArray(data) ? data[0] : data;
  if (typeof contenido !== "string" || !MODOS_VALIDOS.has(contenido)) {
    return {
      estado: "desconocido",
      modo: null,
      causa: "respuesta_invalida"
    };
  }
  return { estado: "confirmado", modo: contenido, causa: null };
};

export const interpretarErrorConsultaModoNoDisponibles = (error) => {
  const clasificacion = clasificarErrorHistorialNoDisponibles(error);
  if (clasificacion.tipo === "infraestructura_no_instalada") {
    return {
      estado: "infraestructura_no_instalada",
      modo: null,
      causa: clasificacion.codigo
    };
  }
  if (clasificacion.tipo === "no_autorizado") {
    return {
      estado: "no_autorizado",
      modo: null,
      causa: clasificacion.codigo
    };
  }
  return {
    estado: "desconocido",
    modo: null,
    causa: "error_tecnico",
    codigo: clasificacion.codigo
  };
};

export const crearServicioHistorialNoDisponibles = (clienteSupabase) => ({
  consultarModo: async () => {
    const { data, error } = await clienteSupabase.rpc(
      "consultar_modo_integracion_no_disponibles"
    );
    return error
      ? interpretarErrorConsultaModoNoDisponibles(error)
      : interpretarModoIntegracionNoDisponibles(data);
  },
  aplicarComando: async (comando) => {
    const { data, error } = await clienteSupabase.rpc(
      "aplicar_no_disponibles_con_historial",
      {
        p_request_id: comando.requestId,
        p_estados: comando.estados,
        p_eventos: comando.eventos
      }
    );
    if (error) {
      const clasificacion = clasificarErrorHistorialNoDisponibles(error);
      const fallo = new Error(textoError(error) || "No se pudo aplicar el comando histórico.");
      fallo.code = error.code;
      fallo.clasificacion = clasificacion;
      fallo.comandoReintentable = structuredClone(comando);
      throw fallo;
    }
    return interpretarResultadoHistorialNoDisponibles(data);
  }
});
