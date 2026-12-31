'use strict';
// Redacta las respuestas que se muestran y se leen en voz alta. Equivale a ReplyBuilder.swift.
const { normalize, words } = require('./text');
const { startOfDay, addDays, daysBetween, interval } = require('./dates');
const { asksHowAlfredIs } = require('./parser');

const HELP = 'Puedes preguntarme cualquier cosa y buscaré la respuesta. Te leo los correos importantes y los WhatsApp. También qué tareas tienes hoy, qué eventos importantes hay esta '
  + 'semana o qué tiempo hará mañana. Y puedo crear, cambiar y borrar recordatorios, eventos y alarmas: di, por ejemplo, «recuérdame llamar a Ana mañana a las cinco», '
  + '«pasa la reunión al viernes» o «pon una alarma a las siete». También aprendo: di «aprende que mi madre se llama Ana» o «cuando diga modo trabajo, dime mis eventos y el tiempo».';

const count = (number, one, many) => (number === 1 ? one : `${number} ${many}`);
const degrees = (value) => `${Math.round(value)} ${Math.abs(Math.round(value)) === 1 ? 'grado' : 'grados'}`;
const clock = (date) => `${date.getHours()}:${String(date.getMinutes()).padStart(2, '0')}`;
const time = (date) => `${date.getHours() === 1 ? 'a la' : 'a las'} ${clock(date)}`;

function join(items) {
  if (items.length < 2) return items[0] ?? '';
  const last = items.at(-1);
  return `${items.slice(0, -1).join(', ')} ${normalize(last).startsWith('i') ? 'e' : 'y'} ${last}`;
}

const capital = (text) => text.slice(0, 1).toUpperCase() + text.slice(1);
const nouns = { task: ['recordatorio', 'recordatorios', 'ningún'], event: ['evento', 'eventos', 'ningún'], alarm: ['alarma', 'alarmas', 'ninguna'] };

/** Del 1, el lunes, al 7. */
function daysName(days) {
  const names = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábados', 'domingos'];
  const key = days.join('');
  if (key === '1234567') return 'todos los días';
  if (key === '12345') return 'de lunes a viernes';
  if (key === '67') return 'los fines de semana';
  return `los ${join(days.map((day) => names[day - 1]))}`;
}

/** Código WMO en palabras. */
function describe(code) {
  if (code === 0) return 'cielo despejado';
  if (code <= 2) return 'algunas nubes';
  if (code === 3) return 'cielo cubierto';
  if (code === 45 || code === 48) return 'niebla';
  if (code >= 51 && code <= 57) return 'llovizna';
  if (code >= 61 && code <= 67) return 'lluvia';
  if ((code >= 71 && code <= 77) || code === 85 || code === 86) return 'nieve';
  if (code >= 80 && code <= 82) return 'chubascos';
  if (code >= 95 && code <= 99) return 'tormenta';
  return 'tiempo variable';
}

class ReplyBuilder {
  constructor(now = new Date()) { this.now = now; }

  name(period) {
    if (period === 'week') return 'los próximos siete días';
    if (period >= 0 && period < 3) return ['hoy', 'mañana', 'pasado mañana'][period];
    const date = addDays(this.now, period);
    const weekday = date.toLocaleDateString('es-ES', { weekday: 'long' });
    // A más de una semana, "el lunes" se confundiría con el próximo.
    return period < 0 || period > 6 ? `el ${weekday} ${date.getDate()} de ${date.toLocaleDateString('es-ES', { month: 'long' })}` : `el ${weekday}`;
  }

  when(date, hasTime, period) {
    const days = daysBetween(this.now, date);
    // Un evento de varios días puede haber empezado antes de hoy.
    return (period === 'week' && days >= 0 ? ` ${this.name(days)}` : '') + (hasTime ? ` ${time(date)}` : '');
  }

