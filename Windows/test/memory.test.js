'use strict';
const { date, now } = require('./fixture');
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { DeviceDocument, readDocument, merge, pendingTasks, knownEvents, nextRing } = require('../core/memory');
const { SharedFolder } = require('../shared-folder');
const { Replies } = require('../replies');
const { Notices, rings } = require('../notices');

const equal = assert.deepEqual;
const pc = { id: 'pc', name: 'el portátil', kind: 'windows' };
const phone = { id: 'iphone', name: 'el iPhone', kind: 'iphone' };
const temporary = () => fs.mkdtempSync(path.join(os.tmpdir(), 'alfred-'));

function setup(t, { online = {}, settings = {} } = {}) {
  const home = temporary();
  const folder = path.join(home, 'Alfred');
  const open = (device) => {
    const shared = new SharedFolder({ device, localFile: path.join(home, `${device.id}-local.json`), chosen: folder, onChange() {} });
    t.after(() => shared.close());
    return shared;
  };
  const clock = { now };
  const shared = open(pc);
  return { folder, open, clock, shared, replies: new Replies({ shared, online, settings, now: () => clock.now }) };
}

const agenda = (readAt) => ({
  readAt: readAt.toISOString(),
  events: [{ title: 'Dentista', start: date(29, 9).toISOString(), isAllDay: false, isImportant: true },
    { title: 'Viaje', start: date(30).toISOString(), end: date(33).toISOString(), isAllDay: true, isImportant: true }],
  tasks: [{ id: 'a', title: 'Pan', due: date(28).toISOString(), hasTime: false }],
});

test('la memoria une los dispositivos y se queda con el último cambio', () => {
  const mine = new DeviceDocument(pc, {}, () => {});
  const other = new DeviceDocument(phone, {}, () => {});
  mine.addMessage({ id: '1', author: 'person', text: 'hola', at: date(28, 10) });
  other.addMessage({ id: '2', author: 'person', text: 'antes', at: date(28, 9) });
  mine.setReminder({ id: 'r', title: 'Llamar', due: date(28, 12), hasTime: true }, date(28, 10));
  other.setReminder({ id: 'r', title: 'Llamar', due: date(28, 13), hasTime: true }, date(28, 11));
  const all = () => merge([mine, other].map((each) => readDocument(each.text)));
  equal(all().messages.map((each) => [each.text, each.device.id]), [['antes', 'iphone'], ['hola', 'pc']]);
  equal(all().reminders.map((each) => each.due), [date(28, 13)]);
  equal(pendingTasks(all()).length, 1);
  other.setReminder({ id: 'r', title: 'Llamar', due: null, hasTime: false, isDone: true }, date(28, 12));
  equal(pendingTasks(all()), []);
  mine.clearMessages(date(28, 13));
  equal(all().messages, []);
});

test('descarta archivos ajenos o estropeados', () => {
  for (const text of ['', '{', 'null', '[]', '{"format":2,"device":{"id":"x"}}', '{"format":1}']) equal(readDocument(text), null, text);
  const read = readDocument(JSON.stringify({
    format: 1, device: { id: 'x' }, reminders: 'no', agenda: { readAt: 'ayer' },
    messages: [null, { id: '1' }, { id: '2', text: 'a', at: '2026-12-28T10:00:00Z', sources: [{ title: 'x', url: 'javascript:alert(1)' }] }],
  }));
  equal([read.messages.length, read.messages[0].sources, read.reminders, read.agenda], [1, [], [], null]);
});

