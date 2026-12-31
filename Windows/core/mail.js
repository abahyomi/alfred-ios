'use strict';
// Lee Gmail por IMAP, sin marcar, mover ni borrar nada, y redacta la respuesta. Equivale a Mail.swift.
const { startOfDay } = require('./dates');
const { words: split, normalize } = require('./text');
const { confirmation, ordinal } = require('./orders');

const SHOWN = 5;
const list = (text) => text.split(' ');
const NAMES = list('correo correos email emails e-mail e-mails mail mails gmail');
const WRITING = list('manda mandar mandale envia enviar enviale escribe escribir escribele responde responder contesta contestar redacta '
  + 'borra borrar elimina eliminar');
const OTHERS = [...WRITING, ...list('oficina abre abren cierra cierran paquete')];
const CANNOT_WRITE = 'Solo puedo leerte los correos y los mensajes. No puedo mandarlos ni borrarlos.';
const READING = list('hay nuevo nuevos importante importantes lee leeme leer revisa mira comprueba ver dime ensename sin ve vaya mire revise entra consulta');
/** De qué cuenta se habla, si hay varias: «mi correo del trabajo». */
const PLACES = { trabajo: list('trabajo laboral curro empresa profesional'), personal: list('personal particular privado') };

/** "¿Tengo correos importantes?" sí; "manda un correo a Ana" o "¿a qué hora abre Correos?", no. */
function mailQuery(keys, isPersonal, isToday) {
  const has = (words) => words.some((word) => keys.includes(word));
  if (!has(NAMES) || has(OTHERS) || !(isPersonal || keys.length <= 2 || has(READING))) return null;
  const place = Object.keys(PLACES).find((each) => has(PLACES[each]));
  return { type: 'mail', importantOnly: has(['importante', 'importantes']), isToday, ...(place && { place }) };
}

const CHATS = list('whatsapp whatsapps whats wasap wasaps wasapp guasap guasaps guasa mensaje mensajes');

/** "¿Tengo WhatsApps?", "léeme los mensajes" o "¿quién me ha escrito?". Mandar mensajes, no. */
function asksForChats(keys, isPersonal) {
  const has = (words) => words.some((word) => keys.includes(word));
  if (has(['me']) && has(['escrito']) && has(['ha', 'han'])) return true;
  return has(CHATS) && !has(OTHERS) && (isPersonal || keys.length <= 2 || has(READING));
}

/** "Manda un correo a Ana" o "borra ese mensaje". "Borra el recordatorio de mandar un correo" es otra cosa. */
function asksToWrite(keys) {
  const has = (words) => words.some((word) => keys.includes(word));
  return WRITING.includes(keys[0]) && has([...NAMES, ...CHATS]) && keys.filter((key) => WRITING.includes(key)).length === 1
    && !has(list('recordatorio recordatorios tarea tareas evento eventos cita citas reunion alarma alarmas'));
}

/** kind: 'rejected' si Google no acepta la contraseña; 'unavailable' para lo demás. */
class MailError extends Error {
  constructor(kind) {
    super(kind);
    this.kind = kind;
  }
}

/** «La segunda» o «la de ana.perez», entre varias direcciones. Null si no queda claro. */
function chooseAddress(text, addresses) {
  const keys = split(text).map(({ key }) => key);
  if (addresses.length === 1) return confirmation(text) ? addresses[0] : null;
  const index = ordinal(text.replace(/correo|cuenta/gi, ''), addresses.length);
  if (index !== null) return addresses[index];
  const names = keys.filter((key) => key.length > 2 && !['gmail', 'com', 'correo', 'cuenta', 'trabajo', 'personal', 'las', 'los', 'del', 'arroba', 'punto'].includes(key));
  const found = addresses.filter((address) => names.some((key) => normalize(address.split('@')[0]).includes(key.split('@')[0])));
  return found.length === 1 ? found[0] : null;
}

// MARK: Texto

const quoted = (text) => `"${text.replace(/[\r\n]/g, '').replace(/[\\"]/g, '\\$&')}"`;

/** Dónde acaba la primera respuesta completa. Una línea que termina en `{12}` sigue con 12 bytes más y otra línea. */
function endOf(buffer) {
  let position = 0;
  for (;;) {
    const feed = position > buffer.length ? -1 : buffer.indexOf(10, position);
    if (feed < 0) return null;
    const literal = /\{(\d+)\}\s*$/.exec(buffer.toString('latin1', position, feed));
    if (!literal) return feed + 1;
    position = feed + 1 + Number(literal[1]);
  }
}

