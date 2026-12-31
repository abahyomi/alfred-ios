'use strict';
// Entiende lo que se le enseña a Alfred y lo encuentra después. Todo ocurre en el ordenador. Equivale a Lessons.swift.
const { normalize, regex } = require('./text');
const { simplify } = require('./reminder-phrases');
const { confirmation } = require('./orders');

const courtesies = ['oye', 'hola', 'alfred', 'alfredo', 'por favor', 'vale', 'bueno', 'pues', 'mira', 'y', 'ahora'];
const teaching = [
  'quiero que aprendas', 'quiero que sepas', 'quiero que memorices', 'tienes que aprender', 'tienes que saber', 'debes saber', 'para que lo sepas',
  'que sepas', 'ten en cuenta', 'aprendete', 'aprende', 'memoriza', 'te enseno',
];
/** También sirven para pedir recordatorios. */
const remembering = ['recuerda', 'acuerdate de', 'no olvides', 'no te olvides de'];
const conditions = ['cada vez que', 'siempre que', 'cuando', 'si'];
/** Lo que puede ir antes de «cuando diga…». */
const wishes = ['quiero que', 'me gustaria que', 'necesito que', 'a partir de ahora', 'que'];
const sayings = new Set(['diga', 'digo', 'pida', 'pido', 'pregunte', 'pregunto', 'mencione', 'oigas', 'escuches']);
const statives = new Set([
  'es', 'son', 'era', 'llama', 'llaman', 'llamo', 'vive', 'viven', 'vivo', 'gusta', 'gustan', 'encanta', 'encantan', 'trabaja', 'trabajo', 'tiene',
  'tienen', 'soy', 'nacio', 'naci', 'estudia', 'odio', 'prefiero', 'cumple', 'cumplo', 'significa', 'esta', 'estan',
]);
const anniversaries = new Set(['cumpleanos', 'cumple', 'aniversario', 'santo', 'nacio', 'naci']);
const imperatives = new Set([
  'di', 'dime', 'responde', 'respondeme', 'contesta', 'contestame', 'haz', 'hazme', 'pon', 'ponme', 'busca', 'buscame', 'recuerdame', 'avisame',
  'lee', 'leeme', 'dame', 'cuentame', 'crea', 'creame', 'apunta', 'apuntame', 'anade', 'ensename', 'abre', 'enciende', 'apaga', 'manda', 'llama',
  'borra', 'cancela', 'cambia', 'quita', 'elimina', 'reproduce', 'cierra', 'envia', 'escribe', 've', 'mira', 'mirame', 'revisa', 'comprueba', 'consulta',
]);
/** Las otras formas de mandar, con y sin «me»: «quiero que me digas», «tú me dices». */
const forms = new Map([
  ['digas dices', 'di', 'dime'],
  ['respondas respondes', 'responde', 'respóndeme'],
  ['contestes contestas', 'contesta', 'contéstame'],
  ['hagas haces', 'haz', 'hazme'],
  ['pongas pones', 'pon', 'ponme'],
  ['busques buscas', 'busca', 'búscame'],
  ['leas lees', 'lee', 'léeme'],
  ['recuerdes recuerdas', 'recuérdame', 'recuérdame'],
  ['avises avisas', 'avísame', 'avísame'],
  ['cuentes cuentas', 'cuéntame', 'cuéntame'],
  ['des das', 'dame', 'dame'],
  ['crees creas', 'crea', 'créame'],
  ['apuntes apuntas', 'apunta', 'apúntame'],
  ['abras abres', 'abre', 'ábreme'],
  ['borres borras', 'borra', 'borra'],
  ['enciendas enciendes', 'enciende', 'enciende'],
  ['apagues apagas', 'apaga', 'apaga'],
  // «Valla» es como se escribe muchas veces.
  ['vayas vaya valla vallas', 've', 've'],
  ['mires mire veas vea', 'mira', 'mira'],
  ['revises revise', 'revisa', 'revisa'],
  ['compruebes compruebe', 'comprueba', 'comprueba'],
  ['consultes consulte', 'consulta', 'consulta'],
].flatMap(([keys, plain, mine]) => keys.split(' ').map((key) => [key, { plain, mine }])));
/** Estas mandan aunque no lleven «quiero que»: «cuando diga X, vayas a mi correo». */
const going = new Set('vayas vaya valla vallas mires mire revises revise compruebes consultes'.split(' '));
const duties = ['entonces', 'tu', 'quiero que', 'tienes que', 'debes', 'has de'];
/** Con esto se le pregunta a Alfred si sabe hacer algo. */
const able = new Set(['puedes', 'podrias', 'podras', 'sabes', 'sabrias', 'capaz', 'capacidad', 'vas']);
const asking = new Set(['que', 'quien', 'quienes', 'como', 'cual', 'cuales', 'cuando', 'donde', 'cuanto', 'cuantos', 'cuanta', 'cuantas']);
const empty = new Set([
  'que', 'cual', 'cuales', 'quien', 'quienes', 'como', 'cuando', 'donde', 'cuanto', 'cuantos', 'cuantas', 'es', 'son', 'era', 'esta', 'estan', 'de',
  'del', 'la', 'el', 'los', 'las', 'un', 'una', 'mi', 'mis', 'me', 'se', 'te', 'lo', 'a', 'al', 'en', 'por', 'para', 'y', 'tu', 'tus', 'su', 'yo',
  'mia', 'mio', 'tiene', 'tienen', 'sabes', 'dime', 'recuerdas', 'alfred', 'alfredo', 'oye', 'favor', 'con', 'tengo',
]);
const mirrored = new Map([
  ['mi', 'tu'], ['mis', 'tus'], ['me', 'te'], ['soy', 'eres'], ['vivo', 'vives'], ['tengo', 'tienes'], ['llamo', 'llamas'], ['yo', 'tú'],
  ['estoy', 'estás'], ['odio', 'odias'], ['prefiero', 'prefieres'], ['quiero', 'quieres'], ['necesito', 'necesitas'], ['puedo', 'puedes'],
  ['voy', 'vas'], ['nací', 'naciste'], ['naci', 'naciste'], ['conmigo', 'contigo'], ['mí', 'ti'], ['mío', 'tuyo'], ['mía', 'tuya'],
  ['cumplo', 'cumples'], ['estudio', 'estudias'], ['trabajo', 'trabajas'], ['tu', 'mi'], ['tus', 'mis'], ['te', 'me'], ['eres', 'soy'],
  ['contigo', 'conmigo'],
]);
const nounsToo = new Set(['trabajo', 'estudio', 'odio']);

