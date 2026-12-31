'use strict';
// Crear eventos y alarmas, y cambiar o borrar lo que ya está apuntado. Equivale a Orders.swift.
const { words: split, startsWith } = require('./text');

const list = (text) => new Set(text.trim().split(/\s+/));
const keysOf = (words) => words.map((word) => word.key);
const rawOf = (words) => words.map((word) => word.raw).join(' ');
const word = (text) => ({ raw: text, key: text });
const capital = (text) => text.slice(0, 1).toUpperCase() + text.slice(1);

/** Lo que puede ir antes de la orden sin cambiarla. */
const courtesies = list(`puedes podrias podras me te quiero quisiera queria necesito gustaria que por favor porfa oye mira vale bueno pues
  y tambien ademas entonces hola si ok ahora alfred alfredo genial`);
const endings = list('porfa gracias vale alfred alfredo');

const deleting = list('borra borrame borrar borres elimina eliminame eliminar elimines cancela cancelame cancelar canceles anula anulame anular anules');
/** También se usan para otras cosas: solo valen si se nombra algo que esté apuntado. */
const removing = list('quita quitame quitar quites');
const silencing = list('apaga apagar apagues desactiva desactivar desactives para');
const renaming = list('cambia cambiame cambiar cambies modifica modificame modificar modifiques edita editame editar edites renombra renombrar corrige corregir');
const moving = list('mueve mueveme mover muevas pasa pasame pasar pases');
const delaying = list('aplaza aplazame aplazar aplaces pospon posponme posponer pospongas retrasa retrasame retrasar retrases atrasa atrasar');
const advancing = list('adelanta adelantame adelantar adelantes');
const verbs = [deleting, removing, silencing, renaming, moving, delaying, advancing];

const kinds = {
  recordatorio: 'task', recordatorios: 'task', aviso: 'task', avisos: 'task', tarea: 'task', tareas: 'task',
  notificaciones: 'task', evento: 'event', eventos: 'event', citas: 'event', reuniones: 'event', alarma: 'alarm', alarmas: 'alarm', despertador: 'alarm', temporizador: 'alarm',
};
/** «Los recordatorios», sin decir cuáles, son todos. */
const plurals = list('recordatorios avisos tareas notificaciones eventos citas reuniones alarmas');
/** Lo que se añade sin distinguir unos de otros: «los recordatorios que me has puesto». */
const vague = list(`que tengo tenga hay he has me te puesto puestos puestas creado creados creadas hecho hechos apuntado apuntados apuntadas guardados
  pendientes activos activas ahora ya antes todos todas mis los las de`);
const alarmNouns = list('alarma despertador temporizador');
const makers = list(`crea creame crear crees pon ponme poner ponerme pongas haz hazme hacer anade anademe anadir agrega agregame agregar
  programa programame programar apunta apuntame apuntar anota anotame anotar agenda agendame agendar activa activame activar`);
const articles = list('el la los las un una mi mis otro otra nuevo nueva ese esa este esta');
const meetings = list('cita reunion');
const weekdays = ['lunes', 'martes', 'miercoles', 'jueves', 'viernes', 'sabado', 'domingo'];
/** Del 1, el lunes, al 7. */
const weekday = (key = '') => weekdays.findIndex((day) => day === key || `${day}s` === key) + 1;

function parseOrder(parser, all) {
  const words = [...all];
  // El "que" de "quiero que borres" sobra; el de "¿qué pasa en Madrid?", no.
  for (let isFirst = true; words.length && courtesies.has(words[0].key) && !(isFirst && words[0].key === 'que'); isFirst = false) words.shift();
  while (words.length > 1 && endings.has(words.at(-1).key)) words.pop();
  if (words.at(-1)?.key === 'favor' && words.at(-2)?.key === 'por') words.splice(-2);
  if (!words.length) return null;
  return change(parser, words) ?? alarmList(words) ?? newAlarm(parser, words) ?? newEvent(parser, words);
}

// MARK: Cambiar y borrar

/** "Bórralo" es "borra" lo último de lo que se ha hablado. */
function verbIn(key) {
  if (verbs.some((set) => set.has(key))) return { verb: key, isPronoun: false };
  const verb = key.replace(/(?:lo|la|los|las)$/, '');
  return verb !== key && verb !== 'para' && verbs.some((set) => set.has(verb)) ? { verb, isPronoun: true } : null;
}

