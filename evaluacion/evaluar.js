'use strict';
// Mide cuánto entiende Alfred con un modelo: primero deciden sus reglas y, si hay duda, el modelo, igual que en la app.
// Uso: node evaluar.js <modelo.gguf> <nombre> <carpeta de salida>
const fs = require('node:fs');
const path = require('node:path');
const { open } = require('../Windows/mind');
const { request, meaning } = require('../Windows/core/meaning');
const { CommandParser } = require('../Windows/core/parser');
const { lessonRequest } = require('../Windows/core/lessons');

const accepted = {
  events: ['events', 'summary', 'find'], tasks: ['tasks', 'summary'], summary: ['summary', 'events', 'tasks', 'advice'], chats: ['chats'],
  stop: ['stop', 'thanks'], help: ['help'], advice: ['advice'], unable: ['unable', 'cannotWrite'], fact: ['fact'], chat: ['chat', 'greeting'],
};
const [file, name, folder] = process.argv.slice(2);

(async () => {
  const think = await open(file);
  let start = Date.now();
  await think(request('hola'));
  const first = (Date.now() - start) / 1000;
  const report = [];
  const rows = [];
  const read = (set) => JSON.parse(fs.readFileSync(path.join(__dirname, `${set}.json`), 'utf8'));
  const flat = (set) => Object.entries(read(set)).flatMap(([kind, phrases]) => phrases.map((said) => ({ kind, said, context: '' })));
  for (const [set, cases] of [['frases', flat('frases')], ['nuevas', flat('nuevas')], ['conversaciones', read('conversaciones')]]) {
    let good = 0;
    let rules = 0;
    let total = 0;
    const times = [];
    for (const { kind, said: phrase, context } of cases) {
      const parser = new CommandParser(new Date(2026, 11, 29, 10, 0));
      const isRight = (type) => (accepted[kind] ?? [kind]).includes(type);
      const alone = parser.parse(phrase);
      const isCertain = lessonRequest(parser, phrase) || parser.isCertain(alone, phrase);
      let types = [lessonRequest(parser, phrase) ? 'fact' : alone.type];
      let actions = null;
      if (isRight(types[0])) rules++;
      if (!isCertain) {
        start = Date.now();
        actions = await think(request(phrase, { context })).catch((error) => [{ intent: String(error) }]);
        times.push((Date.now() - start) / 1000);
        const found = meaning(actions, phrase, { context });
        types = found.type === 'requests' ? found.sentences.map((each) => parser.parse(each).type) : [found.type];
      }
      total++;
      const ok = types.some(isRight);
      if (ok) good++;
      if (!ok && context) console.log(`::notice::${name}: ${phrase} -> ${JSON.stringify(actions)}`);
      rows.push({ set, kind, phrase, ok, isCertain: Boolean(isCertain), types: types.join('+'), actions });
    }
    times.sort((a, b) => a - b);
    report.push(`${set} ${good}/${total} (solo reglas ${rules}), mediana ${times[times.length >> 1].toFixed(1)} s, peor ${times.at(-1).toFixed(1)} s`);
  }
  // Los tiempos son los de un ordenador de GitHub de cuatro hilos.
  const summary = `${name}: ${report.join('; ')}; al abrir ${first.toFixed(0)} s; ${Math.round(process.resourceUsage().maxRSS / 1024)} MB de memoria`;
  fs.mkdirSync(folder, { recursive: true });
  fs.writeFileSync(path.join(folder, `${name}.json`), JSON.stringify({ summary, rows }, null, 1));
  console.log(`::notice::${summary}`);
  process.exit();
})().catch((error) => {
  console.log(`::error::${String(error.stack).slice(0, 900).replaceAll('\n', '%0A')}`);
  process.exit(1);
});
