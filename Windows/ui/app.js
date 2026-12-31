'use strict';
const $ = (id) => document.getElementById(id);
const element = (name, properties = {}) => Object.assign(document.createElement(name), properties);

const face = new Face($('face').querySelector('canvas'));
const player = new Player({ onMouth: (shape) => { face.mouth = shape; }, onEnd: alfred.played });
const bell = new Bell();
let view = null;
let shown = '';

// MARK: Pantalla

function status({ state, partialText, isAwaitingName, notice, ringing }) {
  if (ringing && state === 'idle') return isAwaitingName ? 'Di «Alfred, para» o «Alfred, diez minutos más»' : 'Toca la cara para apagarla';
  if (state === 'idle') return notice ?? (isAwaitingName ? 'Di «Alfred» o toca el micrófono' : 'Toca el micrófono y habla');
  if (state === 'listening') return partialText || 'Te escucho… Di «para» cuando quieras terminar';
  return state === 'thinking' ? 'Un momento…' : 'Toca para interrumpir';
}

function paintMessages() {
  const last = view.messages.at(-1);
  const key = `${view.messages.length}|${last?.id}|${view.offersSearch}`;
  if (key === shown) return;
  shown = key;
  $('messages').replaceChildren(...view.messages.flatMap((message, index) => {
    const bubble = element('div', { className: `message ${message.author}` });
    bubble.append(element('span', { textContent: message.text }));
    for (const source of message.sources) bubble.append(element('a', { href: source.url, target: '_blank', textContent: source.title }));
    if (view.offersSearch && message === last) bubble.append(element('button', { className: 'link', textContent: 'Activar la búsqueda en internet', onclick: openSettings }));
    const isNew = message.from && message.from !== view.messages[index - 1]?.from;
    return isNew ? [element('span', { className: `from ${message.author}`, textContent: `Desde ${message.from}` }), bubble] : [bubble];
  }));
  $('messages').scrollTop = $('messages').scrollHeight;
}

const BRAIN = {
  none: ['Alfred puede entenderte por el sentido de lo que dices, charlar y ayudarte con tu agenda. Es gratis y no saca nada de este ordenador.', 'download', 'Descargar'],
  unfit: ['Este ordenador no tiene memoria suficiente para la inteligencia propia. Alfred te entiende con sus propias reglas.'],
  downloading: ['Descargando. Puedes seguir usando Alfred.', 'cancel', 'Parar la descarga'],
  opening: ['Abriéndola. Tarda alrededor de un minuto cada vez que se abre Alfred.', 'remove', 'Quitarla'],
  ready: ['Activa.', 'remove', 'Quitarla'],
  failed: ['', 'download', 'Volver a intentarlo'],
};

function paintBrain({ state, progress, problem, size }) {
  const [text, action, label] = BRAIN[state];
  $('brain-status').textContent = problem ?? (state === 'downloading' ? `${text} ${progress} %` : text);
  $('brain-progress').hidden = state !== 'downloading';
  $('brain-progress').value = progress;
  $('brain-action').hidden = !action;
  $('brain-action').textContent = state === 'none' ? `${label} (${(size / 1e9).toLocaleString('es-ES', { maximumFractionDigits: 1 })} GB)` : label ?? '';
  $('brain-action').onclick = () => alfred.brain(action);
}