function change(parser, words) {
  const marked = markedAsDone(words);
  if (marked) return { ...order('complete'), ...target(parser, marked), isSure: true };
  const found = verbIn(words[0].key);
  if (!found) return null;
  const { verb, isPronoun } = found;
  let body = words.slice(1);
  if (!body.length && !isPronoun) return null;

  if (deleting.has(verb) || removing.has(verb) || silencing.has(verb)) {
    let isAll = ['todos', 'todas'].includes(body[0]?.key) || (body.length === 1 && body[0].key === 'todo');
    if (isAll) body = body.slice(1);
    const result = { ...order('delete'), ...target(parser, body), isPronoun };
    if (result.kind && body.some(({ key }) => plurals.has(key)) && split(result.title).every(({ key }) => vague.has(key))) [isAll, result.title] = [true, ''];
    result.isAll = isAll;
    if (silencing.has(verb) && result.kind !== 'alarm' && !isPronoun) return null;
    return { ...result, isSure: deleting.has(verb) || result.kind !== null || isPronoun };
  }

  const result = { ...order('edit'), isPronoun };
  body = withoutField(parser.simplify(rawOf(body)));
  const { isName } = body;
  const sign = delaying.has(verb) ? 1 : advancing.has(verb) ? -1 : 0;
  const amount = sign ? tailAmount(parser, body) : null;
  if (amount) {
    result.shift = sign * amount.minutes;
    body = body.slice(0, amount.start);
  } else {
    const title = renaming.has(verb) ? newTitle(body, isName) : null;
    const when = title ? null : newDate(parser, body, isPronoun);
    if (title) {
      result.newTitle = capital(rawOf(body.slice(title.start)));
      body = body.slice(0, title.end);
    } else if (when) {
      result.when = when.text;
      body = body.slice(0, when.start);
    }
  }
  Object.assign(result, target(parser, body));
  result.isSure = sign !== 0 || result.kind !== null || isPronoun;
  return result;
}

const order = (action) => ({ type: 'change', action, kind: null, title: '', day: null, minute: null, when: null, shift: null, newTitle: null,
  isAll: false, isPronoun: false, isSure: false });

/** "Marca comprar pan como hecho", "completa la tarea de comprar pan" */
function markedAsDone(words) {
  const keys = keysOf(words);
  const done = list('hecho hecha completado completada completo completa terminado terminada');
  if (['marca', 'marcame', 'marcar'].includes(keys[0]) && keys.at(-2) === 'como' && done.has(keys.at(-1))) return words.slice(1, -2);
  return ['completa', 'completar', 'tacha', 'tachar'].includes(keys[0]) && words.length > 1 ? words.slice(1) : null;
}

/** De "la hora de la reunión" queda "la reunión". */
function withoutField(words) {
  const keys = keysOf(words);
  const start = articles.has(keys[0]) ? 1 : 0;
  if (!list('hora fecha dia nombre titulo').has(keys[start]) || !['de', 'del'].includes(keys[start + 1])) return words;
  return Object.assign(words.slice(start + 2), { isName: ['nombre', 'titulo'].includes(keys[start]) });
}

/** "por comprar leche"; en "el nombre de la cena a cena con Ana", lo que va tras la "a". */
function newTitle(words, isName) {
  const keys = keysOf(words);
  const says = keys.findIndex((key, index) => key === 'para' && keys[index + 1] === 'que' && ['ponga', 'diga'].includes(keys[index + 2]));
  if (says >= 0 && says + 3 < words.length) return { end: says, start: says + 3 };
  const by = keys.findLastIndex((key, index) => key === 'por' && !(keys[index + 1] === 'la' && ['manana', 'tarde', 'noche'].includes(keys[index + 2])));
  if (by >= 0 && by + 1 < words.length) return { end: by, start: by + 1 };
  const to = isName ? keys.indexOf('a') : -1;
  return to > 0 && to + 1 < words.length ? { end: to, start: to + 1 } : null;
}