test('un recordatorio pedido en el PC llega al iPhone y vuelve completado', async (t) => {
  const { replies, open, shared } = setup(t);
  equal((await replies.reply('Recuérdame comprar pan')).text, 'He apuntado «Comprar pan». ¿Cuándo te aviso?');
  equal((await replies.reply('mañana')).text, 'He apuntado «Comprar pan» para mañana. ¿A qué hora te aviso?');
  equal((await replies.reply('a las cinco')).text, 'Hecho. Te recordaré «Comprar pan» mañana a las 17:00.');
  const iphone = open(phone);
  const [reminder] = iphone.memory.reminders;
  equal([reminder.title, reminder.due, reminder.hasTime], ['Comprar pan', date(29, 17), true]);
  iphone.own.setReminder({ ...reminder, isDone: true }, date(28, 11));
  shared.refresh();
  equal((await replies.reply('tareas para mañana')).text, 'No tienes tareas para mañana.');
});

test('conoce las tareas y los eventos que dejó el iPhone', async (t) => {
  const { replies, open, shared, clock } = setup(t);
  assert((await replies.reply('¿qué eventos tengo mañana?')).text.startsWith('Aún no conozco tu calendario'));
  const iphone = open(phone);
  iphone.own.data.agenda = agenda(date(28, 10));
  iphone.own.changed(now);
  shared.refresh();
  equal((await replies.reply('¿qué eventos tengo mañana?')).text, 'Tienes un evento para mañana: Dentista a las 9:00.');
  equal((await replies.reply('¿y hoy?')).text, 'No tienes eventos para hoy.');
  equal((await replies.reply('¿qué eventos tengo el jueves?')).text, 'Tienes un evento para el jueves: Viaje.');
  equal((await replies.reply('resumen del día')).text, 'No tienes eventos para hoy. Tienes una tarea para hoy: Pan.');
  clock.now = date(29, 8);
  equal((await replies.reply('¿qué eventos tengo hoy?')).text,
    'Tienes un evento para hoy: Dentista a las 9:00. Es lo que sabía el iPhone hace 22 horas.');
});

test('sigue aquí una conversación empezada en el iPhone', async (t) => {
  const asked = [];
  const forecast = { current: {}, daily: { weather_code: [0, 0], temperature_2m_max: [20, 21], temperature_2m_min: [10, 11] } };
  const online = {
    city: async (name) => { asked.push(name); return { name }; }, forecast: async () => forecast,
    answer: async (question, key, previous) => ({ text: previous.question }),
  };
  const { replies, open, shared } = setup(t, { online });
  const iphone = open(phone);
  iphone.own.addMessage({ id: '1', author: 'person', text: '¿Qué tiempo hace en Madrid?', at: date(28, 10, 20) });
  iphone.own.addMessage({ id: '2', author: 'assistant', text: 'Hace sol.', at: date(28, 10, 20) });
  shared.refresh();
  equal((await replies.reply('¿y mañana?')).text, 'Para mañana en Madrid se espera cielo despejado, máxima de 21 grados y mínima de 11 grados.');
  iphone.own.addMessage({ id: '3', author: 'person', text: '¿Quién es Rafa Nadal?', at: date(28, 10, 25) });
  iphone.own.addMessage({ id: '4', author: 'assistant', text: 'Un tenista.', at: date(28, 10, 25) });
  shared.refresh();
  equal((await replies.reply('¿y cuántos años tiene?')).text, '¿Quién es Rafa Nadal?');
  equal(asked, ['Madrid']);
});

test('pregunta la ciudad una sola vez', async (t) => {
  const settings = {};
  const forecast = { current: { temperature_2m: 20, weather_code: 0 }, daily: { weather_code: [0], temperature_2m_max: [22], temperature_2m_min: [15] } };
  const { replies } = setup(t, { settings, online: { city: async (name) => ({ name }), forecast: async () => forecast } });
  equal((await replies.reply('¿qué tiempo hace?')).text, '¿En qué ciudad estás? La recordaré para la próxima vez.');
  const reply = 'Ahora mismo en Telde hay 20 grados y cielo despejado. Hoy, máxima de 22 grados y mínima de 15 grados.';
  equal((await replies.reply('Estoy en Telde.')).text, reply);
  equal(settings.city, { name: 'Telde' });
  equal((await replies.reply('¿qué tiempo hace?')).text, reply);
});

