'use strict';
// Entiende frases en español sin conexión ni servicios de pago. Equivale a CommandParser.swift:
// si cambia una regla en un lado hay que cambiarla en el otro. Las pruebas son las mismas.
const { words: split, startsWith, includesPhrase } = require('./text');
const { startOfDay, addDays, at, daysBetween } = require('./dates');
const { asks, errand, simplify } = require('./reminder-phrases');
const { mailQuery, asksForChats, asksToWrite } = require('./mail');
const { parseOrder } = require('./orders');
const { lessonRequest } = require('./lessons');

const list = (text) => new Set(text.trim().split(/\s+/));
const lines = (...items) => new Set(items);
const keysOf = (words) => words.map((word) => word.key);
const subset = (set, other) => [...set].every((item) => other.has(item));
const some = (set, other) => [...set].some((item) => other.has(item));
const isAlfred = (key) => key === 'alfred' || key === 'alfredo';

const farewells = lines(
  'para', 'para ya', 'para de escuchar', 'deja de escuchar', 'deja de escucharme', 'ya no escuches', 'no escuches mas',
  'adios', 'hasta luego', 'hasta manana', 'hasta pronto', 'chao', 'chau', 'chao chao', 'eso es todo', 'eso es todo por hoy', 'nada mas',
  'no nada mas', 'ya esta', 'callate', 'silencio', 'basta', 'basta ya', 'stop', 'termina', 'descansa', 'apagate',
  'desconectate', 'duermete', 'no gracias', 'nada', 'dejalo', 'cancela');
const wellbeing = lines('como estas', 'como estas hoy', 'que tal', 'que tal estas', 'que tal todo', 'como te va', 'como va',
  'como va todo', 'como andas');
const weekdays = { domingo: 0, lunes: 1, martes: 2, miercoles: 3, jueves: 4, viernes: 5, sabado: 6 };
const months = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
const numbers = {
  una: 1, un: 1, uno: 1, primero: 1, dos: 2, tres: 3, cuatro: 4, cinco: 5, seis: 6, siete: 7, ocho: 8, nueve: 9, diez: 10, once: 11,
  doce: 12, trece: 13, catorce: 14, quince: 15, dieciseis: 16, diecisiete: 17, dieciocho: 18, diecinueve: 19, veinte: 20,
  veintiuna: 21, veintiun: 21, veintiuno: 21, veintidos: 22, veintitres: 23, veinticuatro: 24, veinticinco: 25, veintiseis: 26,
  veintisiete: 27, veintiocho: 28, veintinueve: 29, treinta: 30, cuarenta: 40, cincuenta: 50,
};
const dayPartHours = [9, 17, 21];
/** Expresiones sin hora exacta y los minutos que se esperan. */
const vagueDelays = [['dentro de un ratito', 10], ['dentro de un rato', 30], ['en un ratito', 10], ['en un rato', 30],
  ['en seguida', 10], ['enseguida', 10], ['mas tarde', 120], ['luego', 120]].map(([phrase, minutes]) => [phrase.split(' '), minutes]);

const vocabulary = list(`que cual cuales cuantos cuantas como tengo tenemos hay mi mis me dime leeme ensename dame ver son
  el la los las lo de del al para por en a y un una algun alguna algo todo todas todos
  hoy manana pasado semana dia tarde noche esta este proximo ahora favor alfred oye hola
  tarea tareas recordatorio recordatorios pendiente pendientes evento eventos cita citas reunion reuniones
  calendario importante importantes agenda resumen planes hacer lista libre estoy
  clima tiempo hace hara va llover llueve llovera lluvia frio calor sol viento temperatura grados paraguas`);

const number = (key) => (/^\d+$/.test(key ?? '') ? Number(key) : Object.hasOwn(numbers, key) ? numbers[key] : null);
const weekdayOf = (key) => (Object.hasOwn(weekdays, key) ? weekdays[key] : null);
/** "mañana" es un día salvo en "la mañana" o "esta mañana". */
const isTomorrow = (keys, index) => keys[index] === 'manana' && (index === 0 || !['la', 'esta'].includes(keys[index - 1]));