/** Dónde empieza la fecha nueva: "a las seis", "al viernes a las diez", "para mañana". */
function newDate(parser, words, isPronoun) {
  const keys = keysOf(words);
  const read = (start) => {
    const tail = words.slice(start);
    if (tail[0].key === 'al' && tail[1]?.key !== 'mediodia') tail[0] = word('el');
    else if (['a', 'para'].includes(tail[0].key) && !['las', 'la', 'mediodia'].includes(tail[1]?.key)) tail.shift();
    const text = rawOf(tail);
    return text && parser.reminderDate(text, null) ? { start, text } : null;
  };
  const starts = keys.map((_, index) => index);
  const linked = starts.filter((index) => ['a', 'al', 'para'].includes(keys[index]));
  // Sin "a" ni "para": "mueve el dentista mañana a las cinco". "El dentista de mañana" no es la fecha nueva.
  const loose = starts.filter((index) => (index > 0 || isPronoun) && !['de', 'del', 'el', 'la', 'por', 'pasado'].includes(keys[index - 1]));
  for (const start of [...linked, ...loose]) {
    const found = read(start);
    if (found) return found;
  }
  return null;
}

/** "una hora", "15 minutos" o "dos días" al final de la frase. */
function tailAmount(parser, words) {
  const keys = keysOf(words);
  const units = { minuto: 1, minutos: 1, hora: 60, horas: 60, dia: 1440, dias: 1440, semana: 10080, semanas: 10080 };
  const unit = Object.hasOwn(units, keys.at(-1)) ? units[keys.at(-1)] : null;
  if (keys.at(-1) === 'rato' || keys.at(-1) === 'ratito') {
    const start = keys.at(-2) === 'un' ? words.length - 2 : words.length - 1;
    return { minutes: keys.at(-1) === 'rato' ? 30 : 10, start: ['en', 'por'].includes(keys[start - 1]) ? start - 1 : start };
  }
  const amount = keys.at(-2) === 'media' && unit === 60 ? 0.5 : parser.number(keys.at(-2));
  if (unit === null || amount === null) return null;
  const start = words.length - 2;
  return { minutes: amount * unit, start: ['en', 'por'].includes(keys[start - 1]) ? start - 1 : start };
}

/** De qué se habla: el tipo, las palabras del título y el día o la hora que lo distinguen. */
function target(parser, all) {
  const words = parser.simplify(rawOf(all));
  while (words.length && articles.has(words[0].key)) words.shift();
  const kind = Object.hasOwn(kinds, words[0]?.key ?? '') ? kinds[words.shift().key] : null;
  // "El recordatorio de las cinco", "la cita del viernes"
  for (let index = 0; index + 1 < words.length; index++) {
    if (words[index].key === 'de' && ['las', 'la'].includes(words[index + 1].key) && parser.number(words[index + 2]?.key?.split(':')[0]) !== null) words[index] = word('a');
    if (words[index].key === 'del' && (weekday(words[index + 1].key) || words[index + 1].key === 'dia')) words[index] = word('el');
  }
  const time = parser.extractTime(words);
  const part = parser.extractDayPart(words);
  if (time && part && part.hour >= 12 && time.hour < 12) time.hour += 12;
  const day = parser.extractCalendarDay(words) ?? parser.extractNamedDay(words) ?? (part?.isToday ? 0 : null);
  const edges = list('de del que para a el la los las un una mi mis tengo con y en llamado llamada');
  while (words.length && edges.has(words[0].key)) words.shift();
  while (words.length && edges.has(words.at(-1).key)) words.pop();
  return { kind, title: rawOf(words), day, minute: time ? time.hour * 60 + time.minute : null };
}

// MARK: Alarmas

/** "¿Qué alarmas tengo?", "mis alarmas" */
function alarmList(words) {
  const keys = keysOf(words);
  const others = list('que cuales alarma alarmas tengo mis hay puesta puestas activa activas alguna para dime las a hora ver manana hoy son');
  return keys.some((key) => key === 'alarma' || key === 'alarmas') && keys.every((key) => others.has(key))
    && (keys.includes('alarmas') || keys.includes('tengo') || keys.includes('hay')) ? { type: 'alarms' } : null;
}

/** Separa la orden de lo demás. Lo que vaya delante solo puede ser una fecha: "mañana a las siete ponme una alarma". */
function separate(parser, words, start, end) {
  const before = words.slice(0, start);
  while (before.length && courtesies.has(before.at(-1).key)) before.pop();
  if (before.length) {
    const left = parser.simplify(rawOf(before));
    extractDays(left);
    if (left.length && !parser.reminderDate(rawOf(left), null)) return null;
  }
  return parser.simplify(rawOf([...words.slice(end), ...before]));
}