const numbers = (responses) => responses.filter((text) => /^\* SEARCH/i.test(text))
  .flatMap((text) => text.slice(8).split(/\s+/).filter(Boolean).map(Number));

const bytesOf = (kind, body) => (kind.toLowerCase() === 'b' ? Buffer.from(body, 'base64')
  : Buffer.from(body.replace(/_/g, ' ').replace(/=([0-9a-f]{2})/gi, (_, code) => String.fromCharCode(parseInt(code, 16))), 'latin1'));

function textOf(bytes, charset) {
  // Las variantes de Europa occidental solo cambian en algún símbolo.
  const isWestern = charset.startsWith('iso-8859-1') || charset === 'windows-1252';
  return new TextDecoder(isWestern ? 'windows-1252' : 'utf-8').decode(bytes);
}

/** Las cabeceras llevan las tildes escritas así: «=?UTF-8?Q?Reuni=C3=B3n?=». */
function decoded(text) {
  let result = '';
  let position = 0;
  let pending = [];
  let charset = '';
  const flush = () => {
    result += textOf(Buffer.concat(pending), charset);
    pending = [];
  };
  for (const match of text.matchAll(/=\?([^?\s]+)\?([bq])\?([^?]*)\?=/gi)) {
    const gap = text.slice(position, match.index);
    const next = match[1].toLowerCase();
    // Una letra puede quedar partida entre dos trozos seguidos: se juntan antes de leerlos.
    if (next !== charset || gap.trim()) flush();
    if (position === 0 || gap.trim()) result += gap;
    charset = next;
    pending.push(bytesOf(match[2], match[3]));
    position = match.index + match[0].length;
  }
  flush();
  return result + text.slice(position);
}

/** En una sola línea y sin alargarse: se va a leer en voz alta. */
function short(text) {
  const line = [...text.trim().split(/\s+/).join(' ')];
  return line.length > 100 ? `${line.slice(0, 100).join('').trim()}…` : line.join('');
}

/** «"Ana Pérez" <ana@ejemplo.com>» es Ana Pérez. */
function senderOf(field) {
  const [, name, address] = /^(.*)<([^<>]*)>?\s*$/.exec(field.trim()) ?? [null, field, ''];
  const clean = (text) => text.replace(/^["\s]+|["\s]+$/g, '');
  return clean(short(decoded(clean(name).replaceAll('\\', '')))) || address.trim() || 'Alguien sin nombre';
}

function itemOf(response) {
  const id = /UID (\d+)/.exec(response);
  if (!id) return null;
  const fields = {};
  // Una línea que empieza con espacio continúa la anterior.
  for (const line of response.replaceAll('\r\n', '\n').replace(/\n[ \t]+/g, ' ').split('\n')) {
    const colon = line.indexOf(':');
    if (colon > 0) fields[line.slice(0, colon).toLowerCase()] = line.slice(colon + 1);
  }
  return [Number(id[1]), { sender: senderOf(fields.from ?? ''), subject: short(decoded(fields.subject ?? '')) || 'sin asunto' }];
}

// MARK: Conversación con el servidor

class MailSession {
  buffer = Buffer.alloc(0);
  number = 0;

  /** transport: { send(text), receive() } con receive() a null si el servidor ha cerrado. */
  constructor(transport) { this.transport = transport; }

  async check(address, password) {
    await this.logIn(address, password);
    await this.transport.send('z LOGOUT\r\n');
  }

  async read(address, password, query, now = new Date()) {
    await this.logIn(address, password);
    await this.run('EXAMINE INBOX');
    // La búsqueda con las palabras de Gmail, que ya sabe qué es importante para la persona.
    const search = query.isToday ? `in:inbox after:${Math.floor(startOfDay(now) / 1000)}` : 'in:inbox is:unread newer_than:7d';
    const all = numbers(await this.run(`UID SEARCH X-GM-RAW "${search}"`));
    const important = all.length ? numbers(await this.run(`UID SEARCH X-GM-RAW "${search} is:important"`)) : [];
    const chosen = [...(query.importantOnly && important.length ? important : all)].sort((a, b) => b - a).slice(0, SHOWN);
    const items = new Map(chosen.length
      ? (await this.run(`UID FETCH ${chosen} (UID BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)])`)).map(itemOf).filter(Boolean) : []);
    await this.transport.send('z LOGOUT\r\n');
    return { address, total: all.length, important: important.length, items: chosen.filter((id) => items.has(id)).map((id) => items.get(id)) };
  }