/** "Vale, para, Alfred" o "gracias, eso es todo": solo cuenta si no se dice nada más. */
function isFarewell(all) {
  const courtesies = list('vale bueno ok ya gracias muchas alfred alfredo');
  const keys = [...all];
  while (keys.length > 1 && isAlfred(keys.at(-1))) keys.pop();
  if (keys.at(-2) === 'por' && keys.at(-1) === 'favor') keys.splice(-2);
  while (keys.length) {
    if (farewells.has(keys.join(' '))) return true;
    if (!courtesies.has(keys.shift())) return false;
  }
  return false;
}

/** "Gracias" y "vale, perfecto" terminan la conversación; un "vale" suelto solo dice que se ha entendido. */
function closing(keys) {
  const polite = list(`vale perfecto gracias muchas muchisimas mil genial ok okay okey muy bien bueno estupendo fenomenal listo
    ya de acuerdo por todo la tu ayuda alfred alfredo si`);
  if (keys.length > 7 || !keys.every((key) => polite.has(key))) return null;
  return { type: keys.some((key) => ['gracias', 'perfecto', 'listo'].includes(key)) ? 'thanks' : 'acknowledgment' };
}

function asksHowAlfredIs(keys) {
  const courtesies = list('hola oye buenas buenos dias tardes noches alfred alfredo y tu');
  return wellbeing.has(keys.filter((key) => !courtesies.has(key)).join(' '));
}

function isGreeting(keys) {
  const hellos = lines('hola', 'buenas', 'buenos dias', 'buenas tardes', 'buenas noches', 'hola buenas');
  const phrase = keys.join(' ');
  return asksHowAlfredIs(keys) || hellos.has(phrase) || (phrase.startsWith('hola ') && hellos.has(phrase.slice(5)));
}

/** "Busca en Google quién ganó la liga" pide buscar aunque hable de fechas o del tiempo. */
function parseSearch(words) {
  const openings = ['busca en google', 'buscame en google', 'busca en internet', 'buscame en internet', 'pregunta a google',
    'busca', 'buscame', 'googlea'].map((opening) => opening.split(' '));
  const keys = keysOf(words);
  const opening = openings.find((each) => startsWith(keys, each));
  if (!opening || words.length <= opening.length) return null;
  return { type: 'question', text: words.slice(opening.length).map((word) => word.raw).join(' ') };
}

function cityIn(words) {
  const stops = list('hoy manana pasado esta este semana por para ahora ahorita va hace hara el lunes martes miercoles jueves viernes sabado domingo');
  const notCities = lines('casa', 'el', 'la', 'la calle', 'la tarde', 'la noche');
  for (let index = 0; index < words.length; index++) {
    if (words[index].key !== 'en') continue;
    const city = [];
    for (const word of words.slice(index + 1)) {
      // "El" puede empezar el nombre de una ciudad ("El Paso"), pero no seguirlo.
      if (stops.has(word.key) && !(city.length === 0 && word.key === 'el')) break;
      city.push(word);
    }
    if (city.length && !notCities.has(keysOf(city).join(' '))) return city.map((word) => word.raw).join(' ');
  }
  return null;
}

class CommandParser {
  constructor(now = new Date()) { this.now = now; }

  /** Entiende también lo que se apoya en la petición anterior: tras preguntar por el clima, «¿y mañana?» o «¿y en Madrid?». */
  parseAfter(text, previous) {
    const command = this.parse(text);
    if (!previous) return command;
    // Tras oír sus recordatorios, «bórralos» y «borra todo» hablan de ellos.
    const listed = { tasks: 'task', events: 'event', alarms: 'alarm' }[previous.type];
    if (command.type === 'change' && command.action === 'delete' && !command.kind && !command.title && listed
      && (command.isAll || (command.isPronoun && /(los|las)$/.test(split(text).at(-1).key)))) return { ...command, kind: listed, isAll: true };
    if (command.type !== 'question') return command;
    const words = split(text);
    if (words[0]?.key !== 'y') return command;
    words.shift();
    const period = this.period(keysOf(words));
    const city = cityIn(words);
    const linking = list('para el la en por que pasado manana hoy semana esta toda tarde noche');
    const cityWords = new Set(keysOf(split(city ?? '')));
    if ((period === null && city === null) || !words.every(({ key }) =>
      linking.has(key) || weekdayOf(key) !== null || cityWords.has(key))) return command;
    if (previous.type === 'weather') return { type: 'weather', period: period ?? previous.period, city: city ?? previous.city };
    if (city !== null) return command;
    switch (previous.type) {
      case 'tasks': case 'summary': return { type: previous.type, period: period ?? 0 };
      case 'events': return { type: 'events', period: period ?? 0, importantOnly: previous.importantOnly };
      default: return command;
    }
  }

