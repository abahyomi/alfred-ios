'use strict';
// Lee y escribe la memoria en la carpeta de iCloud Drive (o en la que elija la persona).
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const { execFile } = require('node:child_process');
const { DeviceDocument, readDocument, merge } = require('./core/memory');

const NAME = 'Alfred';
const EVERY = 10_000;
const LARGEST = 5_000_000;

/** La carpeta de iCloud Drive, si iCloud está instalado y con la sesión abierta. */
function iCloudFolder(home = os.homedir()) {
  return ['iCloudDrive', 'iCloud Drive'].map((name) => path.join(home, name)).find((folder) => fs.existsSync(folder)) ?? null;
}

function writeSafely(file, text) {
  // Se escribe aparte y se cambia de nombre: nadie llega a leer un archivo a medias.
  const temporary = `${file}.tmp`;
  fs.writeFileSync(temporary, text);
  fs.renameSync(temporary, file);
}

class SharedFolder {
  /** `localFile` guarda siempre una copia en el ordenador: Alfred recuerda aunque no haya iCloud. */
  constructor({ device, localFile, chosen, onChange }) {
    this.localFile = localFile;
    this.chosen = chosen;
    this.onChange = onChange;
    this.others = new Map();
    this.problem = null;
    this.own = new DeviceDocument(device, this.readLocal(), (text) => {
      writeSafely(localFile, text);
      this.isPending = true;
      this.upload();
    });
    this.isPending = true;
    this.refresh();
    this.timer = setInterval(() => this.refresh(), EVERY);
  }

  readLocal() {
    try { return JSON.parse(fs.readFileSync(this.localFile, 'utf8')); } catch { return {}; }
  }

  /** La carpeta «Alfred», o null si todavía no hay dónde compartir. */
  get folder() {
    const parent = this.chosen ?? iCloudFolder();
    if (!parent) return null;
    return path.basename(parent) === NAME ? parent : path.join(parent, NAME);
  }

  choose(folder) {
    this.chosen = folder;
    this.others.clear();
    this.isPending = true;
    this.refresh();
  }

  get memory() {
    const own = readDocument(this.own.text);
    return merge([own, ...[...this.others.values()].map((each) => each.document)]);
  }

  /** Lo que se cuenta en los ajustes. */
  get status() {
    return {
      folder: this.folder,
      problem: this.problem,
      devices: [...this.others.values()].map(({ document, modified }) => ({ ...document.device, seen: modified })),
    };
  }

  upload() {
    const { folder } = this;
    if (!folder || !this.isPending) return;
    try {
      if (!fs.existsSync(folder)) {
        fs.mkdirSync(folder, { recursive: true });
        // «Conservar siempre en este dispositivo»: lo que llegue del iPhone se descarga solo.
        if (process.platform === 'win32') execFile('attrib', ['+P', folder, '/S', '/D'], () => {});
      }
      writeSafely(path.join(folder, `${this.own.data.device.id}.json`), this.own.text);
      this.isPending = false;
      this.problem = null;
    } catch (error) {
      this.problem = `No puedo escribir en la carpeta compartida (${error.code ?? error.message}).`;
    }
  }

  refresh() {
    this.upload();
    const { folder } = this;
    let names = [];
    try { names = folder ? fs.readdirSync(folder) : []; } catch { return; }
    let hasChanged = false;
    const present = new Set();
    for (const name of names) {
      if (!name.endsWith('.json') || name === `${this.own.data.device.id}.json`) continue;
      present.add(name);
      try {
        const file = path.join(folder, name);
        const { mtimeMs, size } = fs.statSync(file);
        if (this.others.get(name)?.modified === mtimeMs || size > LARGEST) continue;
        const document = readDocument(fs.readFileSync(file, 'utf8'));
        // Si iCloud aún no lo ha bajado del todo, sigue valiendo lo que ya se sabía.
        if (!document || document.device.id === this.own.data.device.id) continue;
        this.others.set(name, { modified: mtimeMs, document });
        hasChanged = true;
      } catch { /* Se vuelve a intentar en la próxima vuelta. */ }
    }
    for (const name of this.others.keys()) if (!present.has(name)) hasChanged = this.others.delete(name) || hasChanged;
    if (hasChanged) this.onChange();
  }

  close() { clearInterval(this.timer); }
}

module.exports = { SharedFolder, iCloudFolder };