  async logIn(address, password) {
    if (!(await this.next()).startsWith('* OK')) throw new MailError('unavailable');
    // Google enseña la contraseña de aplicación en cuatro grupos separados por espacios.
    await this.run(`LOGIN ${quoted(address)} ${quoted(password.replace(/\s/g, ''))}`, 'rejected');
  }

  /** Manda una orden y devuelve las respuestas anteriores a su «OK». */
  async run(command, failure = 'unavailable') {
    const tag = `a${++this.number} `;
    await this.transport.send(`${tag}${command}\r\n`);
    const responses = [];
    for (;;) {
      const response = await this.next();
      if (response.startsWith(tag)) {
        const result = response.slice(tag.length).toUpperCase();
        if (result.startsWith('OK')) return responses;
        throw new MailError(result.startsWith('NO') ? failure : 'unavailable');
      }
      // El servidor se despide antes de tiempo.
      if (/^\* BYE/i.test(response)) throw new MailError('unavailable');
      responses.push(response);
    }
  }

  async next() {
    for (;;) {
      const end = endOf(this.buffer);
      if (end !== null) {
        const response = this.buffer.toString('utf8', 0, end);
        this.buffer = this.buffer.subarray(end);
        return response;
      }
      const more = this.buffer.length < 1e6 ? await this.transport.receive() : null;
      if (!more) throw new MailError('unavailable');
      this.buffer = Buffer.concat([this.buffer, more]);
    }
  }
}

// MARK: Respuesta

function sentence({ importantOnly, isToday }, { total, important, items }) {
  if (!total) return isToday ? 'hoy no te ha llegado ningún correo.' : 'no tienes correos sin leer de esta semana.';
  const shown = items.map(({ sender, subject }) => `${sender}, «${subject}»`).join('; ');
  const all = total === 1 ? (isToday ? 'un correo de hoy' : 'un correo sin leer') : `${total} ${isToday ? 'correos de hoy' : 'correos sin leer'}`;
  const more = (count) => (count > items.length ? ' Los más recientes: ' : ' ');
  if (importantOnly && !important) return `ninguno parece importante. Tienes ${all}.${more(total)}${shown}.`;
  if (importantOnly) return `tienes ${important === 1 ? 'un correo importante' : `${important} correos importantes`}.${more(important)}${shown}.`;
  const note = !important ? '' : important === 1 ? ', uno importante' : `, ${important} importantes`;
  return `tienes ${all}${note}.${more(total)}${shown}.`;
}

const TOLD = 8;

/** Cuenta los WhatsApp que ha recibido el iPhone. `toldAt` es el último contado, si hay alguno nuevo. Equivale a ChatMessages.swift. */
function tellChats(inboxes, now) {
  if (!inboxes.some(({ messages, toldAt }) => messages.length || toldAt)) {
    return { text: 'Aún no me ha llegado ningún WhatsApp. En los ajustes de Alfred en el iPhone tienes los pasos para que me los pase.' };
  }
  const recent = inboxes.flatMap(({ messages }) => messages).filter(({ at }) => now - at < 3 * 864e5).sort((a, b) => a.at - b.at);
  const limit = Math.max(0, ...inboxes.map(({ toldAt }) => +(toldAt ?? 0)));
  const pending = recent.filter(({ at }) => at > limit);
  const origin = ({ sender, group }) => (group ? `${sender} en ${group}` : sender);
  if (!pending.length) {
    const last = recent.at(-1);
    return { text: `No tienes mensajes nuevos de WhatsApp.${last ? ` El último fue de ${origin(last)}: «${last.text}».` : ''}` };
  }
  const chats = new Map();
  for (const message of pending.slice(-TOLD)) chats.set(origin(message), [...(chats.get(origin(message)) ?? []), `«${message.text}»`]);
  const count = pending.length === 1 ? 'un mensaje nuevo' : `${pending.length} mensajes nuevos`;
  return {
    text: `Tienes ${count} de WhatsApp.${pending.length > TOLD ? ` Te leo los ${TOLD} últimos.` : ''} `
      + [...chats].map(([from, texts]) => `De ${from}: ${texts.join(', ')}.`).join(' '),
    toldAt: pending.at(-1).at,
  };
}

/** Redacta la respuesta para todas las cuentas. */
const mailReply = (query, accounts) => accounts.map((account) => {
  const text = sentence(query, account);
  return accounts.length > 1 ? `En ${account.address.split('@')[0]}, ${text}` : text[0].toUpperCase() + text.slice(1);
}).join(' ');

module.exports = { chooseAddress, MailSession, MailError, mailQuery, mailReply, asksForChats, asksToWrite, CANNOT_WRITE, tellChats };
