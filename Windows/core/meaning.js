'use strict';
// Entiende frases libres con el modelo del ordenador: qué se le pregunta y qué se hace con lo que contesta.
// Equivale a Interpreter.swift y PlannedAction.swift, que usan el modelo de Apple.
const { normalize } = require('./text');

const MEANINGS = {
  reminder: 'quiere que se le recuerde, avise o apunte algo que tiene que hacer. También «tengo que…» y «avísame a las seis para…»',
  newEvent: 'cuenta que ha quedado con alguien o tiene una cita con fecha, o quiere apuntarla',
  alarm: 'quiere poner una alarma o que se le despierte, sin decir para qué tarea',
  alarms: 'pregunta qué alarmas o despertadores tiene puestos, o a qué hora suenan',
  tasks: 'pregunta por sus tareas, recados, deberes o lo que le falta por hacer',
  events: 'pregunta por sus citas, reuniones, planes con gente o su calendario',
  agenda: 'pregunta en general cómo tiene el día o la semana, o si está libre',
  weather: 'el tiempo que hace o hará donde vive, qué ropa ponerse o si llevar paraguas',
  mail: 'pregunta por su correo electrónico',
  whatsapp: 'pregunta por sus mensajes o su WhatsApp',
  time: 'pregunta la hora',
  date: 'pregunta qué fecha o qué día es hoy, a cuánto o a qué estamos',
  find: 'pregunta cuándo es una cosa concreta que tiene apuntada',
  change: 'cambia la fecha o la hora de algo apuntado, lo aplaza o lo adelanta',
  delete: 'quita, anula o desactiva algo apuntado o una alarma, o ya no va',
  complete: 'ya ha hecho una tarea',
  advice: 'pide consejo sobre su día: si le da tiempo a algo, si es buen día para algo, que se lo organicen',
  tellsFact: 'cuenta un dato suyo para que se recuerde siempre',
  knowledge: 'pregunta algo del mundo: qué es, por qué, cómo se hace, cuánto cuesta, quién ganó, o pide que le hablen de un tema',
  chat: 'charla, emociones, chistes, ideas, cuentas, traducir o escribir un texto',
  help: 'pregunta qué sabe hacer Alfred, para qué sirve o en qué puede ayudar',
  end: 'quiere terminar: que se calle, que descanse o que ya no hace falta',
  impossible: 'pide manejar luces, aparatos u otros programas, llamar por teléfono, comprar o mandar un mensaje',
};

const action = (intent, what = '', when = '', city = '') => ({ intent, what, when, city });
const EXAMPLES = [
  ['¿con quién he quedado el viernes?', action('events', '', 'el viernes')],
  ['¿se me pasa algo por hacer?', action('tasks')],
  ['¿cómo pinta el día?', action('agenda', '', 'hoy')],
  ['¿salgo con chaqueta?', action('weather')],
  ['tengo médico mañana a las once', action('newEvent', 'médico', 'mañana a las once')],
  ['que no se me pase llamar a Luis esta tarde', action('reminder', 'llamar a Luis', 'esta tarde')],
  ['pégame un grito a las ocho para apagar el horno', action('reminder', 'apagar el horno', 'a las ocho')],
  ['necesito estar en pie a las siete', action('alarm', '', 'a las siete')],
  ['¿cuándo me suena el despertador?', action('alarms')],
  ['al final no voy al dentista', action('delete', 'dentista')],
  ['lo del médico al final es a las seis', action('change', 'médico', 'a las seis')],
  ['ya he regado las plantas', action('complete', 'regar las plantas')],
  ['¿a qué hora era lo del médico?', action('find', 'médico')],
  ['¿me ha llegado algo al buzón?', action('mail')],
  ['¿me ha escrito alguien?', action('whatsapp')],
  ['¿por qué hay mareas?', action('knowledge', '¿por qué hay mareas?')],
  ['¿cómo quedó el Barcelona?', action('knowledge', '¿cómo quedó el Barcelona?')],
  ['¿me da tiempo a ir al gimnasio antes de la reunión?', action('advice')],
  ['¿mañana es buen día para ir a la playa?', action('advice')],
  ['mi hermana vive en Arucas', action('tellsFact', 'mi hermana vive en Arucas')],
  ['dime la hora y si hace frío en Teror', action('time'), action('weather', '', '', 'Teror')],
  ['estoy cansado', action('chat')],
  ['con esto ya tengo bastante', action('end')],
];

