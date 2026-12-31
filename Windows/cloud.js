'use strict';
// La inteligencia de internet, si la persona pone su clave gratuita de Cloudflare. Solo recibe lo que ella dice: ni su agenda, ni sus correos,
// ni lo que ha enseñado a Alfred. Equivale a CloudMind.swift.
const MODEL = '@cf/google/gemma-4-26b-a4b-it';
const isAccount = (text) => /^[0-9a-f]{32}$/i.test(text);

/** Las listas JSON a veces llegan con texto alrededor. */
function actionsIn(text) {
  const start = text.indexOf('[');
  const end = text.lastIndexOf(']');
  try {
    const found = start >= 0 && end > start ? JSON.parse(text.slice(start, end + 1)) : [JSON.parse(text.slice(text.indexOf('{'), text.lastIndexOf('}') + 1))];
    const whole = found.filter((each) => each && typeof each.intent === 'string').slice(0, 3);
    return whole.length ? whole.map(({ intent, what, when, city }) => ({ intent, what: String(what ?? ''), when: String(when ?? ''), city: String(city ?? '') })) : null;
  } catch { return null; }
}

class Cloud {
  problem = null;
  pausedUntil = 0;

  /** settings: { cloudKey } con lectura y escritura: { account, token } o null. */
  constructor(settings, fetch, now = Date.now) { Object.assign(this, { settings, fetch, now }); }

  get isReady() { return Boolean(this.settings.cloudKey) && this.now() >= this.pausedUntil; }

  /** Prueba la clave y la guarda si funciona. Devuelve el problema o null. */
  async save(account, token) {
    let key = { account: account.trim(), token: token.trim() };
    // Es fácil pegarlas al revés.
    if (!isAccount(key.account) && isAccount(key.token)) key = { account: key.token, token: key.account };
    if (!isAccount(key.account)) return 'El «Account ID» son 32 letras y números. Cópialo otra vez de la página de Cloudflare.';
    if (!/^[\w-]{20,}$/.test(key.token)) return 'La clave no está completa. Cópiala otra vez de la página de Cloudflare.';
    const { text, problem } = await this.send(key, { system: 'Responde solo: sí', prompt: '¿Funcionas?', maxTokens: 20 }, 20_000);
    if (!text) return problem;
    this.settings.cloudKey = key;
    this.problem = null;
    this.pausedUntil = 0;
    return null;
  }

  remove() {
    this.settings.cloudKey = null;
    this.problem = null;
  }

  /** Lo mismo que Brain.think: lo que contesta o null, para seguir entonces con la inteligencia del ordenador. */
  async think(request, limit = request.schema ? 6000 : 15_000) {
    if (!this.isReady) return null;
    const { text, problem, pause } = await this.send(this.settings.cloudKey, request, limit);
    this.problem = problem ?? null;
    if (pause) this.pausedUntil = this.now() + pause;
    return text && request.schema ? actionsIn(text) : text ?? null;
  }

  async send({ account, token }, { system, examples = [], prompt, schema, maxTokens }, limit) {
    const messages = [{ role: 'system', content: system }, ...examples.flatMap(([user, reply]) => [{ role: 'user', content: user }, { role: 'assistant', content: reply }]),
      { role: 'user', content: prompt }];
    try {
      const response = await this.fetch(`https://api.cloudflare.com/client/v4/accounts/${account}/ai/v1/chat/completions`, {
        method: 'POST', headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' }, signal: AbortSignal.timeout(limit),
        body: JSON.stringify({ model: MODEL, messages, max_completion_tokens: maxTokens, temperature: schema ? 0 : 0.5, chat_template_kwargs: { enable_thinking: false } }),
      });
      const json = await response.json().catch(() => null);
      if (response.ok) {
        const text = json?.choices?.[0]?.message?.content?.replace(/<think>[\s\S]*?(<\/think>|$)/g, '').trim();
        return text ? { text } : { problem: 'La inteligencia de internet no ha contestado nada.' };
      }
      return failure(response.status, json);
    } catch {
      return { problem: 'No he podido conectar con la inteligencia de internet.', pause: 30_000 };
    }
  }
}

function failure(status, json) {
  const said = JSON.stringify(json?.errors ?? json ?? '');
  if (/daily free allocation|"code":\s*(3036|4006)/i.test(said)) {
    return { problem: 'Se ha acabado lo gratuito de hoy. Mientras, te entiendo con la inteligencia de este ordenador.', pause: 3_600_000 };
  }
  if ([401, 403].includes(status)) return { problem: 'Cloudflare no reconoce tu clave. Quítala y crea otra.', pause: 600_000 };
  if ([400, 404].includes(status) && /account|route|identifier/i.test(said)) return { problem: 'Cloudflare no encuentra tu cuenta. Revisa el «Account ID».', pause: 600_000 };
  return { problem: `La inteligencia de internet ha fallado con el código ${status}.`, pause: 60_000 };
}

module.exports = { Cloud, actionsIn };