test('cambia de tema, termina y explica los fallos', async (t) => {
  const { replies } = setup(t, { online: { answer: async () => { throw new TypeError('roto'); } } });
  await replies.reply('Recuérdame comprar pan');
  equal((await replies.reply('¿qué hora es?')).text, 'Hecho. Te recordaré «Comprar pan» hoy a las 17:00. Son las 10:30.');
  equal((await replies.reply('recuérdame')).text, '¿Qué quieres que te recuerde?');
  equal((await replies.reply('llamar a Ana a las cinco')).text, 'Hecho. Te recordaré «Llamar a Ana» hoy a las 17:00.');
  equal((await replies.reply('vale, gracias')).ends, true);
  const { error } = console;
  console.error = () => {};
  assert((await replies.reply('¿Quién pintó Las Meninas?')).text.startsWith('Algo ha fallado'));
  console.error = error;
});

test('sin carpeta compartida sigue recordando en el ordenador', (t) => {
  const localFile = path.join(temporary(), 'memoria.json');
  const open = () => new SharedFolder({ device: pc, localFile, chosen: null, onChange() {} });
  const first = open();
  first.close();
  if (first.folder) return t.skip('este ordenador tiene iCloud');
  first.own.addMessage({ id: '1', author: 'person', text: 'hola', at: now });
  const second = open();
  second.close();
  equal(second.memory.messages.map((each) => each.text), ['hola']);
});

/** Un iPhone que entiende los cambios, con una agenda. */
function withPhone(t) {
  const all = setup(t, { online: { answer: async (question) => ({ text: `Buscado: ${question}` }) } });
  const iphone = all.open(phone);
  const iso = (...at) => date(...at).toISOString();
  iphone.own.data.agenda = {
    readAt: iso(28, 10),
    events: [{ id: 'e1', title: 'Dentista', start: iso(29, 9), end: iso(29, 10) }, { id: 'e2', title: 'Reunión con Ana', start: iso(29, 17), end: iso(29, 18) },
      { id: 'e3', title: 'Reunión de equipo', start: iso(31, 10), end: iso(31, 12) }],
    tasks: [{ id: 't1', title: 'Comprar pan', due: iso(28, 17), hasTime: true }, { id: 't2', title: 'Pagar la luz', due: null }],
  };
  iphone.own.changed(now);
  all.shared.refresh();
  all.replies.settings.told = { cambio: true, evento: true, alarma: true };
  const talk = async (...lines) => { for (const [text, reply] of lines) equal((await all.replies.reply(text)).text, reply, text); };
  return { ...all, iphone, talk };
}

test('borra solo después de un sí', async (t) => {
  const { talk, shared } = withPhone(t);
  await talk(['Borra el dentista', '¿Borro el evento «Dentista», mañana a las 9:00?'], ['No', 'Vale, no borro nada.']);
  await talk(['Borra el dentista', '¿Borro el evento «Dentista», mañana a las 9:00?'], ['¿Qué hora es?', 'Son las 10:30.']);
  await talk(['Sí', 'Dime, ¿qué más necesitas?']);
  equal(shared.own.data.changes, []);
  await talk(['Cancela la reunión', 'He encontrado varios: «Reunión con Ana», mañana a las 17:00; «Reunión de equipo», el jueves a las 10:00. ¿Cuál?'],
    ['La segunda', '¿Borro el evento «Reunión de equipo», el jueves a las 10:00?'], ['Sí, claro', 'Hecho. He borrado el evento «Reunión de equipo».'],
    ['Borra la reunión de equipo', '¿Borro el evento «Reunión con Ana», mañana a las 17:00?'], ['no', 'Vale, no borro nada.'],
    ['Borra la paella', 'No encuentro nada que se parezca a «paella».']);
  equal(shared.own.data.changes.map(({ id, isDeleted }) => [id, isDeleted]), [['e3', true]]);
});