function newAlarm(parser, words) {
  const keys = keysOf(words);
  let start = -1;
  let end = -1;
  for (let index = 0; index < keys.length && start < 0; index++) {
    if (['despiertame', 'despertarme', 'despiertes', 'levantame'].includes(keys[index])) [start, end] = [index, index + 1];
    let next = index;
    if (makers.has(keys[index])) next++;
    while (['un', 'una', 'otra', 'nueva', 'la', 'el', 'mi'].includes(keys[next])) next++;
    if (alarmNouns.has(keys[next]) && (next > index || index === 0)) [start, end] = [index, next + 1];
  }
  if (start < 0) return null;
  const isWaking = keys[start].startsWith('despert') || keys[start].startsWith('despiert') || keys[start] === 'levantame';
  const rest = separate(parser, words, start, end);
  if (!rest) return null;

  const days = extractDays(rest);
  const at = alarmTime(parser, rest, isWaking || days.length > 0);
  // "Alarma de incendios" no pide nada.
  if (alarmNouns.has(keys[start]) && !at) return null;
  const edges = list('para que de a y el la me avise suene llamada con');
  while (rest.length && edges.has(rest[0].key)) rest.shift();
  while (rest.length && edges.has(rest.at(-1).key)) rest.pop();
  return { type: 'createAlarm', title: capital(rawOf(rest)), at, days };
}

/** La próxima vez que sean las siete. "A las siete" sin más puede ser de la mañana o de la tarde: vale la que llegue antes. */
function alarmTime(parser, words, isMorning = false) {
  // "Un temporizador de diez minutos"
  if (words[0]?.key === 'de' && /^(?:minuto|hora)s?$/.test(words[2]?.key)) words[0] = word('en');
  const delay = parser.extractDelay(words);
  if (delay) return delay;
  let time = parser.extractTime(words);
  const part = parser.extractDayPart(words);
  if (time && part) {
    if (time.isAmbiguous && part.hour >= 12) time.hour += 12;
    time.isAmbiguous = false;
  }
  time ??= part && { ...part, minute: 0, isAmbiguous: false };
  const day = parser.extractCalendarDay(words) ?? parser.extractNamedDay(words);
  if (!time) return null;
  const { hour, minute } = time;
  if (day !== null) {
    const date = parser.moment(day, hour, minute);
    return date <= parser.now && time.isAmbiguous ? parser.moment(day, hour + 12, minute) : date;
  }
  const hours = time.isAmbiguous && !isMorning ? [hour, hour + 12] : [hour];
  return [0, 1].flatMap((offset) => hours.map((each) => parser.moment(offset, each, minute))).find((date) => date > parser.now);
}

/** "Todos los días", "de lunes a viernes", "los martes y los jueves". Los quita de la frase. */
function extractDays(words) {
  const phrases = [['todos los dias', [1, 2, 3, 4, 5, 6, 7]], ['cada dia', [1, 2, 3, 4, 5, 6, 7]], ['a diario', [1, 2, 3, 4, 5, 6, 7]],
    ['entre semana', [1, 2, 3, 4, 5]], ['los dias laborables', [1, 2, 3, 4, 5]], ['los fines de semana', [6, 7]]];
  const keys = keysOf(words);
  for (let start = 0; start < keys.length; start++) {
    for (const [phrase, days] of phrases) {
      const parts = phrase.split(' ');
      if (!startsWith(keys.slice(start), parts)) continue;
      words.splice(start, parts.length);
      return days;
    }
    const [first, last] = [weekday(keys[start + 1]), weekday(keys[start + 3])];
    if (keys[start] === 'de' && first && keys[start + 2] === 'a' && last) {
      words.splice(start, 4);
      return Array.from({ length: (last - first + 7) % 7 + 1 }, (_, index) => (first - 1 + index) % 7 + 1).sort();
    }
    const isEach = keys[start] === 'cada' || keys[start] === 'los' || startsWith(keys.slice(start), ['todos', 'los']);
    let next = start + (keys[start] === 'todos' ? 2 : 1);
    if (!isEach || !weekday(keys[next])) continue;
    const days = [];
    while (weekday(keys[next]) || (['y', 'los'].includes(keys[next]) && (weekday(keys[next + 1]) || weekday(keys[next + 2])))) {
      if (weekday(keys[next])) days.push(weekday(keys[next]));
      next++;
    }
    words.splice(start, next - start);
    return [...new Set(days)].sort();
  }
  return [];
}

