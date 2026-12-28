'use strict';
const { date, now } = require('./fixture');
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { DeviceDocument, readDocument, merge, pendingTasks } = require('../core/memory');
const { SharedFolder } = require('../shared-folder');
const { Replies } = require('../replies');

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