test('un sí dicho tarde no borra nada', async (t) => {
  const { talk, clock, shared } = withPhone(t);
  await talk(['Borra comprar pan', '¿Borro el recordatorio «Comprar pan», hoy a las 17:00?']);
  clock.now = date(28, 10, 40);
  await talk(['Sí', 'Dime, ¿qué más necesitas?']);
  equal(shared.own.data.changes, []);
});

test('cambia eventos y recordatorios', async (t) => {
  const { talk, shared, iphone } = withPhone(t);
  await talk(['Cambia la reunión con Ana al viernes', 'Hecho. El evento «Reunión con Ana» queda para el viernes a las 17:00.'],
    ['Cámbialo a las 6', 'Hecho. El evento «Reunión con Ana» queda para el viernes a las 18:00.'],
    ['Adelanta la reunión de equipo media hora', 'Hecho. El evento «Reunión de equipo» queda para el jueves a las 9:30.'],
    ['Cambia el dentista', '¿Qué cambio en el evento «Dentista», mañana a las 9:00? Dime el día, la hora o, por ejemplo, «llámalo cena con Ana».'],
    ['a las 8', 'Hecho. El evento «Dentista» queda para mañana a las 8:00.'],
    ['Cambia el recordatorio de comprar pan por comprar leche', 'Hecho. El recordatorio «Comprar leche» queda para hoy a las 17:00.'],
    ['Marca pagar la luz como hecho', 'Hecho. Doy por hecho «Pagar la luz».'],
    ['¿Qué tareas tengo hoy?', 'Tienes una tarea para hoy: Comprar leche a las 17:00.'],
    ['Recuérdame llamar a Ana mañana a las 5', 'Hecho. Te recordaré «Llamar a Ana» mañana a las 17:00.'],
    ['Aplázalo una hora', 'Hecho. El recordatorio «Llamar a Ana» queda para mañana a las 18:00.']);
  const team = shared.own.data.changes.find(({ id }) => id === 'e3');
  equal([new Date(team.start), new Date(team.end)], [date(31, 9, 30), date(31, 11, 30)]);
  // Cuando el iPhone lo ha aplicado y vuelve a leer su agenda, manda la agenda.
  iphone.own.data.changes = shared.own.data.changes;
  iphone.own.data.agenda.readAt = date(28, 11).toISOString();
  iphone.own.data.agenda.events = [];
  iphone.own.changed(now);
  shared.refresh();
  equal(knownEvents(shared.memory), []);
});

test('crea eventos y pregunta lo que falta', async (t) => {
  const { talk, shared } = withPhone(t);
  await talk(['Crea un evento', '¿Cómo se llama el evento?'], ['Cena de Navidad', '¿Qué día y a qué hora es «Cena de Navidad»?'],
    ['el jueves a las nueve de la noche', 'Hecho. He apuntado «Cena de Navidad» en tu calendario para el jueves a las 21:00.'],
    ['Ponme una cita con el médico el miércoles de 10 a 11', 'Hecho. He apuntado «Cita con el médico» en tu calendario para pasado mañana a las 10:00, hasta las 11:00.'],
    ['Crea un evento viaje el 5 de enero', 'Hecho. He apuntado «Viaje» en tu calendario para el martes 5 de enero, todo el día.'],
    ['¿Qué eventos tengo el jueves?', 'Tienes 2 eventos para el jueves: Reunión de equipo a las 10:00 y Cena de Navidad a las 21:00.'],
    ['Cambia dólares a euros', 'Buscado: Cambia dólares a euros']);
  equal(shared.own.data.changes.length, 3);
});

