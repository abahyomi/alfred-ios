'use strict';
require('./fixture');
const test = require('node:test');
const assert = require('node:assert/strict');
const { Assistant } = require('../assistant');
const { Listener } = require('../listener');
const { Gate } = require('../core/gate');

function setup(answers) {
  const sent = [];
  const said = [];
  const messages = [];
  const replies = { pendingReminder: null, reply: async (text) => answers[text] ?? { text: `Has dicho ${text}.` }, chooseTime: () => null };
  const speaker = { say: async (sentences) => { said.push(...sentences); }, stop() {} };
  const listener = new Listener((message) => sent.push(message));
  const assistant = new Assistant({
    listener, speaker, replies, listensForName: true, onChange() {}, shared: { own: { addMessage: (message) => messages.push(message) } },
  });
  /** Oye una frase entera y espera a que responda. */
  const hear = async (text) => {
    const { round } = sent.findLast((message) => message.type === 'listen');
    listener.heard({ round, text });
    listener.finish();
    listener.flushed({ round, text });
    await new Promise(setImmediate);
  };
  return { assistant, listener, sent, said, messages, hear, replies };
}

test('una conversación: nombre, preguntas seguidas y despedida', async () => {
  const { assistant, said, hear, messages } = setup({ Gracias: { text: 'De nada.', ends: true } });
  assistant.setCanListen(true);
  assert(assistant.isAwaitingName);
  await hear('Alfred qué hora es');
  assert.deepEqual(said, ['Has dicho Qué hora es.']);
  assert.equal(assistant.state, 'listening');
  await hear('vale');
  assert.equal(said.length, 1);
  await hear('y qué día');
  assert.equal(said.length, 2);
  await hear('gracias');
  assert.equal(assistant.state, 'idle');
  assert(assistant.isAwaitingName);
  assert.equal(messages.length, 6);
  assistant.listener.cancel();
});

test('se puede interrumpir y escribir sin micrófono', async () => {
  const { assistant, said, replies } = setup({});
  await assistant.send('hola');
  assert.equal(assistant.state, 'idle');
  assistant.listenNow();
  assert.equal(assistant.state, 'idle');
  let resolve;
  replies.reply = () => new Promise((done) => { resolve = done; });
  const work = assistant.send('algo lento');
  assert.equal(assistant.state, 'thinking');
  assistant.toggleMicrophone();
  resolve({ text: 'Tarde.' });
  await work;
  assert.equal(assistant.state, 'idle');
  assert.equal(said.length, 1);
});

test('la puerta deja pasar la voz con lo que había justo antes', () => {
  const gate = new Gate(1000, { before: 0.2, after: 0.3 });
  const quiet = new Float32Array(100).fill(0.001);
  const loud = new Float32Array(100).fill(0.1);
  for (let i = 0; i < 20; i++) assert.equal(gate.pass(quiet).length, 0);
  assert.equal(gate.pass(loud).length, 3);
  assert.deepEqual([gate.pass(quiet).length, gate.pass(quiet).length], [1, 1]);
  assert.equal(gate.pass(quiet).length, 0);
  assert(gate.hasJustClosed);
});
