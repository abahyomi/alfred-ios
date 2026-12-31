'use strict';
const { now } = require('./fixture');
const { createHash } = require('node:crypto');
const { EventEmitter } = require('node:events');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const test = require('node:test');
const { equal, deepEqual, match, doesNotMatch, ok } = require('node:assert/strict');
const { Brain } = require('../brain');
const { meaning, request, INTENTS } = require('../core/meaning');
const { CommandParser } = require('../core/parser');
const { clean } = require('../core/talk');
const { Replies } = require('../replies');
const { SharedFolder } = require('../shared-folder');
const { Mail } = require('../mail');

const action = (intent, what = '', when = '', city = '') => ({ intent, what, when, city });

test('lo que decide el modelo se convierte en algo que Alfred sabe hacer', () => {
  const parser = new CommandParser(now);
  const types = (phrase, ...actions) => meaning(actions, phrase).sentences.map((each) => parser.parse(each).type);
  deepEqual(types('Pega un silbido a las cinco para recoger a la niña', action('reminder', 'recoger a la niña', 'a las cinco')), ['createReminder']);
  deepEqual(types('¿voy muy liado mañana?', action('agenda', '', 'mañana')), ['summary']);
  deepEqual(types('la hora y el tiempo en Teror', action('time'), action('weather', '', '', 'Teror')), ['time', 'weather']);
  deepEqual(types('Lo del jefe se pasa a las once', action('change', 'lo del jefe', 'a las once')), ['change']);
  deepEqual(meaning([action('change', 'ceno con Ana')], 'Al final no ceno con Ana').sentences, ['borra ceno con Ana']);
  deepEqual(meaning([action('delete')], 'Al final no ceno con Ana').sentences, ['borra ceno con Ana']);
  equal(meaning([action('delete')], 'Al final no').type, 'chat');
  deepEqual(types('Cállate un rato', action('end')), ['stop']);
  for (const intent of INTENTS) ok(meaning([action(intent, 'médico', 'mañana')], 'el médico mañana').type, intent);
});

test('no deja que el modelo se invente nada', () => {
  equal(meaning([action('delete', 'dentista')], 'quita eso').type, 'chat');
  equal(meaning([action('reminder', 'llamar a Luis', 'mañana a las tres')], 'llamar a Luis').sentences[0], 'recuérdame llamar a Luis');
  // Lo que sabe de la persona no puede acabar en una búsqueda en internet.
  equal(meaning([action('knowledge', '¿Qué cura la diabetes de mi madre Ana?')], '¿Y eso se cura?').text, '¿Y eso se cura?');
  equal(meaning([action('tellsFact', 'mi hijo se llama Leo')], 'tengo un hijo').type, 'chat');
});

test('distingue lo evidente de lo dudoso', () => {
  const parser = new CommandParser(now);
  const isCertain = (text) => parser.isCertain(parser.parse(text), text);
  for (const text of ['¿Qué tareas tengo hoy?', 'Recuérdame comprar pan', '¿Quién pintó Las Meninas?', '¿Qué hora es?', '¿Qué tiempo hace en Telde?']) ok(isCertain(text), text);
  for (const text of ['Tengo médico mañana a las once', '¿Me llevo una rebeca?', 'Escríbeme un mensaje para mi primo', 'Me aburro']) ok(!isCertain(text), text);
});

function setUp(t, think) {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), 'alfred-'));
  const shared = new SharedFolder({ device: { id: 'pc', name: 'PC', kind: 'windows' }, localFile: path.join(folder, 'm.json'), chosen: folder, onChange() {} });
  const asked = [];
  t.after(() => shared.close());
  const brain = { isReady: true, think: async (each) => { asked.push(each); return think(each); } };
  const online = { answer: async (question) => ({ text: `Busco: ${question}` }), forecast() {}, city() {} };
  const replies = new Replies({ shared, online, mail: {}, settings: { told: {} }, brain, now: () => now });
  return { replies, shared, asked };
}

test('usa el modelo solo si hay duda y le cuenta lo que sabe', async (t) => {
  const { replies, shared, asked } = setUp(t, ({ schema, prompt }) => (schema
    ? [action(/compra/.test(prompt.split('Frase:')[1]) ? 'advice' : 'reminder', 'recoger a la niña', 'a las cinco')] : 'Sí, te *da* tiempo. 😀'));
  match((await replies.reply('¿Qué hora es?')).text, /10:00|1[0-9]:/);
  equal(asked.length, 0);
  match((await replies.reply('Pega un silbido a las cinco para recoger a la niña')).text, /Te recordaré «Recoger a la niña»/);
  equal(shared.memory.reminders.length, 1);
  await replies.reply('Aprende que vivo en Teror');
  equal((await replies.reply('¿Llego a hacer la compra?')).text, 'Sí, te da tiempo.');
  match(asked.at(-1).prompt, /Recoger a la niña/);
  match(asked.at(-1).prompt, /Vivo en Teror/);
});

test('si el modelo no contesta, siguen valiendo las reglas', async (t) => {
  const { replies } = setUp(t, () => null);
  match((await replies.reply('Tengo que comprar pan mañana')).text, /Comprar pan/);
  match((await replies.reply('¿Llego a hacer la compra?')).text, /Busco: ¿Llego/);
});

test('lo que se lee en voz alta no lleva adornos', () => {
  equal(clean('**Hola** 😀\n- uno'), 'Hola - uno');
  equal(clean('NO ESTÁ.'), null);
  ok(request('hola').system.includes('tellsFact'));
});

