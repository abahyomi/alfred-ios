'use strict';
const { date, now } = require('./fixture');
const test = require('node:test');
const assert = require('node:assert/strict');
const { CommandParser } = require('../core/parser');
const { ReplyBuilder } = require('../core/reply');
const { commandIn } = require('../core/wake');
const { spell, sentences } = require('../core/spoken');
const { spanish } = require('../core/phonemes');
const { soften, shapes, mouthTrack } = require('../core/voice');
const web = require('../core/web');
const phrases = require('./phrases.json');

const parser = new CommandParser(now);
const parse = (text) => parser.parse(text);
const question = (text) => ({ type: 'question', text });
const equal = assert.deepEqual;

test('entiende las mismas frases que la app de iPhone', () => {
  for (const [text, expected] of phrases.commands) equal(parse(text), expected, text);
  for (const [text, title, due, hasTime] of phrases.reminders) {
    equal(parse(text), { type: 'createReminder', title, due: due && date(...due), hasTime }, text);
  }
  equal(parse('Alfred, busca en Google qué tiempo hace en Marte'), question('qué tiempo hace en Marte'));
  equal(parse('busca recetas de paella'), question('recetas de paella'));
  for (const text of ['¿Recuerdas quién ganó la liga?', '¿Cómo recordar los nombres?', '¿Quién inventó la alarma?', '¿Para qué sirve el sol?']) {
    equal(parse(text), question(text), text);
  }
  equal(parse('¿Me puedes recordar qué tengo mañana?'), { type: 'summary', period: 1 });
  equal(parse('¿Tengo que hacer algo hoy?'), { type: 'tasks', period: 0 });
  equal(parse('¿Estoy libre el viernes?'), { type: 'summary', period: 4 });
  equal(parse('¿Qué me toca hoy?'), { type: 'tasks', period: 0 });
  equal(parse('¿Necesito paraguas mañana?'), { type: 'weather', period: 1, city: null });
  equal(parse('Buenos días, ¿qué tareas tengo hoy?'), { type: 'tasks', period: 0 });
});

/** En phrases.json solo está lo que no es vacío, con las fechas como día de diciembre, hora y minuto. */
const defaults = {
  createEvent: { title: '', start: null, hasTime: false, minutes: null }, createAlarm: { title: '', at: null, days: [] }, alarms: {},
  change: { kind: null, title: '', day: null, minute: null, when: null, shift: null, newTitle: null, isAll: false, isPronoun: false, isSure: false },
  createReminder: { title: '', due: null, hasTime: false },
};

test('entiende los eventos, las alarmas y los cambios', () => {
  for (const [text, short] of phrases.orders) {
    const expected = { ...defaults[short.type], ...short };
    for (const key of ['start', 'at', 'due']) if (expected[key]) expected[key] = date(...expected[key]);
    equal(parse(text), expected, text);
  }
});

test('empieza y termina la conversación', () => {
  for (const text of ['Para', 'vale, para', 'Alfred, para', 'deja de escuchar por favor', 'Gracias, eso es todo', 'Adiós Alfred', 'nada más',
    'Chao', 'chao Alfred', 'vale, chao']) equal(parse(text).type, 'stop', text);
  for (const text of ['Gracias', 'Muchas gracias', 'Vale, gracias', 'Vale, perfecto', 'vale perfecto gracias', 'ok, muchas gracias Alfred', 'Perfecto']) {
    equal(parse(text).type, 'thanks', text);
  }
  equal(parse('vale').type, 'acknowledgment');
  equal(ReplyBuilder.farewell('Vale, gracias'), 'De nada. Si me necesitas, llámame.');
  equal(ReplyBuilder.farewell('Chao'), '¡Hasta luego! Si me necesitas, llámame.');
  for (const [text, reply] of [
    ['Alfred', '¡Hola! ¿En qué te ayudo?'], ['Hola Alfred', '¡Hola! ¿En qué te ayudo?'], ['Buenos días', '¡Buenos días! ¿En qué te ayudo?'],
    ['¿Cómo estás, Alfred?', '¡Hola! Estoy muy bien, gracias. ¿En qué te ayudo?'],
    ['Buenas noches, ¿qué tal?', '¡Buenas noches! Estoy muy bien, gracias. ¿En qué te ayudo?'],
  ]) {
    equal(parse(text).type, 'greeting', text);
    equal(ReplyBuilder.greeting(text), reply, text);
  }
});

