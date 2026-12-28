'use strict';
// Descarga en modelos/ el oído (Zipformer en español de Kroko) y la voz (davefx de Piper), que pesan demasiado para el repositorio.
const { execFileSync } = require('node:child_process');
const { createHash } = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const releases = 'https://github.com/k2-fsa/sherpa-onnx/releases/download';
const target = path.join(__dirname, 'modelos');
const parts = [
  { url: `${releases}/asr-models/sherpa-onnx-streaming-zipformer-es-kroko-2025-08-06.tar.bz2`, files: {
    'encoder.onnx': 'oido/encoder.onnx', 'decoder.onnx': 'oido/decoder.onnx', 'joiner.onnx': 'oido/joiner.onnx', 'tokens.txt': 'oido/tokens.txt' } },
  { url: `${releases}/tts-models/vits-piper-es_ES-davefx-medium.tar.bz2`, files: { 'es_ES-davefx-medium.onnx': 'voz/voz.onnx', 'tokens.txt': 'voz/tokens.txt' } },
];
const sums = {
  'oido/decoder.onnx': 'd4ce176b94b25f7acc88717bc3f704fcf5d6e131aaac2e0cabab3885541181ee',
  'oido/encoder.onnx': '2d9f5ef87d1a5257f8a6687e21501c56f3aa2fcbfcfab9364dcc4ce4e06ae81b',
  'oido/joiner.onnx': 'dae35df88d676e320fcdb99217328e66dcf722bf11b0f2459e14ddb5b982ded5',
  'oido/tokens.txt': '1be5e0a58e05d06d327df4c6b7b5e4f8aba01da6981eb016fcaceafc6a56680f',
  'voz/tokens.txt': '2619c1a9de1bcf928162f40c583caf39368cfd6b2340c7bcad51dc634411ec36',
  'voz/voz.onnx': '6826f9ac3fb4aac5c89c597f76ff32e84e7a0dea9469a6f18d1d387b696163eb',
};

const sum = (file) => (fs.existsSync(file) ? createHash('sha256').update(fs.readFileSync(file)).digest('hex') : null);

for (const { url, files } of parts) {
  if (Object.values(files).every((file) => sum(path.join(target, file)) === sums[file])) continue;
  const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'alfred-'));
  const name = path.basename(url);
  execFileSync('curl', ['-fsSL', '--retry', '3', '-o', name, url], { cwd: temporary, stdio: 'inherit' });
  execFileSync('tar', ['-xjf', name], { cwd: temporary, stdio: 'inherit' });
  for (const [from, to] of Object.entries(files)) {
    const file = path.join(target, to);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.copyFileSync(path.join(temporary, name.replace('.tar.bz2', ''), from), file);
    if (sum(file) !== sums[to]) throw new Error(`${to} no es el archivo esperado`);
  }
  fs.rmSync(temporary, { recursive: true });
}
