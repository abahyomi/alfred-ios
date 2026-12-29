'use strict';
// Prepara un texto para leerlo en voz alta: la voz de Alfred no sabe leer cifras ni símbolos. Equivale a SpokenText.swift.
const { regex } = require('./text');

const small = ['cero', 'uno', 'dos', 'tres', 'cuatro', 'cinco', 'seis', 'siete', 'ocho', 'nueve', 'diez', 'once', 'doce', 'trece', 'catorce',
  'quince', 'dieciséis', 'diecisiete', 'dieciocho', 'diecinueve', 'veinte', 'veintiuno', 'veintidós', 'veintitrés', 'veinticuatro',
  'veinticinco', 'veintiséis', 'veintisiete', 'veintiocho', 'veintinueve'];
const tens = ['', '', '', 'treinta', 'cuarenta', 'cincuenta', 'sesenta', 'setenta', 'ochenta', 'noventa'];
const hundreds = ['', 'ciento', 'doscientos', 'trescientos', 'cuatrocientos', 'quinientos', 'seiscientos', 'setecientos', 'ochocientos', 'novecientos'];
/** "veintiuno mil" se dice "veintiún mil". */
const short = (text) => text.replace(/veintiuno$/, 'veintiún').replace(/uno$/, 'un');

function spellNumber(value) {
  if (value < 30) return small[value];
  if (value < 100) return tens[Math.floor(value / 10)] + (value % 10 ? ` y ${small[value % 10]}` : '');
  if (value === 100) return 'cien';
  if (value < 1000) return hundreds[Math.floor(value / 100)] + (value % 100 ? ` ${spellNumber(value % 100)}` : '');
  const [size, one, many] = value < 1e6 ? [1000, 'mil', 'mil'] : [1e6, 'un millón', 'millones'];
  const amount = Math.floor(value / size);
  const rest = value % size;
  return (amount === 1 ? one : `${short(spellNumber(amount))} ${many}`) + (rest ? ` ${spellNumber(rest)}` : '');
}
const number = (digits) => (digits.length < 13 ? spellNumber(Number(digits)) : digits);

/** "veintiuno" pasa a "veintiún grados" o "veintiuna tareas". */
function agree(text, noun) {
  if (!text.endsWith('uno') || ['de', 'del', 'y', 'a', 'en', 'por', 'con', 'es', 'coma', 'que'].includes(noun.toLowerCase())) return text;
  return /as?$/.test(noun) ? `${text.slice(0, -1)}a` : short(text);
}

function clock(hour, minute) {
  const twelve = ((minute > 30 ? hour + 1 : hour) + 11) % 12 + 1;
  const minutes = minute === 0 ? '' : minute === 15 ? ' y cuarto' : minute === 30 ? ' y media' : minute === 45 ? ' menos cuarto'
    : minute > 30 ? ` menos ${spellNumber(60 - minute)}` : ` y ${spellNumber(minute)}`;
  const part = hour < 6 ? 'de la madrugada' : hour < 12 ? 'de la mañana' : hour === 12 ? 'del mediodía' : hour < 21 ? 'de la tarde' : 'de la noche';
  return `${twelve === 1 ? 'la una' : `las ${spellNumber(twelve)}`}${minutes} ${part}`;
}

function roman(text) {
  if (!/^X{0,3}(IX|IV|V?I{0,3})$/.test(text)) return text;
  const values = [...text].map((letter) => ({ X: 10, V: 5, I: 1 })[letter]);
  return String(values.reduce((total, value, index) => total + (value < values[index + 1] ? -value : value), 0));
}

const symbols = [['«', ''], ['»', ''], ['"', ''], ['“', ''], ['”', ''], ['*', ''], ['%', ' por ciento'], ['€', ' euros'], ['$', ' dólares'],
  ['°C', ' grados'], ['º', ' '], ['°', ' grados'], ['&', ' y '], [' km/h', ' kilómetros por hora'], ['(', ', '], [')', ',']];
const units = [['km', 'kilómetros'], ['kg', 'kilos'], ['cm', 'centímetros'], ['mm', 'milímetros'], ['m', 'metros']]
  .map(([unit, words]) => [regex(`(\\d) ?${unit}\\b`), words]);
const patterns = {
  clock: regex(String.raw`\b(?:(a )?las? )?(\d{1,2}):(\d{2})\b`),
  roman: regex(String.raw`\b(?:[IVX]{2,}|(?<=siglo )[IVX])\b`),
  thousands: regex(String.raw`\b\d{1,3}(?:\.\d{3})+\b`),
  decimals: regex(String.raw`\b(\d+)[.,](\d+)\b`),
  whole: regex(String.raw`\b(\d+)\b(?: (\p{L}+))?`),
};

function spell(original) {
  let text = original;
  for (const [symbol, words] of symbols) text = text.replaceAll(symbol, () => words);
  for (const [pattern, words] of units) text = text.replace(pattern, `$1 ${words}`);
  return text
    .replace(patterns.clock, (all, start = '', hour, minute) => (hour < 24 && minute < 60 ? start + clock(Number(hour), Number(minute)) : all))
    // Los siglos y los reyes: "siglo XVI", "Alfonso XII".
    .replace(patterns.roman, roman)
    // Miles con punto (1.250) y decimales con coma o punto (3,5).
    .replace(patterns.thousands, (all) => all.replaceAll('.', ''))
    .replace(patterns.decimals, (_, whole, part) =>
      `${number(whole)} coma ${part.startsWith('0') ? [...part].map(number).join(' ') : number(part)}`)
    .replace(/-(\d)/g, 'menos $1')
    .replace(patterns.whole, (_, digits, next) => (next ? `${agree(number(digits), next)} ${next}` : number(digits)))
    .replace(/\s+([,.;:])|\s{2,}/g, (_, mark) => mark ?? ' ')
    .trim();
}

/** Las frases que hay que decir, ya escritas con palabras. */
function sentences(text) {
  const result = [];
  const words = text.split(/\s+/).filter(Boolean);
  let current = [];
  words.forEach((word, index) => {
    current.push(word);
    // "Hecho." solo suena cortado: se une a la frase siguiente.
    if ((/[.!?…:;]$/.test(word) && current.length > 2) || current.length >= 40 || index === words.length - 1) {
      result.push(spell(current.join(' ')));
      current = [];
    }
  });
  return result.filter((sentence) => /\p{L}/u.test(sentence));
}

module.exports = { spell, sentences };
