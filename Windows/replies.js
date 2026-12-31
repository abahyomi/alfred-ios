'use strict';
// Decide qué contestar a cada frase con la memoria compartida, el clima e internet. Equivale a las respuestas de Assistant.swift.
const { randomUUID } = require('node:crypto');
const { CommandParser } = require('./core/parser');
const { ReplyBuilder, HELP } = require('./core/reply');
const orders = require('./core/orders');
const { interval, addDays } = require('./core/dates');
const { pendingTasks, knownEvents, nextRing } = require('./core/memory');
const { CANNOT_WRITE, tellChats, chooseAddress } = require('./core/mail');
const { request, meaning } = require('./core/meaning');
const talk = require('./core/talk');
const { AssistantError } = require('./online');
const { Teacher } = require('./teacher');
const lessons = require('./core/lessons');

const FRESH_MINUTES = 30;
/** Un «sí» dicho mucho después no puede borrar nada. */
const QUESTION_MINUTES = 2;
const LONGEST_ALL = 50;

const capital = (text) => text.slice(0, 1).toUpperCase() + text.slice(1);

class Replies {
  /** settings: { city, exaKey, told } con lectura y escritura. */
  constructor({ shared, online, mail, settings, brain = null, cloud = null, now = () => new Date() }) {
    Object.assign(this, { shared, online, mail, settings, brain, cloud, now });
    /** Lo que ha contestado sin mirar nada de la persona: lo único suyo que puede salir del ordenador. */
    this.openReplies = new Set();
    /** El recordatorio al que le falta la hora. */
    this.pendingReminder = null;
    /** Un «recuérdame» al que le falta el qué. */
    this.unfinishedRequest = null;
    /** Lo que se preguntó del clima, a falta de saber la ciudad. */
    this.pendingWeather = null;
    this.lastCommand = null;
    this.lastSearch = null;
    this.contextAt = 0;
    /** Lo que Alfred ha preguntado sobre un evento, una alarma o algo que cambiar o borrar. */
    this.asked = null;
    /** La alarma que está sonando: { stop(), snooze(minutes) } o null. */
    this.ringing = null;
    /** Lo último que se creó o se cambió, para entender «bórralo». */
    this.lastItem = null;
    this.teacher = new Teacher({ shared, now });
  }

  /** Alfred ha preguntado algo: hasta un «vale» es una respuesta. */
  get isWaiting() { return Boolean(this.pendingReminder || this.current || this.teacher.current); }

  get current() { return this.asked && this.now() - this.asked.at < QUESTION_MINUTES * 6e4 ? this.asked : null; }

  ask(text, question) {
    this.asked = { ...question, at: this.now() };
    return text;
  }

  /** Devuelve { text, sources, offersSearch, ends }. */
  async reply(question) {
    try {
      return await this.answer(question);
    } catch (error) {
      if (error instanceof AssistantError) return { text: error.message };
      console.error(error);
      return { text: 'Algo ha fallado y no he podido responderte. Inténtalo de nuevo.' };
    }
  }

  /** Si lo último se habló en otro dispositivo hace poco, sigue ese hilo: «¿y mañana?» también se entiende aquí. */
  continueFromOtherDevice() {
    const { messages } = this.shared.memory;
    const last = messages.at(-1);
    if (!last || last.at <= this.contextAt || last.device.id === this.shared.own.data.device.id
      || this.now() - last.at > FRESH_MINUTES * 6e4) return;
    this.contextAt = last.at;
    const index = messages.findLastIndex((message) => message.author === 'person');
    if (index < 0) return;
    const [asked, answered] = [messages[index], messages[index + 1]];
    const command = new CommandParser(asked.at).parse(asked.text);
    this.lastCommand = command;
    if (command.type === 'question' && answered) this.lastSearch = { question: command.text, answer: answered.text };
  }

