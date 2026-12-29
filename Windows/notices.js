'use strict';
// Los avisos de los recordatorios y las alarmas, también con la ventana cerrada mientras Alfred siga junto al reloj.
const { randomUUID } = require('node:crypto');
const { pendingTasks, nextRing } = require('./core/memory');

const EVERY = 5_000;
/** Si el ordenador estaba apagado, solo se avisa de lo que acaba de pasar: lo anterior ya sonó en el iPhone. */
const LATEST = 60 * 6e4;
/** Una alarma que llega más tarde que esto ya no suena: se cuenta que no pudo sonar. */
const LATEST_ALARM = 10 * 6e4;
const LONGEST_RING = 10 * 6e4;

/** Lo que toca avisar ahora y no se ha avisado ya. `known` es la lista de lo avisado. */
function due(memory, known, now) {
  return pendingTasks(memory)
    .filter((task) => task.hasTime && task.due && task.due <= now && now - task.due < LATEST)
    .map((task) => ({ id: task.id, title: task.title, key: `${task.title}|${+task.due}` }))
    .filter((notice, index, all) => !known.includes(notice.key) && all.findIndex((other) => other.key === notice.key) === index);
}

/** Las alarmas de este ordenador que tocan ahora: { alarm, key, isLate }. */
function rings(memory, device, known, now) {
  return memory.alarms.filter((alarm) => alarm.device === device).flatMap((alarm) => {
    const since = new Date(now - LATEST_ALARM);
    const at = alarm.days.length ? nextRing(alarm, new Date(Math.max(since, alarm.changedAt))) : alarm.at;
    if (!at || at > now) return [];
    const key = `${alarm.id}|${+at}`;
    return known.includes(key) ? [] : [{ alarm, at, key, isLate: at <= since }];
  });
}

class Notices {
  /** remind({ id, title }), ring({ title, at }) y missed({ title, at }) enseñan cada cosa; `silent()` la quita. */
  constructor({ shared, settings, remind, ring, missed, silent, now = () => new Date() }) {
    Object.assign(this, { shared, settings, remind, ring, missed, silent, now });
    /** La alarma que está sonando. */
    this.ringing = null;
    this.timer = setInterval(() => this.check(), EVERY);
  }

  check() {
    const now = this.now();
    const { memory, own } = this.shared;
    const known = this.settings.get('noticed') ?? [];
    const notices = due(memory, known, now);
    const alarms = rings(memory, own.data.device.id, known, now);
    if (this.ringing && now - this.ringing.since > LONGEST_RING) this.stop();
    if (!notices.length && !alarms.length) return;
    this.settings.set('noticed', [...known, ...[...notices, ...alarms].map((each) => each.key)].slice(-200));
    for (const notice of notices) this.remind(notice);
    for (const { alarm, at, isLate } of alarms) {
      if (!alarm.days.length) own.setAlarm({ ...alarm, isOn: false }, now);
      if (isLate) {
        this.missed({ title: alarm.title, at });
        continue;
      }
      this.ringing = { title: alarm.title, at, since: now };
      this.ring(this.ringing);
    }
  }

  stop() {
    if (!this.ringing) return;
    this.ringing = null;
    this.silent();
  }

  snooze(minutes) {
    if (!this.ringing) return;
    const now = this.now();
    this.shared.own.setAlarm({ id: randomUUID(), title: this.ringing.title, at: new Date(+now + minutes * 6e4), days: [] }, now);
    this.stop();
  }

  close() { clearInterval(this.timer); }
}

module.exports = { Notices, due, rings };
