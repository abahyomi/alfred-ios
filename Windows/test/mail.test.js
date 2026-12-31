'use strict';
const { now } = require('./fixture');
const test = require('node:test');
const assert = require('node:assert/strict');
const tls = require('node:tls');
const { execFileSync } = require('node:child_process');
const { mkdtempSync, readFileSync, rmSync } = require('node:fs');
const { tmpdir } = require('node:os');
const { join } = require('node:path');
const { Mail } = require('../mail');
const { mailReply, tellChats } = require('../core/mail');
const { CommandParser } = require('../core/parser');

const HEADERS = {
  5: 'From: <solo@ejemplo.com>\r\n\r\n',
  7: 'Subject: =?UTF-8?Q?Reuni=C3?=\r\n =?UTF-8?Q?=B3n_del_viernes?=\r\nFrom: =?iso-8859-1?B?QW5hIFDpcmV6?= <ana@ejemplo.com>\r\n\r\n',
  9: 'From: "Tienda, S.L." <hola@tienda.es>\r\nSubject: Oferta\r\n a9 OK {3}\r\n\r\n',
};

/** Un Gmail de mentira, con conexión cifrada de verdad. Escribe a trozos para probar los cortes. */
async function fakeGmail(work) {
  const folder = mkdtempSync(join(tmpdir(), 'alfred-'));
  const [key, cert] = [join(folder, 'key.pem'), join(folder, 'cert.pem')];
  execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', key, '-out', cert, '-days', '1', '-subj', '/CN=localhost',
    '-addext', 'subjectAltName=DNS:localhost'], { stdio: 'ignore' });
  const commands = [];
  const server = tls.createServer({ key: readFileSync(key), cert: readFileSync(cert) }, (socket) => {
    const write = (text) => { for (let at = 0; at < text.length; at += 40) socket.write(text.slice(at, at + 40)); };
    socket.on('error', () => {});
    write('* OK Gimap ready\r\n');
    socket.on('data', (data) => {
      for (const line of data.toString().split('\r\n').filter(Boolean)) {
        const [, tag, command] = /^(\S+) (.*)$/.exec(line);
        commands.push(command);
        if (command.startsWith('LOGIN') && !command.includes('"buena"')) { write(`${tag} NO [AUTHENTICATIONFAILED]\r\n`); continue; }
        if (command.endsWith('is:important"')) write('* SEARCH 7\r\n');
        else if (command.startsWith('UID SEARCH')) write('* SEARCH 5 7 9\r\n');
        else if (command.startsWith('UID FETCH')) {
          for (const id of command.split(' ')[2].split(',').sort()) {
            write(`* 1 FETCH (UID ${id} BODY[HEADER.FIELDS (FROM SUBJECT)] {${HEADERS[id].length}}\r\n${HEADERS[id]})\r\n`);
          }
        }
        write(`${tag} OK done\r\n`);
      }
    });
  });
  await new Promise((resolve) => server.listen(0, resolve));
  try {
    await work({ host: 'localhost', port: server.address().port, servername: 'localhost', ca: readFileSync(cert) }, commands);
  } finally {
    server.close();
    rmSync(folder, { recursive: true });
  }
}

test('lee las cuentas de Gmail sin tocar nada', () => fakeGmail(async (server, commands) => {
  const settings = { mailAccounts: [] };
  const mail = new Mail(settings, { server });
  assert.match(await mail.answer({ importantOnly: true }), /^Aún no tengo/);
  assert.match(await mail.add('yo@gmail.com', 'mala'), /^Google no acepta/);
  assert.equal(settings.mailAccounts.length, 0);
  assert.equal(await mail.add(' Yo@gmail.com ', 'bu en a'), null);
  assert.equal(await mail.answer({ importantOnly: true, isToday: false }), 'Tienes un correo importante. Ana Pérez, «Reunión del viernes».');
  assert.equal(await mail.answer({ importantOnly: false, isToday: true }),
    'Tienes 3 correos de hoy, uno importante. Tienda, S.L., «Oferta a9 OK {3}»; Ana Pérez, «Reunión del viernes»; solo@ejemplo.com, «sin asunto».');
  settings.mailAccounts = [...settings.mailAccounts, { address: 'otra@gmail.com', password: 'mala' }];
  assert.match(await mail.answer({ importantOnly: true }), /^Tienes un correo importante\..* Google no acepta .* otra@gmail\.com/);
  mail.remove('otra@gmail.com');
  assert.equal(settings.mailAccounts.length, 1);
  assert(commands.includes('EXAMINE INBOX'));
  assert(commands.every((command) => /^(LOGIN|EXAMINE|UID SEARCH|UID FETCH .*PEEK|LOGOUT)/.test(command)));
}));