  async answer(question) {
    this.continueFromOtherDevice();
    const now = this.now();
    const builder = new ReplyBuilder(now);
    const parser = new CommandParser(now);

    const silenced = this.ringing && this.silence(question, parser);
    if (silenced) return { text: silenced, ends: true };

    if (this.pendingReminder) {
      const pending = this.pendingReminder;
      this.pendingReminder = null;
      // «¿Qué tengo mañana?» no dice cuándo es el recordatorio, aunque lleve una fecha.
      const isNew = lessons.changesTopic(parser, question);
      const when = isNew ? null : parser.reminderDate(question, pending.due);
      if (when) return { text: this.setTime(pending, when.date, when.hasTime) };
      const refusal = CommandParser.refusal(question);
      if (refusal === 'noNotice') return { text: 'Vale, lo dejo apuntado sin aviso.' };
      this.pendingReminder = pending;
      const chosen = this.chooseTime();
      if (refusal === 'anyTime') return { text: chosen };
      // Ha cambiado de tema: Alfred elige la hora y responde a lo nuevo.
      const next = await this.reply(question);
      return { ...next, text: `${chosen} ${next.text}` };
    }

    const waiting = this.current;
    this.asked = null;
    if (waiting) {
      const text = await this.answerTo(waiting, question, parser, builder);
      if (text) return { text };
    }

    // Ha dejado a medias lo anterior: que no se mezcle con lo nuevo.
    if (this.unfinishedRequest && lessons.changesTopic(parser, question)) this.unfinishedRequest = null;

    const taught = this.teacher.answer(question, parser);
    if (taught) return { text: taught };
    if (!this.unfinishedRequest) {
      // Lo último es la propia frase.
      const before = this.shared.memory.messages.filter(({ author }) => author === 'person').at(-2)?.text;
      const meant = before && lessons.correctionIn(question);
      if (meant) {
        const next = await this.answer(meant);
        const offer = !this.isWaiting && !this.unfinishedRequest && !this.pendingWeather && this.teacher.offer(before, meant, parser);
        return offer ? { ...next, text: `${next.text} ${offer}` } : next;
      }
      const text = this.teacher.reply(question, before, parser);
      if (text) return { text };
      const steps = this.teacher.steps(question);
      if (steps) return this.run(steps, parser, builder);
    }

    let command = parser.parseAfter(question, this.lastCommand);
    if (command.type === 'change') {
      const text = this.change(command, parser, builder);
      if (text) return { text };
      // «Cambia dólares a euros» no habla de nada apuntado.
      command = { type: 'question', text: question };
    }
    if (this.pendingWeather) {
      const pending = this.pendingWeather;
      this.pendingWeather = null;
      if (command.type === 'question') {
        const name = question.replace(/^\s*(estoy|vivo)?\s*(en|de)\s+/i, '').replace(/[.?!¿¡]/g, '').trim();
        this.settings.city = await this.online.city(name);
        command = pending;
      }
    }
    if (this.unfinishedRequest) {
      const start = this.unfinishedRequest;
      this.unfinishedRequest = null;
      if (command.type !== 'stop' && command.type !== 'thanks') {
        question = `${start} ${question}`;
        command = parser.parse(question);
      }
    }
    const { answers, related } = lessons.factsFor(question, this.teacher.known);
    if (command.type === 'question' && answers.length) return { text: lessons.tell(answers) };
    // Las reglas son inmediatas, pero solo valen si no hay duda. Si la hay, decide el modelo por el sentido y lo hablado.
    if ((this.brain?.isReady || this.cloud?.isReady) && !parser.isCertain(command, question)) {
      const known = { context: this.recentTalk, facts: talk.notes(this.teacher.known) };
      const asked = question;
      const actions = await this.think((each) => request(question, each), known);
      const meant = actions && meaning(actions, question, { ...known, search: this.lastSearch });
      switch (meant?.type) {
        case 'requests': {
          const useful = meant.sentences.filter((each) => parser.parse(each).type !== 'question');
          if (useful.length > 1) return this.run(useful.map((each) => ['ask', each]), parser, builder);
          if (useful.length) command = parser.parse(question = useful[0]);
          // «He dormido fatal» no da por hecha ninguna tarea: si no hay ninguna que se parezca, es charla.
          if (command.action === 'complete' && command.title && !orders.matches(this.items(), command, this.now()).length) return { text: await this.chat(question = asked, known) ?? builder.notFound(command) };
          if (command.type === 'change') return { text: this.change(command, parser, builder) ?? builder.notFound(command) };
          break;
        }
        case 'find': return { text: this.find(meant.text, parser, builder) };
        case 'fact': {
          const learned = this.teacher.reply(`aprende que ${meant.text}`, null, parser);
          if (learned) return { text: learned };
          break;
        }
        case 'advice': return { text: await this.advice(question, known, builder) };
        case 'chat': {
          const text = await this.chat(question, known);
          if (text) return { text };
          break;
        }
        case 'unable': return { text: `Eso todavía no sé hacerlo. Lo que sí puedo es aprender una frase tuya que junte cosas que ya hago. ${lessons.HOW_TO}` };
        case 'question': command = { type: 'question', text: meant.text }; break;
        default:
      }
    }
    if (command.type === 'question') {
      if (related.length) return { text: lessons.tellRelated(related) };
      if (lessons.isAboutPerson(question)) return { text: lessons.UNKNOWN_FACT };
    }
    return this.carryOut(command, question, builder);
  }

