'use strict';

/** Abre el micrófono y manda el sonido al motor de voz. Si se desconecta, vuelve a intentarlo. */
class Microphone {
  constructor({ onSamples, onStatus }) {
    Object.assign(this, { onSamples, onStatus });
    navigator.mediaDevices.addEventListener('devicechange', () => { if (!this.stream) this.open(); });
    this.open();
  }

  async open() {
    if (this.isOpening) return;
    this.isOpening = true;
    clearTimeout(this.retry);
    try {
      this.stream = await navigator.mediaDevices.getUserMedia({ audio: { channelCount: 1, echoCancellation: true, noiseSuppression: true, autoGainControl: true } });
      this.context = new AudioContext({ sampleRate: 16000 });
      await this.context.audioWorklet.addModule('microphone-worklet.js');
      const node = new AudioWorkletNode(this.context, 'microphone', { numberOfOutputs: 0 });
      node.port.onmessage = ({ data }) => this.onSamples(data);
      this.context.createMediaStreamSource(this.stream).connect(node);
      this.stream.getAudioTracks()[0].onended = () => this.lost('Se ha desconectado el micrófono.');
      this.onStatus({ isOpen: true });
    } catch (error) {
      this.lost(error.name === 'NotFoundError' ? 'No encuentro ningún micrófono. Conecta uno o escríbeme.'
        : error.name === 'NotAllowedError' ? 'Windows no me deja usar el micrófono. Actívalo en Configuración, Privacidad, Micrófono.'
          : 'No he podido abrir el micrófono. Cierra otras aplicaciones que lo usen.');
    } finally { this.isOpening = false; }
  }

  lost(problem) {
    this.stream?.getTracks().forEach((track) => track.stop());
    this.context?.close();
    this.stream = this.context = null;
    this.onStatus({ isOpen: false, problem });
    this.retry = setTimeout(() => this.open(), 10_000);
  }
}

/** Hace sonar las frases de Alfred y mueve la boca a la vez. */
class Player {
  context = new AudioContext();

  constructor({ onMouth, onEnd }) { Object.assign(this, { onMouth, onEnd }); }

  play({ id, samples, sampleRate, mouth }) {
    this.stop();
    const buffer = this.context.createBuffer(1, samples.length, sampleRate);
    buffer.copyToChannel(samples, 0);
    const source = this.context.createBufferSource();
    source.buffer = buffer;
    source.connect(this.context.destination);
    this.context.resume();
    const start = this.context.currentTime;
    this.timer = setInterval(() => this.onMouth(mouth[Math.floor((this.context.currentTime - start) / 0.04)] ?? 'closed'), 40);
    source.onended = () => {
      if (this.source !== source) return;
      this.stop();
      this.onEnd(id);
    };
    this.source = source;
    source.start();
  }

  stop() {
    clearInterval(this.timer);
    const { source } = this;
    this.source = null;
    source?.stop();
    this.onMouth('closed');
  }
}

/** El timbre de la alarma: dos notas que empiezan flojas y suben poco a poco. */
class Bell {
  isOn = false;

  set isRinging(value) {
    if (value === this.isOn) return;
    this.isOn = value;
    if (!value) {
      clearInterval(this.timer);
      this.context?.close();
      this.context = null;
      return;
    }
    this.context = new AudioContext();
    let round = 0;
    const ring = () => {
      const volume = Math.min(0.5, 0.12 + round++ * 0.04);
      [[0, 659], [0.22, 880], [0.44, 659], [0.66, 880]].forEach(([after, pitch]) => {
        const start = this.context.currentTime + after;
        const tone = new OscillatorNode(this.context, { type: 'triangle', frequency: pitch });
        const gain = new GainNode(this.context, { gain: 0 });
        gain.gain.setValueAtTime(0, start);
        gain.gain.linearRampToValueAtTime(volume, start + 0.02);
        gain.gain.exponentialRampToValueAtTime(0.001, start + 0.2);
        tone.connect(gain).connect(this.context.destination);
        tone.start(start);
        tone.stop(start + 0.21);
      });
    };
    ring();
    this.timer = setInterval(ring, 1600);
  }
}