test('pone, cambia, apaga y repite alarmas', async (t) => {
  const { talk, shared, clock, replies } = withPhone(t);
  await talk(['Ponme una alarma', '¿A qué hora pongo la alarma?'], ['a las 7', 'Hecho. Alarma puesta para hoy a las 19:00.'],
    ['Despiértame de lunes a viernes a las 6 y media', 'Hecho. Alarma puesta de lunes a viernes a las 6:30.'],
    ['¿Qué alarmas tengo?', 'Tienes 2 alarmas: hoy a las 19:00; de lunes a viernes a las 6:30.'],
    ['Cambia la alarma de las 6 y media a las 7 menos cuarto', 'Hecho. La alarma queda puesta de lunes a viernes a las 6:45.'],
    ['Borra la alarma de las 7', '¿Borro la alarma de hoy a las 19:00?'], ['Sí', 'Hecho. He borrado la alarma de hoy a las 19:00.'],
    ['Pon una alarma en 10 minutos para sacar la pizza', 'Hecho. Alarma «Sacar la pizza» puesta para hoy a las 10:40.']);
  const seen = [];
  const saved = {};
  const notices = new Notices({ shared, settings: { get: (key) => saved[key], set: (key, value) => { saved[key] = value; } }, now: () => clock.now,
    remind: ({ title }) => seen.push(title), ring: ({ title }) => { seen.push(`suena ${title}`); replies.ringing = notices; },
    missed: ({ title }) => seen.push(`perdida ${title}`), silent: () => { seen.push('calla'); replies.ringing = null; } });
  notices.close();
  clock.now = date(28, 10, 41);
  notices.check();
  notices.check();
  equal(seen, ['suena Sacar la pizza']);
  await talk(['cinco minutos más', 'Vale, te aviso otra vez en 5 minutos.']);
  clock.now = date(28, 10, 46);
  notices.check();
  equal((await replies.reply('para')).text, 'Alarma apagada.');
  clock.now = date(29, 6, 46);
  notices.check();
  notices.check();
  notices.stop();
  equal(seen, ['suena Sacar la pizza', 'calla', 'suena Sacar la pizza', 'calla', 'suena ', 'calla']);
  shared.own.setAlarm({ id: 'x', title: 'Tarde', at: date(29, 7), days: [] }, clock.now);
  clock.now = date(29, 9);
  notices.check();
  equal(seen.at(-1), 'perdida Tarde');
  equal(rings(shared.memory, 'otro', [], clock.now), []);
  equal(nextRing({ at: date(28, 7), days: [1] }, now), date(35, 7));
});

test('contesta desde la notificación', (t) => {
  const { replies, shared } = withPhone(t);
  const due = () => pendingTasks(shared.memory).find(({ id }) => id === 't1')?.due;
  replies.answerNotice('t1', 10);
  equal(due(), date(28, 10, 40));
  equal(replies.answerNotice('t1', 'mañana a las 9'), 'Hecho. El recordatorio «Comprar pan» queda para mañana a las 9:00.');
  replies.answerNotice('t1', 'en una hora');
  equal(due(), date(28, 11, 30));
  replies.answerNotice('t1', 'media hora');
  equal(due(), date(28, 11));
  equal(replies.answerNotice('t1', 'patata'), null);
  equal(replies.answerNotice('t1', 'ya está hecho'), 'Hecho. Doy por hecho «Comprar pan».');
  equal(due(), undefined);
  equal(replies.answerNotice('t1', 'done'), 'Ese recordatorio ya no está.');
});

test('con un iPhone antiguo explica lo que no puede cambiar', async (t) => {
  const { replies, open, shared } = setup(t);
  const iphone = open(phone);
  iphone.own.data.agenda = agenda(date(28, 10));
  delete iphone.own.data.changes;
  iphone.own.changed(now);
  shared.refresh();
  equal((await replies.reply('Borra el dentista')).text, 'Para cambiar tus eventos necesito que instales en el iPhone la versión nueva de Alfred.');
  equal((await replies.reply('Marca el pan como hecho')).text, 'Hecho. Doy por hecho «Pan». Llegará al iPhone cuando instales allí la versión nueva de Alfred.');
});
