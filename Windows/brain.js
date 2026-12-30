'use strict';
// La inteligencia propia del ordenador: descarga el modelo una vez, lo mantiene abierto y le pregunta. Es gratuita y no saca nada de aquí.
const { createHash, randomUUID } = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');

const HUB = 'https://huggingface.co/unsloth';
/** De mejor a peor. `memory` es la que tiene que tener el ordenador, en gigas. */
const MODELS = [
  { file: 'gemma-4-E2B-it-Q4_K_M.gguf', memory: 12, size: 3106738272, sha: '740185b21d22ceb83a11c3aa62ad5842ef32c70f6096d756bbee85a1e4ec34b8',
    url: `${HUB}/gemma-4-E2B-it-GGUF/resolve/0314792d7f1f7e229411f620751375812bb9faf2/gemma-4-E2B-it-Q4_K_M.gguf` },
  { file: 'Qwen3-1.7B-Q4_K_M.gguf', memory: 8, isSmall: true, size: 1107409472, sha: 'b139949c5bd74937ad8ed8c8cf3d9ffb1e99c866c823204dc42c0d91fa181897',
    url: `${HUB}/Qwen3-1.7B-GGUF/resolve/d7f544eead698dbd1f15126ef60b45a1e1933222/Qwen3-1.7B-Q4_K_M.gguf` },
];

/** El mejor modelo que cabe en este ordenador, o null. Un equipo de 16 GB dice tener algo menos. */
const modelFor = (bytes) => MODELS.find(({ memory }) => bytes / 2 ** 30 > memory - 1.2) ?? null;

const SLOWEST = 25_000;

class Brain {
  /** state: 'none' | 'unfit' | 'downloading' | 'opening' | 'ready' | 'failed' */
  state = 'none';
  progress = 0;
  problem = null;
  waiting = new Map();
  failures = 0;

  /** El modelo pequeño entiende bien, pero al dar consejos se inventa citas. */
  get isSmall() { return Boolean(this.model?.isSmall); }

  /** launch(file) abre el proceso de mind.js; fetch descarga. */
  constructor({ folder, model, launch, fetch, onChange = () => {} }) {
    Object.assign(this, { folder, model, launch, fetch, onChange });
    if (!model) this.state = 'unfit';
    else if (fs.existsSync(this.file)) this.open();
  }

  get file() { return path.join(this.folder, this.model.file); }
  get isReady() { return this.state === 'ready'; }
  get status() { return { state: this.state, progress: this.progress, problem: this.problem, size: this.model?.size ?? 0 }; }

  set(state, problem = null) {
    this.state = state;
    this.problem = problem;
    this.onChange();
  }

  // MARK: Descarga

  /** Sigue por donde se quedó si se cortó la conexión. */
  async download() {
    if (!['none', 'failed'].includes(this.state)) return;
    if (fs.existsSync(this.file)) {
      this.failures = 0;
      return this.open();
    }
    const abort = new AbortController();
    this.stop = () => abort.abort();
    const partial = `${this.file}.parte`;
    this.progress = 0;
    this.set('downloading');
    try {
      fs.mkdirSync(this.folder, { recursive: true });
      const free = fs.statfsSync(this.folder);
      const done = fs.existsSync(partial) ? fs.statSync(partial).size : 0;
      if (free.bavail * free.bsize < this.model.size - done + 1e9) throw new Error('No queda sitio en el disco.');
      for (let attempt = 0; ; attempt++) {
        try {
          await this.fetchInto(partial, abort.signal);
          break;
        } catch (error) {
          if (abort.signal.aborted || attempt === 4) throw error;
          await new Promise((resolve) => setTimeout(resolve, 3000 * (attempt + 1)));
        }
      }
      if (await this.sum(partial) !== this.model.sha) {
        fs.rmSync(partial);
        throw new Error('El archivo ha llegado mal.');
      }
      fs.renameSync(partial, this.file);
      this.open();
    } catch (error) {
      if (abort.signal.aborted) return this.set('none');
      console.error(error);
      this.set('failed', /^(No queda|El archivo)/.test(error.message) ? error.message : 'Se ha cortado la descarga. Al volver a intentarlo sigue por donde iba.');
    }
  }

  async fetchInto(partial, signal) {
    const start = fs.existsSync(partial) ? fs.statSync(partial).size : 0;
    if (start >= this.model.size) return;
    const response = await this.fetch(this.model.url, { signal, headers: start ? { Range: `bytes=${start}-` } : {} });
    if (!response.ok) throw new Error(`Código ${response.status}`);
    const isRest = response.status === 206;
    const output = await fs.promises.open(partial, isRest ? 'a' : 'w');
    let done = isRest ? start : 0;
    try {
      for await (const chunk of response.body) {
        await output.write(chunk);
        done += chunk.length;
        const progress = Math.floor(done / this.model.size * 100);
        if (progress === this.progress) continue;
        this.progress = progress;
        this.onChange();
      }
    } finally { await output.close(); }
    if (done < this.model.size) throw new Error('Incompleto');
  }

  async sum(file) {
    const hash = createHash('sha256');
    for await (const chunk of fs.createReadStream(file, { highWaterMark: 1 << 22 })) hash.update(chunk);
    return hash.digest('hex');
  }

  cancel() { this.stop?.(); }

  /** Borra el modelo para recuperar el espacio. */
  async remove() {
    this.cancel();
    const { child } = this;
    this.close();
    // Windows no deja borrar un archivo que aún está abierto.
    if (child) await new Promise((resolve) => { child.once('exit', resolve); setTimeout(resolve, 5000); });
    for (const file of [this.file, `${this.file}.parte`]) fs.rmSync(file, { force: true, maxRetries: 5, retryDelay: 300 });
    this.set('none');
  }

  // MARK: Preguntarle

  open() {
    this.set('opening');
    const child = this.child = this.launch(this.file);
    child.on('message', (message) => {
      if (message.type === 'ready') this.set('ready');
      else this.settle(message.id, message.result);
    });
    child.once('exit', () => {
      if (this.child !== child) return;
      this.child = null;
      for (const id of [...this.waiting.keys()]) this.settle(id, null);
      if (++this.failures < 3) this.open();
      else this.set('failed', 'No funciona en este ordenador. Alfred te entiende con sus propias reglas.');
    });
  }

  settle(id, result) {
    this.waiting.get(id)?.(result);
    this.waiting.delete(id);
  }

  /** Lo que contesta el modelo, o null si no está o tarda demasiado. */
  think(request, limit = SLOWEST) {
    if (!this.isReady) return Promise.resolve(null);
    const id = randomUUID();
    this.child.postMessage({ type: 'think', id, request });
    return new Promise((resolve) => {
      const timer = setTimeout(() => {
        this.child?.postMessage({ type: 'cancel', id });
        this.settle(id, null);
      }, limit);
      this.waiting.set(id, (result) => {
        clearTimeout(timer);
        resolve(result);
      });
    });
  }

  close() {
    const { child } = this;
    this.child = null;
    child?.kill();
    for (const id of [...this.waiting.keys()]) this.settle(id, null);
  }
}

module.exports = { Brain, MODELS, modelFor };
