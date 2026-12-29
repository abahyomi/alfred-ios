'use strict';
// Las muchas maneras de pedir un recordatorio. Equivale a ReminderPhrases.swift.
const { words: split, regex, startsWith } = require('./text');

const list = (text) => new Set(text.trim().split(/\s+/));
const verbs = list(`recuerdame recuerdamelo recordarme recuerda recuerdes recuerdas recordar recuerdeme recuerde
  acuerdame acuerdate acordarme avisame avisarme avisa avises avisas
  apunta apuntame apuntar apuntarme apuntes apuntas anota anotame anotar anotarme anotes
  anade anademe anadir agrega agregame agregar agendame agendar`);
const makers = list(`crea creame crear crees pon ponme poner ponerme pongas haz hazme hacer hacerme hagas
  anade anademe anadir agrega agregame agregar programa programame programar
  guarda guardame guardar apunta apuntame anota anotame quiero necesito dame`);
const nouns = list('recordatorio tarea aviso nota alarma alerta notificacion');
const sentences = ['que no se me olvide', 'no se me olvide', 'no se me puede olvidar', 'no me dejes olvidar',
  'no dejes que se me olvide', 'no dejes que olvide', 'no me quiero olvidar', 'no quiero olvidarme', 'no quiero olvidar',
  'que no olvide', 'que no me olvide', 'no me puedo olvidar', 'no puedo olvidarme', 'dame un toque', 'mandame un aviso',
  'mandame una notificacion', 'enviame una notificacion'].map((sentence) => sentence.split(' '));
/** Lo que puede ir antes de la petición sin cambiarla. */
const courtesies = list(`puedes podrias podras puede me te quiero quisiera queria necesito gustaria que por favor porfa porfavor
  oye mira vale bueno pues y tambien ademas a ver entonces hola pido si ok perfecto ahora alfred alfredo genial eh tienes acuerdo de`);

/** Separa la petición del recado. Devuelve null si la frase no pide un recordatorio. */
function errand(words, isDate) {
  const found = request(words.map((word) => word.key));
  if (!found) return obligation(words);

  // "Mañana a las cinco recuérdame...": la fecha también puede ir delante.
  const before = words.slice(0, found.start);
  while (before.length && courtesies.has(before[0].key)) before.shift();
  while (before.length && courtesies.has(before.at(-1).key)) before.pop();
  if (before.length && !isDate(before)) return null;

  const rest = words.slice(found.end);
  while (rest.length && ['porfa', 'gracias', 'vale', 'alfred', 'favor'].includes(rest.at(-1).key)) {
    if (rest.pop().key === 'favor' && rest.at(-1)?.key === 'por') rest.pop();
  }
  // "Recuérdame qué tengo hoy" y "recuérdame mis tareas" preguntan.
  const questions = list('qué cuál cuáles cuándo dónde cuánto cuántos cuántas quién cómo mis');
  if (rest.length && questions.has(rest[0].raw.toLowerCase())) return null;
  return [...rest, ...before];
}

/** Si lo pide con todas las letras: "recuérdame", y no "tengo que". */
const asks = (words) => request(simplify(words).map((word) => word.key)) !== null;

/** Dónde está la petición: "recuérdame", "crea un recordatorio", "que no se me olvide". */
function request(keys) {
  for (let start = 0; start < keys.length; start++) {
    const sentence = sentences.find((each) => startsWith(keys.slice(start), each));
    if (sentence) return { start, end: start + sentence.length };
    let end = start;
    if (makers.has(keys[start])) end++;
    const hasMaker = end > start;
    while (['un', 'una', 'otro', 'otra', 'nuevo', 'nueva'].includes(keys[end])) end++;
    if (nouns.has(keys[end]) && (hasMaker || ['nuevo', 'nueva', 'otro', 'otra'].includes(keys[start]))) return { start, end: end + 1 };
    if (verbs.has(keys[start])) {
      // "¿Recuerdas...?" solo es una petición si lleva "me".
      if (['recuerdas', 'avisas', 'recordar', 'recuerde'].includes(keys[start]) && !keys.slice(0, start).includes('me')) continue;
      return { start, end: start + 1 };
    }
  }
  return null;
}