test('descarga el modelo, sigue si se corta y lo comprueba', async () => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), 'alfred-'));
  const content = Buffer.from('0123456789');
  const model = { file: 'm.gguf', url: 'https://x/m', size: 10, sha: createHash('sha256').update(content).digest('hex') };
  const ranges = [];
  const fetch = async (url, { headers }) => {
    ranges.push(headers.Range);
    const start = Number(/\d+/.exec(headers.Range ?? '')?.[0] ?? 0);
    return { ok: true, status: start ? 206 : 200, body: (async function* body() { yield content.subarray(start, start ? 10 : 4); })() };
  };
  const child = Object.assign(new EventEmitter(), { kill() {}, postMessage(message) { setImmediate(() => child.emit('message', { type: 'thought', id: message.id, result: 'sí' })); } });
  const brain = new Brain({ folder, model, fetch, launch: () => child });
  brain.think({}).then((result) => equal(result, null));
  const { setTimeout: wait } = global;
  global.setTimeout = (action, time) => wait(action, Math.min(time, 5));
  await brain.download();
  global.setTimeout = wait;
  deepEqual(ranges, [undefined, 'bytes=4-']);
  equal(brain.state, 'opening');
  child.emit('message', { type: 'ready' });
  equal(await brain.think({}), 'sí');
  equal(new Brain({ folder, model, launch: () => child }).state, 'opening');
  equal(new Brain({ folder, model: null }).state, 'unfit');
});

test('lo que se cuenta del día no se aprende ni da nada por hecho', () => {
  equal(meaning([action('tellsFact', 'Hoy ha sido un día horrible')], 'Hoy ha sido un día horrible').type, 'chat');
  equal(meaning([action('tellsFact', 'mi hermana vive en Arucas')], 'mi hermana vive en Arucas').type, 'fact');
});

test('con el modelo pequeño, los consejos son la agenda tal cual y lo no encontrado es charla', async (t) => {
  const { replies, asked } = setUp(t, ({ schema, prompt }) => {
    if (!schema) return 'Vaya, lo siento.';
    return [/dormido/.test(prompt.split('Frase:')[1]) ? action('complete', 'dormir fatal') : action('advice', '')];
  });
  replies.brain.isSmall = true;
  await replies.reply('Recuérdame recoger a la niña mañana a las cinco');
  const { text } = await replies.reply('¿Me da tiempo a ir al gimnasio mañana antes de lo de la niña?');
  match(text, /Recoger a la niña/);
  ok(asked.every((each) => each.schema));
  equal((await replies.reply('He dormido fatal')).text, 'Vaya, lo siento.');
});

test('una alarma con algo que hacer es un recordatorio', () => {
  const silbido = 'Pega un silbido mañana a las cinco para recoger a la niña';
  equal(meaning([action('alarm', 'recoger a la niña', 'mañana a las cinco')], silbido).sentences[0], 'recuérdame recoger a la niña mañana a las cinco');
  equal(meaning([action('alarm', 'madrugar', 'a las seis')], 'Tengo que madrugar, a las seis').sentences[0], 'pon una alarma a las seis');
});

test('cambiar de tema no arrastra la orden anterior', async (t) => {
  const { replies, shared } = setUp(t, ({ schema }) => (schema ? [action('reminder', 'aprender cosas nuevas')] : 'Claro que sí.'));
  replies.mail = new Mail({ mailAccounts: [{ address: 'casa@gmail.com' }, { address: 'oficina.ana@gmail.com' }] });
  const accounts = [];
  replies.mail.connect = async () => { throw new Error('sin red'); };
  const answer = replies.mail.answer.bind(replies.mail);
  replies.mail.answer = (query) => { accounts.push(query.place); return answer(query); };
  const say = async (text) => (await replies.reply(text)).text;
  const count = () => shared.memory.reminders.filter((each) => !each.isDeleted).length;

  match(await say('¿Puedes aprender cosas nuevas?'), /^Sí, puedo aprender/);
  match(await say('¿Sabes hacer cosas distintas?'), /./);
  equal(count(), 0);
  // Un «recuérdame» a medias no se come lo siguiente.
  match(await say('Recuérdame'), /Qué quieres/);
  match(await say('Cuando te diga si hay trabajo, ve a mi correo de trabajo y mira si hay nuevos mensajes'), /hay trabajo/);
  equal(count(), 0);
  match(await say('¿Hay trabajo?'), /¿Cuál es tu correo del trabajo: casa@gmail\.com o oficina\.ana@gmail\.com\?/);
  match(await say('el segundo'), /No he podido leer el correo de oficina\.ana@gmail\.com/);
  equal(accounts.length, 1);
  doesNotMatch(await say('hay trabajo'), /casa/);

  for (const each of ['comprar pan', 'llamar a Ana', 'ir al médico', 'regar']) await say(`Recuérdame ${each} mañana a las cinco`);
  equal(count(), 4);
  match(await say('Borra los recordatorios'), /¿Borro 4 recordatorios\?/);
  match(await say('todos menos el del médico'), /¿Borro 3 recordatorios\?/);
  match(await say('todos'), /He borrado 3/);
  equal(count(), 1);
  await say('Recuérdame llamar a Luis mañana');
  match(await say('¿Qué tiempo hace mañana a las seis?'), /./);
  for (const each of ['llamar a Eva', 'llamar a Pepe']) await say(`Recuérdame ${each} mañana a las cinco`);
  match(await say('borra lo de llamar'), /¿Cuál\?/);
  match(await say('todos'), /¿Borro 3 recordatorios\?/);
  match(await say('sí'), /He borrado 3/);
  await say('Recuérdame sacar la basura mañana a las cinco');
  await say('mis tareas de mañana');
  match(await say('bórralos todos'), /¿Borro 2 recordatorios\?/);
  match(await say('no'), /no borro nada/);
  match(await say('borra todo'), /¿Borro 2 |¿Qué borro/);
});
