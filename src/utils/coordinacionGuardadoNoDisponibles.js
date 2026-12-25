const claveMensual = ({ turno, mes }) => `${turno}|${mes}`;

export const crearCoordinadorGuardadoNoDisponibles = () => {
  const reservas = new Map();
  const secuencias = new Map();

  const reservar = ({ requestId, estados }) => {
    const claves = estados.map(claveMensual).sort();
    for (const clave of claves) {
      const existente = reservas.get(clave);
      if (existente && existente !== requestId) {
        return { aceptada: false, motivo: "operacion_historica_pendiente", clave };
      }
    }
    const secuencia = Math.max(0, ...claves.map((clave) => secuencias.get(clave) || 0)) + 1;
    claves.forEach((clave) => {
      reservas.set(clave, requestId);
      secuencias.set(clave, secuencia);
    });
    return { aceptada: true, requestId, claves, secuencia };
  };

  const liberar = (reserva) => {
    reserva?.claves?.forEach((clave) => {
      if (reservas.get(clave) === reserva.requestId) reservas.delete(clave);
    });
  };

  const evaluarAutosave = ({ turno, mes, modificaNoDisponibles }) => {
    const requestId = reservas.get(`${turno}|${mes}`);
    return requestId && modificaNoDisponibles
      ? { accion: "diferir", requestId }
      : { accion: "continuar", requestId: requestId ?? null };
  };

  const respuestaEsAplicable = (reserva, resultado) => {
    if (!reserva || resultado?.requestId !== reserva.requestId || resultado?.idempotente === true) {
      return false;
    }
    return reserva.claves.every(
      (clave) => secuencias.get(clave) === reserva.secuencia && reservas.get(clave) === reserva.requestId
    );
  };

  return { reservar, liberar, evaluarAutosave, respuestaEsAplicable };
};