  /** Primero la inteligencia de internet, si la persona la ha activado, solo con lo que ella ha dicho. Si no contesta, la del ordenador, con todo. */
  async think(make, known) {
    if (this.cloud?.isReady) {
      const result = await this.cloud.think(make({ context: this.talk(true), facts: '' }));
      if (result) return result;
    }
    return this.brain?.isReady ? this.brain.think(make(known)) : null;
  }

  /** Los últimos mensajes, solo para el modelo del propio ordenador. */
  get recentTalk() { return this.talk(false); }

  /** isOpen: sin lo que Alfred haya contado de la agenda, los correos o los mensajes, ni lo que se le ha enseñado. */
  talk(isOpen) {
    return this.shared.memory.messages.slice(0, -1).slice(-6).filter(({ at }) => this.now() - at < FRESH_MINUTES * 6e4)
      .filter(({ author, text }) => !isOpen || (author === 'person' ? !lessons.lessonRequest(new CommandParser(this.now()), text) : this.openReplies.has(text)))
      .map(({ author, text }) => `${author === 'person' ? 'Persona' : 'Alfred'}: ${text.slice(0, 200)}`).join('\n');
  }

  async chat(question, known) {
    let isOpen = false;
    const text = talk.clean(await this.think((each) => {
      isOpen = each !== known;
      return talk.chat(question, each);
    }, known));
    if (text && isOpen) this.openReplies.add(text);
    return text;
  }

  /** Lo que hace falta para pensar sobre el día de la persona. No sale del ordenador. */
  async advice(question, known, builder) {
    // Los consejos necesitan la agenda, así que nunca se piden a internet.
    if (!this.brain?.isReady || this.brain.isSmall) {
      // Lo que tiene ese día, sin interpretarlo. «Tiempo» se quita para que «¿me da tiempo?» no parezca el clima.
      const day = new CommandParser(this.now()).parse(`mi agenda resumen ${question.replace(/tiempo/gi, '')}`);
      return this.summary(builder, day.type === 'summary' ? day.period : 0);
    }
    const today = await this.summary(builder, 0);
    const data = [builder.currentDate(), builder.currentTime(), today, this.events(builder, 'week', false), builder.tasks(this.tasks(), 'week')];
    if (this.settings.city) data.push(await this.weather(builder, { period: 'week', city: null }).catch(() => ''));
    return talk.clean(await this.brain.think(talk.advice(question, data.join('\n').slice(0, 5000), known), 60_000)) ?? today;
  }