  parse(text) {
    const words = split(text);
    if (asksHowAlfredIs(keysOf(words))) return { type: 'greeting' };
    // "Oye Alfred, ..." o "Hola Alfred, ...": el saludo no forma parte de la petición.
    const fillers = list('hola oye alfred alfredo buenas buenos dias tardes noches por favor');
    // El "por" de "por favor" sobra; el de "por qué", no.
    while (words.length && fillers.has(words[0].key) && !(words[0].key === 'por' && words[1]?.key !== 'favor')) words.shift();
    if (!words.length) return { type: 'greeting' };
    const keys = keysOf(words);
    if (isFarewell(keys)) return { type: 'stop' };
    const special = closing(keys) ?? parseSearch(words) ?? (asksToWrite(keys) ? { type: 'cannotWrite' } : null) ?? parseOrder(this, words) ?? this.parseReminder(words);
    if (special) return special;

    const set = new Set(keys);
    const period = this.period(keys);
    const isPersonal = some(set, list('tengo mi mis me'));
    const question = { type: 'question', text };

    if (set.has('hora') && subset(set, list('que hora es son la tienes dime ahora me dices'))) return { type: 'time' };
    if ((set.has('dia') || set.has('fecha')) && subset(set, list('que dia fecha es hoy a estamos de la dime en'))
      && !(set.has('de') && set.has('dia'))) return { type: 'date' };
    if (keys.join(' ') === 'ayuda' || includesPhrase(keys, ['que', 'puedes', 'hacer']) || includesPhrase(keys, ['que', 'sabes', 'hacer'])) {
      return { type: 'help' };
    }

    // "¿Qué es la lluvia?" o "¿Quién inventó el calendario?" preguntan por el mundo, no por la agenda.
    const isDefinition = ['es', 'son', 'fue', 'significa', 'era'].includes(keys[1]) && ['que', 'quien', 'quienes'].includes(keys[0]);
    const isGeneral = !isPersonal && (isDefinition
      || list('quien quienes cuanto cuantos cuanta cuantas cuando donde por como cual cuales').has(keys[0]));

    const weatherWords = list('clima llover llueve llovera lluvia temperatura paraguas grados nevar nieva pronostico chubasquero abrigo chaqueta');
    const asksTime = set.has('tiempo') && !some(set, list('tengo cuanto mucho'))
      && (keys.length <= 2 || period !== null || some(set, list('hace hara esta')));
    const asksWeather = some(set, weatherWords) || asksTime || (set.has('hace') && some(set, list('frio calor sol viento')));
    const isWeatherNow = period !== null || some(set, list('hace va esta hay'));
    if (asksWeather && !isDefinition && (!isGeneral || isWeatherNow)) return { type: 'weather', period: period ?? 0, city: cityIn(words) };
    if (isGeneral) return question;
    const mail = !isDefinition && mailQuery(keys, isPersonal, period === 0);
    if (mail) return mail;
    if (!isDefinition && asksForChats(keys, isPersonal)) return { type: 'chats' };

    const asksTasks = some(set, list('tarea tareas recordatorio recordatorios pendiente pendientes'))
      || (set.has('hacer') && set.has('tengo')) || includesPhrase(keys, ['me', 'toca']) || includesPhrase(keys, ['me', 'queda']);
    const asksEvents = some(set, list('evento eventos cita citas reunion reuniones calendario')) && (isPersonal || cityIn(words) === null);
    if (asksTasks && asksEvents) return { type: 'summary', period: period ?? 0 };
    if (asksTasks) return { type: 'tasks', period: period ?? 0 };
    if (asksEvents) {
      const importantOnly = set.has('importante') || set.has('importantes');
      // Sin fecha, "eventos importantes" tiene más sentido para toda la semana.
      return { type: 'events', period: period ?? (importantOnly ? 'week' : 0), importantOnly };
    }

    const asksAgenda = some(set, list('agenda resumen planes')) && (keys.length <= 2 || period !== null || isPersonal || set.has('dia'));
    const asksWhatIHave = (keys.at(-2) === 'que' && keys.at(-1) === 'tengo')
      || (set.has('tengo') && period !== null) || includesPhrase(keys, ['estoy', 'libre'])
      || (period !== null && (includesPhrase(keys, ['que', 'hay']) || includesPhrase(keys, ['mi', 'dia'])) && keys.length <= 5);
    if (asksAgenda || asksWhatIHave) return { type: 'summary', period: period ?? 0 };
    return question;
  }

