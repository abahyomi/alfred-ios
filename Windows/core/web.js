'use strict';
// Clima (Open-Meteo) y preguntas generales (Exa o Wikipedia). Equivale a Weather.swift y WebAnswer.swift.
const { words: split } = require('./text');

const isFollowUp = (question) => ['y', 'pero', 'entonces'].includes(split(question)[0]?.key);

function forecastURL(latitude, longitude) {
  const url = new URL('https://api.open-meteo.com/v1/forecast');
  url.search = new URLSearchParams({
    // Dos decimales (alrededor de 1 km) bastan y no revelan la posición exacta.
    latitude: latitude.toFixed(2), longitude: longitude.toFixed(2), current: 'temperature_2m,weather_code',
    daily: 'weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max', timezone: 'auto', forecast_days: '7',
  });
  return url.href;
}

function cityURL(name) {
  const url = new URL('https://geocoding-api.open-meteo.com/v1/search');
  url.search = new URLSearchParams({ name, count: '1', language: 'es' });
  return url.href;
}

function exaRequest(question, key, previous, now = new Date()) {
  let query = question;
  let context = '';
  if (previous) {
    const summary = `«${previous.question}», y la respuesta fue: «${previous.answer.slice(0, 300)}»`;
    if (isFollowUp(question)) query = `${question} (Antes he preguntado ${summary})`;
    else context = ` La pregunta anterior fue ${summary}. Tenla en cuenta solo si la nueva se refiere a ella.`;
  }
  return {
    url: 'https://api.exa.ai/answer',
    options: {
      method: 'POST',
      headers: { 'x-api-key': key, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        query,
        systemPrompt: 'Eres Alfred, un asistente de voz. Responde siempre en español, en una a tres frases cortas que suenen bien leídas en '
          + `voz alta. No uses listas, formato, enlaces ni citas. Hoy es ${now.toISOString().slice(0, 10)}. `
          + `Si las fuentes no aclaran la respuesta, dilo.${context}`,
      }),
    },
  };
}

/** El texto sin las citas ni el formato que a veces añade el modelo, y hasta tres páginas distintas. */
function exaReply({ answer, citations }) {
  const text = String(answer ?? '')
    .replace(/\s*\(\[[^\]]*\]\([^)]*\)(?:,\s*\[[^\]]*\]\([^)]*\))*\)/g, '').replace(/\[([^\]]+)\]\([^)]*\)/g, '$1')
    .replace(/\s*\[\d+\]/g, '').replace(/[*_#`]/g, '').replace(/\s+/g, ' ').trim();
  const hosts = new Set();
  const sources = [];
  for (const { url } of citations ?? []) {
    if (!URL.canParse(url)) continue;
    const { protocol, host } = new URL(url);
    if (protocol !== 'https:' || hosts.has(host)) continue;
    hosts.add(host);
    sources.push({ title: host.replace('www.', ''), url });
  }
  return { text, sources: sources.slice(0, 3) };
}

// MARK: Wikipedia

const noise = new Set(`y pero entonces a de del en al con se su lo para tiene que quien quienes cual cuales es son fue fueron era como donde
  cuando cuanto cuantos cuanta cuantas por esta el la los las un una hay significa dime sabes cuentame sobre me puedes decir decirme
  explicame`.split(/\s+/));

function keywords(question) {
  const words = split(question);
  const useful = words.filter(({ key }) => !noise.has(key));
  return useful.length ? useful : words;
}
const topic = (question) => keywords(question).map((word) => word.raw).join(' ');

function wikipediaURL(question, previous) {
  const search = previous && isFollowUp(question) ? `${topic(previous.question)} ${topic(question)}` : topic(question);
  const url = new URL('https://es.wikipedia.org/w/api.php');
  url.search = new URLSearchParams({
    action: 'query', format: 'json', formatversion: '2', redirects: '1', generator: 'search', gsrsearch: search, gsrlimit: '5',
    prop: 'extracts|info', inprop: 'url', exintro: '1', explaintext: '1',
  });
  return url.href;
}

/** Principios de palabra con los que un artículo suele responder a cada verbo. */
const related = {
  gano: ['campeon', 'vencio', 'ganador', 'ganad'], murio: ['fallec', 'muert', 'muri'], nacio: ['nacid', 'nacim'],
  mide: ['altura', 'metros', 'longitud', 'kilometros'], pesa: ['peso', 'kilo', 'tonelada'], distancia: ['kilometros'],
  habitantes: ['poblacion', 'habitant'], invento: ['invent', 'patent'], escribio: ['escrit', 'autor', 'obra', 'novela'],
  pinto: ['pint', 'cuadro', 'oleo'], empezo: ['comenz', 'inici', 'empez'], termino: ['final', 'termin', 'acab'], descubrio: ['descub'],
  fundo: ['fundad', 'fundac'], construyo: ['constru'], cuesta: ['precio', 'coste'],
};
/** Lo bastante corto para que "habitantes" y "habitante" coincidan. */
const stem = (word) => (word.length < 5 || /^\d+$/.test(word) ? word : word.slice(0, Math.max(4, Math.min(6, word.length - 2))));
/** Las aclaraciones entre paréntesis (fechas, pronunciación) estorban al escucharlas. */
const clean = (text) => text.replaceAll('\u200B', '').replace(/\s*\([^()]*\)/g, '').replace(/\s*\([^()]*\)/g, '')
  .replace(/\s*\[[^\]]*\]/g, '').replace(/\s+/g, ' ');