test('sigue el hilo', () => {
  const weather = { type: 'weather', period: 0, city: 'Madrid' };
  equal(parser.parseAfter('¿Y mañana?', weather), { ...weather, period: 1 });
  equal(parser.parseAfter('¿Y en Las Palmas?', weather), { ...weather, city: 'Las Palmas' });
  equal(parser.parseAfter('¿Y para el viernes?', { type: 'tasks', period: 0 }), { type: 'tasks', period: 4 });
  equal(parser.parseAfter('¿Y quién ganó hoy?', weather), question('¿Y quién ganó hoy?'));
  equal(parser.parseAfter('¿Y mañana?', null), question('¿Y mañana?'));
});

test('entiende la hora que falta', () => {
  for (const [text, day, expected, hasTime] of [
    ['A las cinco', null, date(28, 17), true], ['a las cinco', date(29), date(29, 17), true],
    ['Las 9 y media de la noche', null, date(28, 21, 30), true], ['8:30', date(29), date(29, 8, 30), true],
    ['Pues mañana a las 9', null, date(29, 9), true], ['en diez minutos', null, date(28, 10, 40), true],
    ['al mediodía', null, date(28, 12), true], ['mañana', null, date(29), false], ['por la tarde', date(29), date(29, 17), true],
    ['en un rato', null, date(28, 11), true], ['luego', null, date(28, 12, 30), true],
  ]) equal(parser.reminderDate(text, day), { date: expected, hasTime }, text);
  for (const text of ['¿Qué tiempo hace mañana?', 'No', 'Recuérdame llamar a Ana a las 5', '¿Quién pintó Las Meninas?', 'para']) {
    equal(parser.reminderDate(text, date(29)), null, text);
  }
  const chosen = (hour, day) => new CommandParser(date(28, hour, 30)).sensibleTime(day);
  equal(chosen(10, null), date(28, 17));
  equal(chosen(16, null), date(28, 21));
  equal(chosen(22, date(28)), date(29, 9));
  equal(chosen(22, date(30)), date(30, 9));
  equal(CommandParser.refusal('Me da igual'), 'anyTime');
  equal(CommandParser.refusal('No hace falta'), 'noNotice');
  equal(CommandParser.refusal('a las 5'), null);
  for (const text of ['recuérdame', 'Recuérdame que', 'recuérdame mañana a las 5', '¿qué tiempo hace en', 'ponme un recordatorio']) {
    assert(CommandParser.seemsUnfinished(text), text);
  }
  for (const text of ['para', 'recuérdame comprar pan', '¿Qué hora es?', 'vale, gracias']) assert(!CommandParser.seemsUnfinished(text), text);
});

test('redacta las respuestas', () => {
  const reply = new ReplyBuilder(now);
  const tasks = [
    { title: 'Informe', due: date(28, 17), hasTime: true }, { title: 'Pan', due: date(28), hasTime: false },
    { title: 'Luz', due: date(26), hasTime: false }, { title: 'Leer', due: null, hasTime: false },
    { title: 'Dentista', due: date(29, 9), hasTime: true },
  ];
  equal(reply.tasks(tasks, 0), 'Tienes 2 tareas para hoy: Pan e Informe a las 17:00. Además, una atrasada: Luz. Y una tarea sin fecha.');
  equal(reply.tasks(tasks, 1), 'Tienes una tarea para mañana: Dentista a las 9:00.');
  equal(reply.tasks([], 0), 'No tienes tareas para hoy.');
  const events = [
    { title: 'Cena', start: date(29, 21), isAllDay: false, isImportant: false }, { title: 'Boda', start: date(32), isAllDay: true, isImportant: true },
  ];
  equal(reply.events(events, 'week', true), 'Tienes un evento importante para los próximos siete días: Boda el viernes.');
  equal(reply.events([events[0]], 1, true), 'No veo ninguno marcado como importante, pero tienes un evento para mañana: Cena a las 21:00.');
  const forecast = {
    current: { temperature_2m: 18.6, weather_code: 2 },
    daily: { weather_code: [2, 61], temperature_2m_max: [21.2, 19], temperature_2m_min: [15.4, 1.2], precipitation_probability_max: [5, 70] },
  };
  equal(reply.weather(forecast, 0, 'Telde'), 'Ahora mismo en Telde hay 19 grados y algunas nubes. Hoy, máxima de 21 grados y mínima de 15 grados.');
  equal(reply.weather(forecast, 1, null), 'Para mañana se espera lluvia, máxima de 19 grados y mínima de 1 grado, con un 70 % de probabilidad de lluvia.');
  equal(reply.weather(forecast, 5, null), 'Solo tengo la previsión de los próximos siete días.');
  equal(reply.created('Llamar a Ana', date(29, 13), true), 'Hecho. Te recordaré «Llamar a Ana» mañana a las 13:00.');
  equal(reply.created('Pan', null, false), 'He apuntado «Pan». ¿Cuándo te aviso?');
  equal(reply.created('Pan', date(29), false), 'He apuntado «Pan» para mañana. ¿A qué hora te aviso?');
  equal(reply.currentTime(), 'Son las 10:30.');
  equal(reply.currentDate(), 'Hoy es lunes, 28 de diciembre de 2026.');
});