  /** «¿A qué hora era lo del médico?» */
  find(text, parser, builder) {
    const order = orders.target(parser, orders.wordsOf(text));
    const found = orders.matches(this.items(), order, this.now());
    if (!found.length) return builder.notFound(order);
    if (found.length === 1) this.lastItem = { kind: found[0].kind, id: found[0].id };
    return builder.found(found);
  }

  /** Hace una detrás de otra las cosas de una orden aprendida. Si una falla, sigue con las demás. */
  async run(steps, parser, builder) {
    const replies = [];
    for (const [index, [type, text]] of steps.entries()) {
      if (type === 'say') replies.push({ text: /[.!?]$/.test(text) ? text : `${text}.` });
      else if (type !== 'ask') replies.push({ text: `No sé hacer «${text}».` });
      else {
        replies.push(await this.carryOut(parser.parse(text), text, builder).catch((error) => {
          if (error instanceof AssistantError) return { text: error.message };
          throw error;
        }));
        // Lo siguiente no puede ser la respuesta a lo que acaba de preguntar.
        const chosen = index < steps.length - 1 && this.chooseTime();
        if (chosen) replies.push({ text: chosen });
      }
      if (this.current || this.unfinishedRequest || this.pendingWeather) break;
    }
    return { text: replies.map(({ text }) => text).join(' '), sources: replies.flatMap(({ sources }) => sources ?? []), offersSearch: replies.some((each) => each.offersSearch) };
  }

  async carryOut(command, question, builder) {
    this.lastCommand = command;
    switch (command.type) {
      case 'tasks': return { text: this.agendaNote(builder.tasks(this.tasks(), command.period)) };
      case 'events': return { text: this.agendaNote(this.events(builder, command.period, command.importantOnly)) };
      case 'weather': return { text: await this.weather(builder, command) };
      case 'summary': return { text: await this.summary(builder, command.period) };
      case 'chats': {
        const { text, toldAt } = tellChats(this.shared.memory.chats, this.now());
        if (toldAt) this.shared.own.setChatsTold(toldAt, this.now());
        return { text };
      }
      case 'cannotWrite': return { text: CANNOT_WRITE };
      case 'mail': return { text: await this.readMail(command) };
      case 'createReminder': return { text: this.create(command, question) };
      case 'createEvent': return { text: this.createEvent(command, builder) };
      case 'createAlarm': return { text: this.createAlarm(command, builder) };
      case 'alarms': return { text: builder.alarms(this.alarms()) };
      case 'time': return { text: builder.currentTime() };
      case 'date': return { text: builder.currentDate() };
      case 'greeting': return { text: ReplyBuilder.greeting(question) };
      case 'help': return { text: HELP };
      case 'acknowledgment': return { text: 'Dime, ¿qué más necesitas?' };
      case 'stop': case 'thanks': return { text: ReplyBuilder.farewell(question), ends: true };
      default: {
        const found = await this.online.answer(command.text, this.settings.exaKey, this.lastSearch, this.brain?.isReady && (async (information) =>
          talk.clean(await this.brain.think(talk.answer(command.text, information)))),
        this.cloud?.isReady && (async (information) => talk.clean(await this.cloud.think(talk.open(command.text, information)))));
        this.openReplies.add(found.text);
        this.lastSearch = { question: command.text, answer: found.text };
        return found;
      }
    }
  }

  async readMail(query) {
    const choices = this.mail.choices?.(query) ?? [];
    if (!choices.length) return this.mail.answer(query);
    const name = query.place === 'trabajo' ? 'del trabajo' : 'personal';
    return this.ask(choices.length === 1 ? `Solo tengo vinculado ${choices[0]}. ¿Es tu correo ${name}?` : `¿Cuál es tu correo ${name}: ${choices.join(' o ')}? Solo te lo pregunto esta vez.`,
      { type: 'mail', query, choices });
  }

  // MARK: Recordatorios