  /** "¿Quién pintó Las Meninas?": pregunta por el mundo sin ninguna duda. */
  static isClearQuestion(text) {
    const keys = keysOf(split(text));
    const starts = list('quien quienes cual cuales cuando cuanto cuantos cuanta cuantas donde busca buscame');
    return (starts.has(keys[0]) || startsWith(keys, ['por', 'que']) || startsWith(keys, ['que', 'es']))
      && !some(new Set(keys), list('me mi mis tengo debo estoy hoy manana'));
  }

  /** Si las reglas no dejan duda de lo que se pide. Si la dejan, conviene que decida el modelo, si lo hay:
   * "tengo médico mañana a las once" no pregunta por la agenda. */
  isCertain(command, text) {
    const words = split(text);
    switch (command.type) {
      case 'question': return CommandParser.isClearQuestion(text);
      case 'change': return command.isSure || command.isPronoun;
      case 'createReminder': return !command.title || asks(words);
      // «Escríbeme un mensaje de cumpleaños» no pregunta por los suyos.
      case 'chats': return !words.some(({ key }) => /^(escrib|redact|invent)(e|a|i|ir|ar)(me)?$/.test(key));
      case 'tasks': case 'events': case 'summary': case 'weather': {
        if (CommandParser.isClearQuestion(text)) return false;
        const city = new Set(keysOf(split(cityIn(words) ?? '')));
        return words.every(({ key }) => vocabulary.has(key) || weekdayOf(key) !== null || city.has(key));
      }
      default: return true;
    }
  }

  /** Si a la frase le falta el final: acaba en "que" o "para", o pide un recordatorio sin decir de qué. */
  static seemsUnfinished(text) {
    const keys = keysOf(split(text));
    if (!keys.length || (keys.length === 1 && keys[0] === 'para')) return false;
    if (list('que de del para a al el la las los un una y en con por mi su o').has(keys.at(-1))) return true;
    const parser = new CommandParser();
    // "Cuando diga modo trabajo...": falta qué hacer.
    if (lessonRequest(parser, text)?.action === '') return true;
    const command = parser.parse(text);
    return command.type === 'createReminder' && !command.title;
  }

  // Lo que usan las órdenes de orders.js.
  number(key) { return number(key); }
  simplify(text) { return simplify(split(text)); }
  extractTime(words) { return extractTime(words); }
  extractDayPart(words) { return extractDayPart(words); }
  moment(day, hour, minute) { return at(addDays(startOfDay(this.now), day), hour, minute); }

  offsetTo(weekday) { return (weekday - this.now.getDay() + 7) % 7; }

  period(keys) {
    if (keys.includes('semana')) return 'week';
    for (let index = 0; index < keys.length; index++) {
      const weekday = weekdayOf(keys[index]);
      if (weekday !== null) return this.offsetTo(weekday);
      if (keys[index] === 'hoy') return 0;
      if (isTomorrow(keys, index)) return keys[index - 1] === 'pasado' ? 2 : 1;
    }
    return null;
  }

  // MARK: Crear recordatorios