  tasks(all, period) {
    const range = interval(period, this.now);
    const dated = all.filter((task) => task.due).sort((a, b) => a.due - b.due);
    const due = dated.filter((task) => task.due >= range.start && task.due < range.end);
    const overdue = dated.filter((task) => task.due < startOfDay(this.now));
    const undated = all.length - dated.length;
    const sentences = [due.length
      ? `Tienes ${count(due.length, 'una tarea', 'tareas')} para ${this.name(period)}: ${join(due.map((task) => task.title + this.when(task.due, task.hasTime, period)))}.`
      : `No tienes tareas para ${this.name(period)}.`];
    if (period === 0 || period === 'week') {
      if (overdue.length) sentences.push(`Además, ${count(overdue.length, 'una atrasada', 'atrasadas')}: ${join(overdue.map((task) => task.title))}.`);
      if (undated) sentences.push(`Y ${count(undated, 'una tarea', 'tareas')} sin fecha.`);
    }
    return sentences.join(' ');
  }

  events(all, period, importantOnly) {
    const important = all.filter((event) => event.isImportant);
    // Si nada parece importante, mejor contarlo todo que callarse un evento.
    const shown = [...(importantOnly && important.length ? important : all)].sort((a, b) => a.start - b.start);
    if (!shown.length) return `No tienes eventos para ${this.name(period)}.`;
    const items = join(shown.map((event) => event.title + this.when(event.start, !event.isAllDay, period)));
    const body = count(shown.length, 'un evento', 'eventos');
    if (importantOnly && !important.length) return `No veo ninguno marcado como importante, pero tienes ${body} para ${this.name(period)}: ${items}.`;
    const adjective = importantOnly ? (shown.length === 1 ? ' importante' : ' importantes') : '';
    return `Tienes ${body}${adjective} para ${this.name(period)}: ${items}.`;
  }

  /** `forecast` es la respuesta de Open-Meteo. */
  weather({ current, daily }, period, place) {
    const location = place ? ` en ${place}` : '';
    const { weather_code: codes, temperature_2m_max: highs, temperature_2m_min: lows, precipitation_probability_max: rains } = daily;
    const available = Math.min(codes.length, highs.length, lows.length);
    if (period === 'week') {
      const days = Array.from({ length: available }, (_, day) =>
        `${this.name(day)}, ${describe(codes[day])}, entre ${Math.round(lows[day])} y ${degrees(highs[day])}`);
      return `Esta semana${location}: ${days.join('; ')}.`;
    }
    if (period >= available) return 'Solo tengo la previsión de los próximos siete días.';
    const rain = rains?.[period] >= 20 ? `, con un ${rains[period]} % de probabilidad de lluvia` : '';
    const range = `máxima de ${degrees(highs[period])} y mínima de ${degrees(lows[period])}`;
    return period === 0
      ? `Ahora mismo${location} hay ${degrees(current.temperature_2m)} y ${describe(current.weather_code)}. Hoy, ${range}${rain}.`
      : `Para ${this.name(period)}${location} se espera ${describe(codes[period])}, ${range}${rain}.`;
  }

  created(title, due, hasTime) {
    if (!due) return `He apuntado «${title}». ¿Cuándo te aviso?`;
    const day = this.name(daysBetween(this.now, due));
    return hasTime ? `Hecho. Te recordaré «${title}» ${day} ${time(due)}.` : `He apuntado «${title}» para ${day}. ¿A qué hora te aviso?`;
  }

  // MARK: Lo que se crea, se cambia o se borra. Un `item` es { kind, title, date, hasTime, days, from }.

  moment(date, hasTime) { return this.name(daysBetween(this.now, date)) + (hasTime ? ` ${time(date)}` : ''); }

  /** «Dentista», mañana a las 9:00 */
  short({ kind, title, date, hasTime, days = [], from = null }) {
    const when = days.length ? `${daysName(days)} ${time(date)}` : date ? this.moment(date, hasTime) : '';
    if (kind === 'alarm' && !title) return when + (from ? ` en ${from}` : '');
    return `«${title}»${when ? `, ${when}` : ''}${from ? ` en ${from}` : ''}`;
  }

  full(item) {
    if (item.kind !== 'alarm') return `${item.kind === 'event' ? 'el evento' : 'el recordatorio'} ${this.short(item)}`;
    const when = this.short(item);
    if (item.title) return `la alarma ${when}`;
    return `la alarma ${when.startsWith('de ') ? when : when.startsWith('el ') ? `del ${when.slice(3)}` : `de ${when}`}`;
  }