// MARK: Palabras

/** pauses: si detrás había una coma o dos puntos. */
const toPieces = (text) => text.split(/\s+/).map((part) => {
  const raw = part.replace(/^[.,;:!¡?¿"“”()«»]+|[.,;:!¡?¿"“”()«»]+$/g, '');
  return { raw, key: normalize(raw), pauses: /[,;:]$/.test(part) };
}).filter(({ raw }) => raw);
const join = (pieces) => pieces.map(({ raw, pauses }) => raw + (pauses ? ', ' : ' ')).join('').replace(/^[, ]+|[, ]+$/g, '');
const keysOf = (pieces) => pieces.map(({ key }) => key);
const starts = (keys, phrase) => ` ${keys.join(' ')} `.startsWith(` ${phrase} `);
const has = (keys, phrase) => ` ${keys.join(' ')} `.includes(` ${phrase} `);
const capital = (text) => text.slice(0, 1).toUpperCase() + text.slice(1);
const lower = (text) => text.slice(0, 1).toLowerCase() + text.slice(1);

/** Quita del principio la primera de las frases que encuentre. */
function drop(phrases, pieces) {
  const phrase = phrases.find((each) => starts(keysOf(pieces), each));
  if (phrase) pieces.splice(0, phrase.split(' ').length);
  return Boolean(phrase);
}

function dropLast(endings, pieces, least = 0) {
  while (pieces.length > least && endings.includes(pieces.at(-1).key)) {
    const { key } = pieces.pop();
    if (key === 'favor' && pieces.at(-1)?.key === 'por') pieces.pop();
  }
}

// MARK: Entender lo que enseña

