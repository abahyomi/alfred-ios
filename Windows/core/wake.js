'use strict';
// Busca el nombre del asistente en lo que se va oyendo. Equivale a WakeWord.swift.
const { words: split } = require('./text');
const { isGreeting } = require('./parser');

const names = new Set(['alfred', 'alfredo', 'alfre', 'alfret']);
const salutations = ['buenos dias', 'buenas tardes', 'buenas noches'];
const raw = (words) => words.map((word) => word.raw).join(' ');

/** Lo dicho después del nombre, o null si no se ha dicho. */
function commandIn(transcript) {
  const words = split(transcript);
  for (let index = 0; index < words.length; index++) {
    const isSplit = words[index].key === 'al' && words[index + 1]?.key === 'fred';
    if (!isSplit && !names.has(words[index].key)) continue;
    // "¿Cómo estás, Alfred?" lo dice todo antes del nombre.
    return raw(words.slice(index + (isSplit ? 2 : 1))) || greetingBefore(words, index);
  }
  // "Buenos días" también le llama, aunque no se diga el nombre.
  const start = words.findIndex((word, index) => salutations.includes(`${word.key} ${words[index + 1]?.key}`));
  return start < 0 ? null : raw(words.slice(start));
}

function greetingBefore(words, end) {
  for (let start = Math.max(0, end - 6); start < end; start++) {
    const phrase = words.slice(start, end);
    if (isGreeting(phrase.map((word) => word.key))) return raw(phrase);
  }
  return '';
}

module.exports = { commandIn };
