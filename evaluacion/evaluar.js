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
  // Lo que contesta al charlar y aconsejar no se puede puntuar: hay que leerlo.
  const talk = require('../Windows/core/talk');
  const known = { context: 'Persona: ¿Voy muy liado mañana?\nAlfred: Tienes una tarea para mañana: Recoger a la niña a las 17:00.', facts: '' };
  const agenda = 'Hoy es martes, 29 de diciembre. Son las 18:00. No tienes nada para hoy. Eventos de esta semana: mañana, Dentista a las 12:00; el viernes, Comida con Luis a las 14:00. Tareas de esta semana: mañana, Recoger a la niña a las 17:00.';
  const write = async (asked) => talk.clean(await think(asked));
  const said = [];
  for (const phrase of ['Hoy ha sido un día horrible', 'Me han ascendido en el trabajo', 'Cuéntame un chiste']) said.push(`${phrase} -> ${await write(talk.chat(phrase, known))}`);
  for (const phrase of ['¿Me da tiempo a ir al gimnasio mañana antes de lo de la niña?', '¿Qué tarde tengo mejor para quedar con mi hermana?']) said.push(`${phrase} -> ${await write(talk.advice(phrase, agenda, known))}`);
  console.log(`::notice::${name}, charla:%0A${said.join('%0A')}`);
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
