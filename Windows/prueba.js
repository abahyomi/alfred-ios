'use strict';
// Recorre la app instalada con un micrófono simulado. Uso: node prueba.js <Alfred.exe> <carpeta de capturas>
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const assert = require('node:assert/strict');
const { _electron } = require('playwright-core');
const sherpa = require('sherpa-onnx-node');
const { spanish } = require('./core/phonemes');

const [executablePath, captures] = process.argv.slice(2);
const folder = fs.mkdtempSync(path.join(os.tmpdir(), 'alfred-prueba-'));
const microphone = path.join(folder, 'microfono.wav');
const RATE = 22050;

/** Una grabación en la que se oye cada frase en su segundo. */
function record(phrases) {
  const model = path.join(__dirname, 'modelos', 'voz');
  const voice = new sherpa.OfflineTts({ model: { vits: { model: path.join(model, 'voz.onnx'), tokens: path.join(model, 'tokens.txt') }, numThreads: 2 } });
  const samples = Float32Array.from({ length: RATE * 60 }, () => (Math.random() - 0.5) * 0.004);
  for (const [second, text] of phrases) {
    const codes = Array.from(spanish(text), (character) => character.codePointAt(0));
    voice.generate({ text, generationConfig: { phonemeCodepoints: [codes] } }).samples.forEach((sample, index) => { samples[second * RATE + index] += sample * 0.7; });
  }
  const pcm = Int16Array.from(samples, (sample) => Math.max(-1, Math.min(1, sample)) * 32767);
  const header = Buffer.alloc(44);
  header.write('RIFF', 0); header.writeUInt32LE(36 + pcm.byteLength, 4); header.write('WAVEfmt ', 8); header.writeUInt32LE(16, 16);
  header.writeUInt16LE(1, 20); header.writeUInt16LE(1, 22); header.writeUInt32LE(RATE, 24); header.writeUInt32LE(RATE * 2, 28);
  header.writeUInt16LE(2, 32); header.writeUInt16LE(16, 34); header.write('data', 36); header.writeUInt32LE(pcm.byteLength, 40);
  fs.writeFileSync(microphone, Buffer.concat([header, Buffer.from(pcm.buffer)]));
}