// MARK: Eventos

function newEvent(parser, words) {
  const keys = keysOf(words);
  let start = -1;
  let end = -1;
  let keepsNoun = false;
  for (let index = 0; index < keys.length && start < 0; index++) {
    const isNew = ['nuevo', 'nueva'].includes(keys[index]);
    if (!makers.has(keys[index]) && !isNew) continue;
    let next = index + 1;
    while (['un', 'una', 'otro', 'otra', 'nuevo', 'nueva', 'la', 'el', 'mi'].includes(keys[next])) next++;
    if (keys[next] === 'evento' || meetings.has(keys[next])) {
      keepsNoun = keys[next] !== 'evento';
      [start, end] = [index, keepsNoun ? next : next + 1];
    } else if (index === 0 && keys[0] === 'agenda' && next > 1) [start, end] = [0, next];
    else if (makers.has(keys[index]) && calendarIn(keys.slice(index + 1))) [start, end] = [index, index + 1];
  }
  if (start < 0) return null;
  const rest = separate(parser, words, start, end);
  if (!rest) return null;
  const place = calendarIn(keysOf(rest));
  if (place) rest.splice(place.start, place.length);

  const length = extractLength(parser, rest);
  const { date, hasTime } = parser.extractDate(rest);
  const edges = list('que para de a del el la un una se llame llamado titulado con y');
  // En "cita con Ana" el "con" es parte del nombre; en "evento con Ana", también.
  while (rest.length && edges.has(rest[0].key) && !(rest[0].key === 'con' && rest.length > 1)) rest.shift();
  while (rest.length && edges.has(rest.at(-1).key)) rest.pop();
  const minutes = !hasTime ? null : typeof length?.end === 'object' ? untilTime(date, length.end) : length?.minutes ?? null;
  return { type: 'createEvent', title: capital(rawOf(rest)), start: date, hasTime, minutes };
}

/** "en el calendario", "al calendario", "en mi agenda" */
function calendarIn(keys) {
  for (let start = 0; start < keys.length; start++) {
    if (!['en', 'al', 'a'].includes(keys[start])) continue;
    const next = ['el', 'mi', 'la'].includes(keys[start + 1]) ? start + 2 : start + 1;
    if (['calendario', 'agenda'].includes(keys[next])) return { start, length: next + 1 - start };
  }
  return null;
}

/** "durante dos horas", "de 5 a 6", "hasta las siete" */
function extractLength(parser, words) {
  let keys = keysOf(words);
  const during = keys.indexOf('durante');
  if (during >= 0 && ['hora', 'horas', 'minuto', 'minutos'].includes(keys[during + 2])) {
    const amount = keys[during + 1] === 'media' ? 0.5 : parser.number(keys[during + 1]);
    if (amount !== null) {
      words.splice(during, 3);
      return { minutes: amount * (keys[during + 2].startsWith('hora') ? 60 : 1) };
    }
  }
  // "De 5 a 6" y "desde las 5 hasta las 6" pasan a ser "a las 5 hasta las 6".
  const isHour = (index) => {
    const value = parser.number(keys[index]?.split(':')[0]);
    return value !== null && value < 24;
  };
  for (let start = 0; start < keys.length; start++) {
    if (!['de', 'desde'].includes(keys[start])) continue;
    const first = ['las', 'la'].includes(keys[start + 1]) ? start + 2 : start + 1;
    if (!isHour(first)) continue;
    let link = first + 1;
    if (keys[link] === 'y') link += 2;
    if (!['a', 'hasta'].includes(keys[link])) continue;
    const second = ['las', 'la'].includes(keys[link + 1]) ? link + 2 : link + 1;
    if (!isHour(second)) continue;
    words.splice(link, second - link, word('hasta'), word('las'));
    words.splice(start, first - start, word('a'), word('las'));
    break;
  }
  keys = keysOf(words);
  const until = keys.findIndex((key, index) => key === 'hasta' && ['las', 'la'].includes(keys[index + 1]));
  if (until < 0) return null;
  const tail = [word('a'), ...words.slice(until + 1)];
  const end = parser.extractTime(tail);
  if (!end) return null;
  words.splice(until, words.length - until, ...tail);
  // "De 5 a 6 de la tarde": la tarde vale para las dos.
  const from = keysOf(words).findIndex((key, index) => key === 'a' && index < until && ['las', 'la'].includes(keys[index + 1]));
  if (from >= 0 && !end.isAmbiguous && end.hour > 12) words.splice(until, 0, word('de'), word('la'), word('tarde'));
  return { end };
}

