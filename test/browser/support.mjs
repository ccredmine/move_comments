// Gemeinsame Hilfen der Browser-Tests von redmine_move_comments (Playwright, ES-Modul).
// Aufruf der Tests: siehe Kopf von move_comments_browser_test.mjs.
//
// - Argumente und Umgebungsvariablen (--base, --tools, --accounts)
// - Playwright wird aus dem Werkzeugordner der Testumgebung geladen (test-env/tools/node_modules)
// - Netz nach aussen ist blockiert: erlaubt ist nur die Basisadresse (127.0.0.1) sowie data:/blob:
// - Konten und Passwoerter kommen aus test-env/seed/test-accounts.yml (nichts davon wird ausgegeben)
// - Testdaten (Tickets, Kommentare) werden per REST-Schnittstelle des Wegwerf-Stapels angelegt
//   (Schluessel des Kontos admin aus derselben Datei); Betreffs und Texte beginnen mit [redmine_move_comments].
import { createRequire } from 'node:module';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

export { assert };

export const PREFIX = '[redmine_move_comments]';

export function parseArgs(argv = process.argv.slice(2), env = process.env) {
  const opt = { only: [] };
  for (let i = 0; i < argv.length; i++) {
    if (argv[i].startsWith('--')) opt[argv[i].slice(2)] = argv[++i];
    else opt.only.push(argv[i]);
  }
  opt.base = opt.base || env.MOVE_COMMENTS_BASE;
  opt.tools = opt.tools || env.MOVE_COMMENTS_TOOLS;
  opt.accounts = opt.accounts || env.MOVE_COMMENTS_ACCOUNTS;
  if (!opt.base || !opt.tools) {
    console.error('Aufruf: node test/browser/move_comments_browser_test.mjs --base http://127.0.0.1:13080 --tools <test-env/tools> [--accounts <test-accounts.yml>] [Filter ...]');
    process.exit(2);
  }
  opt.base = new URL(opt.base);
  if (!['127.0.0.1', 'localhost'].includes(opt.base.hostname)) {
    console.error('Die Browser-Tests laufen nur gegen einen lokalen Wegwerf-Stapel (127.0.0.1).');
    process.exit(2);
  }
  opt.tools = path.resolve(opt.tools);
  opt.accounts = path.resolve(opt.accounts || path.join(opt.tools, '..', 'seed', 'test-accounts.yml'));
  return opt;
}

// test-accounts.yml ist bewusst einfach gehalten: login/password/api_key je Eintrag.
export function readAccounts(file) {
  const accounts = {};
  let login = null;
  for (const line of fs.readFileSync(file, 'utf8').split('\n')) {
    const l = line.match(/^\s*-\s*login:\s*(\S+)/);
    const p = line.match(/^\s*password:\s*(\S+)/);
    const k = line.match(/^\s*api_key:\s*(\S+)/);
    if (l) { login = l[1]; accounts[login] = {}; }
    if (p && login) accounts[login].password = p[1];
    if (k && login) accounts[login].apiKey = k[1];
  }
  return accounts;
}

export async function loadPlaywright(toolsDir) {
  const req = createRequire(path.join(toolsDir, 'package.json'));
  return req('playwright');
}

export class Env {
  constructor(opt, playwright) {
    this.opt = opt;
    this.base = opt.base;
    this.pw = playwright;
    this.accounts = readAccounts(opt.accounts);
    this.blocked = [];
    this.contexts = {};
    this.projects = {};
  }

  url(p) { return new URL(p, this.base).href; }

  async start() {
    this.browser = await this.pw.chromium.launch({ headless: true });
  }

  async stop() {
    for (const c of Object.values(this.contexts)) await c.close().catch(() => {});
    if (this.browser) await this.browser.close().catch(() => {});
  }

  async newContext() {
    const ctx = await this.browser.newContext({
      viewport: { width: 1280, height: 1000 }, locale: 'en-US', timezoneId: 'Europe/Berlin', reducedMotion: 'reduce',
    });
    // Nichts ausserhalb des Wegwerf-Stapels laden oder senden.
    await ctx.route('**/*', (route) => {
      const u = new URL(route.request().url());
      if (u.host === this.base.host || u.protocol === 'data:' || u.protocol === 'blob:') return route.fallback();
      this.blocked.push(route.request().url());
      return route.abort();
    });
    return ctx;
  }