  createdEvent(title, start, end, isAllDay, saysEnd) {
    return `Hecho. He apuntado «${title}» en tu calendario para ${this.moment(start, !isAllDay)}${isAllDay ? ', todo el día' : saysEnd ? `, hasta ${time(end).slice(2)}` : ''}.`;
  }

  createdAlarm({ title, date, days }) {
    return `Hecho. Alarma ${title ? `«${title}» ` : ''}puesta ${days.length ? daysName(days) : `para ${this.name(daysBetween(this.now, date))}`} ${time(date)}.`;
  }

  alarms(items) {
    if (!items.length) return 'No tienes ninguna alarma puesta.';
    return `Tienes ${count(items.length, 'una alarma', 'alarmas')}: ${items.map((item) => this.short(item)).join('; ')}.`;
  }

  confirmDelete(items) {
    if (items.length === 1) return `¿Borro ${this.full(items[0])}?`;
    return `¿Borro ${items.length} ${nouns[items[0].kind][1]}? ${capital(join(items.slice(0, 5).map((item) => item.title ? `«${item.title}»` : this.short(item))))}${items.length > 5 ? ` y ${items.length - 5} más` : ''}.`;
  }

  whichOne(items) {
    const more = items.length > 4 ? ` Y ${items.length - 4} más.` : '';
    return `He encontrado varios: ${items.slice(0, 4).map((item) => this.short(item)).join('; ')}.${more} ¿Cuál?`;
  }

  found(items) {
    return `Tienes ${items.slice(0, 4).map((item) => this.full(item)).join('; ')}.${items.length > 4 ? ` Y ${items.length - 4} más.` : ''}`;
  }

  deleted(items) { return items.length === 1 ? `Hecho. He borrado ${items[0].title ? this.full({ ...items[0], date: null, days: [] }) : this.full(items[0])}.` : `Hecho. He borrado ${items.length} ${nouns[items[0].kind][1]}.`; }

  /** `item` ya lleva los datos nuevos. */
  changed({ kind, title, date, hasTime, days = [] }) {
    const what = `${{ task: 'El recordatorio', event: 'El evento', alarm: 'La alarma' }[kind]}${title ? ` «${title}»` : ''}`;
    if (days.length) return `Hecho. ${what} queda puesta ${daysName(days)} ${time(date)}.`;
    return date ? `Hecho. ${what} queda para ${this.moment(date, hasTime)}.` : `Hecho. Ahora es «${title}».`;
  }

  completed({ title }) { return `Hecho. Doy por hecho «${title}».`; }

  notFound({ kind, title }) {
    const what = kind ? `${nouns[kind][2]} ${nouns[kind][0]}` : 'nada';
    return title ? `No encuentro ${what} que se parezca a «${title}».` : `No encuentro ${what} así.`;
  }

  currentTime() { return `${this.now.getHours() === 1 ? 'Es la' : 'Son las'} ${clock(this.now)}.`; }

  currentDate() {
    const part = (options) => this.now.toLocaleDateString('es-ES', options);
    return `Hoy es ${part({ weekday: 'long' })}, ${this.now.getDate()} de ${part({ month: 'long' })} de ${this.now.getFullYear()}.`;
  }

  /** Devuelve el saludo con las mismas palabras: a «buenas tardes», «buenas tardes». */
  static greeting(text) {
    const keys = words(text).map((word) => word.key);
    const salutation = keys.includes('dias') ? '¡Buenos días!' : keys.includes('tardes') ? '¡Buenas tardes!'
      : keys.includes('noches') ? '¡Buenas noches!' : '¡Hola!';
    return `${salutation}${asksHowAlfredIs(keys) ? ' Estoy muy bien, gracias.' : ''} ¿En qué te ayudo?`;
  }

  static farewell(text) {
    const keys = words(text).map((word) => word.key);
    const opening = keys.includes('gracias') ? 'De nada.'
      : keys.some((key) => ['chao', 'chau', 'adios', 'hasta'].includes(key)) ? '¡Hasta luego!'
        : keys.includes('perfecto') ? 'Genial.' : 'Vale.';
    return `${opening} Si me necesitas, llámame.`;
  }
}

module.exports = { ReplyBuilder, HELP };