/** Los minutos que faltan desde el comienzo hasta la hora de acabar. */
function untilTime(start, { hour, minute, isAmbiguous }) {
  const from = start.getHours() * 60 + start.getMinutes();
  const every = isAmbiguous ? 720 : 1440;
  return ((hour * 60 + minute - from) % every + every) % every || every;
}

// MARK: Respuestas a Alfred

/**
 * La fecha nueva de algo ya apuntado: «a las seis» conserva el día y «al viernes», la hora. Devuelve { date, hasTime } o null.
 * item: { kind, date, hasTime }.
 */
function newDateFor(parser, item, { when, shift }) {
  const { now } = parser;
  if (shift) {
    const isWholeDays = shift % 1440 === 0;
    const isUsable = item.date && (item.hasTime ? item.date > now : isWholeDays);
    const date = new Date(isUsable ? item.date : now);
    if (isWholeDays) date.setDate(date.getDate() + shift / 1440);
    else date.setTime(+date + shift * 6e4);
    return { date, hasTime: item.hasTime || !isWholeDays };
  }
  const isAhead = item.date && item.date >= parser.moment(0, 0, 0);
  const words = parser.simplify(split(when).map(({ raw }) => raw).join(' '));
  const isDelay = parser.extractDelay([...words]) !== null;
  const read = parser.reminderDate(when, isAhead ? item.date : null);
  if (!read) return null;
  let { date } = read;
  const on = (day, hour, minute) => new Date(day.getFullYear(), day.getMonth(), day.getDate(), hour, minute);
  if (!read.hasTime) return item.hasTime ? { date: on(date, item.date.getHours(), item.date.getMinutes()), hasTime: true } : read;
  const time = isDelay ? null : parser.extractTime([...words]);
  if (time?.isAmbiguous && !parser.extractDayPart([...words]) && item.hasTime) {
    // La cena de las nueve "a las diez" es a las diez de la noche.
    const before = item.date.getHours() * 60 + item.date.getMinutes();
    const near = [time.hour, time.hour + 12].find((hour) => Math.abs(hour * 60 + time.minute - before) <= 180);
    if (near !== undefined) date = on(date, near, time.minute);
  }
  if (item.kind === 'alarm' && date <= now) date = on(new Date(+now + 864e5), date.getHours(), date.getMinutes());
  return { date, hasTime: true };
}

/** La respuesta a "¿lo borro?": true, false o null si se habla de otra cosa. */
function confirmation(text) {
  const keys = keysOf(split(text)).filter((key) => !['alfred', 'alfredo', 'gracias', 'favor', 'por'].includes(key));
  const phrase = keys.join(' ');
  const refusals = ['no', 'dejalo', 'dejala', 'mejor no', 'cancela', 'nada', 'ninguno', 'ninguna', 'no no', 'no dejalo', 'no lo borres',
    'no la borres', 'no los borres', 'no las borres', 'dejalo asi', 'ni se te ocurra'];
  if (refusals.includes(phrase)) return false;
  const yes = list('si claro vale venga adelante correcto eso exacto ok okay okey hazlo confirmo borralo borrala borralos borralas eliminalo eliminala supuesto de acuerdo');
  return keys.length > 0 && keys.length < 5 && phrase !== 'de' && keys.every((key) => yes.has(key)) ? true : null;
}

