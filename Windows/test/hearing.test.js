'use strict';
const { now } = require('./fixture');
const test = require('node:test');
const assert = require('node:assert/strict');
const { correct } = require('../core/hearing');
const { commandIn } = require('../core/wake');
const { Listener } = require('../listener');

test('corrige el nombre mal oído', () => {
  for (const [heard, command] of [
    ['Oye al ser, recuérdame pan', 'recuérdame pan'], ['Oye Elfred qué hora es', 'qué hora es'], ['Hola fred', 'Hola'], ['Afred', ''],
    ['A Fred', ''], ['Al ser, qué tareas tengo hoy', 'qué tareas tengo hoy'], ['puede al ser tarde', null], ['Alfredo', ''],
  ]) assert.equal(commandIn(correct(heard)), command, heard);
  assert.equal(correct('¿Qué tiempo hacen las palmas?'), '¿Qué tiempo hace en las palmas?');
  assert.equal(correct('Dale gracias'), 'vale gracias');
  assert.equal(correct('qué tareas tengo hoy'), 'qué tareas tengo hoy');
});

test('escucha: nombre, silencio y ruido', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'], now });
  const sent = [];
  const events = [];
  const listener = new Listener((message) => sent.push(message));
  listener.onName = () => events.push('nombre');
  listener.onFinish = (text) => events.push(text);
  listener.start('name');
  const { round } = sent.at(-1);
  listener.heard({ round, text: 'estaba pensando' });
  t.mock.timers.tick(5000);
  assert.deepEqual(events, []);
  listener.heard({ round, text: 'Alfred qué hora' });
  t.mock.timers.tick(1000);
  listener.heard({ round, text: 'Alfred qué hora es' });
  t.mock.timers.tick(1500);
  assert.deepEqual(events, ['nombre']);
  t.mock.timers.tick(200);
  assert.deepEqual(sent.at(-1), { type: 'flush', round });
  listener.flushed({ round, text: 'Alfred qué hora es ahora' });
  assert.deepEqual(events, ['nombre', 'qué hora es ahora']);
  // Lo que llega tarde de una escucha anterior no cuenta.
  listener.start('conversation');
  listener.heard({ round, text: 'viejo' });
  t.mock.timers.tick(9000);
  assert.equal(events.length, 2);
  // "Recuérdame que..." espera más.
  listener.heard({ round: sent.at(-1).round, text: 'recuérdame que' });
  t.mock.timers.tick(3000);
  assert.equal(sent.at(-1).type, 'listen');
  t.mock.timers.tick(600);
  assert.equal(sent.at(-1).type, 'flush');
});