  parseReminder(words) {
    const rest = errand(simplify(words), (before) => {
      const left = [...before];
      return this.extractDate(left).date !== null && left.every(({ key }) => ['para', 'el', 'de'].includes(key));
    });
    if (!rest) return null;

    const when = this.extractDate(rest);
    while (rest.length && ['que', 'para', 'de', 'a', 'del', 'me'].includes(rest[0].key)) rest.shift();
    // "Que tengo que llamar a Ana" es "llamar a Ana".
    for (const duty of [['tengo', 'que'], ['hay', 'que'], ['he', 'de'], ['debo']]) {
      if (rest.length > duty.length && startsWith(keysOf(rest), duty)) rest.splice(0, duty.length);
    }
    while (rest.length && ['que', 'para', 'de', 'a', 'el', 'la', 'y'].includes(rest.at(-1).key)) rest.pop();
    // "Recuérdame que tengo hoy", sin tilde, también es una pregunta.
    if (rest.length === 1 && rest[0].key === 'tengo') return null;

    const title = rest.map((word) => word.raw).join(' ');
    return { type: 'createReminder', title: title.slice(0, 1).toUpperCase() + title.slice(1), due: when.date, hasTime: when.hasTime };
  }

  /** La respuesta a "¿a qué hora te aviso?". `day` es el día ya elegido. Devuelve null si la frase habla de otra cosa. */
  reminderDate(text, day) {
    const courtesies = list('alfred pues vale si mejor ponlo avisame recuerdamelo sobre para');
    const words = simplify(split(text)).filter(({ key }) => !courtesies.has(key));
    const insert = (...texts) => words.unshift(...texts.map((each) => ({ raw: each, key: each })));
    if (words.length) {
      const first = words[0].key;
      // "Las cinco" o "5 y media".
      if (first === 'las' || startsWith(keysOf(words), ['la', 'una'])) insert('a');
      else if (number(first.split(':')[0]) !== null) insert('a', 'las');
    }
    const count = words.length;
    const when = this.extractDate(words, day ? daysBetween(this.now, day) : null);
    return when.date && words.length < count && !words.length ? when : null;
  }

  /** Lo que se contesta a "¿a qué hora te aviso?" sin dar una hora: 'noNotice', 'anyTime' o null. */
  static refusal(text) {
    const answer = keysOf(split(text)).filter((key) => key !== 'alfred' && key !== 'gracias').join(' ');
    if (['no', 'sin aviso', 'no hace falta', 'no me avises', 'nunca'].includes(answer)) return 'noNotice';
    return ['da igual', 'me da igual', 'cualquiera', 'a cualquier hora', 'cualquier hora', 'cuando quieras', 'cuando sea',
      'la que quieras', 'a la que quieras', 'elige tu', 'tu eliges', 'decide tu', 'no se', 'no lo se', 'ponla tu', 'tu mismo',
    ].includes(answer) ? 'anyTime' : null;
  }

  /** La hora que Alfred elige si la persona no dice ninguna: las 9, las 17 o las 21, la primera que quede a más de una hora. */
  sensibleTime(day) {
    const first = new Date(Math.max(startOfDay(day ?? this.now), startOfDay(this.now)));
    return [0, 1].flatMap((offset) => dayPartHours.map((hour) => at(addDays(first, offset), hour)))
      .find((date) => date > +this.now + 36e5);
  }

  soon(minutes) { return new Date(+this.now + minutes * 6e4); }

