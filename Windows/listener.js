'use strict';
// Espera a oír «Alfred» o recoge directamente una pregunta, y termina sola tras un silencio. Equivale a SpeechListener.swift.
const { CommandParser } = require('./core/parser');
const { commandIn } = require('./core/wake');
const { correct } = require('./core/hearing');

class Listener {
  onName = () => {};
  onPartial = () => {};
  /** Lo que se ha preguntado; vacío si no se ha dicho nada. */
  onFinish = () => {};

  /** `send` habla con el motor de voz, que está en otro proceso. */
  constructor(send) {
    this.send = send;
    /** Descarta los avisos que lleguen tarde de una escucha anterior. */
    this.round = 0;
    this.mode = 'off';
  }

  /** 'name': atento solo al nombre. 'conversation': recoge lo que se diga. */
  start(mode) {
    clearTimeout(this.silence);
    this.mode = mode;
    this.isAwake = mode === 'conversation';
    this.isFinishing = false;
    this.text = '';
    this.send({ type: 'listen', mode, round: ++this.round });
  }

  cancel() { if (this.mode !== 'off') this.start('off'); }

  /** Da por terminada la frase: el motor entrega las últimas palabras que tenía a medias. */
  finish() {
    if (this.isFinishing || !this.isAwake) return;
    clearTimeout(this.silence);
    this.isFinishing = true;
    this.send({ type: 'flush', round: this.round });
  }

  heard({ round, text }) {
    if (round !== this.round || this.mode === 'off' || this.isFinishing) return;
    const newText = this.understood(text);
    if (newText === null) return;
    let hasChanged = newText !== this.text;
    if (!this.isAwake) {
      this.isAwake = true;
      hasChanged = true;
      this.send({ type: 'awake', round: this.round });
      this.onName();
    }
    if (!hasChanged) return;
    this.text = newText;
    this.onPartial(newText);
    clearTimeout(this.silence);
    // Tras "recuérdame que..." se espera más: la frase no ha terminado.
    this.silence = setTimeout(() => this.finish(), !newText || CommandParser.seemsUnfinished(newText) ? 3500 : 1600);
  }

  flushed({ round, text }) {
    if (round !== this.round || !this.isFinishing) return;
    const result = this.understood(text) ?? this.text;
    this.cancel();
    this.onFinish(result);
  }

  understood(text) {
    const heard = correct(text);
    return this.mode === 'name' ? commandIn(heard) : heard;
  }
}

module.exports = { Listener };
