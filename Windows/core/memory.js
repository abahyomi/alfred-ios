'use strict';
// La memoria que comparten los dispositivos. El formato está explicado en MEMORIA.md y lo lee también SharedMemory.swift.
// Cada dispositivo escribe solo su documento y lee los de los demás: así nunca hay dos escribiendo el mismo archivo.

const FORMAT = 1;
const KEPT_MESSAGES = 200;
const KEPT_DAYS = 60;

/** Sin milésimas, porque Swift no las lee en las fechas ISO 8601. */
const stamp = (date) => date.toISOString().replace(/\.\d+Z$/, 'Z');
const parseDate = (text) => {
  const date = typeof text === 'string' ? new Date(text) : null;
  return date && !Number.isNaN(+date) ? date : null;
};
const isText = (value) => typeof value === 'string' && value.length > 0 && value.length < 20000;

const emptyDocument = (device) => ({ format: FORMAT, device, updatedAt: stamp(new Date(0)), clearedAt: null, messages: [], reminders: [], agenda: null });

/** Comprueba un documento leído de la carpeta y descarta lo que no se entienda. Devuelve null si no es de Alfred. */
function readDocument(text) {
  let json;
  try { json = JSON.parse(text); } catch { return null; }
  if (json?.format !== FORMAT || !isText(json.device?.id)) return null;
  const array = (value) => (Array.isArray(value) ? value : []);
  const task = (each) => ({ id: isText(each.id) ? each.id : null, title: each.title, due: parseDate(each.due), hasTime: each.hasTime === true });
  const agenda = json.agenda && parseDate(json.agenda.readAt);
  return {
    device: { id: json.device.id, name: isText(json.device.name) ? json.device.name : 'Otro dispositivo', kind: String(json.device.kind ?? '') },
    clearedAt: parseDate(json.clearedAt),
    messages: array(json.messages).filter((each) => isText(each?.id) && isText(each.text) && parseDate(each.at)).map((each) => ({
      id: each.id, author: each.author === 'person' ? 'person' : 'assistant', text: each.text, at: parseDate(each.at),
      sources: array(each.sources).filter((source) => isText(source?.title) && /^https:\/\//.test(source.url)).map(({ title, url }) => ({ title, url })),
    })),
    reminders: array(json.reminders).filter((each) => isText(each?.id) && isText(each.title) && parseDate(each.changedAt)).map((each) => ({
      ...task(each), isDone: each.isDone === true, changedAt: parseDate(each.changedAt),
    })),
    agenda: agenda ? {
      readAt: agenda,
      events: array(json.agenda.events).filter((each) => isText(each?.title) && parseDate(each.start)).map((each) => ({
        title: each.title, start: parseDate(each.start), end: parseDate(each.end) ?? parseDate(each.start), isAllDay: each.isAllDay === true, isImportant: each.isImportant === true,
      })),
      tasks: array(json.agenda.tasks).filter((each) => isText(each?.title)).map(task),
    } : null,
  };
}

/** Une los documentos de todos los dispositivos en una sola memoria. */
function merge(documents) {
  const cleared = Math.max(0, ...documents.map((each) => +(each.clearedAt ?? 0)));
  const messages = new Map();
  const reminders = new Map();
  let agenda = null;
  for (const document of [...documents].sort((a, b) => (a.device.id < b.device.id ? -1 : 1))) {
    for (const message of document.messages) {
      if (+message.at > cleared) messages.set(message.id, { ...message, device: document.device });
    }
    // De cada recordatorio vale el cambio más reciente.
    for (const reminder of document.reminders) {
      const known = reminders.get(reminder.id);
      if (!known || reminder.changedAt > known.changedAt) reminders.set(reminder.id, reminder);
    }
    if (document.agenda && (!agenda || document.agenda.readAt > agenda.readAt)) agenda = { ...document.agenda, device: document.device };
  }
  return {
    messages: [...messages.values()].sort((a, b) => a.at - b.at || (a.author === 'person' ? -1 : 1)).slice(-KEPT_MESSAGES),
    reminders: [...reminders.values()],
    agenda,
  };
}

/** Las tareas pendientes: las que vio el último iPhone o iPad y las pedidas a Alfred que aún no han llegado allí. */
function pendingTasks({ agenda, reminders }) {
  const shared = new Map(reminders.map((each) => [each.id, each]));
  const known = new Set();
  const tasks = (agenda?.tasks ?? []).map((task) => {
    known.add(task.id);
    const mine = shared.get(task.id);
    return mine && mine.changedAt > agenda.readAt ? mine : task;
  });
  return [...tasks, ...reminders.filter((each) => !known.has(each.id))].filter((task) => !task.isDone);
}

/** El documento de este dispositivo. `save` recibe el texto cada vez que cambia. */
class DeviceDocument {
  constructor(device, saved, save) {
    this.data = { ...emptyDocument(device), ...saved, format: FORMAT, device };
    this.save = save;
  }

  get text() { return JSON.stringify(this.data, null, 1); }

  addMessage(message, now = new Date()) {
    this.data.messages = [...this.data.messages, { ...message, at: stamp(message.at) }].slice(-KEPT_MESSAGES);
    this.changed(now);
  }

  setReminder({ id, title, due, hasTime, isDone = false }, now = new Date()) {
    const oldest = +now - KEPT_DAYS * 864e5;
    const kept = this.data.reminders.filter((each) => each.id !== id && !(each.isDone && new Date(each.changedAt) < oldest));
    this.data.reminders = [...kept, { id, title, due: due ? stamp(due) : null, hasTime, isDone, changedAt: stamp(now) }];
    this.changed(now);
  }

  clearMessages(now = new Date()) {
    this.data.messages = [];
    this.data.clearedAt = stamp(now);
    this.changed(now);
  }

  changed(now) {
    this.data.updatedAt = stamp(now);
    this.save(this.text);
  }
}

module.exports = { FORMAT, DeviceDocument, readDocument, merge, pendingTasks, stamp };
