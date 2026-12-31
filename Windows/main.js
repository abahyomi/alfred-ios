'use strict';
const { app, BrowserWindow, Tray, Menu, Notification, dialog, globalShortcut, ipcMain, nativeTheme, net, powerMonitor, safeStorage, session, shell, utilityProcess } = require('electron');
const { randomUUID } = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { Assistant } = require('./assistant');
const { Brain, modelFor } = require('./brain');
const { Listener } = require('./listener');
const { Mail } = require('./mail');
const { Cloud } = require('./cloud');
const { Notices } = require('./notices');
const { Online } = require('./online');
const { Replies } = require('./replies');
const { SharedFolder } = require('./shared-folder');

const SHORTCUT = 'Control+Shift+Space';
const isHiddenStart = process.argv.includes('--oculto');
const models = app.isPackaged ? path.join(process.resourcesPath, 'modelos') : path.join(__dirname, 'modelos');
const icon = path.join(__dirname, 'icono.png');

app.setAppUserModelId('com.alfred.asistente');
if (!app.requestSingleInstanceLock()) app.quit();
else app.whenReady().then(start);

/** Los ajustes de este ordenador. No se comparten. */
class Settings {
  constructor(file) {
    this.file = file;
    try { this.data = JSON.parse(fs.readFileSync(file, 'utf8')); } catch { this.data = {}; }
  }
  get(key) { return this.data[key]; }
  set(key, value) {
    this.data[key] = value;
    fs.writeFileSync(`${this.file}.tmp`, JSON.stringify(this.data, null, 1));
    fs.renameSync(`${this.file}.tmp`, this.file);
  }

  get city() { return this.get('city') ?? null; }
  set city(value) { this.set('city', value); }

  /** Lo que ya se ha explicado una vez. */
  get told() { return this.get('told') ?? {}; }
  set told(value) { this.set('told', value); }

  /** La clave de Exa, cifrada con la cuenta de Windows. */
  get exaKey() {
    const saved = this.get('exaKey');
    try { return saved ? safeStorage.decryptString(Buffer.from(saved, 'base64')) : null; } catch { return null; }
  }
  set exaKey(value) { this.set('exaKey', value ? safeStorage.encryptString(value).toString('base64') : null); }

  /** La clave de Cloudflare, cifrada igual: { account, token }. */
  get cloudKey() {
    const saved = this.get('cloud');
    try { return saved ? JSON.parse(safeStorage.decryptString(Buffer.from(saved, 'base64'))) : null; } catch { return null; }
  }
  set cloudKey(value) { this.set('cloud', value ? safeStorage.encryptString(JSON.stringify(value)).toString('base64') : null); }

  /** Las cuentas de correo, cifradas igual: [{ address, password }]. */
  get mailAccounts() {
    const saved = this.get('mail');
    try { return saved ? JSON.parse(safeStorage.decryptString(Buffer.from(saved, 'base64'))) : []; } catch { return []; }
  }
  set mailAccounts(value) { this.set('mail', value.length ? safeStorage.encryptString(JSON.stringify(value)).toString('base64') : null); }
}

/** Habla frase a frase: la siguiente se prepara mientras suena la actual. */
class Speaker {
  waiting = new Map();
  constructor(engine, show) { Object.assign(this, { engine, show }); }

  synthesize(sentence) {
    if (!this.engine.isReady) return Promise.resolve(null);
    const id = randomUUID();
    this.engine.send({ type: 'speak', id, sentence });
    return new Promise((resolve) => this.waiting.set(id, resolve));
  }

  async say(sentences, isCurrent) {
    let next = sentences.length ? this.synthesize(sentences[0]) : null;
    for (let index = 0; index < sentences.length; index++) {
      const clip = await next;
      if (!isCurrent()) return;
      next = index + 1 < sentences.length ? this.synthesize(sentences[index + 1]) : null;
      if (!clip?.samples) continue;
      const id = randomUUID();
      const { samples, sampleRate, mouth } = clip;
      this.show('play', { id, samples, sampleRate, mouth });
      // Si la ventana no contesta, no se queda esperando para siempre.
      const longest = setTimeout(() => this.settle(id), samples.length / sampleRate * 1000 + 3000);
      await new Promise((resolve) => this.waiting.set(id, resolve));
      clearTimeout(longest);
      if (!isCurrent()) return;
    }
  }

