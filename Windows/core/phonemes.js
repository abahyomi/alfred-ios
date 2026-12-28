'use strict';
// Escribe un texto en español como los fonemas que espera la voz de Alfred, con la notación de eSpeak.
// Equivale a Phonemes.swift; las pruebas de los dos comparan con los mismos resultados.

const set = (text) => new Set(text.trim().split(/\s+/));
const PAUSES = '.,;:?!';
const isPause = (character) => character !== undefined && PAUSES.includes(character);

/** Palabras que se pronuncian sin acento propio. */
const weak = set('el la los las lo le les me te se nos os mi mis tu tus su sus a de del al en con por sin y e o u que si quien');
/** Palabras de dos sílabas con un acento más débil que el resto. */
const light = set('como cuando donde porque para sobre entre hasta desde');
/** Palabras que no se leen como se escriben. */
const exceptions = new Map(Object.entries({
  méxico: 'mˈɛxiko', mexicano: 'mˌexikˈano', mexicana: 'mˌexikˈana', mexicanos: 'mˌexikˈanos', etc: 'etθˈeteɾa', google: 'ɡˈuɡəl',
  alfred: 'alfɾˈed', muy: 'mˈuj', ser: 'sˈer', whatsapp: 'wˈatsap', iphone: 'ˈaɪfon', ipad: 'ˈaɪpad', youtube: 'ʝˈutub', email: 'ˈimeɪl',
  wifi: 'wˈifi', online: 'onlˈaɪn', windows: 'wˈindous',
}));
const letterNames = {
  b: 'be', c: 'ce', d: 'de', f: 'efe', g: 'ge', h: 'hache', j: 'jota', k: 'ka', l: 'ele', m: 'eme', n: 'ene', ñ: 'eñe', p: 'pe', q: 'ku',
  r: 'erre', s: 'ese', t: 'te', v: 'uve', w: 'uve doble', x: 'equis', y: 'i griega', z: 'zeta',
};
const plain = {
  á: 'a', é: 'e', í: 'i', ó: 'o', ú: 'u', ü: 'u', à: 'a', è: 'e', ì: 'i', ò: 'o', ù: 'u', â: 'a', ê: 'e', î: 'i', ô: 'o', û: 'u', ä: 'a',
  ë: 'e', ï: 'i', ö: 'o', ã: 'a', õ: 'o',
};
const base = (letter) => plain[letter] ?? letter;
const isPlainVowel = (letter) => letter !== undefined && 'aeiou'.includes(letter);

function spanish(text) {
  let result = '';
  let word = '';
  const finishWord = () => {
    if (!word) return;
    const sounds = soundsOf(word, result.at(-1));
    if (result && sounds) result += ' ';
    result += sounds;
    word = '';
  };
  for (const character of text.toLowerCase().normalize('NFC')) {
    if (/\p{L}/u.test(character)) {
      word += character;
      continue;
    }
    finishWord();
    // Una pausa: un signo detrás de otro no aporta nada.
    const mark = character === '…' ? '.' : character;
    if (isPause(mark) && result && !isPause(result.at(-1))) result += mark;
  }
  finishWord();
  // Los sonidos que dependen del siguiente, también entre palabras: "un vaso" se dice "um baso".
  return result.replace(/n(?= ?[bp])/g, 'm').replace(/n(?=f[ɾl])/g, 'm').replace(/n(?= ?[ɡx])/g, 'ŋ');
}

function soundsOf(word, previous) {
  if (exceptions.has(word)) return exceptions.get(word);
  // "Rápidamente" conserva el acento de "rápida" y añade otro.
  if (word.length > 7 && word.endsWith('mente')) return `${soundsOf(word.slice(0, -5), previous)}mˈente`;
  const letters = [...word];
  const nuclei = nucleiIn(letters);
  if (!nuclei.length) return spelled(letters, previous);
  // El acento se busca antes de separar en sílabas los grupos como el de "patria".
  const accented = nuclei[stressedSyllable(letters, nuclei)];
  const syllables = [...nuclei, ...hiatuses(letters, nuclei)].sort((a, b) => a - b);
  const stressed = syllables.indexOf(accented);
  const marks = new Map();
  if (light.has(word)) {
    marks.set(accented, 'ˌ');
  } else if (!weak.has(word)) {
    marks.set(accented, 'ˈ');
    // Las palabras largas llevan acentos débiles, una sílaba sí y otra no, antes del principal.
    for (let syllable = 0; syllable < stressed - 1; syllable += 2) marks.set(syllables[syllable], 'ˌ');
  }
  // La "e" de "gente" o "ciencia" suena más abierta.
  return pronounce(letters, new Set(syllables), marks, previous)
    .replace(/ˈe(?=n[tdθkɡsl][ɾl]?[jw]?[aeiou][^aeiou]*$)/g, 'ˈɛ');
}

/** Una sigla sin vocales, como "PP" o "km", se dice letra a letra. */
function spelled(all, previous) {
  let result = '';
  for (const name of all.flatMap((letter) => (Object.hasOwn(letterNames, letter) ? letterNames[letter].split(' ') : []))) {
    const letters = [...name];
    const nuclei = nucleiIn(letters);
    if (!nuclei.length) continue;
    if (result) result += ' ';
    result += pronounce(letters, new Set(nuclei), new Map([[nuclei[0], 'ˈ']]), result.at(-1) ?? previous);
  }
  return result;
}

/** Si la letra suena como vocal: la "u" de "que" no, la "y" de "rey" sí. */
function isVowel(letters, index) {
  if (index < 0 || index >= letters.length) return false;
  const next = index + 1 < letters.length ? base(letters[index + 1]) : undefined;
  if (letters[index] === 'y') return !isPlainVowel(next);
  if (letters[index] === 'u' && index > 0) {
    const isSoft = next === 'e' || next === 'i';
    return !(isSoft && (letters[index - 1] === 'q' || letters[index - 1] === 'g'));
  }
  return isPlainVowel(base(letters[index]));
}