const RULES = 'Interpretas lo que una persona le dice en español a Alfred, su asistente de voz. No respondes: eliges qué quiere que haga. '
  + 'Guíate por el sentido y por la conversación anterior, no por las palabras exactas: cada persona llama a las cosas a su manera.\n'
  + 'Contesta en JSON con una acción; solo si pide varias cosas, una por cada una. Cada acción lleva:\n'
  + '- intent: una de las intenciones de abajo.\n'
  + '- what: el asunto, sin la fecha ni la hora. Para knowledge, la pregunta completa. Si no hace falta, vacío.\n'
  + '- when: la fecha y la hora con las palabras de la persona. Si no la dice, vacío.\n'
  + '- city: solo para weather, la ciudad que nombra.\n'
  + 'No inventes nada. Si se apoya en lo anterior, completa lo que falta con la conversación.\n\nIntenciones:\n'
  + Object.entries(MEANINGS).map(([name, meaning]) => `- ${name}: ${meaning}.`).join('\n');

const text = { type: 'string', maxLength: 120 };
const SCHEMA = { type: 'array', minItems: 1, maxItems: 3, items: {
  type: 'object', properties: { intent: { enum: Object.keys(MEANINGS) }, what: text, when: text, city: text },
} };

/** Lo que se le manda al modelo. Lo que cambia va al final, para que no tenga que volver a leer lo demás. */
function request(phrase, { context = '', facts = '' } = {}) {
  const parts = [facts && `Lo que sabes de la persona:\n${facts}`, context && `Conversación anterior:\n${context}`, `Frase: ${phrase}`];
  return {
    system: RULES, schema: SCHEMA, maxTokens: 260, prompt: parts.filter(Boolean).join('\n\n'),
    examples: EXAMPLES.map(([said, ...actions]) => [`Frase: ${said}`, JSON.stringify(actions)]),
  };
}

const wordsIn = (value) => value.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter(Boolean);
/** Admite alguna palabra distinta, como «comprar» en vez de «comprado». */
function isMostly(value, known) {
  const words = wordsIn(value).filter((word) => word.length > 2 || /\d/.test(word));
  return words.filter((word) => known.has(word) || (word.length > 4 && [...known].some((each) => each.startsWith(word.slice(0, 4))))).length * 2 >= words.length;
}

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
  // El modelo no puede inventarse de qué se habla: lo tiene que haber dicho alguien.
  const heard = new Set([...said, ...wordsIn(context)]);
  const planned = actions.filter(({ intent, what, when }) => {
    if (['change', 'delete', 'complete'].includes(intent)) return what && isMostly(what, heard) && isMostly(when, heard);
    if (['reminder', 'newEvent', 'alarm'].includes(intent)) return isMostly(when, heard) && isMostly(what, heard);
    return true;
  }).map((each) => sentence(['tasks', 'events', 'agenda', 'weather', 'mail'].includes(each.intent) && !isMostly(each.when, heard) ? { ...each, when: '' } : each)).filter(Boolean);
  if (planned.length) return { type: 'requests', sentences: [...new Set(planned)] };
  const [first] = actions;
  if (actions.some(({ intent }) => intent === 'advice')) return { type: 'advice' };
  switch (first?.intent) {
    case 'find': return first.what ? { type: 'find', text: first.what } : { type: 'question', text: phrase };
    case 'tellsFact': return first.what && wordsIn(first.what).every((word) => said.has(word)) ? { type: 'fact', text: first.what } : { type: 'chat' };
    case 'chat': return { type: 'chat' };
    case 'impossible': return { type: 'unable' };
    case 'knowledge': {
      // Lo que se busca sale del ordenador: solo puede llevar palabras de esta frase o de la búsqueda anterior, no de la agenda.
      const allowed = new Set([...said, ...wordsIn(`${search?.question ?? ''} ${search?.answer ?? ''}`)].map(normalize));
      const whole = wordsIn(first.what).map(normalize);
      return { type: 'question', text: whole.length > 1 && whole.every((word) => allowed.has(word)) ? first.what : phrase };
    }
    default: return { type: 'question', text: phrase };
  }
}

module.exports = { request, meaning, INTENTS: Object.keys(MEANINGS) };