test('sin conexión o con un certificado falso no lee nada', () => fakeGmail(async (server) => {
  const settings = { mailAccounts: [{ address: 'yo@gmail.com', password: 'buena' }] };
  for (const changes of [{ ca: undefined }, { port: 1 }]) {
    assert.match(await new Mail(settings, { server: { ...server, ...changes } }).answer({}), /^No he podido leer/);
  }
}));

test('redacta varias cuentas', () => {
  const none = { address: 'a@gmail.com', total: 0, important: 0, items: [] };
  const some = { address: 'b@gmail.com', total: 8, important: 0, items: [{ sender: 'Ana', subject: 'Hola' }] };
  assert.equal(mailReply({ importantOnly: true, isToday: false }, [none, some]), 'En a, no tienes correos sin leer de esta semana. '
    + 'En b, ninguno parece importante. Tienes 8 correos sin leer. Los más recientes: Ana, «Hola».');
});

test('distingue pedir los correos o los mensajes de otras frases', () => {
  const parse = (text) => new CommandParser(now).parse(text);
  const mail = (importantOnly, isToday) => ({ type: 'mail', importantOnly, isToday });
  for (const [text, expected] of [
    ['¿Tengo correos importantes?', mail(true, false)], ['Alfred, léeme los correos de hoy', mail(false, true)],
    ['¿Cuántos correos tengo?', mail(false, false)], ['mis emails', mail(false, false)], ['¿Hay correos nuevos?', mail(false, false)],
    ['¿Tengo mensajes de WhatsApp?', { type: 'chats' }], ['léeme los mensajes', { type: 'chats' }], ['¿Quién me ha escrito?', { type: 'chats' }],
  ]) assert.deepEqual(parse(text), expected, text);
  for (const text of ['¿Qué es un correo electrónico?', '¿A qué hora abre Correos?', '¿Quién inventó WhatsApp?']) assert.equal(parse(text).type, 'question', text);
  for (const text of ['manda un correo a Ana', 'mándale un mensaje a Ana', 'borra el correo de Ana']) assert.equal(parse(text).type, 'cannotWrite', text);
  assert.notEqual(parse('borra el recordatorio de mandar un correo a Ana').type, 'cannotWrite');
  assert.equal(parse('recuérdame mandar un correo a Ana mañana').type, 'createReminder');
});

test('lee los WhatsApp que recibe el iPhone', () => {
  const chat = (sender, group, text, hour) => ({ sender, group, text, at: new Date(2026, 11, 28, hour) });
  const messages = [chat('Ana', null, 'Hola', 8), chat('Luis', 'Familia', '¿Cenamos?', 9), chat('Ana', null, '¿Vienes?', 10)];
  const { text, toldAt } = tellChats([{ messages, toldAt: null }, { messages: [], toldAt: null }], now);
  assert.equal(text, 'Tienes 3 mensajes nuevos de WhatsApp. De Ana: «Hola», «¿Vienes?». De Luis en Familia: «¿Cenamos?».');
  assert.equal(tellChats([{ messages, toldAt: null }, { messages: [], toldAt }], now).text, 'No tienes mensajes nuevos de WhatsApp. El último fue de Ana: «¿Vienes?».');
  assert.match(tellChats([{ messages: [], toldAt: null }], now).text, /^Aún no/);
});