  create({ title, due, hasTime }, question) {
    if (!title) {
      this.unfinishedRequest = question;
      return '¿Qué quieres que te recuerde?';
    }
    return this.setTime({ id: randomUUID(), title }, due, hasTime);
  }

  setTime({ id, title }, due, hasTime) {
    const reminder = { id, title, due, hasTime };
    this.shared.own.setReminder(reminder, this.now());
    this.lastItem = { kind: 'task', id };
    if (!hasTime) this.pendingReminder = reminder;
    return new ReplyBuilder(this.now()).created(title, due, hasTime);
  }

  /** Pone una hora razonable al recordatorio que no la tiene. */
  chooseTime() {
    const pending = this.pendingReminder;
    if (!pending) return null;
    this.pendingReminder = null;
    return this.setTime(pending, new CommandParser(this.now()).sensibleTime(pending.due), true);
  }

  // MARK: Eventos y alarmas nuevos

  createEvent({ title, start, hasTime, minutes }, builder) {
    if (!title) return this.ask('¿Cómo se llama el evento?', { type: 'event', start, hasTime, minutes });
    if (!start) return this.ask(`¿Qué día y a qué hora es «${title}»?`, { type: 'event', title, minutes });
    const end = hasTime ? new Date(+start + (minutes ?? 60) * 6e4) : addDays(start, 1);
    const id = randomUUID();
    this.shared.own.setChange({ id, kind: 'event', title, start, end, isAllDay: !hasTime }, this.now());
    this.lastItem = { kind: 'event', id };
    return builder.createdEvent(title, start, end, !hasTime, Boolean(minutes)) + this.arrival('evento');
  }

  createAlarm({ title, at, days }, builder) {
    if (!at) return this.ask('¿A qué hora pongo la alarma?', { type: 'alarm', title, days });
    const alarm = { id: randomUUID(), title, at, days };
    this.shared.own.setAlarm(alarm, this.now());
    this.lastItem = { kind: 'alarm', id: alarm.id };
    return builder.createdAlarm({ ...alarm, date: nextRing(alarm, this.now()) ?? at }) + this.once('alarma', ' Sonará en este ordenador, si está encendido.');
  }

  /** Con la alarma sonando, «para» la apaga y «diez minutos más» la repite. Devuelve null si se habla de otra cosa. */
  silence(text, parser) {
    const words = orders.wordsOf(text).filter(({ key }) => !['mas', 'alfred', 'dame', 'otros', 'gracias'].includes(key));
    const amount = orders.tailAmount(parser, parser.simplify(words.map(({ raw }) => raw).join(' ')));
    const command = parser.parse(text);
    const minutes = amount?.minutes ?? (command.type === 'change' && command.action === 'edit' ? 10 : null);
    if (minutes) {
      this.ringing.snooze(minutes);
      return `Vale, te aviso otra vez en ${minutes === 1 ? 'un minuto' : `${minutes} minutos`}.`;
    }
    const isOver = ['stop', 'thanks', 'greeting', 'acknowledgment'].includes(command.type)
      || (command.type === 'change' && command.action === 'delete' && !command.title && !command.isAll);
    if (!isOver) return null;
    this.ringing.stop();
    return 'Alarma apagada.';
  }

  /** Lo que solo hace falta explicar la primera vez. */
  once(key, text) {
    const told = this.settings.told ?? {};
    if (told[key]) return '';
    this.settings.told = { ...told, [key]: true };
    return text;
  }

  /** Cuándo verá el cambio el iPhone. */
  arrival(key) {
    const { hasApple, appliesChanges } = this.shared.memory;
    if (!hasApple) return this.once(`${key}-solo`, ' De momento solo está aquí: para llevarlo al iPhone, activa allí la memoria compartida.');
    if (!appliesChanges) return this.once(`${key}-antiguo`, ' Llegará al iPhone cuando instales allí la versión nueva de Alfred.');
    return this.once(key, ' Llegará al iPhone cuando Alfred esté abierto allí.');
  }

  // MARK: Cambiar y borrar

