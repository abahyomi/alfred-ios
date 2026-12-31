'use strict';
const { contextBridge, ipcRenderer } = require('electron');

const listen = (channel) => (action) => ipcRenderer.on(channel, (event, value) => action(value));
const tell = (channel) => (value) => ipcRenderer.send(channel, value);
const ask = (channel) => (value) => ipcRenderer.invoke(channel, value);

contextBridge.exposeInMainWorld('alfred', {
  ...Object.fromEntries(['ready', 'toggle', 'send', 'listensForName', 'microphone', 'audio', 'played', 'clear', 'forget', 'brain', 'opensAtLogin', 'stopAlarm', 'snoozeAlarm'].map((name) => [name, tell(name)])),
  ...Object.fromEntries(['saveKey', 'saveCloud', 'addMail', 'removeMail', 'saveCity', 'chooseFolder'].map((name) => [name, ask(name)])),
  onState: listen('state'), onPlay: listen('play'), onStop: listen('stop'),
});
