'use strict';
// La conexión cifrada con Gmail y las cuentas de la persona. Equivale a MailStore.swift.
const tls = require('node:tls');
const { MailSession, MailError, mailReply } = require('./core/mail');

const GMAIL = { host: 'imap.gmail.com', port: 993, servername: 'imap.gmail.com' };

class Mail {
  /** settings: { mailAccounts } con lectura y escritura: [{ address, password }]. */
  constructor(settings, { server = GMAIL, seconds = 20 } = {}) { Object.assign(this, { settings, server, seconds }); }

  /** Las cuentas entre las que hay que preguntar cuál es la del trabajo o la personal. Vacío si ya se sabe. */
  choices({ place }) {
    const accounts = this.settings.mailAccounts;
    if (!place || accounts.some((account) => account.place === place)) return [];
    const free = accounts.filter((account) => !account.place);
    // Si las demás ya tienen nombre, la que queda es la que se pide.
    if (free.length === 1 && accounts.length > 1) {
      this.setPlace(free[0].address, place);
      return [];
    }
    return free.map(({ address }) => address);
  }

  setPlace(address, place) {
    this.settings.mailAccounts = this.settings.mailAccounts.map((account) => (account.address === address ? { ...account, place } : account));
  }

  async answer(query) {
    const all = this.settings.mailAccounts;
    if (!all.length) return 'Aún no tengo ninguna cuenta de correo. Añade tu Gmail en mis ajustes.';
    const accounts = query.place ? all.filter(({ place }) => place === query.place) : all;
    if (!accounts.length) return `No tengo vinculado tu correo ${query.place === 'trabajo' ? 'del trabajo' : 'personal'}. Añádelo en mis ajustes.`;
    // Las dos cuentas a la vez. Si una falla, se cuenta la otra.
    const results = await Promise.allSettled(accounts.map(({ address, password }) =>
      this.connect((session) => session.read(address, password, query))));
    const read = results.filter(({ status }) => status === 'fulfilled').map(({ value }) => value);
    const problems = results.flatMap(({ reason }, index) => (reason ? [problem(reason, accounts[index].address)] : []));
    return [mailReply(query, read), ...problems].filter(Boolean).join(' ');
  }

  /** Prueba la cuenta y la guarda si funciona. Devuelve el problema o null. */
  async add(address, password) {
    address = address.trim().toLowerCase();
    try {
      await this.connect((session) => session.check(address, password));
    } catch (error) { return problem(error, address); }
    const old = this.settings.mailAccounts.find((account) => account.address === address);
    this.settings.mailAccounts = [...this.settings.mailAccounts.filter((account) => account !== old && account.address !== address), { ...old, address, password }];
    return null;
  }

  remove(address) { this.settings.mailAccounts = this.settings.mailAccounts.filter((account) => account.address !== address); }

  async connect(work) {
    const socket = tls.connect(this.server);
    const limit = setTimeout(() => socket.destroy(new MailError('unavailable')), this.seconds * 1000);
    // El error también llega por receive(); sin esto, uno a destiempo cerraría Alfred.
    socket.on('error', () => {});
    const chunks = socket[Symbol.asyncIterator]();
    try {
      return await work(new MailSession({
        send: (text) => { socket.write(text); },
        receive: async () => (await chunks.next()).value ?? null,
      }));
    } finally {
      clearTimeout(limit);
      socket.destroy();
    }
  }
}

const problem = (error, address) => (error instanceof MailError && error.kind === 'rejected'
  ? `Google no acepta la contraseña de aplicación de ${address}. Crea otra y cámbiala en mis ajustes.`
  : `No he podido leer el correo de ${address}. Comprueba la conexión e inténtalo de nuevo.`);

module.exports = { Mail };
