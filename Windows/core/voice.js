'use strict';
// El sonido de la voz y el movimiento de la boca. Equivale a VoiceTone.swift, SpeechClip.swift y MouthShape.swift.
const { normalize } = require('./text');

const LOUDNESS = 0.045;

/** Suaviza la voz de Alfred: más cálida, sin golpes de volumen y a un nivel tranquilo. */
function soften(samples, sampleRate) {
  const size = samples.length;
  if (!size || !(sampleRate > 0)) return samples;
  const output = new Float32Array(size);

  // Rebaja los agudos: deja un 40 % del sonido original y un 60 % sin lo que pasa de 2.500 Hz.
  const memory = Math.exp(-2 * Math.PI * 2500 / sampleRate);
  let low = 0;
  for (let i = 0; i < size; i++) {
    low = (1 - memory) * samples[i] + memory * low;
    output[i] = 0.4 * samples[i] + 0.6 * low;
  }

  // Acerca las sílabas fuertes a las flojas.
  const envelope = new Float32Array(size);
  let energy = 0;
  let strongest = 0;
  for (let i = 0; i < size; i++) {
    energy = 0.002 * output[i] * output[i] + 0.998 * energy;
    envelope[i] = Math.sqrt(energy) + 0.0001;
    strongest = Math.max(strongest, envelope[i]);
  }
  let peak = 0;
  for (let i = 0; i < size; i++) {
    output[i] *= (envelope[i] / strongest + 0.05) ** -0.3;
    peak = Math.max(peak, Math.abs(output[i]));
  }
  if (!peak) return output;

  let power = 0;
  for (let i = 0; i < size; i++) {
    output[i] = Math.tanh(output[i] / peak * 1.2);
    power += output[i] * output[i];
  }
  const gain = LOUDNESS / Math.sqrt(power / size);
  for (let i = 0; i < size; i++) output[i] *= gain;
  return output;
}

/** Las posturas por las que pasa la boca al decir una palabra: vocales sueltas. */
function shapes(word) {
  const result = [];
  let previous = '';
  for (const letter of normalize(word)) {
    if ('aeio'.includes(letter)) result.push(letter);
    else if (letter === 'y') result.push('i');
    // En "que" y "qui" la u no suena.
    else if (letter === 'u' && previous !== 'q') result.push('u');
    // Las cifras se leen con palabras: basta con que la boca se mueva.
    else if (/\p{N}/u.test(letter)) result.push('o', 'e');
    previous = letter;
  }
  return result;
}

const STEP = 0.04;

/** La postura de la boca en cada tramo de 40 ms: la vocal que toca o 'closed' en los silencios. */
function mouthTrack(text, samples, sampleRate) {
  const all = text.split(' ').flatMap(shapes);
  const size = Math.max(1, Math.floor(sampleRate * STEP));
  const levels = [];
  for (let start = 0; start < samples.length; start += size) {
    const window = samples.subarray(start, start + size);
    levels.push(Math.sqrt(window.reduce((total, sample) => total + sample * sample, 0) / window.length));
  }
  const loudest = Math.max(0.001, ...levels);
  return levels.map((level, index) => (level / loudest > 0.15 && all.length
    ? all[Math.min(Math.floor(index * size / samples.length * all.length), all.length - 1)] : 'closed'));
}

module.exports = { soften, shapes, mouthTrack, STEP };
