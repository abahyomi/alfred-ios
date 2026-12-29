'use strict';
// El oído y la voz de Alfred, en un proceso aparte para que la pantalla no se detenga. Todo ocurre en el ordenador, sin internet.
const path = require('node:path');
const sherpa = require('sherpa-onnx-node');
const { spanish } = require('./core/phonemes');
const { soften, mouthTrack } = require('./core/voice');
const { Gate } = require('./core/gate');

const RATE = 16000;
const models = process.argv[2];
const file = (...parts) => path.join(models, ...parts);
const port = process.parentPort;
const send = (message) => port.postMessage(message);

const recognizer = new sherpa.OnlineRecognizer({
  featConfig: { sampleRate: RATE, featureDim: 80 },
  modelConfig: {
    transducer: { encoder: file('oido', 'encoder.onnx'), decoder: file('oido', 'decoder.onnx'), joiner: file('oido', 'joiner.onnx') },
    tokens: file('oido', 'tokens.txt'), numThreads: 1, provider: 'cpu',
  },
  // Esperando el nombre, cada frase empieza de cero.
  enableEndpoint: true, rule1MinTrailingSilence: 2.4, rule2MinTrailingSilence: 1.4, rule3MinUtteranceLength: 20,
});
const voice = new sherpa.OfflineTts({
  model: { vits: { model: file('voz', 'voz.onnx'), tokens: file('voz', 'tokens.txt'), noiseScale: 0.5, noiseScaleW: 0.65, lengthScale: 1.15 }, numThreads: 2 },
});

let mode = 'off';
let round = 0;
let stream = null;
let gate = null;
let last = '';

function feed(samples) {
  stream.acceptWaveform({ samples, sampleRate: RATE });
  while (recognizer.isReady(stream)) recognizer.decode(stream);
}
const text = () => recognizer.getResult(stream).text.trim();

function restart() {
  stream = recognizer.createStream();
  last = '';
}

const handlers = {
  listen(message) {
    ({ mode, round } = message);
    gate = new Gate(RATE);
    if (mode === 'off') stream = null;
    else restart();
  },
  audio({ samples }) {
    if (!stream) return;
    // En silencio no se analiza nada: esperar el nombre casi no gasta batería.
    for (const chunk of gate.pass(samples)) feed(chunk);
    const heard = text();
    if (heard !== last) {
      last = heard;
      send({ type: 'heard', round, text: heard });
    }
    if (mode === 'name' && (gate.hasJustClosed || recognizer.isEndpoint(stream))) restart();
  },
  flush(message) {
    if (!stream || message.round !== round) return;
    feed(new Float32Array(RATE * 1.2));
    send({ type: 'flushed', round, text: text() });
  },
  /** El nombre ya se ha oído: a partir de aquí la frase no se corta. */
  awake(message) { if (message.round === round) mode = 'conversation'; },
  async speak({ id, sentence }) {
    const codes = Array.from(spanish(sentence), (character) => character.codePointAt(0));
    if (!codes.length) return send({ type: 'spoken', id, samples: null });
    const audio = await voice.generateAsync({
      text: sentence, enableExternalBuffer: false, generationConfig: { silenceScale: 0.35, phonemeCodepoints: [codes] },
    });
    const samples = soften(audio.samples, audio.sampleRate);
    send({ type: 'spoken', id, samples, sampleRate: audio.sampleRate, mouth: mouthTrack(sentence, samples, audio.sampleRate) });
  },
};

port.on('message', ({ data }) => {
  Promise.resolve(handlers[data.type]?.(data)).catch((error) => {
    console.error(error);
    if (data.type === 'speak') send({ type: 'spoken', id: data.id, samples: null });
  });
});
send({ type: 'ready' });
