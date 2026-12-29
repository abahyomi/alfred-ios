'use strict';
// Une el oído, la voz y las respuestas. Equivale a Assistant.swift.
const { randomUUID } = require('node:crypto');
const { CommandParser } = require('./core/parser');
const { sentences } = require('./core/spoken');

const TIME_LIMIT = 20_000;

class Assistant {
  state = 'idle';
  partialText = '';
  isAwaitingName = false;
  isInConversation = false;
  /** Por qué no se puede escuchar. */
  notice = null;
  canListen = false;
  turn = 0;

  /** speaker: { say(sentence, isCurrent), stop() }. `onChange` pinta la pantalla. */
  constructor({ listener, speaker, replies, shared, listensForName, onChange, onCalled = () => {} }) {
    Object.assign(this, { listener, speaker, replies, shared, listensForName, onChange, onCalled });
    listener.onName = () => this.called();
    listener.onPartial = (text) => { this.partialText = text; this.onChange(); };
    listener.onFinish = (text) => this.heard(text);
  }

  // MARK: Lo que hace la persona

  /** El botón del micrófono y la cara: empieza a escuchar o detiene lo que esté en marcha. */
  toggleMicrophone() {
    if (this.state === 'listening' && this.partialText) this.listener.finish();
    else if (this.state === 'listening' || this.state === 'thinking') this.endConversation();
    else this.listenNow();
  }

  listenNow() {
    this.turn++;
    this.speaker.stop();
    if (!this.canListen) return this.rest();
    this.isInConversation = true;
    this.keepListening();
  }

  async send(text) {
    text = text.trim().slice(0, 2000);
    if (!text || this.state === 'thinking') return;
    const turn = ++this.turn;
    clearTimeout(this.timeLimit);
    this.stopListening();
    this.speaker.stop();
    this.remember('person', text);
    this.setState('thinking');
    const reply = await this.replies.reply(text);
    if (turn !== this.turn) return;
    if (reply.ends) this.isInConversation = false;
    await this.say(reply);
  }

  setListensForName(value) {
    this.listensForName = value;
    if (value) this.waitForName();
    else if (this.state === 'idle') this.stopListening();
    this.onChange();
  }

  /** El micrófono y el motor de voz están listos, o han dejado de estarlo. */
  setCanListen(value, notice = null) {
    this.canListen = value;
    this.notice = notice;
    if (value) this.waitForName();
    else if (this.state === 'listening') this.endConversation();
    else if (this.state === 'idle') this.stopListening();
    this.onChange();
  }

  // MARK: Cambios de estado

  setState(state) {
    this.state = state;
    this.onChange();
  }

  keepListening() {
    this.stopListening();
    this.listener.start('conversation');
    this.setState('listening');
  }

  endConversation() {
    this.turn++;
    this.isInConversation = false;
    this.speaker.stop();
    this.rest();
  }

  rest() {
    this.stopListening();
    this.setState('idle');
    this.waitForName();
  }

  waitForName() {
    if (!this.canListen || !this.listensForName || this.state !== 'idle' || this.isAwaitingName) return;
    this.listener.start('name');
    this.isAwaitingName = true;
    this.onChange();
  }

  called() {
    this.isAwaitingName = false;
    this.isInConversation = true;
    this.partialText = '';
    this.setState('listening');
    this.onCalled();
  }

  heard(text) {
    if (this.state !== 'listening') return;
    // Un "vale" suelto no pide nada: se sigue escuchando sin interrumpir.
    if (!text || (!this.replies.pendingReminder && new CommandParser().parse(text).type === 'acknowledgment')) this.keepListening();
    else this.send(text.slice(0, 1).toUpperCase() + text.slice(1));
  }

  stopListening() {
    this.listener.cancel();
    this.isAwaitingName = false;
    this.partialText = '';
  }

  remember(author, text, extra = {}) {
    this.shared.own.addMessage({ id: randomUUID(), author, text, at: new Date(), sources: extra.sources ?? [] });
    this.offersSearch = Boolean(extra.offersSearch);
  }

  async say(reply) {
    const turn = this.turn;
    this.stopListening();
    this.remember('assistant', reply.text, reply);
    this.setState('speaking');
    await this.speaker.say(sentences(reply.text), () => turn === this.turn);
    if (turn !== this.turn) return;
    if (this.isInConversation && this.canListen) this.keepListening();
    else this.rest();
    if (this.replies.pendingReminder) this.waitForTime();
  }

  /** Si la persona no contesta a qué hora quiere el aviso, Alfred la elige y se lo dice. */
  waitForTime() {
    clearTimeout(this.timeLimit);
    this.timeLimit = setTimeout(() => {
      if (this.partialText || !['idle', 'listening'].includes(this.state)) return;
      const text = this.replies.chooseTime();
      if (!text) return;
      this.turn++;
      this.say({ text });
    }, TIME_LIMIT);
  }
}

module.exports = { Assistant };