  settle(id, value = null) {
    this.waiting.get(id)?.(value);
    this.waiting.delete(id);
  }

  stop() {
    this.show('stop');
    for (const id of [...this.waiting.keys()]) this.settle(id);
  }
}

/** El proceso del oído y la voz. Si se cae, se levanta otra vez. */
class Engine {
  isReady = false;
  failures = 0;
  constructor(onMessage, onReady) {
    Object.assign(this, { onMessage, onReady });
    this.launch();
  }

  launch() {
    this.child = utilityProcess.fork(path.join(__dirname, 'engine.js'), [models], { serviceName: 'Voz de Alfred' });
    this.child.on('message', (message) => {
      if (message.type === 'ready') {
        this.isReady = true;
        this.onReady(true);
      } else this.onMessage(message);
    });
    this.child.once('exit', () => {
      this.isReady = false;
      if (this.isClosing) return;
      this.onReady(false);
      if (++this.failures < 4) setTimeout(() => this.launch(), 2000 * this.failures);
    });
  }

  send(message) { if (this.isReady) this.child.postMessage(message); }
  close() {
    this.isClosing = true;
    this.child.kill();
  }
}

function start() {
  const data = app.getPath('userData');
  fs.mkdirSync(data, { recursive: true });
  const settings = new Settings(path.join(data, 'ajustes.json'));
  if (!settings.get('device')) settings.set('device', randomUUID());

  // La carpeta compartida puede traer noticias antes de que exista la ventana.
  let window = null;
  let notices = null;
  let isPainting = false;
  let isQuitting = false;
  let microphone = { isOpen: false, problem: null };
  const show = (channel, value) => { if (window && !window.isDestroyed()) window.webContents.send(channel, value); };
  const open = () => {
    if (window.isMinimized()) window.restore();
    window.show();
    window.focus();
  };

  const shared = new SharedFolder({
    device: { id: settings.get('device'), name: os.hostname(), kind: 'windows' },
    localFile: path.join(data, 'memoria.json'), chosen: settings.get('folder') ?? null, onChange: () => paint(),
  });
  const online = new Online((url, options) => net.fetch(url, options));
  const mail = new Mail(settings);
  const brain = new Brain({
    folder: path.join(data, 'inteligencia'), model: modelFor(os.totalmem()), fetch: (url, options) => net.fetch(url, options), onChange: () => paint(),
    launch: (file) => utilityProcess.fork(path.join(__dirname, 'mind.js'), [file], { serviceName: 'Inteligencia de Alfred' }),
  });
  const cloud = new Cloud(settings, (url, options) => net.fetch(url, options));
  const replies = new Replies({ shared, online, mail, settings, brain, cloud });

  const engine = new Engine((message) => {
    if (message.type === 'heard') listener.heard(message);
    else if (message.type === 'flushed') listener.flushed(message);
    else if (message.type === 'spoken') speaker.settle(message.id, message);
  }, () => updateListening());
  const speaker = new Speaker(engine, show);
  const listener = new Listener((message) => engine.send(message));
  const assistant = new Assistant({
    listener, speaker, replies, shared, listensForName: settings.get('listensForName') ?? true, onChange: () => paint(),
    onCalled: () => { if (!window.isVisible() || window.isMinimized()) window.showInactive(); },
  });
  const updateListening = () => {
    const problem = !engine.isReady ? (engine.failures ? 'El oído y la voz de Alfred no funcionan. Puedes escribirme.' : 'Preparando la voz…') : microphone.problem;
    assistant.setCanListen(engine.isReady && microphone.isOpen, problem);
  };

  /** Junta los cambios seguidos en un solo repintado. */
  function paint() {
    if (isPainting || !window) return;
    isPainting = true;
    setImmediate(() => {
      isPainting = false;
      show('state', view());
    });
  }
  const view = () => ({
    state: assistant.state, partialText: assistant.partialText, isAwaitingName: assistant.isAwaitingName, notice: assistant.notice,
    listensForName: assistant.listensForName, offersSearch: assistant.offersSearch,
    ringing: notices?.ringing ? { title: notices.ringing.title, at: +notices.ringing.at } : null,
    messages: shared.memory.messages.map(({ id, author, text, sources, device }) => ({
      id, author, text, sources, from: device.id === settings.get('device') ? null : device.name })),
    settings: {
      hasKey: Boolean(settings.exaKey), mail: settings.mailAccounts.map(({ address }) => address), city: settings.city?.name ?? null, opensAtLogin: app.getLoginItemSettings({ args: ['--oculto'] }).openAtLogin,
      shortcut: globalShortcut.isRegistered(SHORTCUT), version: app.getVersion(), sharing: shared.status,
      brain: brain.status, cloud: { isOn: Boolean(settings.cloudKey), problem: cloud.problem },
      lessons: shared.memory.lessons.map(({ id, kind, trigger, text }) => ({ id, kind, trigger, text })),
    },
  });

  // MARK: Ventana

  session.defaultSession.setPermissionRequestHandler((contents, permission, answer, details) => {
    answer(permission === 'media' && details.mediaTypes?.every((type) => type === 'audio'));
  });
  window = new BrowserWindow({
    width: 1000, height: 760, minWidth: 380, minHeight: 560, show: false, title: 'Alfred', icon, autoHideMenuBar: true,
    backgroundColor: nativeTheme.shouldUseDarkColors ? '#000000' : '#ffffff',
    webPreferences: { preload: path.join(__dirname, 'preload.js'), sandbox: true, contextIsolation: true, backgroundThrottling: false,
      autoplayPolicy: 'no-user-gesture-required' },
  });
  window.removeMenu();
  window.loadFile(path.join(__dirname, 'ui', 'index.html'));
  window.once('ready-to-show', () => { if (!isHiddenStart) window.show(); });
  window.webContents.setWindowOpenHandler(({ url }) => {
    if (url.startsWith('https://')) shell.openExternal(url);
    return { action: 'deny' };
  });
  window.webContents.on('will-navigate', (event) => event.preventDefault());
  window.webContents.on('render-process-gone', () => window.reload());
  // Al cerrar la ventana, Alfred sigue junto al reloj para poder avisar.
  window.on('close', (event) => {
    if (isQuitting) return;
    event.preventDefault();
    window.hide();
    if (settings.get('explainedTray')) return;
    settings.set('explainedTray', true);
    notify('Alfred sigue aquí, junto al reloj', 'Así puede avisarte y oír su nombre. Para cerrarlo del todo, haz clic derecho en su icono.');
  });

  // MARK: Junto al reloj

  const shown = new Set();
  /** `onAction` recibe la posición del botón y `onReply`, lo escrito. */
  function notify(title, body, { onAction, onReply, onClick = open, ...options } = {}) {
    const notice = new Notification({ title, body, icon, ...options });
    // Sin guardarla, la notificación podría desaparecer antes de que se pulse.
    shown.add(notice);
    const act = (action) => (...values) => {
      shown.delete(notice);
      action?.(...values);
      paint();
    };
    notice.on('click', act(onClick));
    notice.on('action', act((details, index) => onAction?.(details.actionIndex ?? index)));
    notice.on('reply', act((details, text) => onReply?.(details.reply ?? text)));
    // Sin pulsarla se queda en el centro de notificaciones, y desde allí también se puede contestar.
    notice.on('failed', () => shown.delete(notice));
    notice.show();
    if (shown.size > 50) shown.delete(shown.values().next().value);
    return notice;
  }
  const buttons = (...texts) => texts.map((text) => ({ type: 'button', text }));
  function remind({ id, title }, body) {
    notify(title, body, {
      actions: buttons('Hecho', 'En 10 minutos', 'En 1 hora'), hasReply: true, replyPlaceholder: 'Otra hora: «mañana a las 9»', timeoutType: 'never',
      onAction: (index) => replies.answerNotice(id, ['done', 10, 60][index]),
      onReply: (text) => {
        const reply = replies.answerNotice(id, String(text));
        if (reply) notify(reply.replace(/^Hecho\. /, ''));
        else remind({ id, title }, 'No he entendido cuándo. Prueba con «en una hora» o «mañana a las 9».');
      },
    });
  }
  const clock = (date) => date.toLocaleTimeString('es-ES', { hour: 'numeric', minute: '2-digit' });
  let bell = null;
  const tray = new Tray(icon);
  tray.setToolTip('Alfred');
  tray.on('click', open);
  tray.setContextMenu(Menu.buildFromTemplate([
    { label: 'Abrir Alfred', click: open },
    { label: 'Hablar', click: () => { open(); assistant.listenNow(); } },
    { type: 'separator' },
    { label: 'Salir', click: () => app.quit() },
  ]));
  notices = new Notices({
    shared, settings, remind,
    ring: ({ title, at }) => {
      replies.ringing = notices;
      bell?.close();
      bell = notify(title || 'Alarma', clock(at), {
        actions: buttons('Parar', '10 minutos más'), silent: true, timeoutType: 'never', urgency: 'critical',
        onAction: (index) => (index === 0 ? notices.stop() : notices.snooze(10)),
      });
      if (!window.isVisible() || window.isMinimized()) window.showInactive();
      window.flashFrame(true);
      paint();
    },
    missed: ({ title, at }) => notify(title ? `Alarma perdida: ${title}` : 'Alarma perdida', `No pudo sonar a las ${clock(at)} porque el ordenador estaba apagado o suspendido.`),
    silent: () => {
      replies.ringing = null;
      bell?.close();
      bell = null;
      window.flashFrame(false);
      paint();
    },
  });
  globalShortcut.register(SHORTCUT, () => { open(); assistant.listenNow(); });
  if (settings.get('hasRun') === undefined && app.isPackaged) {
    // Sin arrancar con Windows no podría avisar de los recordatorios. Se quita en los ajustes.
    app.setLoginItemSettings({ openAtLogin: true, args: ['--oculto'] });
    settings.set('hasRun', true);
  }

  // MARK: Lo que pide la pantalla

  const actions = {
    ready: () => paint(),
    toggle: () => (notices.ringing ? notices.stop() : assistant.toggleMicrophone()),
    stopAlarm: () => notices.stop(),
    snoozeAlarm: () => notices.snooze(10),
    send: (text) => assistant.send(String(text)),
    listensForName: (value) => {
      settings.set('listensForName', value === true);
      assistant.setListensForName(value === true);
    },
    microphone: (value) => {
      microphone = { isOpen: value.isOpen === true, problem: value.problem ?? null };
      updateListening();
    },
    audio: (samples) => { if (listener.mode !== 'off') engine.send({ type: 'audio', samples }); },
    played: (id) => speaker.settle(id),
    forget: (id) => {
      const lesson = shared.memory.lessons.find((each) => each.id === id);
      if (lesson) shared.own.setLesson({ ...lesson, isDeleted: true });
      paint();
    },
    brain: (action) => { ({ download: () => brain.download(), cancel: () => brain.cancel(), remove: () => brain.remove() })[action]?.(); },
    clear: () => { shared.own.clearMessages(); paint(); },
    opensAtLogin: (value) => { app.setLoginItemSettings({ openAtLogin: value === true, args: ['--oculto'] }); paint(); },
  };
  for (const [name, action] of Object.entries(actions)) ipcMain.on(name, (event, value) => action(value));
  ipcMain.handle('saveKey', async (event, key) => {
    const text = String(key).trim();
    const problem = text ? await online.keyProblem(text) : null;
    if (!problem) settings.exaKey = text;
    paint();
    return problem;
  });
  ipcMain.handle('addMail', async (event, { address, password }) => {
    const problem = await mail.add(String(address), String(password));
    paint();
    return problem;
  });
  ipcMain.handle('saveCloud', async (event, key) => {
    const problem = key ? await cloud.save(String(key.account), String(key.token)) : cloud.remove();
    paint();
    return problem ?? null;
  });
  ipcMain.handle('removeMail', (event, address) => { mail.remove(String(address)); paint(); });
  ipcMain.handle('saveCity', async (event, name) => {
    try {
      settings.city = String(name).trim() ? await online.city(String(name).trim()) : null;
      return null;
    } catch (error) {
      return error.message;
    } finally { paint(); }
  });
  ipcMain.handle('chooseFolder', async () => {
    const { filePaths: [folder] } = await dialog.showOpenDialog(window, { title: 'Elige la carpeta compartida', properties: ['openDirectory'], defaultPath: shared.folder ?? os.homedir() });
    if (!folder) return;
    settings.set('folder', folder);
    shared.choose(folder);
    paint();
  });

  powerMonitor.on('resume', () => {
    shared.refresh();
    notices.check();
  });
  app.on('second-instance', open);
  app.on('before-quit', () => { isQuitting = true; });
  app.on('will-quit', () => {
    globalShortcut.unregisterAll();
    notices.close();
    shared.close();
    engine.close();
    brain.close();
  });
}