  /** Todo lo que se puede cambiar, con la misma forma. */
  items() {
    const now = this.now();
    return [
      ...this.tasks().map((task) => ({ kind: 'task', id: task.id, title: task.title, date: task.due, hasTime: task.hasTime })),
      ...knownEvents(this.shared.memory).filter((event) => event.end > now)
        .map((event) => ({ kind: 'event', id: event.id, title: event.title, date: event.start, hasTime: !event.isAllDay, end: event.end })),
      ...this.alarms(),
    ].sort((a, b) => (a.date ?? Infinity) - (b.date ?? Infinity));
  }

  alarms() {
    const now = this.now();
    const here = this.shared.own.data.device.id;
    return this.shared.memory.alarms.map((alarm) => ({ kind: 'alarm', id: alarm.id, title: alarm.title, date: nextRing(alarm, now), hasTime: true,
      days: alarm.days, device: alarm.device, from: alarm.device === here ? null : alarm.from ?? 'otro dispositivo' }))
      .filter((alarm) => alarm.date).sort((a, b) => a.date - b.date);
  }

  /** Devuelve null si la frase no hablaba de nada apuntado. */
  change(order, parser, builder) {
    const all = this.items();
    const ofKind = order.kind ? all.filter((item) => item.kind === order.kind) : all;
    if (order.isPronoun && !order.title && !order.isAll) {
      const last = this.lastItem && all.find((item) => item.kind === this.lastItem.kind && item.id === this.lastItem.id);
      return last ? this.apply(order, [last], parser, builder) : 'No sé a qué te refieres. Dime su nombre, por favor.';
    }
    if (order.isAll) {
      const found = orders.matches(ofKind, order, this.now());
      if (!order.kind) return this.ask('¿Qué borro: los recordatorios, los eventos o las alarmas?', { type: 'kind', order });
      if (!found.length) return builder.notFound(order);
      if (order.kind === 'event' && order.day === null) return 'Son muchos eventos de golpe. Dime de qué día los borro.';
      return this.apply(order, found.slice(0, LONGEST_ALL), parser, builder);
    }
    let found = orders.matches(ofKind, order, this.now());
    // Lo que alguien llama evento puede estar apuntado como recordatorio.
    if (!found.length && order.title) found = orders.matches(all, order, this.now());
    if (!found.length) return order.isSure ? builder.notFound(order) : null;
    // De algo que se repite, la próxima vez.
    if (found.length > 1 && found.every((item) => item.kind === 'event' && item.title === found[0].title)) found = [found[0]];
    if (found.length > 1) return this.ask(builder.whichOne(found), { type: 'which', order, items: found });
    return this.apply(order, found, parser, builder);
  }

  apply(order, items, parser, builder) {
    const [item] = items;
    if (items.some((each) => !each.id)) return 'Para cambiar tus eventos necesito que instales en el iPhone la versión nueva de Alfred.';
    if (items.length === 1) this.lastItem = { kind: item.kind, id: item.id };
    if (order.action === 'delete') return this.ask(builder.confirmDelete(items), { type: 'delete', items });
    if (order.action === 'complete') {
      if (item.kind !== 'task') return 'Solo puedo dar por hechos los recordatorios.';
      this.save(item, { isDone: true });
      return builder.completed(item) + this.arrival('cambio');
    }
    if (order.newTitle) return this.edit(item, { title: order.newTitle }, builder);
    const when = order.when || order.shift ? orders.newDateFor(parser, item, order) : null;
    if (when) return this.edit(item, when, builder);
    return this.ask(`¿Qué cambio en ${builder.full(item)}? Dime el día, la hora o, por ejemplo, «llámalo cena con Ana».`, { type: 'edit', item });
  }

  edit(item, change, builder) {
    if (item.kind === 'alarm' && change.date && !change.hasTime) return this.ask('¿A qué hora pongo la alarma?', { type: 'edit', item });
    const edited = { ...item, ...change };
    this.save(item, change);
    this.lastItem = { kind: item.kind, id: item.id };
    return builder.changed(edited) + (item.kind === 'alarm' ? '' : this.arrival('cambio'));
  }