function paintSettings() {
  const { hasKey, mail, city, opensAtLogin, shortcut, version, sharing, lessons, brain, cloud } = view.settings;
  paintBrain(brain);
  $('cloud-form').hidden = cloud.isOn;
  $('cloud-remove').hidden = !cloud.isOn;
  if (!$('cloud-status').dataset.isResult || cloud.isOn) $('cloud-status').textContent = `${cloud.isOn ? cloud.problem ?? 'Activa.' : 'Apagada.'} ${CLOUD_NOTE}`;
  $('sharing').textContent = sharing.problem ?? (sharing.folder
    ? `Alfred comparte la conversación, los recordatorios, las tareas y los eventos en ${sharing.folder}.`
    : 'No encuentro iCloud Drive en este ordenador. Instala iCloud para Windows, inicia sesión y activa iCloud Drive; Alfred lo detectará solo.');
  $('devices').replaceChildren(...sharing.devices.map(({ name, seen }) => element('li', {
    textContent: `${name}, visto ${new Date(seen).toLocaleString('es-ES', { dateStyle: 'medium', timeStyle: 'short' })}` })));
  if (document.activeElement !== $('city')) $('city').value = city ?? '';
  $('key-form').hidden = hasKey;
  $('key-remove').hidden = !hasKey;
  if (!$('key-status').dataset.isResult) {
    $('key-status').textContent = hasKey ? 'La búsqueda con Exa está activada.'
      : 'Sin clave, Alfred responde con Wikipedia. Puedes usar la misma que en el iPhone. Exa recibe tus preguntas generales, pero no tus tareas ni tu calendario.';
  }
  $('mail-accounts').replaceChildren(...mail.map((address) => {
    const row = element('li', { textContent: `${address} ` });
    row.append(element('button', { className: 'link', textContent: 'Quitar', ariaLabel: `Quitar ${address}`, onclick: () => alfred.removeMail(address) }));
    return row;
  }));
  $('lessons').replaceChildren(...lessons.map(({ id, kind, trigger, text }) => {
    const row = element('li', { textContent: kind === 'fact' ? `${text} ` : `«${trigger}»: ${text} ` });
    row.append(element('button', { className: 'link', textContent: 'Olvidar', ariaLabel: `Olvidar ${trigger || text}`, onclick: () => alfred.forget(id) }));
    return row;
  }));
  $('login').checked = opensAtLogin;
  $('shortcut').textContent = shortcut ? 'Para hablarle desde cualquier programa, pulsa Ctrl + Mayús + Espacio.' : '';
  $('version').textContent = `Alfred ${version}`;
}

function paint(next) {
  view = next;
  const { state, messages, listensForName } = view;
  document.body.classList.toggle('speaking', state === 'speaking');
  face.setMode(state);
  $('status').textContent = status(view);
  const { ringing } = view;
  $('alarm').hidden = !ringing;
  if (ringing) $('alarm-text').textContent = `${ringing.title || 'Alarma'} · ${new Date(ringing.at).toLocaleTimeString('es-ES', { hour: 'numeric', minute: '2-digit' })}`;
  // Calla mientras se le habla, para poder oír «para».
  bell.isRinging = Boolean(ringing) && state === 'idle';
  $('caption').textContent = messages.findLast((message) => message.author === 'assistant')?.text ?? '¿En qué te ayudo?';
  $('suggestions').hidden = messages.length > 0;
  const isIdle = state === 'idle';
  $('microphone').ariaLabel = isIdle ? 'Hablar' : 'Detener';
  $('icon-microphone').style.display = isIdle ? '' : 'none';
  $('icon-stop').style.display = isIdle ? 'none' : '';
  $('ear').ariaLabel = $('ear').title = listensForName ? 'Dejar de esperar mi nombre' : 'Esperar mi nombre';
  $('ear-off').style.display = listensForName ? 'none' : '';
  paintMessages();
  paintSettings();
}

function openChat(isOpen) {
  document.body.classList.toggle('chat-open', isOpen);
  $('chat-toggle').ariaExpanded = String(isOpen);
  $('chat-toggle').ariaLabel = $('chat-toggle').title = isOpen ? 'Ocultar chat' : 'Mostrar chat';
}

function openSettings() {
  delete $('cloud-status').dataset.isResult;
  delete $('key-status').dataset.isResult;
  $('city-status').textContent = '';
  $('mail-status').textContent = MAIL_NOTE;
  $('settings').showModal();
}

const CLOUD_NOTE = 'Con ella te entiendo y converso mejor. Es gratis, con un límite al día. Cloudflare recibe lo que me dices, pero no tu agenda, tus correos, tus mensajes '
  + 'ni lo que me has enseñado, y dice que no lo guarda ni entrena con ello. No me digas contraseñas.';
const MAIL_NOTE = 'No uses tu contraseña normal: Google te da una de 16 letras solo para Alfred, y puedes anularla cuando quieras. Se guarda cifrada en este '
  + 'ordenador. Alfred no borra ni marca tus correos, pero lo que te cuente queda en la conversación.';