/** Devuelve { type: 'fact' | 'order' | 'list' | 'forget' | 'forgetAll' | 'howTo', … } o null si no habla de aprender. */
function lessonRequest(parser, text) {
  const pieces = toPieces(text);
  while (pieces.length > 1 && drop(courtesies, pieces));
  dropLast(['alfred', 'alfredo', 'gracias', 'favor', 'vale'], pieces, 1);
  const keys = keysOf(pieces);
  if (!keys.length) return null;

  if (keys.length < 9 && ['has aprendido', 'te he ensenado', 'sabes de mi', 'sabes sobre mi', 'recuerdas de mi'].some((each) => has(keys, each))
    && (['que', 'cuantas', 'dime', 'cuentame', 'ensename', 'lo'].includes(keys[0]) || starts(keys, 'todo lo'))) return { type: 'list' };
  if (keys.length < 8 && keys.includes('ensenarte') && ['puedo', 'como', 'podria', 'quiero'].includes(keys[0])) return { type: 'howTo' };
  // «¿Puedes aprender cosas nuevas?» pregunta por él; «¿puedes aprender que…?» ya le enseña algo.
  const learn = keys.findIndex((key) => key === 'aprender' || key === 'aprendes');
  if (learn >= 0 && keys.length < 16 && !['recuerdame', 'avisame', 'apunta', 'apuntame'].includes(keys[0])
    && (keys[learn] === 'aprendes' || keys.slice(0, learn).some((key) => able.has(key)))) {
    if (keys[learn + 1] !== 'que') return { type: 'howTo' };
    pieces.splice(0, learn + 1, { raw: 'aprende', key: 'aprende', pauses: false });
  }

  if (['olvida', 'olvidate', 'desaprende'].includes(keys[0])) {
    pieces.shift();
    if (keys.includes('todo') && keys.length < 9) return { type: 'forgetAll' };
    while (drop(['de lo de', 'lo de', 'la orden', 'el dato', 'de', 'que', 'eso', 'esto', 'lo que te he dicho'], pieces));
    return { type: 'forget', text: join(pieces) };
  }

  const isTeaching = drop(teaching, pieces);
  if (isTeaching) {
    drop(['esto', 'una cosa', 'algo nuevo', 'cosas nuevas', 'algo'], pieces);
    drop(['que'], pieces);
    // "Aprende a cocinar"
    if (pieces.length < 2 || pieces[0].key === 'a') return { type: 'howTo' };
  }
  const order = orderIn(pieces);
  if (order) return order;
  if (isTeaching) return meaning(parser, pieces) ?? { type: 'fact', text: capital(join(pieces)), isSure: true };

  const isRemembering = drop(remembering, pieces);
  if (isRemembering && !drop(['que'], pieces)) return null;
  return isFact(parser, pieces, text, isRemembering) ? { type: 'fact', text: capital(join(pieces)), isSure: isRemembering } : null;
}

const corrections = ['me refiero a', 'me referia a', 'queria decir', 'quiero decir', 'lo que quiero es', 'lo que queria es', 'lo que queria era', 'te he pedido',
  'te estoy pidiendo', 'te pregunto por', 'te preguntaba por', 'te he preguntado por'];

/** "No, me refiero a mis citas": lo que la persona quería de verdad. Devuelve null si no está corrigiendo a Alfred. */
function correctionIn(text) {
  const pieces = toPieces(text);
  while (pieces.length > 1 && drop(['no', 'que no', 'alfred', 'oye', 'eso no', 'perdona', 'yo', 'pero'], pieces));
  if (!drop(corrections, pieces)) return null;
  // "Que me digas la hora", pero no "qué hora es".
  if (pieces.length > 1 && pieces[0].raw.toLowerCase() === 'que') pieces.shift();
  return pieces.length ? imperative(pieces) : null;
}

/** "Mi madre se llama Ana": algo que es así siempre, y no una pregunta ni algo que recordar un día. */
function isFact(parser, pieces, original, isRemembering) {
  const keys = keysOf(pieces);
  const verb = keys.findIndex((key) => statives.has(key));
  if (keys.length < 2 || original.includes('?') || verb < 0 || verb === keys.length - 1
    || ['que', 'quien', 'cual', 'como', 'cuando', 'donde', 'cuanto', 'tengo'].includes(keys[0])) return false;
  if (!keys.some((key) => anniversaries.has(key)) && parser.extractDate(simplify(pieces.map(({ raw, key }) => ({ raw, key })))).date) return false;
  if (isRemembering) return true;
  return (['mi', 'mis', 'soy', 'vivo', 'odio', 'prefiero'].includes(keys[0])
    || ['me llamo', 'me gusta', 'me gustan', 'me encanta', 'me encantan'].some((each) => starts(keys, each))) && parser.parse(original).type === 'question';
}