  /** Guarda el cambio donde toca: lo pedido en un ordenador, en `reminders`; lo que nació en Apple, en `changes`. */
  save(item, change) {
    const { own, memory } = this.shared;
    const now = this.now();
    const next = { ...item, ...change };
    if (item.kind === 'alarm') {
      const alarm = memory.alarms.find((each) => each.id === item.id);
      own.setAlarm({ ...alarm, title: next.title, at: change.date ?? alarm.at, isOn: !change.isDeleted }, now);
    } else if (item.kind === 'event') {
      const length = item.end - item.date;
      const isAllDay = !next.hasTime;
      const end = isAllDay === !item.hasTime ? new Date(+next.date + length) : isAllDay ? addDays(next.date, 1) : new Date(+next.date + 36e5);
      own.setChange({ id: item.id, kind: 'event', title: next.title, start: next.date, end, isAllDay, isDeleted: change.isDeleted }, now);
    } else {
      const task = { id: item.id, title: next.title, due: next.date, hasTime: next.hasTime, isDone: change.isDone, isDeleted: change.isDeleted };
      if (memory.reminders.some((each) => each.id === item.id)) own.setReminder(task, now);
      else own.setChange({ ...task, kind: 'task' }, now);
    }
  }

  /** La respuesta a lo que Alfred acaba de preguntar. Devuelve null si se ha cambiado de tema. */
  answerTo(waiting, text, parser, builder) {
    const answer = orders.confirmation(text);
    const isStop = parser.parse(text).type === 'stop';
    if (answer === false) return waiting.type === 'delete' ? 'Vale, no borro nada.' : 'Vale, lo dejo como está.';
    if (isStop) return null;
    const command = parser.parse(text);
    // «Todos», pero no «borra todas las alarmas», que es otra petición.
    const many = ['which', 'delete'].includes(waiting.type) && waiting.items.length > 1
      && !(command.type === 'change' && command.kind && command.kind !== waiting.items[0].kind) && orders.selection(parser, text, waiting.items);
    if (!many && waiting.type !== 'which' && lessons.changesTopic(parser, text)
      && !(waiting.type === 'kind' && command.kind)) return null;
    switch (waiting.type) {
      case 'mail': {
        const address = chooseAddress(text, waiting.choices);
        if (!address) return null;
        this.mail.setPlace(address, waiting.query.place);
        return this.mail.answer(waiting.query);
      }
      case 'kind': {
        const kind = orders.kindIn(text);
        return kind && this.change({ ...waiting.order, kind }, parser, builder);
      }
      case 'delete':
        if (many && many.length < waiting.items.length) return this.apply({ action: 'delete' }, many, parser, builder);
        if (!answer && !many) return null;
        for (const item of waiting.items) this.save(item, { isDeleted: true });
        return builder.deleted(waiting.items) + (waiting.items[0].kind === 'alarm' ? '' : this.arrival('cambio'));
      case 'which': {
        if (many?.length && waiting.order.action === 'delete') return this.apply(waiting.order, many, parser, builder);
        if (many) return this.ask('Eso solo puedo hacerlo de uno en uno. ¿Cuál?', waiting);
        const found = orders.choose(parser, text, waiting.items);
        return found ? this.apply(waiting.order, [found], parser, builder) : null;
      }
      case 'edit': {
        const name = /^\s*(?:que se llame|ll[aá]mal[oa]|se llama|ponle)\s+(.+)$/iu.exec(text)?.[1].replace(/[.!]+$/, '');
        if (name) return this.edit(waiting.item, { title: name[0].toUpperCase() + name.slice(1) }, builder);
        const when = orders.newDateFor(parser, waiting.item, { when: text });
        return when ? this.edit(waiting.item, when, builder) : null;
      }
      case 'event': {
        if (!waiting.title) return this.createEvent({ ...waiting, title: capital(text.replace(/^\s*se llama\s+/i, '').replace(/[.!¡¿?]+/g, '').trim()) }, builder);
        const when = parser.reminderDate(text, null);
        return when ? this.createEvent({ ...waiting, start: when.date, hasTime: when.hasTime }, builder) : null;
      }
      default: {
        const at = parser.reminderDate(text, null) && orders.alarmTime(parser, orders.hourWords(parser, text), waiting.days.length > 0);
        return at ? this.createAlarm({ ...waiting, at }, builder) : null;
      }
    }
  }