/** "Tengo que llamar a Ana mañana" también es algo que recordar; "¿tengo que hacer algo mañana?" es una pregunta. */
function obligation(all) {
  let words = all;
  while (words.length && courtesies.has(words[0].key) && words[0].key !== 'que') words = words.slice(1);
  const keys = words.map((word) => word.key);
  if (!startsWith(keys, ['tengo', 'que']) && keys[0] !== 'debo' && !startsWith(keys, ['hay', 'que'])) return null;
  const rest = words.slice(keys[0] === 'debo' ? 1 : 2);
  if (rest.length < 2) return null;
  const verb = rest[0].key;
  if (verb === 'hacer' && ['algo', 'hoy', 'manana', 'el', 'esta'].includes(rest[1].key)) return null;
  return /(?:ar|er|ir|rse|rme|rle|rlo|rla)$/.test(verb) ? rest : null;
}

const rules = (() => {
  const units = ['un[oa]?', 'dos', 'tres', 'cuatro', 'cinco', 'seis', 'siete', 'ocho', 'nueve'];
  const rules = [];
  for (const [tens, value] of [['treinta', 3], ['cuarenta', 4], ['cincuenta', 5]]) {
    units.forEach((unit, index) => rules.push([`\\b${tens} y ${unit}\\b`, `${value}${index + 1}`]));
  }
  const days = 'lunes|martes|miércoles|jueves|viernes|sábado|domingo';
  const R = String.raw;
  return [...rules,
    [R`\brecuerda me\b|\brecuerdan me\b|\brecuerde me\b`, 'recuérdame'], [R`\bav[ií]sa me\b`, 'avísame'],
    [R`\bmedio d[ií]a\b`, 'mediodía'], [R`\bdel mediod[ií]a\b`, 'de la tarde'],
    [R`(\d) ?p\.? ?m\b\.?`, '$1 de la tarde'], [R`(\d) ?a\.? ?m\b\.?`, '$1 de la mañana'],
    [R`(\d) ?h(?:oras)?\b(?= )`, '$1 h'], [R`\ba las (\d{1,2}(?::\d{2})?) h\b`, 'a las $1'],
    [R`\b(en|de) (\d+) h\b`, '$1 $2 horas'], [R`(\d)min\b`, '$1 minutos'], [R`\bmin\b|\bminutitos?\b`, 'minutos'],
    [R`\b(?:a eso de|sobre|hacia|a partir de|para|antes de) (las|la una)\b(?= [\d\p{L}])`, 'a $1'],
    [R`\ba la (mañana|tarde|noche)\b`, 'por la $1'], [R`\bde (mañana|hoy) (?:en|por) la\b`, '$1 por la'],
    [R`\ba primera hora\b|\btempran(?:o|ito)\b|\bcuando me levante\b`, 'por la mañana'],
    [R`\ba última hora\b`, 'por la noche'], [R`\bhoy por la (tarde|noche)\b`, 'esta $1'],
    [R`\bmañana (tarde|noche)\b`, 'mañana por la $1'],
    [R`\btres cuartos de hora\b`, '45 minutos'], [R`\b(?:un )?cuarto de hora\b`, '15 minutos'],
    [R`\buna hora y media\b`, '90 minutos'], [R`\bhora y media\b`, '90 minutos'], [R`\bdos horas y media\b`, '150 minutos'],
    [R`\bun par de (minutos|horas|días)\b`, '2 $1'], [R`\bun momento\b|\bun momentito\b`, 'un ratito'],
    [`\\b(?:el )?próximo (${days})\\b`, 'el $1'], [`\\b(${days}) (?:que viene|próximo)\\b`, '$1'],
    [R`\b(?:la semana que viene|la próxima semana|dentro de una semana|en una semana)\b`, 'en 7 días'],
  ].map(([pattern, replacement]) => [regex(pattern, 'i'), replacement]);
})();

/** Deja las horas y los días en las pocas formas que entiende el resto. */
function simplify(words) {
  let text = ` ${words.map((word) => word.raw).join(' ')} `;
  for (const [pattern, replacement] of rules) text = text.replace(pattern, replacement);
  return split(text);
}

module.exports = { asks, errand, simplify };
