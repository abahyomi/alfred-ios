'use strict';
// Los avisos de los recordatorios, también con la ventana cerrada mientras Alfred siga junto al reloj.
const { pendingTasks } = require('./core/memory');

const EVERY = 10_000;
/** Si el ordenador estaba apagado, solo se avisa de lo que acaba de pasar: lo anterior ya sonó en el iPhone. */
const LATEST = 60 * 6e4;

/** Lo que toca avisar ahora y no se ha avisado ya. `known` es la lista de lo avisado. */
function due(memory, known, now) {
  return pendingTasks(memory)
    .filter((task) => task.hasTime && task.due && task.due <= now && now - task.due < LATEST)
    .map((task) => ({ title: task.title, key: `${task.title}|${+task.due}` }))
    .filter((notice, index, all) => !known.includes(notice.key) && all.findIndex((other) => other.key === notice.key) === index);
}

class Notices {
  constructor({ shared, settings, show }) {
    this.timer = setInterval(() => {
      const known = settings.get('noticed') ?? [];
      const notices = due(shared.memory, known, new Date());
      if (!notices.length) return;
      settings.set('noticed', [...known, ...notices.map((notice) => notice.key)].slice(-200));
      for (const notice of notices) show(notice.title);
    }, EVERY);
  }

  close() { clearInterval(this.timer); }
}

module.exports = { Notices, due };
