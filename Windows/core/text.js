'use strict';
// Palabras y expresiones regulares en español. Equivale a la parte común de Core/ en Swift.

const normalize = (text) => text.toLowerCase().normalize('NFD').replace(/\p{M}/gu, '');

/** raw: tal como se dijo, para títulos y ciudades. key: en minúsculas y sin tildes, para comparar. */
function words(text) {
  return text.split(/\s+/)
    .map((piece) => piece.replace(/^[.,;:!¡?¿"“”()]+|[.,;:!¡?¿"“”()]+$/g, ''))
    .filter(Boolean)
    .map((raw) => ({ raw, key: normalize(raw) }));
}

const L = '[\\p{L}\\p{M}\\p{N}_]';
const BOUNDARY = `(?:(?<!${L})(?=${L})|(?<=${L})(?!${L}))`;

/** El \b de JavaScript no cuenta las letras con tilde como letras; este sí. */
const regex = (source, flags = '') => new RegExp(source.replaceAll('\\b', BOUNDARY), `gu${flags}`);

const startsWith = (keys, phrase) => phrase.length <= keys.length && phrase.every((key, index) => keys[index] === key);
const includesPhrase = (keys, phrase) => keys.some((_, index) => startsWith(keys.slice(index), phrase));

module.exports = { normalize, words, regex, startsWith, includesPhrase };