/** "Modo trabajo significa dime mis eventos". */
function meaning(parser, pieces) {
  for (let index = 1; index < pieces.length - 1; index++) {
    const isPhrase = pieces[index].key === 'quiere' && pieces[index + 1].key === 'decir';
    if (!isPhrase && pieces[index].key !== 'significa') continue;
    const action = imperative(pieces.slice(index + (isPhrase ? 2 : 1)));
    const steps = stepsOf(parser, action);
    return steps.length && steps.every(([type]) => type === 'ask') ? { type: 'order', trigger: join(pieces.slice(0, index)), action } : null;
  }
  return null;
}

function orderIn(all) {
  const pieces = [...all];
  while (drop(wishes, pieces));
  if (!drop(conditions, pieces)) return null;
  while (drop(['yo', 'te'], pieces));
  if (!sayings.has(pieces[0]?.key)) return null;
  pieces.shift();
  drop(['la palabra', 'la frase', 'algo como'], pieces);
  if (!pieces.length) return { type: 'howTo' };
  // «Cuando te diga si hay trabajo»: lo que dirá es «¿hay trabajo?».
  if (pieces.length > 1 && !pieces[0].pauses && ['si', 'que'].includes(pieces[0].raw.toLowerCase())) pieces.shift();
  let split = pieces.slice(0, -1).findIndex(({ pauses }) => pauses) + 1;
  if (!split) split = pieces.findIndex((_, index) => index > 0 && startsAction(keysOf(pieces.slice(index))));
  if (split < 1) return { type: 'order', trigger: join(pieces), action: '' };
  return { type: 'order', trigger: join(pieces.slice(0, split)), action: imperative(pieces.slice(split)) };
}

// MARK: Lo que tiene que hacer

function startsAction(keys) {
  return imperatives.has(keys[0]) || going.has(keys[0]) || ['entonces', 'tu'].includes(keys[0]) || starts(keys, 'quiero que') || starts(keys, 'tienes que')
    || (keys[0] === 'me' && forms.has(keys[1]));
}

/** "Quiero que me digas la hora" es "dime la hora". */
function imperative(all) {
  const pieces = [...all];
  while (pieces.length > 1 && drop(duties, pieces));
  // "Que me digas la hora"
  if (pieces[0]?.key === 'que' && (forms.has(pieces[1]?.key) || (pieces[1]?.key === 'me' && forms.has(pieces[2]?.key)))) pieces.shift();
  const isMine = pieces.length > 1 && pieces[0].key === 'me';
  const form = forms.get(pieces[isMine ? 1 : 0]?.key);
  if (form) pieces.splice(0, isMine ? 2 : 1, { raw: isMine ? form.mine : form.plain, pauses: false });
  return join(pieces);
}

/** Separa "dime mis eventos y el tiempo" en dos peticiones, pero deja entero "recuérdame comprar pan y leche".
 *  Cada paso es ['say' | 'ask' | 'unknown' | 'forbidden', texto]. */
function stepsOf(parser, action) {
  const chunks = [{ link: [], words: [] }];
  for (const piece of toPieces(action)) {
    const last = chunks.at(-1);
    if (['y', 'luego', 'despues', 'tambien', 'e'].includes(piece.key) && !(piece.key === 'luego' && !last.words.length && chunks.length === 1)) {
      if (last.words.length) chunks.push({ link: [piece], words: [] });
      else last.link.push(piece);
      continue;
    }
    last.words.push(piece);
    if (piece.pauses) chunks.push({ link: [], words: [] });
  }
  const parts = [];
  for (const { link, words } of chunks.filter((each) => each.words.length)) {
    const last = parts.at(-1);
    // «Ve a mi correo y mira si hay mensajes nuevos» es una sola cosa, no el correo y los WhatsApp.
    if (last && isSameMail(parser, last, words)) last.push(...link, ...words);
    else if (last && !startsAction(keysOf(words)) && (stepOf(parser, last)[0] === 'say' || stepOf(parser, words)[0] !== 'ask')) last.push(...link, ...words);
    else parts.push([...words]);
  }
  return parts.map((part) => stepOf(parser, part));
}