  /** Saca la fecha y la hora de la frase y deja en `words` solo el título. */
  extractDate(words, defaultDay = null) {
    const delay = this.extractDelay(words);
    if (delay) return { date: delay, hasTime: true };

    let time = extractTime(words);
    const part = extractDayPart(words);
    if (part && time) {
      // "Esta tarde a las 5"
      if (time.isAmbiguous && part.hour >= 12 && time.hour < 12) time.hour += 12;
      time.isAmbiguous = false;
    } else if (part) {
      time = { hour: part.hour, minute: 0, isAmbiguous: false };
    }
    const calendarDay = this.extractCalendarDay(words);
    const day = calendarDay ?? this.extractNamedDay(words) ?? defaultDay;
    if (!time && day === null) return { date: null, hasTime: false };
    const base = addDays(startOfDay(this.now), day ?? 0);
    if (!time) return { date: base, hasTime: false };

    let { hour } = time;
    if (time.isAmbiguous) {
      // Sin "de la mañana" ni "de la tarde": de 1 a 7 suele ser por la tarde.
      if (hour < 8) hour += 12;
      else if ((day ?? 0) === 0 && at(base, hour, time.minute) <= this.now && hour < 12) hour += 12;
    }
    let date = at(base, hour, time.minute);
    // "Esta tarde", dicho cuando ya son las seis.
    if (part && (part.isToday || day === 0) && (day ?? 0) === 0 && date <= this.now) return { date: this.soon(30), hasTime: true };
    if (day === null && date <= this.now) {
      // Hoy ya ha pasado: mañana, y de 8 a 11 otra vez por la mañana.
      if (time.isAmbiguous && time.hour >= 8) hour = time.hour;
      date = at(addDays(base, 1), hour, time.minute);
    }
    return { date, hasTime: true };
  }

  /** "hoy", "pasado mañana", "el lunes". Devuelve los días que faltan. */
  extractNamedDay(words) {
    const keys = keysOf(words);
    for (let index = 0; index < keys.length; index++) {
      const weekday = weekdayOf(keys[index]);
      let start = index;
      let day;
      if (keys[index] === 'hoy') {
        day = 0;
      } else if (isTomorrow(keys, index)) {
        const isAfter = keys[index - 1] === 'pasado';
        day = isAfter ? 2 : 1;
        if (isAfter) start--;
      } else if (weekday !== null && index > 0 && ['el', 'este', 'proximo'].includes(keys[index - 1])) {
        // Un recordatorio para "el lunes" dicho en lunes es para el siguiente.
        day = this.offsetTo(weekday) || 7;
        start--;
        if (keys[start] === 'proximo' && keys[start - 1] === 'el') start--;
      } else if (weekday !== null && (index === 0 || index === keys.length - 1)) {
        // "Reunión con Ana, lunes"
        day = this.offsetTo(weekday) || 7;
      } else continue;
      // "para mañana", "para el lunes"
      if (keys[start - 1] === 'para') start--;
      words.splice(start, index + 1 - start);
      return day;
    }
    return null;
  }

  /** "en tres días", "el 5 de enero", "el día 5". Devuelve los días que faltan. */
  extractCalendarDay(words) {
    const keys = keysOf(words);
    for (let index = 0; index < keys.length; index++) {
      if (['dia', 'dias'].includes(keys[index]) && index >= 2 && number(keys[index - 1]) !== null) {
        const isInside = keys[index - 2] === 'de' && keys[index - 3] === 'dentro';
        if (keys[index - 2] !== 'en' && !isInside) continue;
        const start = index - (isInside ? 3 : 2);
        words.splice(start, index + 1 - start);
        return number(keys[index - 1]);
      }
      if (keys[index] !== 'el') continue;
      const hasWord = keys[index + 1] === 'dia';
      const position = index + (hasWord ? 2 : 1);
      const day = number(keys[position]);
      if (day === null || day < 1 || day > 31) continue;
      let end = position;
      let month = null;
      if (keys[position + 1] === 'de' && months.includes(keys[position + 2])) {
        month = months.indexOf(keys[position + 2]);
        end = position + 2;
      } else if (!hasWord && position !== keys.length - 1 && !['a', 'por'].includes(keys[position + 1])) {
        // "El 5" sin mes puede ser "el 5 estrellas": solo vale al final o antes de la hora.
        continue;
      }
      const next = this.nextDate(day, month);
      if (!next) continue;
      words.splice(index, end + 1 - index);
      return daysBetween(this.now, next);
    }
    return null;
  }

  /** El próximo día con ese número (y ese mes, si se dice), hoy incluido. */
  nextDate(day, month) {
    const today = startOfDay(this.now);
    // Ocho años bastan para el 29 de febrero.
    for (let step = 0; step < 97; step++) {
      const date = new Date(today.getFullYear(), today.getMonth() + step, day);
      if (date.getDate() === day && date >= today && (month === null || date.getMonth() === month)) return date;
    }
    return null;
  }

