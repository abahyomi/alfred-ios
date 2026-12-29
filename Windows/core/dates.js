'use strict';
// Días y horas en la zona horaria del ordenador.

const startOfDay = (date) => new Date(date.getFullYear(), date.getMonth(), date.getDate());
const addDays = (date, days) => {
  const result = new Date(date);
  result.setDate(result.getDate() + days);
  return result;
};
const at = (date, hour, minute = 0) => new Date(date.getFullYear(), date.getMonth(), date.getDate(), hour, minute);
/** Días de calendario entre dos fechas; el cambio de hora no cuenta. */
const daysBetween = (from, to) => Math.round((startOfDay(to) - startOfDay(from)) / 864e5);

/** Un periodo es 'week' o el número de días desde hoy. */
function interval(period, now) {
  const start = addDays(startOfDay(now), period === 'week' ? 0 : period);
  return { start, end: addDays(start, period === 'week' ? 7 : 1) };
}

module.exports = { startOfDay, addDays, at, daysBetween, interval };