  // MARK: Desde la notificación

  /** «Hecho», «En 10 minutos» o lo que se escriba: «mañana a las nueve». Devuelve lo que ha hecho. */
  answerNotice(id, answer) {
    const now = this.now();
    const item = this.items().find((each) => each.kind === 'task' && each.id === id);
    const builder = new ReplyBuilder(now);
    if (!item) return 'Ese recordatorio ya no está.';
    if (answer === 'done') {
      this.save(item, { isDone: true });
      return builder.completed(item);
    }
    if (typeof answer === 'number') return this.edit(item, { date: new Date(+now + answer * 6e4), hasTime: true }, builder);
    const parser = new CommandParser(now);
    const keys = orders.wordsOf(answer).map((word) => word.key);
    if (keys.some((key) => ['hecho', 'hecha', 'listo', 'lista', 'ya'].includes(key))) return this.answerNotice(id, 'done');
    if (['borralo', 'eliminalo', 'cancelalo'].includes(keys.join(' '))) {
      this.save(item, { isDeleted: true });
      return builder.deleted([item]);
    }
    const amount = orders.tailAmount(parser, parser.simplify(answer));
    const when = parser.reminderDate(answer, null);
    const date = when ? (when.hasTime ? when.date : parser.sensibleTime(when.date)) : amount && new Date(+now + amount.minutes * 6e4);
    return date ? this.edit(item, { date, hasTime: true }, builder) : null;
  }

  // MARK: Tareas y eventos

  tasks() { return pendingTasks(this.shared.memory); }

  events(builder, period, importantOnly) {
    const { memory } = this.shared;
    const known = knownEvents(memory);
    if (!memory.agenda && !known.length) return 'Aún no conozco tu calendario: abre Alfred en el iPhone o en el iPad con la memoria compartida activada.';
    const { start, end } = interval(period, this.now());
    // Un evento de varios días puede haber empezado antes.
    const events = known.filter((event) => event.start < end && (event.start >= start || event.end > start));
    return builder.events(events, period, importantOnly);
  }

  /** El ordenador solo sabe lo que el iPhone o el iPad dejaron escrito: si hace mucho, lo dice. */
  agendaNote(text) {
    const { agenda } = this.shared.memory;
    if (!agenda) return text;
    const hours = Math.floor((this.now() - agenda.readAt) / 36e5);
    if (hours < 12) return text;
    const days = Math.round(hours / 24);
    return `${text} Es lo que sabía ${agenda.device.name} hace ${days < 2 ? `${hours} horas` : `${days} días`}.`;
  }

  async weather(builder, command) {
    if (!command.city && !this.settings.city) {
      this.pendingWeather = command;
      return '¿En qué ciudad estás? La recordaré para la próxima vez.';
    }
    const place = command.city ? await this.online.city(command.city) : this.settings.city;
    return builder.weather(await this.online.forecast(place), command.period, place.name);
  }

  /** Si falla una parte (por ejemplo, sin conexión no hay clima), se cuenta el resto. */
  async summary(builder, period) {
    const parts = [this.events(builder, period, false), builder.tasks(this.tasks(), period)];
    if (period === 0 && this.settings.city) {
      parts.push(await this.weather(builder, { period, city: null }).catch((error) => error.message));
    }
    return this.agendaNote(parts.join(' '));
  }
}

module.exports = { Replies };