  // Eingeloggter Kontext je Konto (Sitzung wird ueber alle Tests wiederverwendet).
  async contextFor(login) {
    if (this.contexts[login]) return this.contexts[login];
    const acc = this.accounts[login];
    if (!acc || !acc.password) throw new Error(`Konto ${login} steht nicht in test-accounts.yml`);
    const ctx = await this.newContext();
    const page = await ctx.newPage();
    await page.goto(this.url('/login'), { waitUntil: 'domcontentloaded' });
    await page.fill('#username', login);
    await page.fill('#password', acc.password);
    await Promise.all([page.waitForLoadState('domcontentloaded'), page.click('#login-submit')]);
    if (new URL(page.url()).pathname.startsWith('/login')) throw new Error(`Anmeldung als ${login} gescheitert`);
    await page.close();
    this.contexts[login] = ctx;
    return ctx;
  }

  // Neue Seite eines angemeldeten Kontos; JavaScript-Fehler der Seite werden gesammelt.
  async page(login = 'admin') {
    const ctx = await this.contextFor(login);
    const page = await ctx.newPage();
    page.setDefaultTimeout(15000);
    page.pageErrors = [];
    page.dialogs = [];
    page.on('pageerror', (e) => page.pageErrors.push(String(e.message || e)));
    // JavaScript-alert() der Seite (F38) mitschreiben und bestaetigen
    page.on('dialog', (d) => { page.dialogs.push(d.message()); d.accept().catch(() => {}); });
    return page;
  }

  // REST-Aufruf mit dem Schluessel des Kontos admin (Testdaten anlegen und lesen).
  async api(pathname, { method = 'GET', body } = {}) {
    const key = this.accounts.admin && this.accounts.admin.apiKey;
    const res = await fetch(this.url(pathname), {
      method,
      headers: { 'X-Redmine-API-Key': key, Accept: 'application/json', ...(body ? { 'Content-Type': 'application/json' } : {}) },
      body: body ? JSON.stringify(body) : undefined,
    });
    if (!res.ok) throw new Error(`REST ${method} ${pathname}: HTTP ${res.status}`);
    return res.status === 204 ? null : res.json();
  }

  // Projekte des Seeds: alpha (Quelle und gleiches Projekt), beta (anderes Projekt).
  async resolveProjects() {
    const data = await this.api('/projects.json?limit=100');
    for (const p of data.projects) this.projects[p.identifier] = { id: p.id, name: p.name };
    for (const need of ['testprojekt-alpha', 'testprojekt-beta']) {
      if (!this.projects[need]) throw new Error(`Testprojekt fehlt: ${need}`);
    }
    this.alpha = this.projects['testprojekt-alpha'];
    this.beta = this.projects['testprojekt-beta'];
  }

  async createIssue(project, subject) {
    const r = await this.api('/issues.json', { method: 'POST', body: { issue: { project_id: project.id, subject: `${PREFIX} ${subject}` } } });
    return r.issue.id;
  }

  // Kommentar (Journal) mit Text anlegen; Autor ist das Konto admin. Liefert die Journal-ID.
  async addNote(issueId, notes) {
    await this.api(`/issues/${issueId}.json`, { method: 'PUT', body: { issue: { notes } } });
    const r = await this.api(`/issues/${issueId}.json?include=journals`);
    const j = r.issue.journals.filter((x) => x.notes === notes).pop();
    if (!j) throw new Error(`Kommentar nicht gefunden in #${issueId}`);
    return j.id;
  }

  async journals(issueId) {
    const r = await this.api(`/issues/${issueId}.json?include=journals`);
    return r.issue.journals;
  }

  // Quellticket mit Kommentar plus Ziele im selben und in einem anderen Projekt.
  async fixture(label) {
    const notes = `${PREFIX} ${label} ${Date.now()}`;
    const source = await this.createIssue(this.alpha, `${label} Quelle`);
    const sameTarget = await this.createIssue(this.alpha, `${label} Ziel gleiches Projekt`);
    const otherTarget = await this.createIssue(this.beta, `${label} Ziel anderes Projekt`);
    const journal = await this.addNote(source, notes);
    return { source, sameTarget, otherTarget, journal, notes };
  }
}

// ---- Testlauf ------------------------------------------------------------------------------

export class Suite {
  constructor(env) { this.env = env; this.tests = []; }

