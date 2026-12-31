'use strict';
// Las consultas a internet: el clima y las preguntas generales. Equivale a WeatherService.swift y OnlineAnswers.swift.
const web = require('./core/web');

/** Un fallo explicado con palabras que la persona puede leer u oír. */
class AssistantError extends Error {}

class Online {
  constructor(fetch) { this.fetch = fetch; }

  async load(url, options = {}, seconds = 15) {
    const response = await this.fetch(url, { ...options, signal: AbortSignal.timeout(seconds * 1000) });
    return { status: response.status, json: await response.json().catch(() => null) };
  }

  async weatherData(url) {
    try {
      const { status, json } = await this.load(url);
      if (status === 200 && json) return json;
    } catch { /* Se explica abajo. */ }
    throw new AssistantError('No he podido consultar el clima. Comprueba la conexión e inténtalo de nuevo.');
  }

  /** { name, latitude, longitude } */
  async city(name) {
    const found = (await this.weatherData(web.cityURL(name))).results?.[0];
    if (!found) throw new AssistantError(`No encuentro ninguna ciudad llamada ${name}.`);
    return { name: found.name, latitude: found.latitude, longitude: found.longitude };
  }

  forecast({ latitude, longitude }) { return this.weatherData(web.forecastURL(latitude, longitude)); }

  /** Responde con Exa si hay clave y, si no, con Wikipedia. `read` busca la respuesta en lo que dice Wikipedia, si hay
   * modelo. `open` contesta con lo que sabe la inteligencia de internet, si la hay. */
  async answer(question, key, previous, read = null, open = null) {
    try {
      let warning = '';
      if (key) {
        const { reply, problem } = await this.askExa(question, key, previous);
        if (reply) return reply;
        warning = `${problem} `;
      }
      const { json } = await this.load(web.wikipediaURL(question, previous), { headers: { 'Api-User-Agent': 'AlfredApp/1.0 (asistente personal de voz)' } });
      const match = web.wikipediaMatch(json, question);
      const known = open && await open(match && web.wikipediaText(json));
      if (known) return { text: warning + known, sources: match ? [match.source] : [], offersSearch: !key };
      const found = match && read && await read(web.wikipediaText(json));
      if (found) return { text: `${warning}Según Wikipedia: ${found}`, sources: [match.source], offersSearch: !key };
      const text = !match ? 'No he encontrado la respuesta. Si la sabes, enséñamela: di «aprende que…».'
        : match.isAnswer ? `Según Wikipedia: ${match.text}`
          : `No he encontrado la respuesta exacta. Esto es lo más parecido en Wikipedia: ${match.text}`;
      return { text: warning + text, sources: match ? [match.source] : [], offersSearch: !key };
    } catch {
      throw new AssistantError('No he podido buscarlo en internet. Comprueba la conexión e inténtalo de nuevo.');
    }
  }

  /** Comprueba una clave con una pregunta de verdad. Devuelve el problema o null. */
  async keyProblem(key) {
    try {
      return (await this.askExa('¿Cuál es la capital de España?', key, null)).problem ?? null;
    } catch {
      return 'No he podido comprobarla. Mira si tienes conexión.';
    }
  }

  async askExa(question, key, previous) {
    const { url, options } = web.exaRequest(question, key, previous);
    let { status, json } = await this.load(url, options, 25);
    if (status === 429 || status >= 500) {
      // Suele ser un pico de uso: un segundo intento basta casi siempre.
      await new Promise((resolve) => setTimeout(resolve, 1500));
      ({ status, json } = await this.load(url, options, 25));
    }
    if (status === 200) {
      const reply = json ? web.exaReply(json) : null;
      return reply?.text ? { reply } : { problem: 'Exa no ha dado ninguna respuesta.' };
    }
    const problems = {
      401: 'Exa no reconoce tu clave; revísala en los ajustes.', 402: 'Se ha agotado el uso gratuito de Exa de este mes.',
      403: 'Exa no permite usar tu cuenta ahora mismo; entra en su web para ver el motivo.',
    };
    return { problem: problems[status] ?? (status === 429 || status >= 500 ? 'La búsqueda en internet está saturada ahora mismo.'
      : `La búsqueda en internet ha fallado con el código ${status}.`) };
  }
}

module.exports = { Online, AssistantError };
