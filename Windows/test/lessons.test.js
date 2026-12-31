'use strict';
const { now } = require('./fixture');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const test = require('node:test');
const { deepEqual: equal, match, ok } = require('node:assert/strict');
const { CommandParser } = require('../core/parser');
const lessons = require('../core/lessons');
const { Replies } = require('../replies');
const { SharedFolder } = require('../shared-folder');
const phrases = require('./lessons.json');

const parser = new CommandParser(now);

test('entiende lo que se le enseña igual que la app de iPhone', () => {
  for (const [text, expected] of phrases.requests) equal(lessons.lessonRequest(parser, text), expected, text);
  for (const text of phrases.others) equal(lessons.lessonRequest(parser, text), null, text);
  for (const [text, expected] of phrases.steps) equal(lessons.stepsOf(parser, text), expected, text);
  for (const [text, expected] of phrases.corrections) equal(lessons.correctionIn(text), expected, text);
  for (const text of phrases.badTriggers) ok(!lessons.canBeTrigger(parser, text), text);
  ok(CommandParser.seemsUnfinished('Cuando diga modo trabajo'));
  for (const text of phrases.goodTriggers) ok(lessons.canBeTrigger(parser, text), text);
});

test('encuentra lo aprendido', () => {
  const known = [...phrases.facts.map((text) => ({ kind: 'fact', trigger: '', text })), ...phrases.orders.map((trigger) => ({ kind: 'order', trigger, text: 'dime el tiempo' }))];
  const texts = (found) => found.map(({ text }) => text);
  for (const [text, expected] of phrases.recall) equal(texts(lessons.factsFor(text, known).answers), expected, text);
  for (const [text, expected] of phrases.related) equal(texts(lessons.factsFor(text, known).related), expected, text);
  for (const text of phrases.aboutPerson) ok(lessons.isAboutPerson(text), text);
  for (const text of phrases.notAboutPerson) ok(!lessons.isAboutPerson(text), text);
  for (const [text, expected] of phrases.said) equal(lessons.orderFor(text, known)?.trigger ?? null, expected, text);
  for (const [text, expected] of phrases.mirrors) equal(lessons.describe({ kind: 'fact', text }), expected);
  equal(lessons.replacedBy('Mi madre se llama Eva', known).text, 'Mi madre se llama Ana');
  equal(lessons.replacedBy('Me gusta leer', known), null);
  equal(texts(lessons.matches('mi madre', known)), ['Mi madre se llama Ana']);
});

test('aprende, usa, comparte y olvida', async (t) => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'alfred-'));
  const open = (id) => {
    const shared = new SharedFolder({ device: { id, name: id, kind: 'windows' }, localFile: path.join(home, `${id}.json`), chosen: path.join(home, 'Alfred'), onChange() {} });
    t.after(() => shared.close());
    const searched = [];
    let count = 0;
    const online = { answer: async (text) => { searched.push(text); return { text: 'De internet.' }; } };
    const replies = new Replies({ shared, online, settings: { city: null }, now: () => now });
    const say = async (text) => {
      shared.own.addMessage({ id: `${id}-${++count}`, author: 'person', text, at: new Date(+now + count * 1000) });
      return (await replies.reply(text)).text;
    };
    return { shared, replies, say, searched };
  };
  const { say, replies, searched } = open('uno');
  match(await say('Aprende que mi madre se llama Ana'), /^Aprendido: tu madre se llama Ana\.$/);
  equal(await say('¿Cómo se llama mi madre?'), 'Tu madre se llama Ana.');
  match(await say('Mi madre se llama Eva'), /tu madre se llama Eva\. Olvido lo de antes: tu madre se llama Ana/);
  equal(await say('¿Cómo se llama mi madre?'), 'Tu madre se llama Eva.');
  match(await say('¿Cómo se llama mi perro?'), /no me lo has enseñado/);
  equal(searched, []);
  match(await say('Cuando diga modo trabajo'), /¿Qué hago cuando digas «modo trabajo»\?/);
  ok(replies.isWaiting);
  match(await say('que me digas la hora y di buen trabajo'), /Aprendido\. Cuando digas «modo trabajo»/);
  equal(await say('Alfred, modo trabajo'), 'Son las 10:30. Buen trabajo.');
  match(await say('Cuando diga modo luz, enciende la luz'), /No sé hacer «enciende la luz»/);
  match(await say('Cuando diga limpieza, borra todas las alarmas'), /Por seguridad/);
  equal(await say('Cuéntame la hora que marcan los relojes'), 'De internet.');
  match(await say('Cuando diga eso, dime la hora'), /Cuando digas «Cuéntame la hora que marcan los relojes»/);
  equal(await say('Cuéntame la hora que marcan los relojes'), 'Son las 10:30.');
  // Un paso que deja algo a medias no se traga el siguiente.
  await say('Cuando diga modo compra, recuérdame comprar pan y dime la hora');
  match(await say('modo compra'), /Comprar pan.*Te recordaré «Comprar pan».*Son las 10:30/);

  // Corregirle también le enseña.
  equal(await say('Cántame los minutos'), 'De internet.');
  equal(await say('No, me refiero a la hora'), 'Son las 10:30. ¿Quieres que lo recuerde para cuando digas «Cántame los minutos»?');
  match(await say('sí'), /^Aprendido/);
  equal(await say('Cántame los minutos'), 'Son las 10:30.');

  const other = open('dos');
  other.shared.refresh();
  match(await other.say('¿Qué has aprendido?'), /^He aprendido esto: .*tu madre se llama Eva/);
  match(await other.say('Olvida lo de mi madre'), /^¿Olvido que tu madre se llama Eva\?$/);
  equal(await other.say('sí'), 'Olvidado.');
  match(await other.say('¿Cómo se llama mi madre?'), /no me lo has enseñado/);
});

test('distingue una respuesta de una petición nueva', () => {
  for (const text of phrases.topics) equal(lessons.changesTopic(parser, text), true, text);
  for (const text of phrases.answers) equal(lessons.changesTopic(parser, text), false, text);
});