  // test('F41 Beschreibung', async (page, env) => {...}, { user: 'admin' })
  test(name, fn, opts = {}) { this.tests.push({ name, fn, opts }); }

  async run(only = []) {
    let passed = 0;
    const failed = [];
    for (const t of this.tests) {
      if (only.length && !only.some((o) => t.name.includes(o))) continue;
      let page = null;
      try {
        page = t.opts.noPage ? null : await this.env.page(t.opts.user || 'admin');
        await t.fn(page, this.env);
        if (page && !t.opts.allowPageErrors && page.pageErrors.length) {
          throw new Error('JavaScript-Fehler auf der Seite: ' + page.pageErrors.join(' | '));
        }
        console.log(`ok      ${t.name}`);
        passed++;
      } catch (e) {
        console.log(`FEHLER  ${t.name}\n        ${String(e && e.message ? e.message : e).split('\n').join('\n        ')}`);
        failed.push(t.name);
      } finally {
        if (page) await page.close().catch(() => {});
      }
    }
    return { passed, failed };
  }
}

// ---- Hilfen fuer Seiten und Einstellungen -------------------------------------------------------

// Plugin-Einstellungen (Haken) als Administrator setzen; liefert die vorherigen Werte zum Zuruecksetzen.
// pluginId: Plugin, dessen Einstellungsseite bedient wird (Vorgabe: dieses Plugin; fuer den alten journal_navigator
// im Mischbetrieb redmine_journal_navigator).
export async function setPluginSettings(env, values, pluginId = 'redmine_move_comments') {
  const page = await env.page('admin');
  try {
    await page.goto(env.url(`/settings/plugin/${pluginId}`), { waitUntil: 'domcontentloaded' });
    const prev = {};
    for (const [key, on] of Object.entries(values)) {
      const box = page.locator(`input[type="checkbox"][name="settings[${key}]"]`);
      prev[key] = await box.isChecked();
      await box.setChecked(on);
    }
    await Promise.all([page.waitForLoadState('domcontentloaded'), page.click('form input[type="submit"]')]);
    return prev;
  } finally {
    await page.close().catch(() => {});
  }
}

// Ticketseite oeffnen und das Bearbeiten-Formular des Kommentars zeigen (Klick auf "Bearbeiten").
export async function openEditForm(page, env, issueId, journalId) {
  await page.goto(env.url(`/issues/${issueId}`), { waitUntil: 'domcontentloaded' });
  await page.locator(`#change-${journalId} a.icon-edit`).first().evaluate((a) => a.click());
  await page.waitForSelector(`#journal-${journalId}-form input[name="new_issue_id"]`, { state: 'visible' });
}

// Weiteres Bearbeiten-Formular auf derselben Seite oeffnen (ohne neu zu laden): mehrere Formulare gleichzeitig (Q08).
export async function openAnotherEditForm(page, journalId) {
  await page.locator(`#change-${journalId} a.icon-edit`).first().evaluate((a) => a.click());
  await page.waitForSelector(`#journal-${journalId}-form input[name="new_issue_id"]`, { state: 'visible' });
}

export function saveButton(page, journalId) {
  return page.locator(`#journal-${journalId}-form input[type="submit"]`).first();
}

// Wartet (Abfrage alle 50 ms, hoechstens `ms`), bis `fn` etwas Wahres liefert; sonst Fehler mit `what`.
export async function until(fn, what = 'Bedingung', ms = 8000) {
  const t0 = Date.now();
  for (;;) {
    const v = await fn();
    if (v) return v;
    if (Date.now() - t0 > ms) throw new Error(`Zeitueberschreitung beim Warten auf: ${what}`);
    await new Promise((r) => setTimeout(r, 50));
  }
}

// Fangt PUT /journals/:id ab (nichts wird verschoben), zeichnet die Formularfelder auf und antwortet mit leerem JavaScript.
export async function stubJournalUpdate(page, journalId) {
  const calls = [];
  await page.route(new RegExp(`/journals/${journalId}(\\?.*)?$`), async (route) => {
    const req = route.request();
    if (req.method() !== 'PUT' && req.method() !== 'POST') return route.fallback();
    calls.push(new URLSearchParams(req.postData() || ''));
    return route.fulfill({ status: 200, contentType: 'text/javascript; charset=utf-8', body: '' });
  });
  return calls;
}