// MARK: Lo que hace la persona

openChat(false);
$('chat-toggle').onclick = () => openChat(!document.body.classList.contains('chat-open'));
$('write').onclick = () => {
  openChat(true);
  // La casilla aún está oculta en este instante.
  setTimeout(() => $('draft').focus(), 50);
};
$('face').onclick = $('microphone').onclick = () => alfred.toggle();
$('alarm-stop').onclick = () => alfred.stopAlarm();
$('alarm-snooze').onclick = () => alfred.snoozeAlarm();
$('ear').onclick = () => alfred.listensForName(!view.listensForName);
$('draft').oninput = () => { $('submit').hidden = !$('draft').value.trim(); };
$('form').onsubmit = (event) => {
  event.preventDefault();
  if (view?.state === 'thinking') return;
  alfred.send($('draft').value);
  $('draft').value = '';
  $('submit').hidden = true;
};
for (const text of ['¿Qué tareas tengo hoy?', 'Eventos importantes', '¿Qué tiempo hace?', 'Resumen del día']) {
  $('suggestions').append(element('button', { textContent: text, onclick: () => alfred.send(text) }));
}

$('settings-open').onclick = openSettings;
$('settings-close').onclick = () => $('settings').close();
$('folder').onclick = () => alfred.chooseFolder();
$('login').onchange = () => alfred.opensAtLogin($('login').checked);
$('city-form').onsubmit = async (event) => {
  event.preventDefault();
  $('city-status').textContent = 'Buscando…';
  $('city').blur();
  $('city-status').textContent = await alfred.saveCity($('city').value) ?? 'Guardada.';
};
$('key-form').onsubmit = async (event) => {
  event.preventDefault();
  if (!$('key').value.trim()) return;
  $('key-status').dataset.isResult = 'true';
  $('key-status').textContent = 'Comprobando la clave…';
  const problem = await alfred.saveKey($('key').value);
  $('key-status').textContent = problem ? `No se ha guardado. ${problem}` : 'Funciona. Ya puedes preguntarle lo que quieras a Alfred.';
  if (!problem) $('key').value = '';
};
$('mail-form').onsubmit = async (event) => {
  event.preventDefault();
  $('mail-status').textContent = 'Comprobando la cuenta…';
  const problem = await alfred.addMail({ address: $('mail-address').value, password: $('mail-password').value });
  $('mail-status').textContent = problem ? `No se ha guardado. ${problem}` : 'Funciona. Pregúntame «¿tengo correos importantes?».';
  if (!problem) $('mail-form').reset();
};
$('cloud-form').onsubmit = async (event) => {
  event.preventDefault();
  $('cloud-status').dataset.isResult = 'true';
  $('cloud-status').textContent = 'Comprobando la clave…';
  const problem = await alfred.saveCloud({ account: $('cloud-account').value, token: $('cloud-token').value });
  if (problem) $('cloud-status').textContent = `No se ha activado. ${problem}`;
  else $('cloud-form').reset();
};
$('cloud-remove').onclick = () => {
  delete $('cloud-status').dataset.isResult;
  alfred.saveCloud(null);
};
$('key-remove').onclick = () => {
  delete $('key-status').dataset.isResult;
  alfred.saveKey('');
};
// Se borra al segundo clic, para que no ocurra sin querer.
$('clear').onclick = () => {
  const button = $('clear');
  if (button.dataset.isSure) alfred.clear();
  button.dataset.isSure = button.dataset.isSure ? '' : 'true';
  button.textContent = button.dataset.isSure ? 'Pulsa otra vez para borrarla del todo' : 'Conversación borrada';
};
$('settings').onclose = () => {
  $('clear').dataset.isSure = '';
  $('clear').textContent = 'Borrar la conversación en todos los dispositivos';
};

alfred.onState(paint);
alfred.onPlay((clip) => player.play(clip));
alfred.onStop(() => player.stop());
alfred.ready();
new Microphone({ onSamples: alfred.audio, onStatus: alfred.microphone });