test('reconoce su nombre', () => {
  for (const [heard, command] of [
    ['Alfred, ¿qué hora es?', 'qué hora es'], ['estaba hablando y oye Alfredo qué tiempo hace', 'qué tiempo hace'],
    ['al Fred eventos de hoy', 'eventos de hoy'], ['Alfred recuérdame llamar a Alfredo', 'recuérdame llamar a Alfredo'], ['Alfred', ''],
    ['qué hora es', null], ['', null], ['Hola Alfred', 'Hola'], ['¿Cómo estás, Alfred?', 'Cómo estás'],
    ['pues eso, buenos días Alfred', 'buenos días'], ['Buenas tardes', 'Buenas tardes'],
    ['buenas noches, ¿qué tengo mañana?', 'buenas noches qué tengo mañana'], ['buenos días Alfred qué día es hoy', 'qué día es hoy'],
    ['hola, ¿cómo estás?', null], ['hace buenos', null],
  ]) equal(commandIn(heard), command, heard);
});

test('lee cifras y símbolos', () => {
  for (const [text, expected] of [
    ['Dentista a las 17:30.', 'Dentista a las cinco y media de la tarde.'], ['Comer a las 13:00.', 'Comer a la una de la tarde.'],
    ['Son las 8:45.', 'Son las nueve menos cuarto de la mañana.'],
    ['Hoy es lunes, 28 de diciembre de 2026.', 'Hoy es lunes, veintiocho de diciembre de dos mil veintiséis.'],
    ['Hay 21 grados y 21 tareas.', 'Hay veintiún grados y veintiuna tareas.'], ['Un 70 % de lluvia.', 'Un setenta por ciento de lluvia.'],
    ['Mide 3,5 km y costó 1.250 €.', 'Mide tres coma cinco kilómetros y costó mil doscientos cincuenta euros.'],
    ['Hace -3 grados.', 'Hace menos tres grados.'], ['Te recordaré «Llamar a Ana» hoy.', 'Te recordaré Llamar a Ana hoy.'],
    ['siglo XVI', 'siglo dieciséis'], ['siglo V y Juan Carlos I', 'siglo cinco y Juan Carlos I'], ['Alfonso XII', 'Alfonso doce'],
    ['47.352.101 personas', 'cuarenta y siete millones trescientos cincuenta y dos mil ciento una personas'],
  ]) equal(spell(text), expected);
  equal(sentences('Hecho. Te recordaré pan. ¿Algo más para hoy?'), ['Hecho. Te recordaré pan.', '¿Algo más para hoy?']);
  equal(sentences(' ... '), []);
});