  /** "en 10 minutos", "dentro de una hora", "en media hora", "en un rato" */
  extractDelay(words) {
    const keys = keysOf(words);
    for (const [phrase, minutes] of vagueDelays) {
      // Solo al principio o al final: en "luego" de en medio puede ir parte del recado.
      for (const start of [0, keys.length - phrase.length]) {
        if (start < 0 || !startsWith(keys.slice(start), phrase)) continue;
        words.splice(start, phrase.length);
        return this.soon(minutes);
      }
    }
    for (let unit = 2; unit < keys.length; unit++) {
      if (!['minuto', 'minutos', 'hora', 'horas'].includes(keys[unit])) continue;
      const isHour = keys[unit].startsWith('hora');
      const amount = number(keys[unit - 1]);
      const minutes = isHour && keys[unit - 1] === 'media' ? 30 : amount === null ? null : isHour ? amount * 60 : amount;
      if (minutes === null) continue;
      const start = keys[unit - 2] === 'en' ? unit - 2 : keys[unit - 2] === 'de' && keys[unit - 3] === 'dentro' ? unit - 3 : -1;
      if (start < 0) continue;
      words.splice(start, unit + 1 - start);
      return this.soon(minutes);
    }
    return null;
  }
}

/** "por la mañana" (9:00), "esta tarde" (17:00), "por la noche" (21:00), "al mediodía" (12:00) */
function extractDayPart(words) {
  const hours = { manana: dayPartHours[0], tarde: dayPartHours[1], noche: dayPartHours[2] };
  const keys = keysOf(words);
  for (let index = 1; index < keys.length; index++) {
    if (keys[index] === 'mediodia' && ['al', 'a'].includes(keys[index - 1])) {
      words.splice(index - 1, 2);
      return { hour: 12, isToday: false };
    }
    if (!Object.hasOwn(hours, keys[index])) continue;
    const hour = hours[keys[index]];
    if (keys[index - 1] === 'esta') {
      words.splice(index - 1, 2);
      return { hour, isToday: true };
    }
    if (keys[index - 1] === 'la' && ['por', 'en'].includes(keys[index - 2])) {
      words.splice(index - 2, 3);
      return { hour, isToday: false };
    }
  }
  return null;
}

/** "a las 5", "a las cinco y media", "a las 17:30", "a las 8 de la tarde", "a la 1 menos cuarto" */
function extractTime(words) {
  const keys = keysOf(words);
  for (let start = 0; start + 2 < keys.length; start++) {
    if (keys[start] !== 'a' || !['las', 'la'].includes(keys[start + 1])) continue;
    const parts = keys[start + 2].split(/[:.h]/).filter(Boolean);
    let hour = number(parts[0]);
    if (hour === null || hour > 23) continue;
    let minute = parts.length > 1 ? Number(/^\d+$/.test(parts[1]) ? parts[1] : 0) : 0;
    if (minute > 59) continue;
    let next = start + 3;
    if (['y', 'menos'].includes(keys[next]) && next + 1 < keys.length) {
      const spoken = keys[next + 1] === 'media' ? 30 : keys[next + 1] === 'cuarto' ? 15 : number(keys[next + 1]);
      if (spoken !== null && spoken < 60) {
        if (keys[next] === 'y') {
          minute = spoken;
        } else {
          minute = 60 - spoken;
          hour = (hour + 23) % 24;
        }
        next += 2;
      }
    }
    let isAmbiguous = hour >= 1 && hour < 12 && !parts[0].startsWith('0');
    if (['de', 'por'].includes(keys[next]) && keys[next + 1] === 'la' && ['manana', 'tarde', 'noche', 'madrugada'].includes(keys[next + 2])) {
      const isLate = ['tarde', 'noche'].includes(keys[next + 2]);
      if (isLate && hour < 12) hour += 12;
      else if (hour === 12 && keys[next + 2] !== 'tarde') hour = 0;
      isAmbiguous = false;
      next += 3;
    }
    words.splice(start, next - start);
    return { hour, minute, isAmbiguous };
  }
  return null;
}

module.exports = { CommandParser, asksHowAlfredIs, isGreeting };
