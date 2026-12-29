'use strict';
// Decide qué contestar a cada frase con la memoria compartida, el clima e internet. Equivale a las respuestas de Assistant.swift.
const { randomUUID } = require('node:crypto');
const { CommandParser } = require('./core/parser');
const { ReplyBuilder, HELP } = require('./core/reply');
const { interval } = require('./core/dates');
const { pendingTasks } = require('./core/memory');
const { AssistantError } = require('./online');

const FRESH_MINUTES = 30;

class Replies {
  /** settings: { city, exaKey } con lectura y escritura. */
  constructor({ shared, online, mail, settings, now = () => new Date() }) {
    Object.assign(this, { shared, online, mail, settings, now });
    /** El recordatorio al que le falta la hora. */
    this.pendingReminder = null;
    /** Un «recuérdame» al que le falta el qué. */
    this.unfinishedRequest = null;
    /** Lo que se preguntó del clima, a falta de saber la ciudad. */
    this.pendingWeather = null;
    this.lastCommand = null;
    this.lastSearch = null;
    this.contextAt = 0;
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

    if (this.pendingReminder) {
      const pending = this.pendingReminder;
      this.pendingReminder = null;
      const when = parser.reminderDate(question, pending.due);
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

    let command = parser.parseAfter(question, this.lastCommand);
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
    this.lastCommand = command;

    switch (command.type) {
      case 'tasks': return { text: this.agendaNote(builder.tasks(this.tasks(), command.period)) };
      case 'events': return { text: this.agendaNote(this.events(builder, command.period, command.importantOnly)) };
      case 'weather': return { text: await this.weather(builder, command) };
      case 'summary': return { text: await this.summary(builder, command.period) };
      case 'chats': return { text: 'Los WhatsApp solo me llegan en el iPhone. Pregúntamelo allí.' };
      case 'mail': return { text: await this.mail.answer(command) };
      case 'createReminder': return { text: this.create(command, question) };
      case 'time': return { text: builder.currentTime() };
      case 'date': return { text: builder.currentDate() };
      case 'greeting': return { text: ReplyBuilder.greeting(question) };
      case 'help': return { text: HELP };
      case 'acknowledgment': return { text: 'Dime, ¿qué más necesitas?' };
      case 'stop': case 'thanks': return { text: ReplyBuilder.farewell(question), ends: true };
      default: {
        const found = await this.online.answer(command.text, this.settings.exaKey, this.lastSearch);
        this.lastSearch = { question: command.text, answer: found.text };
        return found;
      }
    }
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

  // MARK: Tareas y eventos

  tasks() { return pendingTasks(this.shared.memory); }

  events(builder, period, importantOnly) {
    const { agenda } = this.shared.memory;
    if (!agenda) return 'Aún no conozco tu calendario: abre Alfred en el iPhone o en el iPad con la memoria compartida activada.';
    const { start, end } = interval(period, this.now());
    // Un evento de varios días puede haber empezado antes.
    const events = agenda.events.filter((event) => event.start < end && (event.start >= start || event.end > start));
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
