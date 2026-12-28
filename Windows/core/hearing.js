'use strict';
// Corrige lo que el reconocimiento de voz de Windows suele confundir, sobre todo el nombre de Alfred.
const { regex } = require('./text');

const R = String.raw;
const rules = [
  [R`\b(?:al|a|el) fred[ao]?\b`, 'Alfred'],
  [R`\b(?:afred|elfred|alfret|alfre|alfreds|arfred|olfred)[ao]?\b`, 'Alfred'],
  [R`^((?:oye|hola|eh|hey|buenas),? )?(?:fred[ao]?|al ser|el ser)\b`, '$1Alfred'],
  [R`\b(oye|hola|hey|buenos días|buenas tardes|buenas noches),? fred[ao]?\b`, '$1 Alfred'],
  [R`\btiempo hacen (las|los|el|la)\b`, 'tiempo hace en $1'],
  [R`^dales? gracias\b`, 'vale gracias'],
].map(([pattern, replacement]) => [regex(pattern, 'i'), replacement]);

const correct = (text) => rules.reduce((result, [pattern, replacement]) =>
  result.replace(pattern, (...match) => replacement.replace('$1', match[1] ?? '')), text.trim());

module.exports = { correct };
