'use strict';
// El modelo de lenguaje, en un proceso aparte: ocupa mucha memoria y así la pantalla no se detiene. Todo ocurre en el ordenador, sin internet.

/** Abre el modelo. Devuelve una función que contesta a { system, examples, prompt, schema, maxTokens }. */
async function open(modelPath) {
  const { getLlama, LlamaChatSession, resolveChatWrapper } = await import('node-llama-cpp');
  // Solo con el procesador: las tarjetas gráficas de los portátiles dan más problemas que velocidad.
  const llama = await getLlama({ gpu: false, build: 'never', logLevel: 'error' });
  const model = await llama.loadModel({ modelPath });
  const chatWrapper = () => resolveChatWrapper(model, { customWrapperSettings: { qwen: { thoughts: 'discourage' }, gemma4: { reasoning: false } } });
  const sessions = {};
  const grammars = new Map();
  /** Entender y conversar llevan memorias separadas, para no releer las instrucciones cada vez. */
  const sessionFor = async (key) => {
    sessions[key] ??= new LlamaChatSession({ contextSequence: (await model.createContext({ contextSize: 4096 })).getSequence(), chatWrapper: chatWrapper() });
    return sessions[key];
  };
  return async ({ system, examples = [], prompt, schema, maxTokens }, signal) => {
    const session = await sessionFor(schema ? 'meaning' : 'talk');
    session.setChatHistory([{ type: 'system', text: system }, ...examples.flatMap(([user, reply]) => [{ type: 'user', text: user }, { type: 'model', response: [reply] }])]);
    if (schema && !grammars.has(schema)) grammars.set(schema, await llama.createGrammarForJsonSchema(schema));
    const text = await session.prompt(prompt, {
      grammar: grammars.get(schema), maxTokens, temperature: schema ? 0 : 0.5, signal, stopOnAbortSignal: true, budgets: { thoughtTokens: 0 },
    });
    return schema ? JSON.parse(text) : text;
  };
}

if (process.parentPort) {
  const { request } = require('./core/meaning');
  const send = (message) => process.parentPort.postMessage(message);
  const running = new Map();
  (async () => {
    const think = await open(process.argv[2]);
    // Lee las instrucciones por adelantado: la primera vez es lo que más tarda.
    await think(request('hola'));
    // Hace una cosa detrás de otra.
    let last = Promise.resolve();
    process.parentPort.on('message', ({ data }) => {
      if (data.type === 'cancel') return running.get(data.id)?.abort();
      const abort = new AbortController();
      running.set(data.id, abort);
      last = last.then(async () => {
        const result = abort.signal.aborted ? null : await think(data.request, abort.signal).catch((error) => { console.error(error); return null; });
        running.delete(data.id);
        send({ type: 'thought', id: data.id, result });
      });
    });
    send({ type: 'ready' });
  })().catch((error) => {
    console.error(error);
    process.exit(1);
  });
}

module.exports = { open };