(async () => {
  fs.mkdirSync(captures, { recursive: true });
  record([[25, 'Alfred, ¿qué tareas tengo hoy?'], [42, 'Muchas gracias']]);
  const data = path.join(folder, 'datos');
  const shared = path.join(folder, 'Alfred');
  fs.mkdirSync(data);
  fs.mkdirSync(shared);
  fs.writeFileSync(path.join(data, 'ajustes.json'), JSON.stringify({ device: 'pc', folder: shared, hasRun: true }));
  const at = (minutes) => new Date(Date.now() + minutes * 6e4).toISOString().replace(/\.\d+Z$/, 'Z');
  fs.writeFileSync(path.join(shared, 'iphone.json'), JSON.stringify({
    format: 1, device: { id: 'iphone', name: 'el iPhone', kind: 'iphone' }, updatedAt: at(0),
    messages: [{ id: '1', author: 'person', text: '¿Qué tareas tengo hoy?', at: at(-3) }, { id: '2', author: 'assistant', text: 'Tienes una tarea para hoy: Comprar pan.', at: at(-3) }],
    reminders: [], changes: [], agenda: { readAt: at(0), events: [{ id: 'e', title: 'Dentista', start: at(1440), end: at(1500), isAllDay: false, isImportant: true }], tasks: [{ id: 'a', title: 'Comprar pan', due: at(0), hasTime: false }] },
  }));

  const app = await _electron.launch({ executablePath, args: [`--user-data-dir=${data}`, '--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream',
    `--use-file-for-fake-audio-capture=${microphone}%noloop`] });
  const page = await app.firstWindow();
  page.on('pageerror', (error) => console.log('::error::', error.message));
  const status = page.locator('#status');
  const caption = page.locator('#caption');
  const capture = (name) => page.screenshot({ path: path.join(captures, `${name}.png`) });
  const wait = (locator, text, timeout) => locator.filter({ hasText: text }).waitFor({ timeout });
  try {
    await wait(status, 'Di «Alfred»', 24_000);
    await capture('1-espera');
    await wait(status, 'Toca para interrumpir', 30_000);
    await page.waitForTimeout(600);
    await capture('2-responde');
    await wait(caption, 'Tienes una tarea para hoy: Comprar pan', 1000);
    await wait(status, 'Te escucho', 15_000);
    await capture('3-escucha');
    await wait(caption, 'De nada', 25_000);
    await wait(status, 'Di «Alfred»', 15_000);
    await page.click('#write');
    await page.fill('#draft', 'Recuérdame en un minuto beber agua');
    await page.keyboard.press('Enter');
    await wait(caption, '«Beber agua»', 10_000).catch(() => {});
    await page.waitForTimeout(500);
    await capture('4-chat');
    const own = () => JSON.parse(fs.readFileSync(path.join(shared, 'pc.json'), 'utf8'));
    assert.equal(own().reminders[0].title, 'Beber agua');
    assert.equal(own().messages.length, 6);
    const say = async (text, reply, longest = 10_000) => {
      const before = await page.locator('#messages .assistant').count();
      await page.fill('#draft', text);
      await page.keyboard.press('Enter');
      await page.locator('#messages .assistant').nth(before).filter({ hasText: reply }).waitFor({ timeout: longest });
      await wait(status, 'Di «Alfred»', 60_000);
    };
    await say('Cancela el dentista', '¿Borro el evento «Dentista»');
    await say('Sí', 'He borrado el evento «Dentista»');
    await say('Crea un evento cena con Ana mañana a las 9 de la noche', 'He apuntado «Cena con Ana» en tu calendario para mañana a las 21:00');
    assert.deepEqual(own().changes.map((each) => [each.title, each.isDeleted]), [['Dentista', true], ['Cena con Ana', false]]);
    await say('Aprende que mi madre se llama Ana', 'Aprendido: tu madre se llama Ana');
    await say('¿Cómo se llama mi madre?', 'Tu madre se llama Ana');
    await say('Cuando diga modo trabajo, dime la hora y mis tareas', 'Cuando digas «modo trabajo»');
    await say('Modo trabajo', /(Son las|Es la) .*Beber agua|(Son las|Es la) .*tarea/);
    await capture('8-aprende');
    await say('Pon una alarma en un minuto', 'Alarma puesta para');
    await page.locator('#alarm').waitFor({ timeout: 80_000 });
    await page.waitForTimeout(500);
    await capture('6-alarma');
    await page.click('#alarm-stop');
    await page.locator('#alarm').waitFor({ state: 'hidden', timeout: 3000 });
    await page.click('#settings-open');
    await page.waitForTimeout(400);
    await capture('5-ajustes');
    await page.locator('#lessons li').nth(1).waitFor({ timeout: 3000 });
    await page.locator('#mail-form').scrollIntoViewIfNeeded();
    await page.locator('#clear').scrollIntoViewIfNeeded();
    await capture('7-correo');
    // La inteligencia propia: descargarla, abrirla y entender lo que las reglas no saben.
    await page.locator('#brain-action').scrollIntoViewIfNeeded();
    await page.click('#brain-action');
    await wait(page.locator('#brain-status'), /\d+ %/, 60_000);
    await capture('9-descarga');
    await wait(page.locator('#brain-status'), 'Activa', 600_000);
    await capture('10-inteligencia');
    await page.click('#settings-close');
    await say('Pega un silbido mañana a las cinco para recoger a la niña', /Te recordaré «Recoger a la niña» mañana a las 17:00/, 40_000);
    await say('¿Voy muy liado mañana?', /Cena con Ana/, 40_000);
    await say('Al final no ceno con Ana', '¿Borro el evento «Cena con Ana»', 40_000);
    await say('No', 'no borro nada');
    await say('Hoy ha sido un día horrible', /\S/, 60_000);
    await say('¿Me da tiempo a ir al gimnasio mañana antes de la cena?', /gimnasio/, 90_000);
    await capture('11-entiende');
    await page.waitForTimeout(8000);
    assert.match(fs.readFileSync(path.join(data, 'ajustes.json'), 'utf8'), /Beber agua\|/);
    console.log('Todo funciona');
  } catch (error) {
    await capture('fallo');
    console.log(`::error::${await status.textContent()} | ${await caption.textContent()} | ${error.message.split('\n')[0]}`);
    process.exitCode = 1;
  }
  await app.evaluate(({ app: running }) => running.quit()).catch(() => {});
  setTimeout(() => process.exit(), 3000);
})();
