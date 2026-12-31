'use strict';
// Aprende lo que la persona le enseña, lo encuentra cuando hace falta y lo olvida si se lo pide. Equivale a Teacher.swift.
const { randomUUID } = require('node:crypto');
const { CommandParser } = require('./core/parser');
const { confirmation } = require('./core/orders');
const lessons = require('./core/lessons');

const QUESTION_MINUTES = 2;

class Teacher {
  constructor({ shared, now }) {
    Object.assign(this, { shared, now });
    /** Lo que Alfred ha preguntado. */
    this.asked = null;
    /** Lo último que ha aprendido, para «olvida eso». */
    this.last = null;
  }

  get known() { return this.shared.memory.lessons; }

  get current() { return this.asked && this.now() - this.asked.at < QUESTION_MINUTES * 6e4 ? this.asked : null; }

  ask(text, question) {
    this.asked = { ...question, at: this.now() };
    return text;
  }

  /** La respuesta a lo que Alfred acaba de preguntar. Devuelve null si se ha cambiado de tema. */
  answer(text, parser) {
    const waiting = this.current;
    this.asked = null;
    if (!waiting) return null;
    const answer = confirmation(text);
    if (waiting.type === 'forget') {
      if (answer === null) return null;
      if (!answer) return 'Vale, no olvido nada.';
      for (const lesson of waiting.lessons) this.forget(lesson);
      return 'Olvidado.';
    }
    if (waiting.type === 'remember') {
      if (answer === null) return null;
      return answer ? this.learnOrder(waiting.trigger, waiting.action, parser) : 'Vale, solo por esta vez.';
    }
    if (answer === false || parser.parse(text).type === 'stop') return 'Vale, lo dejo como está.';
    // «Que me digas la hora» se entiende igual que dicho de una vez.
    const request = lessons.lessonRequest(parser, `cuando diga ${waiting.trigger}, ${text}`);
    return request?.type === 'order' && request.action ? this.learnOrder(waiting.trigger, request.action, parser) : null;
  }

  /** `before` es lo que la persona dijo justo antes, para «cuando diga eso». Devuelve null si la frase no habla de aprender. */
  reply(text, before, parser) {
    const request = lessons.lessonRequest(parser, text);
    switch (request?.type) {
      case 'fact': {
        const old = lessons.replacedBy(request.text, this.known);
        return this.remember({ ...old, kind: 'fact', trigger: '', text: request.text }, old);
      }
      case 'order': {
        const trigger = ['eso', 'esto'].includes(request.trigger.toLowerCase()) ? before : request.trigger;
        if (!trigger) return `No sé a qué frase te refieres. ${lessons.HOW_TO}`;
        if (!lessons.canBeTrigger(parser, trigger)) return `«${trigger}» no me sirve como orden, porque ya la uso para entenderte. Elige otra frase.`;
        if (!request.action) return this.ask(`¿Qué hago cuando digas «${trigger}»?`, { type: 'action', trigger });
        return this.learnOrder(trigger, request.action, parser);
      }
      case 'list': return lessons.listLessons(this.known);
      case 'howTo': return `Sí, puedo aprender. ${lessons.HOW_TO}`;
      case 'forgetAll': return this.known.length ? this.confirm(this.known) : lessons.listLessons([]);
      case 'forget': {
        const found = request.text ? lessons.matches(request.text, this.known) : this.known.filter(({ id }) => id === this.last);
        if (!found.length) return request.text ? 'No he aprendido nada sobre eso.' : 'Dime qué quieres que olvide.';
        return this.confirm(found);
      }
      default: return null;
    }
  }

  /** Tras corregirle, pregunta si lo recuerda. Devuelve null si no es algo que se pueda aprender. */
  offer(trigger, action, parser) {
    if (!lessons.canBeTrigger(parser, trigger) || lessons.correctionIn(trigger) || parser.parse(action).type === 'question'
      || lessons.problemWith(lessons.stepsOf(parser, action))) return null;
    return this.ask(`¿Quieres que lo recuerde para cuando digas «${trigger}»?`, { type: 'remember', trigger, action });
  }

  confirm(found) { return this.ask(lessons.confirmForget(found), { type: 'forget', lessons: found }); }

  learnOrder(trigger, action, parser) {
    const problem = lessons.problemWith(lessons.stepsOf(parser, action));
    if (problem) return problem;
    const old = this.known.find((lesson) => lesson.kind === 'order' && lessons.orderFor(trigger, [lesson]));
    return this.remember({ ...old, kind: 'order', trigger, text: action }, old);
  }

  remember(lesson, old) {
    this.last = lesson.id ?? randomUUID();
    this.shared.own.setLesson({ ...lesson, id: this.last }, this.now());
    return lessons.learned(lesson, old);
  }

  forget(lesson) { this.shared.own.setLesson({ ...lesson, isDeleted: true }, this.now()); }

  /** Los pasos de una orden aprendida, si es lo que se ha dicho. */
  steps(text) {
    const order = lessons.orderFor(text, this.known);
    return order && lessons.stepsOf(new CommandParser(this.now()), order.text);
  }
}

module.exports = { Teacher };