function isSameMail(parser, last, words) {
  if (parser.parse(join(last)).type !== 'mail' || keysOf(words).some((key) => /^(whats|wasap|guasap)/.test(key))) return false;
  return parser.parse(imperative(words)).type === 'chats' || keysOf(words).every((key) => mailTail.has(key));
}
const mailTail = new Set('mira mire mires ve vea veas dime digas me si hay tengo algo alguno nuevo nuevos nueva correo correos'.split(' '));

function stepOf(parser, part) {
  const whole = imperative(part);
  const [head, ...rest] = toPieces(whole);
  if (!head) return ['unknown', ''];
  const first = head.key;
  if (['di', 'responde', 'respondeme', 'contesta', 'contestame'].includes(first) && rest.length) {
    if (rest.length > 1) drop(['que', 'con'], rest);
    return ['say', capital(join(rest))];
  }
  const asked = first === 'dime' && rest.length ? join(rest) : whole;
  switch (parser.parse(asked).type) {
    case 'change': case 'cannotWrite': case 'stop': return ['forbidden', whole];
    case 'greeting': case 'thanks': case 'acknowledgment': return ['say', capital(asked)];
    case 'question':
      if (first === 'dime' && rest.length) {
        // "Dime que todo irá bien", sin tilde, es una frase; "dime qué hora es" pregunta.
        if (rest[0].raw.toLowerCase() === 'que' && rest.length > 1) return ['say', capital(join(rest.slice(1)))];
        return asking.has(rest[0].key) || ['un', 'una', 'algo', 'el', 'la', 'los', 'las', 'si'].includes(rest[0].key) ? ['ask', asked] : ['say', capital(asked)];
      }
      return [asking.has(first) || ['busca', 'buscame', 'googlea', 'cuentame', 'por'].includes(first) ? 'ask' : 'unknown', whole];
    default: return ['ask', asked];
  }
}

// MARK: Cambiar de tema

const openers = new Set('que cual cuales mi mis tengo dime leeme ensename dame hay cuantos cuantas mira lee revisa comprueba ve'.split(' '));

/** Si es una petición nueva y no la respuesta a lo que Alfred acaba de preguntar. */
function changesTopic(parser, text) {
  const keys = keysOf(toPieces(text));
  if (!keys.length) return false;
  const request = lessonRequest(parser, text);
  if (request && !(request.type === 'fact' && !request.isSure)) return true;
  const command = parser.parse(text);
  if (command.type === 'change') return Boolean(command.kind || command.isAll || (command.isPronoun && command.action === 'delete'));
  // «¿Qué quieres que te recuerde?» «Mirar el correo».
  if (/..(ar|er|ir)(me|le|lo|la|les|los|las)?$/.test(keys[0])) return false;
  switch (command.type) {
    case 'question': return parser.constructor.isClearQuestion(text) || (/[?¿]/.test(text) && !parser.reminderDate(text, null)) || able.has(keys[0]);
    case 'tasks': case 'events': case 'summary': case 'weather': case 'mail': case 'chats':
      return openers.has(keys[0]) && (parser.isCertain(command, text) || /[?¿]/.test(text));
    case 'createReminder': return Boolean(command.title);
    case 'alarms': case 'time': case 'date': case 'help': case 'cannotWrite': case 'createAlarm': case 'greeting': return true;
    default: return false;
  }
}

// MARK: Encontrar lo aprendido

/** Una orden no puede llamarse como lo que hace falta para hablar con Alfred: "sí", "para", "gracias". */
function canBeTrigger(parser, text) {
  const { length } = toPieces(text);
  return length > 0 && length <= 12 && triggerKeys(text).length > 0 && confirmation(text) === null && !lessonRequest(parser, text)
    && !['stop', 'thanks', 'acknowledgment'].includes(parser.parse(text).type);
}

function triggerKeys(text) {
  const pieces = toPieces(text);
  while (drop(['oye', 'alfred', 'alfredo', 'por favor'], pieces));
  dropLast(['alfred', 'alfredo', 'favor'], pieces);
  if (pieces.length > 1 && pieces[0].raw.toLowerCase() === 'si') pieces.shift();
  while (pieces.length > 1 && drop(['activa', 'activar', 'ejecuta', 'pon', 'el', 'la'], pieces));
  return keysOf(pieces);
}