test('pronuncia como eSpeak', () => {
  for (const [text, expected] of [
    ['Buenos días, soy Alfred.', 'bwˈenos ðˈias, sˈoɪ alfɾˈed.'],
    ['Hace dieciocho grados y no parece que vaya a llover.', 'ˈaθe ðjeθjˈotʃo ɣɾˈaðos i nˈo paɾˈeθe ke βˈaʝa a ʎoβˈeɾ.'],
    ['¿Quieres que te recuerde algo más?', 'kjˈeɾes ke te rekwˈeɾðe ˈalɣo mˈas?'],
    ['un vaso, un gato, el dedo', 'ˈum bˈaso, ˈuŋ ɡˈato, el ðˈeðo'],
    ['gente', 'xˈɛnte'], ['pingüino', 'pˌiŋɡuˈino'], ['guerra', 'ɡˈera'], ['país', 'paˈis'], ['aire', 'ˈaɪɾe'], ['hueso', 'wˈeso'],
    ['reyes', 'rˈeʝes'], ['construir', 'kˌonstɾuˈiɾ'], ['excelente', 'ˌeksθelˈɛnte'], ['universidad', 'ˌuniβˌeɾsiðˈad'],
    ['rápidamente', 'rˈapiðamˈente'], ['influencia', 'ˌimfluˈɛnθja'], ['', ''], ['¿¡!', ''], ['PP', 'pˈe pˈe'], ['hola 東京 🙂', 'ˈola'],
  ]) equal(spanish(text), expected, text);
});

test('suaviza la voz y mueve la boca', () => {
  const loud = Float32Array.from({ length: 22050 }, (_, i) => Math.sin(i * 0.06) * (i < 11025 ? 0.9 : 0.2));
  const soft = soften(loud, 22050);
  equal(soft.length, loud.length);
  assert(Math.max(...soft.map(Math.abs)) < 0.2);
  equal(soften(new Float32Array(2), 22050), new Float32Array(2));
  equal(shapes('mañana'), ['a', 'a', 'a']);
  equal(shapes('Qué'), ['e']);
  equal(shapes('17'), ['o', 'e', 'o', 'e']);
  const track = mouthTrack('la luz', Float32Array.from({ length: 2000 }, (_, i) => (i < 1000 ? 0.5 : 0)), 1000);
  equal([track[2], track[37]], ['a', 'closed']);
  equal(mouthTrack('', new Float32Array(0), 44100), []);
});

test('busca en internet', () => {
  equal(web.exaReply({
    answer: 'Ganó **España** ([fifa.com](https://www.fifa.com/a)). Fue en 2010 [1].',
    citations: [{ url: 'https://www.fifa.com/a' }, { url: 'https://www.fifa.com/b' }, { url: 'https://es.wikipedia.org/x' }, { url: 'x' }],
  }), { text: 'Ganó España. Fue en 2010.', sources: [{ title: 'fifa.com', url: 'https://www.fifa.com/a' }, { title: 'es.wikipedia.org', url: 'https://es.wikipedia.org/x' }] });
  const previous = { question: '¿Quién es Rafa Nadal?', answer: 'Un tenista español.' };
  assert(web.exaRequest('¿Y cuántos años tiene?', 'k', previous, now).options.body.includes('Antes he preguntado «¿Quién es Rafa Nadal?»'));
  assert(web.exaRequest('¿Quién pintó Las Meninas?', 'k', previous, now).options.body.includes('"query":"¿Quién pintó Las Meninas?"'));
  equal(new URL(web.wikipediaURL('¿Y cuántos años tiene?', previous)).searchParams.get('gsrsearch'), 'Rafa Nadal años');
  const found = { query: { pages: [
    { index: 2, title: 'España en el Mundial', fullurl: 'https://es.wikipedia.org/wiki/B', extract: 'La selección de España ganó la Copa Mundial de Fútbol de 2010 (en Sudáfrica). Fue su primer título.' },
    { index: 1, title: 'Mundial de 2010', fullurl: 'https://es.wikipedia.org/wiki/A', extract: 'La Copa Mundial de 2010 [1] fue la decimonovena edición. Se jugó en Sudáfrica.' }] } };
  const winner = web.wikipediaMatch(found, '¿Quién ganó el Mundial de 2010?');
  equal([winner.text, winner.source.title, winner.isAnswer], ['La selección de España ganó la Copa Mundial de Fútbol de 2010.', 'Wikipedia: España en el Mundial', true]);
  equal(web.wikipediaMatch(found, '¿Qué es el Mundial de 2010?').text, 'La Copa Mundial de 2010 fue la decimonovena edición. Se jugó en Sudáfrica.');
  equal(web.wikipediaMatch(found, '¿Cuánto cuesta una entrada del Mundial?').isAnswer, false);
  equal(web.wikipediaMatch({ batchcomplete: true }, 'hola'), null);
});
