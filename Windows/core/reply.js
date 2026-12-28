'use strict';
// Redacta las respuestas que se muestran y se leen en voz alta. Equivale a ReplyBuilder.swift.
const { normalize, words } = require('./text');
const { startOfDay, addDays, daysBetween, interval } = require('./dates');
const { asksHowAlfredIs } = require('./parser');

const HELP = 'Puedes preguntarme cualquier cosa y buscaré la respuesta. También qué tareas tienes hoy, qué eventos importantes hay esta '
  + 'semana o qué tiempo hará mañana. Y puedo crear recordatorios: di, por ejemplo, «recuérdame llamar a Ana mañana a las cinco».';

const count = (number, one, many) => (number === 1 ? one : `${number} ${many}`);
const degrees = (value) => `${Math.round(value)} ${Math.abs(Math.round(value)) === 1 ? 'grado' : 'grados'}`;
const clock = (date) => `${date.getHours()}:${String(date.getMinutes()).padStart(2, '0')}`;
const time = (date) => `${date.getHours() === 1 ? 'a la' : 'a las'} ${clock(date)}`;

function join(items) {
  if (items.length < 2) return items[0] ?? '';
  const last = items.at(-1);
  return `${items.slice(0, -1).join(', ')} ${normalize(last).startsWith('i') ? 'e' : 'y'} ${last}`;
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
    return `el ${addDays(this.now, period).toLocaleDateString('es-ES', { weekday: 'long' })}`;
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
