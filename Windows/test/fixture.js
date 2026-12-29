'use strict';
// Todas las pruebas ocurren el lunes 28 de diciembre de 2026 a las 10:30, como las de Core/Tests.
process.env.TZ = 'Atlantic/Canary';
// El 32 de diciembre pasa a ser el 1 de enero.
const date = (day, hour = 0, minute = 0) => new Date(2026, 11, day, hour, minute);
module.exports = { date, now: date(28, 10, 30) };
