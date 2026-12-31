'use strict';
// Entiende frases libres con el modelo del ordenador: qué se le pregunta y qué se hace con lo que contesta.
// Equivale a Interpreter.swift y PlannedAction.swift, que usan el modelo de Apple.
const { normalize } = require('./text');

// Las instrucciones son las mismas que en el iPhone 14: la app las lee de este archivo.
const { rules, intents, examples } = require('./meaning.json');

const RULES = `${rules.join('\n')}\n\nIntenciones:\n${Object.entries(intents).map(([name, meaning]) => `- ${name}: ${meaning}.`).join('\n')}`;
const EXAMPLES = examples.map(({ said, actions }) => [`Frase: ${said}`, JSON.stringify(actions.map((each) => ({ intent: '', what: '', when: '', city: '', ...each })))]);

const text = { type: 'string', maxLength: 120 };
const SCHEMA = { type: 'array', minItems: 1, maxItems: 3, items: {
  type: 'object', properties: { intent: { enum: Object.keys(intents) }, what: text, when: text, city: text },
} };

/** Lo que se le manda al modelo. Lo que cambia va al final, para que no tenga que volver a leer lo demás. */
function request(phrase, { context = '', facts = '' } = {}) {
  const parts = [facts && `Lo que sabes de la persona:\n${facts}`, context && `Conversación anterior, ya atendida:\n${context}`, `Frase: ${phrase}`];
  return {
    system: RULES, schema: SCHEMA, maxTokens: 260, prompt: parts.filter(Boolean).join('\n\n'),
    examples: EXAMPLES,
  };
}

const wordsIn = (value) => value.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter(Boolean);
/** Admite alguna palabra distinta, como «comprar» en vez de «comprado». */
function isMostly(value, known) {
  const words = wordsIn(value).filter((word) => word.length > 2 || /\d/.test(word));
  return words.filter((word) => known.has(word) || (word.length > 4 && [...known].some((each) => each.startsWith(word.slice(0, 4))))).length * 2 >= words.length;
}

const fillers = new Set('no ya al final a es que pues mejor tampoco entonces lo de vaya uf oye va voy eso esa ese quita borra anula cancela cambia'.split(' '));
/** Cuando el modelo sabe qué hacer pero no con qué, el asunto está en la frase: de «al final no ceno con Ana» queda «ceno con Ana». */
const subject = (phrase) => phrase.split(/\s+/).filter((word) => !fillers.has(normalize(word).replace(/[^\p{L}\p{N}]/gu, ''))).join(' ');

// Lo que se dice de hoy o de esta semana no es un dato para siempre.
const passing = ['hoy', 'ayer', 'anoche', 'ahora', 'semana', 'mes'];

const waking = /^(alarma|despert|despiert|levant|levánt|madrug)/;

const abilities = new Set(['puedes', 'podrias', 'podras', 'sabes', 'sabrias', 'eres']);
const noting = /^(recor|recuer|record|apunt|anot|avis|acord|acuerd|agend|guard|pon|cre|anad|program|despert|despiert)/;

/** Una acción elegida por el modelo, dicha con una frase que CommandParser entiende. Null si no es algo que hacer. */
function sentence({ intent, what, when, city }) {
  const said = {
    reminder: `recuérdame ${what} ${when}`, newEvent: `ponme una cita ${what} ${when}`, alarm: `pon una alarma ${when}`, alarms: 'qué alarmas tengo',
    tasks: `mis tareas ${when}`, events: `mis eventos ${when}`, agenda: `mi agenda resumen ${when}`, weather: `qué tiempo hace ${when}${city ? ` en ${city}` : ''}`,
    mail: `tengo correos importantes ${when}`, whatsapp: 'mis mensajes de WhatsApp', time: 'qué hora es', date: 'qué día es hoy', help: 'qué puedes hacer', end: 'para',
    delete: `borra ${what}`, complete: `marca ${what} como hecho`,
    change: `cambia ${what} ${['a', 'al', 'para'].includes(when.split(' ')[0].toLowerCase()) ? '' : 'a'} ${when}`,
  }[intent];
  return said ? said.split(/\s+/).filter(Boolean).join(' ') : null;
}