/** "El primero", "la segunda", "el último". Devuelve la posición o null. */
function ordinal(text, count) {
  const keys = keysOf(split(text)).filter((key) => !['el', 'la', 'de', 'los', 'las', 'pues', 'numero', 'alfred', 'recordatorio', 'evento', 'alarma', 'cita'].includes(key));
  if (keys.length !== 1) return null;
  if (['ultimo', 'ultima'].includes(keys[0])) return count - 1;
  const names = [['primero', 'primera', 'primer', 'uno', '1'], ['segundo', 'segunda', 'dos', '2'], ['tercero', 'tercera', 'tres', '3'], ['cuarto', 'cuarta', 'cuatro', '4']];
  const index = names.findIndex((each) => each.includes(keys[0]));
  return index >= 0 && index < count ? index : null;
}

/** «Todos», «los dos» o «todos menos el del médico», cuando Alfred ha preguntado cuál. Devuelve null si no habla de varios. */
function selection(parser, text, items) {
  const words = split(text).filter(({ key }) => !['alfred', 'por', 'favor'].includes(key));
  const except = words.findIndex(({ key }) => ['menos', 'excepto', 'salvo'].includes(key));
  const keys = keysOf(except < 0 ? words : words.slice(0, except));
  const isAll = keys.some((key) => ['todos', 'todas', 'todo', 'ambos', 'ambas'].includes(key))
    || (items.length === 2 && ['los dos', 'las dos'].includes(keys.slice(-2).join(' ')));
  const others = list('si vale pues quiero que los las la lo mis de ellos ellas dos todos todas todo ambos ambas a la vez juntos');
  if (!isAll || !keys.every((key) => others.has(key) || Object.hasOwn(kinds, key) || verbIn(key))) return null;
  if (except < 0) return items;
  const kept = choose(parser, rawOf(words.slice(except + 1)), items);
  return kept && items.filter((item) => item !== kept);
}

/** Uno solo: «la segunda», «el último», «la de mañana», «borra el del dentista». Null si no queda claro. */
function choose(parser, text, items) {
  let words = split(text);
  if (words.length > 1 && verbIn(words[0].key)) words = words.slice(1);
  const index = ordinal(rawOf(words), items.length);
  if (index !== null) return items[index];
  const found = matches(items, target(parser, words), parser.now);
  return found.length === 1 && items.length > 1 ? found[0] : null;
}

/** Los que más se parecen a lo dicho: con todas sus palabras o, si no hay ninguno, con la mitad. */
function matches(items, { title, day, minute }, now) {
  const small = list('el la los las un una de del con a al y en mi mis para que por');
  const wanted = keysOf(split(title)).filter((key) => !small.has(key));
  const isSame = (one, two) => one === two || (Math.min(one.length, two.length) > 3 && (one.startsWith(two.slice(0, Math.max(4, two.length - 2)))));
  const startOfDay = (date) => new Date(date.getFullYear(), date.getMonth(), date.getDate());
  const near = items.filter(({ date, hasTime }) => {
    if (day !== null && (!date || Math.round((startOfDay(date) - startOfDay(now)) / 864e5) !== day)) return false;
    return minute === null || (date && hasTime && (date.getHours() * 60 + date.getMinutes()) % 720 === minute % 720);
  });
  if (!wanted.length) return near;
  const scored = near.map((item) => {
    const keys = keysOf(split(item.title));
    return { item, score: wanted.filter((key) => keys.some((other) => isSame(other, key))).length / wanted.length };
  });
  const best = scored.filter(({ score }) => score === 1);
  return (best.length ? best : scored.filter(({ score }) => score >= 0.5)).map(({ item }) => item);
}

/** "Las siete" o "7:30" sin el "a": lo mismo que admite la respuesta a "¿a qué hora?". */
function hourWords(parser, text) {
  const words = parser.simplify(text).filter(({ key }) => !courtesies.has(key) && !endings.has(key) && key !== 'para');
  const first = words[0]?.key;
  if (first === 'las' || (first === 'la' && words[1]?.key === 'una')) words.unshift(word('a'));
  else if (parser.number(first?.split(':')[0]) !== null) words.unshift(word('a'), word('las'));
  return words;
}

/** «Los recordatorios», cuando Alfred pregunta qué borra. */
const kindIn = (text) => split(text).map(({ key }) => (Object.hasOwn(kinds, key) ? kinds[key] : null)).find(Boolean) ?? null;

module.exports = { selection, choose, kindIn, parseOrder, hourWords, wordsOf: split, newDateFor, tailAmount, confirmation, ordinal, matches, target, alarmTime };
