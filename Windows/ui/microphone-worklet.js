'use strict';
// Junta el sonido del micrófono en trozos de 100 ms.
registerProcessor('microphone', class extends AudioWorkletProcessor {
  buffer = new Float32Array(1600);
  length = 0;
  process([[channel]]) {
    for (const sample of channel ?? []) {
      this.buffer[this.length++] = sample;
      if (this.length < this.buffer.length) continue;
      this.port.postMessage(this.buffer.slice());
      this.length = 0;
    }
    return true;
  }
});
