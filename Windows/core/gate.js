'use strict';

/** Deja pasar el sonido solo cuando alguien habla cerca, con un poco de lo anterior para no comerse el principio. */
class Gate {
  constructor(rate, { before = 0.6, after = 2.6 } = {}) {
    this.limits = { before: before * rate, after: after * rate };
    this.floor = 0.003;
    this.recent = [];
    this.quiet = Infinity;
    this.hasJustClosed = false;
  }

  pass(samples) {
    let power = 0;
    for (const sample of samples) power += sample * sample;
    const level = Math.sqrt(power / Math.max(1, samples.length));
    // El ruido de fondo se aprende deprisa si baja y despacio si sube.
    this.floor += (level - this.floor) * (level < this.floor ? 0.3 : 0.004);
    const wasOpen = this.quiet < this.limits.after;
    this.quiet = level > Math.max(0.0025, this.floor * 2.2) ? 0 : this.quiet + samples.length;
    const isOpen = this.quiet < this.limits.after;
    this.hasJustClosed = wasOpen && !isOpen;
    if (isOpen) {
      const chunks = [...this.recent, samples];
      this.recent = [];
      return chunks;
    }
    this.recent.push(samples);
    while (this.recent.reduce((total, chunk) => total + chunk.length, 0) > this.limits.before) this.recent.shift();
    return [];
  }
}

module.exports = { Gate };