/** La orden que se ha dicho. Admite alguna letra distinta, porque el reconocimiento de voz no siempre escribe igual. */
function orderFor(text, lessons) {
  const said = triggerKeys(text).join(' ');
  if (!said) return null;
  return lessons.filter(({ kind }) => kind === 'order')
    .map((lesson) => {
      const trigger = triggerKeys(lesson.trigger).join(' ');
      return { lesson, distance: distance(said, trigger), limit: Math.floor(trigger.length / 8) };
    })
    .filter((each) => each.distance <= each.limit)
    .sort((a, b) => a.distance - b.distance)[0]?.lesson ?? null;
}

function distance(a, b) {
  if (Math.abs(a.length - b.length) > 3) return Infinity;
  const row = Array.from({ length: b.length + 1 }, (_, index) => index);
  for (let i = 0; i < a.length; i++) {
    let corner = row[0];
    row[0] = i + 1;
    for (let j = 0; j < b.length; j++) {
      const next = Math.min(row[j + 1] + 1, row[j] + 1, corner + (a[i] === b[j] ? 0 : 1));
      corner = row[j + 1];
      row[j + 1] = next;
    }
  }
  return row[b.length];
}

/** La parte que no cambia: "llamo", "llama" y "nombre" son lo mismo. */
const roots = (text) => new Set(keysOf(toPieces(text)).filter((key) => !empty.has(key)).map((key) => {
  if (key === 'nombre') return 'llam';
  if (key.startsWith('cumple')) return 'cumpl';
  if (['vivo', 'vive', 'vives', 'viven'].includes(key)) return 'viv';
  const root = key.length > 3 ? key.replace(/[sn]$/, '') : key;
  return root.length > 4 ? root.replace(/[aeo]$/, '') : root;
}));

/** "Mi nombre" es "me llamo", no "mi madre se llama". */
const plain = (text) => text.replace(regex('\\bmi nombre( es)?\\b(?! de)', 'i'), 'me llamo');
const isWithin = (some, all) => [...some].every((each) => all.has(each));

/** Los datos que contestan a la pregunta y, si ninguno la contesta del todo, los que hablan de lo mismo. */
function factsFor(question, lessons) {
  const asked = roots(plain(question));
  if (!asked.size) return { answers: [], related: [] };
  const keys = new Set(keysOf(toPieces(plain(question))));
  const facts = lessons.filter(({ kind }) => kind === 'fact');
  const whole = facts.filter(({ text }) => isWithin(asked, roots(text)))
    .map((fact) => ({ fact, shared: new Set(keysOf(toPieces(plain(fact.text))).filter((key) => keys.has(key))).size }));
  if (whole.length) {
    const best = Math.max(...whole.map(({ shared }) => shared));
    return { answers: whole.filter(({ shared }) => shared === best).map(({ fact }) => fact).slice(0, 5), related: [] };
  }
  const isPersonal = ['mi', 'mis', 'me', 'yo', 'vivo', 'soy'].some((key) => keys.has(key));
  return { answers: [], related: isPersonal ? facts.filter(({ text }) => {
    // Si falta más de una palabra, pregunta por otra cosa: "¿dónde compro un regalo para mi madre?"
    const known = roots(text);
    const missing = [...asked].filter((each) => !known.has(each)).length;
    return missing < asked.size && missing < 2;
  }).slice(0, 3) : [] };
}

/** "¿Cómo se llama mi perro?": solo lo puede saber si se lo han enseñado. */
function isAboutPerson(question) {
  const keys = keysOf(toPieces(question));
  return asking.has(keys[0]) && roots(question).size <= 2 && ['mi', 'mis', 'me', 'vivo'].some((key) => keys.includes(key)) && keys.some((key) => statives.has(key));
}

/** Lo que hay que olvidar con "olvida lo de mi madre". */
function matches(text, lessons) {
  const order = orderFor(text, lessons);
  if (order) return [order];
  const asked = roots(text);
  return asked.size ? lessons.filter((lesson) => isWithin(asked, roots(`${lesson.trigger} ${lesson.text}`))) : [];
}