/** Una "i" o "u" sin tilde, que se une a la vocal de al lado. */
const isGlide = (letter) => letter === 'i' || letter === 'u' || letter === 'y';

/** La posición de la vocal principal de cada sílaba. */
function nucleiIn(letters) {
  const result = [];
  let index = 0;
  while (index < letters.length) {
    if (!isVowel(letters, index)) {
      index++;
      continue;
    }
    let end = index;
    while (isVowel(letters, end + 1)) end++;
    let position = index;
    while (position <= end) {
      const current = letters[position];
      if (position < end && isGlide(current) && !isHiatus(letters, position)) {
        position++;
        continue;
      }
      result.push(position);
      position++;
      if (position <= end && isHiatus(letters, position - 1)) continue;
      // La "i" de "aire" va con la "a", salvo que empiece la sílaba siguiente.
      if (position <= end && isGlide(letters[position]) && base(letters[position]) !== base(current)
        && (position === end || isGlide(letters[position + 1]))) position++;
    }
    index = end + 1;
  }
  return result;
}

/** En "construir" y "ruido" la "u" forma su propia sílaba. */
const isHiatus = (letters, index) => letters[index] === 'ü'
  || (letters[index] === 'u' && letters[index - 1] === 'r' && letters[index + 1] === 'i');

/** Tras una consonante con "r" o "l", como en "cruel" o "influencia", la "i" y la "u" suenan como vocales plenas. */
const hiatuses = (letters, nuclei) => nuclei.map((nucleus) => nucleus - 1).filter((glide) =>
  glide > 0 && isGlide(letters[glide]) && !nuclei.includes(glide) && 'rl'.includes(letters[glide - 1])
  && (glide === 1 || !isVowel(letters, glide - 2)));

function stressedSyllable(letters, nuclei) {
  const syllable = nuclei.indexOf(letters.findIndex((letter) => 'áéíóú'.includes(letter)));
  if (syllable >= 0) return syllable;
  return 'aeiouns'.includes(base(letters.at(-1))) ? Math.max(0, nuclei.length - 2) : nuclei.length - 1;
}

function pronounce(letters, nuclei, marks, previous) {
  let result = '';
  let index = 0;
  /** "b", "d" y "g" solo suenan fuertes tras una pausa o una nasal. */
  const isStrong = () => {
    const last = result.at(-1) ?? previous;
    return last === undefined || isPause(last) || 'nmŋɲ'.includes(last);
  };
  while (index < letters.length) {
    const letter = letters[index];
    const next = index + 1 < letters.length ? base(letters[index + 1]) : undefined;
    const beforeVowel = isVowel(letters, index + 1);
    const nextIn = (options) => next !== undefined && options.includes(next);
    let used = 1;
    if (isVowel(letters, index)) {
      const vowel = base(letter) === 'y' ? 'i' : base(letter);
      if (nuclei.has(index)) result += (marks.get(index) ?? '') + vowel;
      else if (nuclei.has(index + 1) || (beforeVowel && !nuclei.has(index - 1))) result += vowel === 'i' ? 'j' : 'w';
      else result += vowel === 'i' ? 'ɪ' : 'ʊ';
      index++;
      continue;
    }
    switch (letter) {
      case 'b': case 'v':
        result += (!beforeVowel && !nextIn('lrsdjy')) || isStrong() ? 'b' : 'β';
        break;
      case 'c':
        if (next === 'h') { result += 'tʃ'; used = 2; }
        else if (next === 'k') { result += 'k'; used = 2; }
        else result += nextIn('ei') ? 'θ' : 'k';
        break;
      case 'ç': result += 's'; break;
      case 'd': result += (!beforeVowel && !nextIn('rvhj')) || isStrong() ? 'd' : 'ð'; break;
      case 'g':
        if (nextIn('ei')) result += 'x';
        else if (!(index === 0 && next === 'n')) {
          const closed = next === undefined || (letters[index + 1] !== 'u' && !beforeVowel && !nextIn('lr'));
          result += closed || isStrong() ? 'ɡ' : 'ɣ';
        }
        break;
      case 'h': case 'u': break;
      case 'j': result += 'x'; break;
      case 'l':
        if (next === 'l') { result += index + 2 < letters.length ? 'ʎ' : 'l'; used = 2; } else result += 'l';
        break;
      case 'ñ': result += 'ɲ'; break;
      case 'p':
        if (next === 'h') { result += 'f'; used = 2; }
        else if (index > 0 || !nextIn('st')) result += next === 't' ? 'pː' : 'p';
        break;
      case 'q': result += 'k'; break;
      case 'r':
        if (next === 'r') { result += 'r'; used = 2; } else result += index === 0 || 'nls'.includes(letters[index - 1]) ? 'r' : 'ɾ';
        break;
      case 's':
        if (next === 'h') { result += 'ʃ'; used = 2; } else result += 's';
        break;
      case 'x': result += index === 0 ? 's' : 'ks'; break;
      case 'y':
        if (result.endsWith('n')) result = `${result.slice(0, -1)}ɲ`;
        else result += 'ʝ';
        break;
      case 'z': result += 'θ'; break;
      default: if (letter.charCodeAt(0) < 128) result += letter;
    }
    // Las letras dobles de "cannes" o "matt" suenan una vez.
    if (used === 1 && next === letter && next !== 'c' && next !== 'n') used = 2;
    index += used;
  }
  return result;
}

module.exports = { spanish };