function sentencesIn(text) {
  const sentences = [];
  let current = '';
  for (const word of text.split(' ').filter(Boolean)) {
    current += current ? ` ${word}` : word;
    // Un punto tras una o dos letras suele ser una abreviatura ("a. C.", "Dr.").
    if (!word.endsWith('.') || (word.length <= 3 && !/^\d*\.$/.test(word))) continue;
    sentences.push(current);
    current = '';
  }
  return current ? [...sentences, current] : sentences;
}

/** Las primeras frases: escuchar un artículo entero cansa. */
function opening(text) {
  let result = '';
  for (const sentence of sentencesIn(text)) {
    if (result && result.length + sentence.length > 320) break;
    result += result ? ` ${sentence}` : sentence;
  }
  return result;
}

const pagesIn = (json) => [...(json?.query?.pages ?? [])].sort((a, b) => (a.index ?? 0) - (b.index ?? 0)).filter((page) => page.extract && page.fullurl);

/** El principio de los artículos encontrados, para que lo lea el modelo. */
const wikipediaText = (json) => pagesIn(json).slice(0, 3).map((page) => `${page.title}: ${clean(page.extract).slice(0, 1500)}`).join('\n\n');

/** La frase que mejor responde: { text, source, isAnswer } o null. */
function wikipediaMatch(json, question) {
  const pages = pagesIn(json).map((page) => ({ text: clean(page.extract), source: { title: `Wikipedia: ${page.title}`, url: page.fullurl } }));
  if (!pages.length) return null;
  const first = { text: opening(pages[0].text), source: pages[0].source };
  const keys = split(question).map((word) => word.key);
  // "¿Quién es...?" y "¿Qué es...?" se responden con el principio del artículo; el resto, con la frase que más se acerque.
  const isDefinition = keys.some((key, index) => ['que', 'quien', 'quienes'].includes(key)
    && ['es', 'son', 'fue', 'fueron', 'era', 'significa'].includes(keys[index + 1]));
  if (isDefinition || keys.length <= 2) return { ...first, isAnswer: true };

  const wanted = keywords(question).map((word) => word.key);
  let best = { score: 0 };
  pages.forEach((page, rank) => {
    const title = new Set(split(page.source.title).map((word) => stem(word.key)));
    sentencesIn(page.text).slice(0, 15).forEach((sentence, position) => {
      const words = split(sentence).map((word) => stem(word.key));
      const found = wanted.reduce((total, keyword) => {
        const others = Object.hasOwn(related, keyword) ? related[keyword] : [];
        if (words.includes(stem(keyword)) || words.some((word) => others.some((start) => word.startsWith(start)))) return total + 1;
        return total + (title.has(stem(keyword)) ? 0.6 : 0);
      }, 0);
      const score = found / wanted.length - 0.05 * rank - 0.02 * position;
      if (score > best.score) best = { score, text: sentence, source: page.source };
    });
  });
  return best.score >= 0.7 ? { text: best.text, source: best.source, isAnswer: true } : { ...first, isAnswer: false };
}

module.exports = { forecastURL, cityURL, exaRequest, exaReply, wikipediaURL, wikipediaMatch, wikipediaText, topic, opening };