/** El dato que deja de valer con uno nuevo: "mi color favorito es azul" y luego "mi color favorito es rojo". */
function replacedBy(text, lessons) {
  const subject = (each) => {
    const keys = keysOf(toPieces(each));
    const verb = keys.findIndex((key) => ['es', 'llama', 'llamo', 'vive', 'vivo', 'trabaja'].includes(key));
    return ['mi', 'me', 'vivo'].includes(keys[0]) && verb >= 0 ? keys.slice(0, verb + 1).join(' ') : null;
  };
  const wanted = subject(text);
  return wanted ? lessons.find((lesson) => lesson.kind === 'fact' && subject(lesson.text) === wanted) ?? null : null;
}

// MARK: Contarlo

/** "Mi madre se llama Ana" se contesta con "tu madre se llama Ana". */
function mirror(text) {
  let before = '';
  return text.split(' ').map((part) => {
    const word = part.replace(/^[.,;:!¡?¿"“”()«»]+|[.,;:!¡?¿"“”()«»]+$/g, '');
    const key = word.toLowerCase();
    const previous = before;
    before = normalize(key);
    if (!mirrored.has(key) || (nounsToo.has(key) && ['mi', 'el', 'de', 'un', 'tu', 'al', 'del'].includes(previous))) return part;
    return part.replace(word, mirrored.get(key));
  }).join(' ');
}

/** "tu madre se llama Ana" o "cuando dices «modo trabajo», hago esto: «dime mis eventos»". */
const describe = (lesson) => (lesson.kind === 'fact' ? lower(mirror(lesson.text)) : `cuando dices «${lesson.trigger}», hago esto: «${lesson.text}»`);
const tell = (facts) => facts.map(({ text }) => `${capital(mirror(text))}.`).join(' ');
const tellRelated = (facts) => `Eso no me lo has enseñado todavía. Lo que sé es que ${facts.map(describe).join('; ')}. Si me lo cuentas, lo aprendo.`;
const UNKNOWN_FACT = 'Eso no me lo has enseñado todavía. Cuéntamelo y lo aprendo: por ejemplo, «mi perro se llama Toby».';
const HOW_TO = 'Enséñame datos con «aprende que mi madre se llama Ana», o una orden nueva con «cuando diga modo trabajo, dime mis eventos y el tiempo».';

function learned(lesson, old) {
  if (lesson.kind === 'order') return `Aprendido. Cuando digas «${lesson.trigger}», haré esto: «${lesson.text}».`;
  return `Aprendido: ${describe(lesson)}.${old && old.text !== lesson.text ? ` Olvido lo de antes: ${describe(old)}.` : ''}`;
}

function listLessons(lessons) {
  if (!lessons.length) return `Todavía no me has enseñado nada. ${HOW_TO}`;
  const more = lessons.length > 8 ? ` Y ${lessons.length - 8} cosas más: las tienes todas en los ajustes.` : '';
  return `He aprendido esto: ${lessons.slice(0, 8).map(describe).join('; ')}.${more}`;
}

function confirmForget(lessons) {
  if (lessons.length === 1) return `¿Olvido que ${describe(lessons[0])}?`;
  return `¿Olvido estas ${lessons.length} cosas? ${capital(lessons.slice(0, 5).map(describe).join('; '))}${lessons.length > 5 ? `; y ${lessons.length - 5} más` : ''}.`;
}

/** Por qué no puede aprender una orden, o null si puede. */
function problemWith(steps) {
  const bad = steps.find(([type]) => type === 'forbidden' || type === 'unknown');
  if (!bad) return steps.length ? null : HOW_TO;
  return bad[0] === 'forbidden'
    ? `Por seguridad no aprendo órdenes que borren, cambien o envíen algo, como «${bad[1]}». Eso pídemelo cada vez.`
    : `No sé hacer «${bad[1]}», así que no puedo aprender esa orden. Sí puedo juntar en una sola frase cosas que ya sé hacer, como decirte tus eventos, el tiempo o tus correos.`;
}

module.exports = {
  changesTopic,
  lessonRequest, correctionIn, stepsOf, canBeTrigger, orderFor, factsFor, isAboutPerson, matches, replacedBy, describe, tell, tellRelated, learned, listLessons,
  confirmForget, problemWith, UNKNOWN_FACT, HOW_TO,
};
