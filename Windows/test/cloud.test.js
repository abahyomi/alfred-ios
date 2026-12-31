'use strict';
const { now } = require('./fixture');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const test = require('node:test');
const { equal, deepEqual, match, doesNotMatch } = require('node:assert/strict');
const { Cloud, actionsIn } = require('../cloud');
const { Replies } = require('../replies');
const { SharedFolder } = require('../shared-folder');

const account = 'a'.repeat(32);
const token = 'clave-de-mentira-1234567890';
const reply = (content, status = 200, errors) => ({ ok: status === 200, status, json: async () => (status === 200 ? { choices: [{ message: { content } }] } : { errors }) });

test('guarda la clave solo si funciona', async () => {
  const settings = { cloudKey: null };
  let next = reply('', 401);
  const cloud = new Cloud(settings, async (url, options) => { equal(url, `https://api.cloudflare.com/client/v4/accounts/${account}/ai/v1/chat/completions`); equal(options.headers.Authorization, `Bearer ${token}`); return next; });
  match(await cloud.save('corta', token), /32 letras/);
  match(await cloud.save(account, token), /no reconoce tu clave/);
  equal(cloud.isReady, false);
  next = reply('sí');
  // Al revés también vale.
  equal(await cloud.save(token, ` ${account} `), null);
  deepEqual(settings.cloudKey, { account, token });
  equal(cloud.isReady, true);
});

test('si se acaba lo gratuito, sigue con lo del ordenador', async () => {
  let time = 0;
  const cloud = new Cloud({ cloudKey: { account, token } }, async () => reply('', 429, [{ code: 3036, message: 'you have used up your daily free allocation of 10,000 neurons' }]), () => time);
  equal(await cloud.think({ system: '', prompt: 'hola' }), null);
  equal(cloud.isReady, false);
  match(cloud.problem, /gratuito de hoy/);
  time = 4e6;
  equal(cloud.isReady, true);
});

test('lee la lista aunque venga con adornos', () => {
  deepEqual(actionsIn('```json\n[{"intent":"time"}]\n```'), [{ intent: 'time', what: '', when: '', city: '' }]);
  equal(actionsIn('no sé'), null);
});

test('no manda la agenda, los correos ni lo aprendido', async (t) => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), 'alfred-'));
  const shared = new SharedFolder({ device: { id: 'pc', name: 'PC', kind: 'windows' }, localFile: path.join(folder, 'm.json'), chosen: folder, onChange() {} });
  t.after(() => shared.close());
  const sent = [];
  const cloud = new Cloud({ cloudKey: { account, token } }, async (url, { body }) => {
    sent.push(body);
    const { messages } = JSON.parse(body);
    const said = messages.at(-1).content;
    return reply(!said.includes('Frase:') ? 'Ánimo, mañana irá mejor.' : /da tiempo/.test(said.split('Frase:')[1]) ? '[{"intent":"advice"}]' : '[{"intent":"chat"}]');
  });
  const local = [];
  const brain = { isReady: true, think: async ({ prompt }) => { local.push(prompt); return 'Sí, te da tiempo.'; } };
  const replies = new Replies({ shared, online: {}, mail: { answer: async () => 'De Marta, «Diagnóstico».' }, settings: {}, brain, cloud, now: () => now });
  let count = 0;
  const say = async (text) => {
    const { text: answer } = await (add('person', text), replies.reply(text));
    add('assistant', answer);
    return answer;
  };
  const add = (author, text) => shared.own.addMessage({ id: `${++count}`, author, text, at: new Date(+now + count) });
  await say('Aprende que la clave de la puerta es azul');
  await say('Recuérdame ir a la notaría mañana a las cinco');
  await say('¿Qué tareas tengo mañana?');
  await say('¿Tengo correos importantes?');
  equal(await say('Hoy ha sido un día horrible'), 'Ánimo, mañana irá mejor.');
  equal(await say('Estoy hecho polvo'), 'Ánimo, mañana irá mejor.');
  equal(await say('¿Me da tiempo a nadar antes?'), 'Sí, te da tiempo.');
  match(local.at(-1), /notaría/i);
  const all = sent.map((body) => JSON.parse(body).messages.at(-1).content).join('\n');
  match(all, /Alfred: Ánimo/);
  doesNotMatch(all, /Alfred: (Tienes|De Marta|Te recordaré)|Diagnóstico|Lo que sabes|puerta/);
});
