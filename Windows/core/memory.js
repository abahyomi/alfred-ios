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

const emptyDocument = (device) => ({ format: FORMAT, device, updatedAt: stamp(new Date(0)), clearedAt: null, messages: [], reminders: [], changes: [], alarms: [], lessons: [], agenda: null, chats: null });

/** Comprueba un documento leído de la carpeta y descarta lo que no se entienda. Devuelve null si no es de Alfred. */
function readDocument(text) {
  let json;
  try { json = JSON.parse(text); } catch { return null; }
  if (json?.format !== FORMAT || !isText(json.device?.id)) return null;
  const array = (value) => (Array.isArray(value) ? value : []);
  const task = (each) => ({ id: isText(each.id) ? each.id : null, title: each.title, due: parseDate(each.due), hasTime: each.hasTime === true });
  const change = (each) => {
    const common = { id: each.id, kind: each.kind, title: each.title, isDeleted: each.isDeleted === true, changedAt: parseDate(each.changedAt) };
    if (each.kind === 'task') return { ...common, ...task(each), isDone: each.isDone === true };
    const start = parseDate(each.start);
    return each.kind === 'event' && start ? { ...common, start, end: parseDate(each.end) ?? start, isAllDay: each.isAllDay === true } : null;
  };
  const agenda = json.agenda && parseDate(json.agenda.readAt);
  return {
    device: { id: json.device.id, name: isText(json.device.name) ? json.device.name : 'Otro dispositivo', kind: String(json.device.kind ?? '') },
    clearedAt: parseDate(json.clearedAt),
    messages: array(json.messages).filter((each) => isText(each?.id) && isText(each.text) && parseDate(each.at)).map((each) => ({
      id: each.id, author: each.author === 'person' ? 'person' : 'assistant', text: each.text, at: parseDate(each.at),
      sources: array(each.sources).filter((source) => isText(source?.title) && /^https:\/\//.test(source.url)).map(({ title, url }) => ({ title, url })),
    })),
    reminders: array(json.reminders).filter((each) => isText(each?.id) && isText(each.title) && parseDate(each.changedAt)).map((each) => ({
      ...task(each), isDone: each.isDone === true, isDeleted: each.isDeleted === true, changedAt: parseDate(each.changedAt),
    })),
    /** Las versiones anteriores a la 1.10 de iOS no escriben cambios ni saben aplicarlos. */
    appliesChanges: Array.isArray(json.changes),
    changes: array(json.changes).filter((each) => isText(each?.id) && isText(each.title) && parseDate(each.changedAt)).map(change).filter(Boolean),
    alarms: array(json.alarms).filter((each) => isText(each?.id) && isText(each.device) && parseDate(each.at) && parseDate(each.changedAt)).map((each) => ({
      id: each.id, title: isText(each.title) ? each.title : '', at: parseDate(each.at), isOn: each.isOn === true, device: each.device,
      days: array(each.days).filter((day) => Number.isInteger(day) && day > 0 && day < 8), changedAt: parseDate(each.changedAt),
    })),
    chats: {
      toldAt: parseDate(json.chats?.toldAt),
      messages: array(json.chats?.messages).filter((each) => isText(each?.sender) && isText(each.text) && parseDate(each.at)).map((each) => ({
        sender: each.sender, group: isText(each.group) ? each.group : null, text: each.text, at: parseDate(each.at),
      })),
    },
    lessons: array(json.lessons).filter((each) => isText(each?.id) && ['fact', 'order'].includes(each.kind) && isText(each.text)
      && (each.kind === 'fact' || isText(each.trigger)) && parseDate(each.changedAt)).map((each) => ({
      id: each.id, kind: each.kind, trigger: isText(each.trigger) ? each.trigger : '', text: each.text, isDeleted: each.isDeleted === true, changedAt: parseDate(each.changedAt),
    })),
    agenda: agenda ? {
      readAt: agenda,
      events: array(json.agenda.events).filter((each) => isText(each?.title) && parseDate(each.start)).map((each) => ({
        id: isText(each.id) ? each.id : null, title: each.title, start: parseDate(each.start), end: parseDate(each.end) ?? parseDate(each.start), isAllDay: each.isAllDay === true, isImportant: each.isImportant === true,
      })),
      tasks: array(json.agenda.tasks).filter((each) => isText(each?.title)).map(task),
    } : null,
  };
}

const isApple = ({ kind }) => kind === 'iphone' || kind === 'ipad';

/** De cada cosa vale el cambio más reciente. `isApplied`: algún iPhone o iPad ya lo ha visto. */
function latest(documents, field) {
  const found = new Map();
  for (const document of documents) {
    for (const each of document[field]) {
      const known = found.get(each.id);
      const isNewer = !known || each.changedAt > known.changedAt;
      const isSame = known && +each.changedAt === +known.changedAt;
      if (isNewer) found.set(each.id, { ...each, isApplied: isApple(document.device) });
      else if (isSame && isApple(document.device)) known.isApplied = true;
    }
  }
  return found;
}

/** Une los documentos de todos los dispositivos en una sola memoria. */
function merge(documents) {
  const cleared = Math.max(0, ...documents.map((each) => +(each.clearedAt ?? 0)));
  const messages = new Map();
  let agenda = null;
  const sorted = [...documents].sort((a, b) => (a.device.id < b.device.id ? -1 : 1));
  for (const document of sorted) {
    for (const message of document.messages) {
      if (+message.at > cleared) messages.set(message.id, { ...message, device: document.device });
    }
    if (document.agenda && (!agenda || document.agenda.readAt > agenda.readAt)) agenda = { ...document.agenda, device: document.device };
  }
  return {
    messages: [...messages.values()].sort((a, b) => a.at - b.at || (a.author === 'person' ? -1 : 1)).slice(-KEPT_MESSAGES),
    reminders: [...latest(sorted, 'reminders').values()],
    changes: [...latest(sorted, 'changes').values()],
    alarms: [...latest(sorted, 'alarms').values()].filter((alarm) => alarm.isOn).map((alarm) => ({ ...alarm, from: sorted.find(({ device }) => device.id === alarm.device)?.device.name ?? null })),
    /** Lo aprendido y no olvidado, primero lo más antiguo. */
    lessons: [...latest(sorted, 'lessons').values()].filter((lesson) => !lesson.isDeleted).sort((a, b) => a.changedAt - b.changedAt || (a.id < b.id ? -1 : 1)),
    agenda,
    chats: sorted.map((document) => document.chats),
    hasApple: sorted.some(({ device }) => isApple(device)),
    appliesChanges: sorted.some((document) => isApple(document.device) && document.appliesChanges),
  };
}

/** Si la agenda aún no refleja este cambio. */
const isNews = (change, agenda) => !agenda || !change.isApplied || change.changedAt > agenda.readAt;

/** Las tareas pendientes: las que vio el último iPhone o iPad y las pedidas a Alfred que aún no han llegado allí. */
function pendingTasks({ agenda, reminders, changes = [] }) {
  const shared = new Map([...reminders, ...changes.filter((each) => each.kind === 'task')].map((each) => [each.id, each]));
  const known = new Set();
  const tasks = (agenda?.tasks ?? []).map((task) => {
    known.add(task.id);
    const mine = shared.get(task.id);
    return mine && isNews(mine, agenda) ? mine : task;
  });
  return [...tasks, ...reminders.filter((each) => !known.has(each.id))].filter((task) => !task.isDone && !task.isDeleted);
}

/** Los eventos que vio el último iPhone o iPad, con lo que se ha cambiado desde los ordenadores. */
function knownEvents({ agenda, changes = [] }) {
  const mine = new Map(changes.filter((each) => each.kind === 'event' && isNews(each, agenda)).map((each) => [each.id, each]));
  const known = new Set();
  const events = (agenda?.events ?? []).map((event) => {
    known.add(event.id);
    const change = mine.get(event.id);
    return change ? { ...event, ...change } : event;
  });
  const created = [...mine.values()].filter((each) => !known.has(each.id)).map((each) => ({ ...each, isImportant: true }));
  return [...events, ...created].filter((event) => !event.isDeleted);
}

/** Cuándo suena una alarma después de `now`, o null si ya no suena más. */
function nextRing({ at, days }, now) {
  if (!days.length) return at > now ? at : null;
  for (let offset = 0; offset < 8; offset++) {
    const date = new Date(now.getFullYear(), now.getMonth(), now.getDate() + offset, at.getHours(), at.getMinutes());
    if (date > now && days.includes(date.getDay() || 7)) return date;
  }
  return null;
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

  setReminder({ id, title, due, hasTime, isDone = false, isDeleted = false }, now = new Date()) {
    // Las versiones que no conocen isDeleted lo dan por hecho, que también lo quita de la lista.
    this.put('reminders', { id, title, due: due ? stamp(due) : null, hasTime, isDone: isDone || isDeleted, isDeleted }, now, (each) => each.isDone);
  }

  /** Un cambio en algo que nació en Calendario o Recordatorios, o un evento nuevo. */
  setChange({ id, kind, title, due, hasTime, isDone = false, start, end, isAllDay, isDeleted = false }, now = new Date()) {
    this.put('changes', kind === 'task'
      ? { id, kind, title, due: due ? stamp(due) : null, hasTime, isDone, isDeleted }
      : { id, kind, title, start: stamp(start), end: stamp(end), isAllDay, isDeleted }, now);
  }

  setAlarm({ id, title, at, days, device = this.data.device.id, isOn = true }, now = new Date()) {
    this.put('alarms', { id, title, at: stamp(at), days, device, isOn }, now, (each) => !each.isOn);
  }

  /** Aprende, cambia u olvida algo, también si se enseñó en otro dispositivo con el reloj adelantado: `changedAt` es lo que decía allí. */
  setLesson({ id, kind, trigger, text, isDeleted = false, changedAt }, now = new Date()) {
    this.put('lessons', { id, kind, trigger, text, isDeleted }, changedAt ? new Date(Math.max(now, +changedAt + 1000)) : now, (each) => each.isDeleted);
  }

  /** Sustituye lo que hubiera con ese identificador y olvida lo terminado hace dos meses. */
  put(field, value, now, isOver = () => true) {
    const oldest = +now - KEPT_DAYS * 864e5;
    // Dos cambios en el mismo segundo tienen que quedar en orden.
    const before = this.data[field].find((each) => each.id === value.id);
    const changedAt = new Date(Math.max(+now, before ? +new Date(before.changedAt) + 1000 : 0));
    const kept = this.data[field].filter((each) => each.id !== value.id && !(isOver(each) && new Date(each.changedAt) < oldest));
    this.data[field] = [...kept, { ...value, changedAt: stamp(changedAt) }];
    this.changed(now);
  }

  /** Hasta qué WhatsApp ha contado Alfred en este ordenador. */
  setChatsTold(at, now = new Date()) {
    this.data.chats = { messages: [], toldAt: stamp(at) };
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

module.exports = { FORMAT, DeviceDocument, readDocument, merge, pendingTasks, knownEvents, nextRing, stamp };