/** { type: 'requests', sentences } | { type: 'fact' | 'question' | 'find', text } | { type: 'chat' | 'advice' | 'unable' } */
function meaning(actions, phrase, { context = '', search = null } = {}) {
  const said = new Set(wordsIn(phrase));
  // «Al final no ceno con Ana» a veces le parece un cambio, pero sin fecha nueva y con un «no» es que se cancela.
  if (['no', 'tampoco'].some((word) => said.has(word))) actions = actions.map((each) => (each.intent === 'change' && !each.when ? { ...each, intent: 'delete' } : each));
  // El modelo no puede inventarse de qué se habla: lo tiene que haber dicho alguien.
  const heard = new Set([...said, ...wordsIn(context)]);
  actions = actions.map((each) => (['change', 'delete', 'complete'].includes(each.intent) && !(each.what && isMostly(each.what, heard)) ? { ...each, what: subject(phrase) } : each));
  // Una alarma no dice para qué es: si hay algo que hacer, es un recordatorio y así no se pierde el asunto.
  const isWaking = [...said].some((word) => waking.test(word));
  actions = actions.map((each) => (each.intent === 'alarm' && !isWaking && each.what && isMostly(each.what, said) ? { ...each, intent: 'reminder' } : each));
  // Preguntarle si sabe hacer algo no es pedir que lo recuerde.
  const asksAbility = [...said].map(normalize).some((word) => abilities.has(word)) && ![...said].some((word) => noting.test(normalize(word)));
  // Si se cambia de tema, a veces repite lo último de lo que se habló.
  const isRepeated = ({ what }) => said.size > 4 && !wordsIn(what).some((word) => word.length > 2 && isMostly(word, said));
  const planned = actions.filter(({ intent, what, when }) => {
    if (['reminder', 'newEvent', 'alarm'].includes(intent) && !(when && isMostly(when, said)) && (asksAbility || isRepeated({ what }))) return false;
    if (['change', 'delete', 'complete'].includes(intent)) return what && isMostly(when, heard);
    if (['reminder', 'newEvent'].includes(intent)) return isMostly(what, heard);
    if (intent === 'alarm') return isMostly(when, heard);
    return true;
  }).map((each) => sentence(['reminder', 'newEvent', 'tasks', 'events', 'agenda', 'weather', 'mail'].includes(each.intent) && !isMostly(each.when, heard) ? { ...each, when: '' } : each)).filter(Boolean);
  if (planned.length) return { type: 'requests', sentences: [...new Set(planned)] };
  const [first] = actions;
  if (actions.some(({ intent }) => intent === 'advice')) return { type: 'advice' };
  switch (first?.intent) {
    case 'find': return first.what ? { type: 'find', text: first.what } : { type: 'question', text: phrase };
    case 'tellsFact': return !passing.some((word) => said.has(word)) && first.what && wordsIn(first.what).every((word) => said.has(word)) ? { type: 'fact', text: first.what } : { type: 'chat' };
    case 'chat': return { type: 'chat' };
    case 'impossible': return { type: 'unable' };
    case 'knowledge': {
      // Lo que se busca sale del ordenador: solo puede llevar palabras de esta frase o de la búsqueda anterior, no de la agenda.
      const allowed = new Set([...said, ...wordsIn(`${search?.question ?? ''} ${search?.answer ?? ''}`)].map(normalize));
      const whole = wordsIn(first.what).map(normalize);
      return { type: 'question', text: whole.length > 1 && whole.every((word) => allowed.has(word)) ? first.what : phrase };
    }
    // Quería hacer algo con su agenda y no está claro qué: eso no se busca en internet.
    default: return first ? { type: 'chat' } : { type: 'question', text: phrase };
  }
}

module.exports = { request, meaning, INTENTS: Object.keys(intents) };
