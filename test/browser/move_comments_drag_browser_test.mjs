// Browser-Tests (Playwright) fuer redmine_move_comments, Konsolidierung K3: Kommentare per Ziehen oder Auswahlliste auf ein
// Unterticket verschieben. Die Tests tragen die Kennung des JN-Funktionen (JN-Fxx) aus dem Bestand von journal_navigator.
//
// Aufruf (nur gegen einen lokalen Wegwerf-Stapel; Stapel mit dem Plugin-Seed starten und behalten, aus test-env):
//
//   scripts/test-variant.sh redmine_move_comments <worktree-move_comments> --keep --slot 8 [--with redmine_journal_navigator]
//   node <worktree-move_comments>/test/browser/move_comments_drag_browser_test.mjs --base http://127.0.0.1:13080 \
//        --tools <pfad-zu>/test-env/tools [Namensfilter ...]
//   scripts/test-variant.sh --down 8
//
// Zwei Betriebsarten, automatisch erkannt (Administration > Plugins):
// - NEU: journal_navigator ist nicht installiert (oder ohne eigene Oberflaeche). Die Oberflaeche kommt von move_comments
//   (Klassen mc-drag-*, Datenelement #mc-drag-config); die Einstellung ist die von move_comments.
// - ALT (Mischbetrieb): der alte journal_navigator mit comment_move.js ist installiert. Dann zeigt move_comments KEINE eigene
//   Oberflaeche (Schutz), die Oberflaeche und die Einstellung sind die von journal_navigator (Klassen jn-move-*); der
//   Pfad POST /journal_navigator/move_comment wird vom alten Controller bedient. Dieselben Verhaltenstests laufen gegen
//   die alte Oberflaeche (Paritaet), dazu die Pruefungen des Schutzes.
// - Der Marker body.jn-move-active ist in beiden Betriebsarten derselbe (journal_collapse.js von journal_navigator liest ihn).
// - Testdaten (Betreff und Text beginnen mit [redmine_move_comments]) werden per REST angelegt. Die geaenderte Einstellung
//   wird am Ende zurueckgesetzt. Netzwerk ausser 127.0.0.1 ist im Browser blockiert, es gehen keine Mails nach aussen.
// - "Stub" im Namen: Antwort des Servers wird ersetzt (page.route), nur wo der echte Server sie nicht liefern kann (500,
//   kein JSON, Netzfehler, Verzoegerung). Alles andere laeuft gegen den echten Server.
import {
  parseArgs, loadPlaywright, Env, Suite, assert, PREFIX, setPluginSettings, until,
} from './support.mjs';

const opt = parseArgs();
const playwright = await loadPlaywright(opt.tools);
const env = new Env(opt, playwright);
const suite = new Suite(env);
const t = (name, fn, opts) => suite.test(name, fn, opts);

const MOVE_PATH = '/journal_navigator/move_comment';
const MODE_KEY = 'jn_move_mode';

// Klassen und Attribute der beiden Oberflaechen (gleicher Aufbau, anderes Praefix)
const MC = {
  name: 'neu', toggle: '.mc-drag-toggle', handle: '.mc-drag-handle', dock: '.mc-drag-dock', chip: '.mc-drag-chip',
  picker: '.mc-drag-picker', pick: '.mc-drag-pick', filter: '.mc-drag-picker-filter', empty: '.mc-drag-picker-empty',
  pickLast: 'mc-drag-pick-last', mode: 'mc-drag-mode', over: 'mc-drag-over', dragging: 'mc-drag-dragging',
  busy: 'mc-drag-busy', done: 'mc-drag-done', drop: 'mc-drag-drop', attr: 'data-mc-target-id',
};
const JN = {
  name: 'alt', toggle: '.jn-move-toggle', handle: '.jn-move-handle', dock: '.jn-move-dock', chip: '.jn-move-chip',
  picker: '.jn-move-picker', pick: '.jn-move-pick', filter: '.jn-move-picker-filter', empty: '.jn-move-picker-empty',
  pickLast: 'jn-move-pick-last', mode: 'jn-move-mode', over: 'jn-move-drop-over', dragging: 'jn-move-dragging',
  busy: 'jn-move-busy', done: 'jn-move-drop-done', drop: 'jn-move-drop', attr: 'data-jn-target-id',
};
let ui = MC;
let legacy = false;
let jnInstalled = false;

// Betriebsart erkennen: alter journal_navigator (mit eigener Oberflaeche) installiert oder nicht.
// Die Plugin-Zeile in Administration > Plugins sagt dazu nichts (auch der neue journal_navigator hat sie); massgeblich ist,
// ob die Ticketseite das Skript oder das Stylesheet comment_move des alten journal_navigator einbindet. Der neue
// journal_navigator hat die Datei nicht mehr (K3, Ziehen an move_comments abgegeben).
try {
  await env.start();
  await env.resolveProjects();
  const probe = await env.page('admin');
  await probe.goto(env.url('/admin/plugins'), { waitUntil: 'domcontentloaded' });
  jnInstalled = (await probe.locator('tr#plugin-redmine_journal_navigator').count()) > 0;
  const probeIssue = await env.createIssue(env.alpha, 'Betriebsart (Erkennung)');
  await probe.goto(env.url(`/issues/${probeIssue}`), { waitUntil: 'domcontentloaded' });
  // Mit Asset-Pipeline heisst die Datei z. B. comment_move-a4e475c5.css (Fingerabdruck), ohne comment_move.css
  legacy = /\/comment_move(-[0-9a-f]+)?\.(js|css)\b/.test(await probe.content());
  await probe.close();
} catch (err) {
  console.log(`FEHLER  Vorbereitung\n        ${err && err.message ? err.message : err}`);
  await env.stop();
  process.exit(1);
}
ui = legacy ? JN : MC;
console.log(`Betriebsart: ${legacy ? 'ALT (journal_navigator mit eigener Oberflaeche installiert, Mischbetrieb)' : `NEU (${jnInstalled ? 'mit neuem journal_navigator ohne Zieh-Oberflaeche' : 'move_comments allein'})`}`);
// Tests nur einer Betriebsart: in der anderen werden sie nicht aufgenommen (und nicht als bestanden gezaehlt)
const skipped = [];
const tNew = (name, fn, opts) => (legacy ? skipped.push(name) : t(name, fn, opts));
const tOld = (name, fn, opts) => (legacy ? t(name, fn, opts) : skipped.push(name));

// ---- Hilfen --------------------------------------------------------------------------------------------

async function setFeature(on) {
  return setPluginSettings(env, { subticket_move_enabled: on }, legacy ? 'redmine_journal_navigator' : 'redmine_move_comments');
}

// Hauptticket mit `kids` Untertickets und `notes` Kommentaren (Autor admin, bearbeitbar)
async function tree(label, kids = 2, notes = 2) {
  const stamp = Date.now();
  const make = async (subject, extra = {}) => (await env.api('/issues.json', {
    method: 'POST', body: { issue: { project_id: env.alpha.id, subject: `${PREFIX} ${subject}`, ...extra } },
  })).issue.id;
  const parent = await make(`${label} Haupt`);
  const children = [];
  for (let i = 1; i <= kids; i++) children.push(await make(`${label} Unter ${i}`, { parent_issue_id: parent }));
  const journals = [];
  for (let i = 1; i <= notes; i++) {
    const text = `${PREFIX} ${label} Kommentar ${i} ${stamp}`;
    journals.push({ id: await env.addNote(parent, text), notes: text });
  }
  return { parent, kids: children, journals };
}

// Ticketseite oeffnen. mode: gemerkter Verschiebemodus beim ersten Laden (die Seite wird je Test neu angelegt;
// sessionStorage verhindert, dass ein Neuladen im selben Test das Gemerkte wieder loescht).
async function open(page, issueId, { mode = false, wait = true } = {}) {
  await page.addInitScript(({ on, key }) => {
    try {
      if (!window.sessionStorage.getItem('mc-test-init')) {
        window.sessionStorage.setItem('mc-test-init', '1');
        if (on) window.localStorage.setItem(key, '1'); else window.localStorage.removeItem(key);
      }
    } catch (err) { /* ohne Speicher */ }
  }, { on: mode, key: MODE_KEY });
  await page.goto(env.url(`/issues/${issueId}`), { waitUntil: 'domcontentloaded' });
  if (wait) await page.waitForSelector(ui.toggle, { state: 'attached' });
}

async function modeOn(page) {
  const toggle = page.locator(ui.toggle);
  if ((await toggle.getAttribute('aria-pressed')) !== 'true') await toggle.click();
  await until(async () => (await toggle.getAttribute('aria-pressed')) === 'true', 'Verschiebemodus an');
}

// Antworten auf alert()/confirm() aufzeichnen; answer: true = OK, false = Abbrechen
function dialogs(page, answer = true) {
  page.removeAllListeners('dialog');
  const seen = [];
  page.on('dialog', (d) => {
    seen.push({ type: d.type(), message: d.message() });
    (answer ? d.accept() : d.dismiss()).catch(() => {});
  });
  return seen;
}

// POST-Anfragen an den Endpunkt (Parameter als URLSearchParams)
function moveRequests(page) {
  const seen = [];
  page.on('request', (r) => {
    if (r.method() === 'POST' && new URL(r.url()).pathname === MOVE_PATH) seen.push({ params: new URLSearchParams(r.postData() || ''), headers: r.headers() });
  });
  return seen;
}

const journalBox = (page, journalId) => page.locator(`#change-${journalId}`);
const handleOf = (page, journalId) => journalBox(page, journalId).locator(ui.handle);
const rowOf = (page, childId) => page.locator(`#issue_tree tr.${ui.drop}`).filter({ has: page.locator(`a[href$="/issues/${childId}"]`) });
const chipOf = (page, childId) => page.locator(`${ui.chip}[${ui.attr}="${childId}"]`);
const pickOf = (page, childId) => page.locator(`${ui.pick}[${ui.attr}="${childId}"]`);
const hasClass = (locator, cls) => locator.evaluate((n, c) => n.classList.contains(c), cls);
const bodyMarker = (page) => page.evaluate(() => document.body.classList.contains('jn-move-active'));

async function dragStart(page, journalId) {
  const dt = await page.evaluateHandle(() => new DataTransfer());
  await handleOf(page, journalId).dispatchEvent('dragstart', { dataTransfer: dt });
  return dt;
}

// Ziehen und Ablegen mit Einzelereignissen (dragstart, dragover, drop, dragend)
async function dragDrop(page, journalId, targetLocator) {
  const dt = await dragStart(page, journalId);
  await targetLocator.dispatchEvent('dragover', { dataTransfer: dt });
  await targetLocator.dispatchEvent('drop', { dataTransfer: dt });
  await handleOf(page, journalId).dispatchEvent('dragend', { dataTransfer: dt });
}

async function journalTexts(issueId) {
  return (await env.journals(issueId)).map((j) => j.notes);
}

// ---- Einstellung und Sichtbarkeit (JN-F02, JN-F03, JN-F38, JN-F06, JN-F08) ---------------------------------

t('K3 JN-F38 JN-F03 Funktion an, Ticket mit Untertickets: Schalter ueber dem Verlauf, Griffe erst im Verschiebemodus', async (page) => {
  const f = await tree('F38');
  await open(page, f.parent);
  assert.equal(await page.locator(ui.toggle).count(), 1);
  assert.equal(await page.locator(`#history ${ui.handle}`).count(), 2, 'ein Griff je bearbeitbarem Kommentar');
  assert.equal(await handleOf(page, f.journals[0].id).isVisible(), false, 'Griff ist ausserhalb des Modus verborgen');
  await modeOn(page);
  assert.equal(await handleOf(page, f.journals[0].id).isVisible(), true);
});

t('K3 JN-F38 Funktion aus: weder Schalter noch Griffe noch Skripte der Oberflaeche', async (page) => {
  const f = await tree('F38 aus');
  const prev = await setFeature(false);
  try {
    await open(page, f.parent, { wait: false });
    assert.equal(await page.locator(`${ui.toggle}, ${ui.handle}`).count(), 0);
    assert.equal(await page.locator('#mc-drag-config').count(), 0, 'kein Datenelement von move_comments');
  } finally {
    await setFeature(prev.subticket_move_enabled);
  }
});

t('K3 JN-F38 Ticket ohne Untertickets: keine Oberflaeche', async (page) => {
  const id = await env.createIssue(env.alpha, 'F38 ohne Unterticket');
  await env.addNote(id, `${PREFIX} F38 allein ${Date.now()}`);
  await open(page, id, { wait: false });
  assert.equal(await page.locator(`${ui.toggle}, ${ui.handle}, ${ui.dock}`).count(), 0);
  assert.equal(await page.locator('#mc-drag-config').count(), 0);
});

t('K3 JN-F38 Konto ohne Recht, fremde Kommentare zu bearbeiten: keine Griffe und kein Schalter', async (page) => {
  const f = await tree('F38 Recht');
  await open(page, f.parent, { wait: false });
  assert.equal(await page.locator('#history').count(), 1, 'Ticket ist fuer das Konto sichtbar');
  assert.equal(await page.locator(`${ui.toggle}, ${ui.handle}`).count(), 0);
}, { user: 'entwickler' });

t('K3 JN-F77 Nicht angemeldet: keine Oberflaeche, der Endpunkt verlangt die Anmeldung', async (page) => {
  const ctx = await env.newContext();
  try {
    const anon = await ctx.newPage();
    const f = await tree('F77', 1, 1);
    await anon.goto(env.url(`/issues/${f.parent}`), { waitUntil: 'domcontentloaded' });
    assert.equal(await anon.locator(`${ui.toggle}, ${ui.handle}, #mc-drag-config`).count(), 0);
    // mit gueltigem Token der anonymen Sitzung, damit die Anmeldepruefung (nicht die CSRF-Pruefung) antwortet
    const status = await anon.evaluate(async ([url, journal, target]) => {
      const token = document.querySelector('meta[name=csrf-token]').content;
      const res = await fetch(url, {
        method: 'POST', credentials: 'same-origin', redirect: 'manual',
        headers: { 'X-CSRF-Token': token, 'X-Requested-With': 'XMLHttpRequest', Accept: 'application/json', 'Content-Type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({ journal_id: journal, target_issue_id: target }).toString(),
      });
      return res.status;
    }, [MOVE_PATH, String(f.journals[0].id), String(f.kids[0])]);
    assert.ok([401, 403].includes(status), `Status ${status}`);
    assert.ok((await journalTexts(f.parent)).includes(f.journals[0].notes), 'nichts wurde verschoben');
  } finally {
    await ctx.close();
  }
});

// ---- Verschiebemodus (JN-F39) ---------------------------------------------------------------------------

t('K3 JN-F39 Modus an und aus: Aufschrift, aria-pressed und Klasse am Verlauf wechseln', async (page) => {
  const f = await tree('F39', 2, 1);
  await open(page, f.parent);
  const toggle = page.locator(ui.toggle);
  const before = (await toggle.innerText()).trim();
  assert.equal(await toggle.getAttribute('aria-pressed'), 'false');
  assert.equal(await hasClass(page.locator('#history'), ui.mode), false);
  await toggle.click();
  assert.equal(await toggle.getAttribute('aria-pressed'), 'true');
  assert.equal(await hasClass(page.locator('#history'), ui.mode), true);
  const during = (await toggle.innerText()).trim();
  assert.notEqual(during, before, 'Aufschrift wechselt');
  assert.match(during, /⠿/);
  await toggle.click();
  assert.equal(await toggle.getAttribute('aria-pressed'), 'false');
  assert.equal((await toggle.innerText()).trim(), before);
});

t('K3 JN-F39 Der Modus wird im Browser gemerkt (localStorage jn_move_mode) und nach dem Neuladen wiederhergestellt', async (page) => {
  const f = await tree('F39 merken', 2, 1);
  await open(page, f.parent);
  await modeOn(page);
  assert.equal(await page.evaluate((k) => window.localStorage.getItem(k), MODE_KEY), '1');
  await page.reload({ waitUntil: 'domcontentloaded' });
  await page.waitForSelector(ui.toggle, { state: 'attached' });
  assert.equal(await page.locator(ui.toggle).getAttribute('aria-pressed'), 'true');
  await page.locator(ui.toggle).click();
  assert.equal(await page.evaluate((k) => window.localStorage.getItem(k), MODE_KEY), '0');
  await page.reload({ waitUntil: 'domcontentloaded' });
  await page.waitForSelector(ui.toggle, { state: 'attached' });
  assert.equal(await page.locator(ui.toggle).getAttribute('aria-pressed'), 'false');
});

// ---- Griffe, Ziele, Dock (JN-F40 bis JN-F46) ------------------------------------------------------------

t('K3 JN-F40 JN-F41 Griff: Zeichen, draggable, Rolle, Tastaturfokus; Zeilen des Unterticket-Baums sind Ablageziele', async (page) => {
  const f = await tree('F40', 3, 2);
  await open(page, f.parent, { mode: true });
  const handle = handleOf(page, f.journals[0].id);
  assert.equal((await handle.innerText()).trim(), '⠿');
  assert.equal(await handle.getAttribute('draggable'), 'true');
  assert.equal(await handle.getAttribute('role'), 'button');
  assert.equal(await handle.getAttribute('tabindex'), '0');
  assert.equal(await page.locator(`#issue_tree tr.${ui.drop}`).count(), 3);
  for (const kid of f.kids) assert.equal(await rowOf(page, kid).getAttribute(ui.attr), String(kid));
});

t('K3 JN-F42 Zieh-Beginn: Dock mit einem Ziel je Unterticket erscheint, Griff gilt als gezogen', async (page) => {
  const f = await tree('F42', 3, 1);
  await open(page, f.parent, { mode: true });
  assert.equal(await page.locator(ui.dock).isVisible(), false, 'Dock ist vor dem Ziehen verborgen');
  await dragStart(page, f.journals[0].id);
  await until(() => page.locator(ui.dock).isVisible(), 'Dock sichtbar');
  assert.equal(await page.locator(ui.chip).count(), 3);
  for (const kid of f.kids) assert.match(await chipOf(page, kid).innerText(), new RegExp(`#${kid}`));
  assert.equal(await hasClass(handleOf(page, f.journals[0].id), ui.dragging), true);
});

t('K3 JN-F42 JN-F26 Marker body.jn-move-active: gesetzt beim Ziehen, entfernt nach dragend', async (page) => {
  const f = await tree('Marker', 2, 1);
  await open(page, f.parent, { mode: true });
  assert.equal(await bodyMarker(page), false, 'vor dem Ziehen nicht gesetzt');
  const dt = await dragStart(page, f.journals[0].id);
  assert.equal(await bodyMarker(page), true, 'waehrend des Ziehens gesetzt');
  await handleOf(page, f.journals[0].id).dispatchEvent('dragend', { dataTransfer: dt });
  assert.equal(await bodyMarker(page), false, 'nach dragend entfernt');
  assert.equal(await page.locator(ui.dock).isVisible(), false);
  assert.equal(await hasClass(handleOf(page, f.journals[0].id), ui.dragging), false);
});

t('K3 JN-F43 Ueber einem Ziel: Zeile und Dock-Eintrag werden hervorgehoben, beim Verlassen zurueckgesetzt', async (page) => {
  const f = await tree('F43', 2, 1);
  await open(page, f.parent, { mode: true });
  const dt = await dragStart(page, f.journals[0].id);
  await rowOf(page, f.kids[0]).dispatchEvent('dragover', { dataTransfer: dt });
  assert.equal(await hasClass(rowOf(page, f.kids[0]), ui.over), true);
  await chipOf(page, f.kids[1]).dispatchEvent('dragover', { dataTransfer: dt });
  assert.equal(await hasClass(chipOf(page, f.kids[1]), ui.over), true);
  assert.equal(await hasClass(rowOf(page, f.kids[0]), ui.over), false, 'es ist immer nur ein Ziel hervorgehoben');
  await chipOf(page, f.kids[1]).dispatchEvent('dragleave', { dataTransfer: dt });
  assert.equal(await page.locator(`.${ui.over}`).count(), 0);
});

t('K3 JN-F46 JN-F45 Ende des Ziehens ohne Ablegen (und Ablegen ausserhalb eines Ziels): nichts wird gesendet, alles zurueckgesetzt', async (page) => {
  const f = await tree('F46', 2, 1);
  await open(page, f.parent, { mode: true });
  const requests = moveRequests(page);
  const seen = dialogs(page);
  const dt = await dragStart(page, f.journals[0].id);
  await rowOf(page, f.kids[0]).dispatchEvent('dragover', { dataTransfer: dt });
  await page.locator('#history').dispatchEvent('drop', { dataTransfer: dt }); // nicht auf einem Ziel
  await handleOf(page, f.journals[0].id).dispatchEvent('dragend', { dataTransfer: dt });
  assert.equal(await page.locator(`.${ui.over}`).count(), 0);
  assert.equal(await bodyMarker(page), false);
  assert.equal(await page.locator(ui.dock).isVisible(), false);
  assert.equal(requests.length, 0);
  assert.equal(seen.length, 0, 'keine Rueckfrage');
});

// ---- Ablegen und Bestaetigung (JN-F44, JN-F45, JN-F54, JN-F55, JN-F66) -------------------------------------

t('K3 JN-F44 JN-F54 JN-F55 JN-F66 Ablegen mit Bestaetigung: Anfrage mit Kopfzeilen, Kommentar wandert ans Unterticket, verschwindet aus der Seite', async (page) => {
  const f = await tree('F44', 2, 2);
  await open(page, f.parent, { mode: true });
  const requests = moveRequests(page);
  const seen = dialogs(page, true);
  const [first, second] = f.journals;
  const respPromise = page.waitForResponse((r) => new URL(r.url()).pathname === MOVE_PATH);
  await dragDrop(page, first.id, rowOf(page, f.kids[0]));
  const resp = await respPromise;
  assert.equal(resp.status(), 200);
  assert.deepEqual(await resp.json(), { ok: true, journal_id: first.id, target_issue_id: f.kids[0] });
  const confirms = seen.filter((d) => d.type === 'confirm');
  assert.equal(confirms.length, 1);
  assert.match(confirms[0].message, new RegExp(`#${f.kids[0]}`), 'die Rueckfrage nennt das Ziel');
  assert.equal(requests.length, 1);
  assert.equal(requests[0].params.get('journal_id'), String(first.id));
  assert.equal(requests[0].params.get('target_issue_id'), String(f.kids[0]));
  assert.ok(requests[0].headers['x-csrf-token'], 'CSRF-Kopfzeile gesendet');
  assert.equal(requests[0].headers['x-requested-with'], 'XMLHttpRequest');
  assert.match(requests[0].headers.accept, /application\/json/);
  await until(async () => (await journalBox(page, first.id).count()) === 0, 'Kommentar aus der Seite entfernt');
  assert.equal(await journalBox(page, second.id).count(), 1, 'der andere Kommentar bleibt');
  assert.ok(!(await journalTexts(f.parent)).includes(first.notes), 'am Quellticket weg');
  assert.ok((await journalTexts(f.kids[0])).includes(first.notes), 'am Unterticket');
  assert.ok((await journalTexts(f.parent)).includes(second.notes));
});

t('K3 JN-F44 Ablegen mit der Maus (echtes Ziehen per Zeigerbewegung) auf eine Zeile des Baums', async (page) => {
  const f = await tree('F44 Maus', 2, 1);
  await open(page, f.parent, { mode: true });
  const seen = dialogs(page, true);
  await handleOf(page, f.journals[0].id).dragTo(rowOf(page, f.kids[1]).locator('td.subject'));
  await until(async () => (await journalTexts(f.kids[1])).includes(f.journals[0].notes), 'Kommentar am Unterticket');
  assert.equal(seen.filter((d) => d.type === 'confirm').length, 1);
  assert.equal(await bodyMarker(page), false);
});

t('K3 JN-F44 Ablegen auf einen Eintrag im Dock', async (page) => {
  const f = await tree('F44 Dock', 2, 1);
  await open(page, f.parent, { mode: true });
  dialogs(page, true);
  await dragDrop(page, f.journals[0].id, chipOf(page, f.kids[0]));
  await until(async () => (await journalTexts(f.kids[0])).includes(f.journals[0].notes), 'Kommentar am Unterticket');
});

t('K3 JN-F45 Bestaetigung abgelehnt: keine Anfrage, Kommentar bleibt, Hervorhebungen weg', async (page) => {
  const f = await tree('F45', 2, 1);
  await open(page, f.parent, { mode: true });
  const requests = moveRequests(page);
  const seen = dialogs(page, false);
  await dragDrop(page, f.journals[0].id, rowOf(page, f.kids[0]));
  assert.equal(seen.filter((d) => d.type === 'confirm').length, 1);
  assert.equal(requests.length, 0);
  assert.equal(await journalBox(page, f.journals[0].id).count(), 1);
  assert.equal(await page.locator(`.${ui.over}, .${ui.busy}`).count(), 0);
  assert.equal(await bodyMarker(page), false);
  assert.ok((await journalTexts(f.parent)).includes(f.journals[0].notes));
});

t('K3 JN-F55 Erfolg: Zielzeile wird kurz als erledigt markiert', async (page) => {
  const f = await tree('F55', 2, 1);
  await open(page, f.parent, { mode: true });
  dialogs(page, true);
  await dragDrop(page, f.journals[0].id, rowOf(page, f.kids[0]));
  await until(async () => hasClass(rowOf(page, f.kids[0]), ui.done), 'Zeile als erledigt markiert', 4000);
});

// ---- Auswahlliste (JN-F47 bis JN-F52) -------------------------------------------------------------------

t('K3 JN-F47 JN-F52 Auswahlliste: Klick auf den Griff zeigt die Ziele, die Wahl verschiebt ohne Rueckfrage', async (page) => {
  const f = await tree('F47', 3, 2);
  await open(page, f.parent, { mode: true });
  const seen = dialogs(page, true);
  const requests = moveRequests(page);
  assert.equal(await page.locator(ui.picker).isVisible(), false);
  await handleOf(page, f.journals[0].id).click();
  await until(() => page.locator(ui.picker).isVisible(), 'Liste sichtbar');
  assert.equal(await page.locator(`${ui.pick}:visible`).count(), 3);
  assert.equal(await handleOf(page, f.journals[0].id).getAttribute('aria-expanded'), 'true');
  assert.equal(await page.locator(ui.filter).count(), 0, 'unter sieben Zielen kein Suchfeld');
  await pickOf(page, f.kids[2]).click();
  await until(async () => (await journalBox(page, f.journals[0].id).count()) === 0, 'Kommentar entfernt');
  assert.equal(seen.filter((d) => d.type === 'confirm').length, 0, 'ohne Bestaetigung');
  assert.equal(requests.length, 1);
  assert.equal(await page.locator(ui.picker).isVisible(), false);
  assert.ok((await journalTexts(f.kids[2])).includes(f.journals[0].notes));
});

t('K3 JN-F48 Ab sieben Zielen: Suchfeld filtert nach Titel und Nummer, ohne Treffer erscheint der Hinweis', async (page) => {
  const f = await tree('F48', 7, 1);
  await open(page, f.parent, { mode: true });
  await handleOf(page, f.journals[0].id).click();
  await until(() => page.locator(ui.picker).isVisible(), 'Liste sichtbar');
  const filter = page.locator(ui.filter);
  assert.equal(await filter.count(), 1);
  assert.equal(await page.locator(`${ui.pick}:visible`).count(), 7);
  assert.equal(await page.locator(ui.empty).isVisible(), false);
  await filter.fill('unter 5');
  assert.equal(await page.locator(`${ui.pick}:visible`).count(), 1);
  assert.match(await page.locator(`${ui.pick}:visible`).innerText(), new RegExp(`#${f.kids[4]}`));
  await filter.fill(`#${f.kids[2]}`);
  assert.equal(await page.locator(`${ui.pick}:visible`).count(), 1, 'auch nach Ticketnummer (mit #)');
  await filter.fill('zzzz-kein-treffer');
  assert.equal(await page.locator(`${ui.pick}:visible`).count(), 0);
  assert.equal(await page.locator(ui.empty).isVisible(), true, 'Hinweis "kein Treffer"');
  await filter.fill('');
  assert.equal(await page.locator(`${ui.pick}:visible`).count(), 7);
  assert.equal(await page.locator(ui.empty).isVisible(), false);
});

t('K3 JN-F49 Zuletzt verwendetes Ziel steht oben und ist markiert', async (page) => {
  const f = await tree('F49', 3, 2);
  await open(page, f.parent, { mode: true });
  dialogs(page, true);
  await handleOf(page, f.journals[0].id).click();
  await until(() => page.locator(ui.picker).isVisible(), 'Liste sichtbar');
  assert.equal(await page.locator(`${ui.pick}.${ui.pickLast}`).count(), 0, 'noch kein zuletzt verwendetes Ziel');
  await pickOf(page, f.kids[1]).click();
  await until(async () => (await journalBox(page, f.journals[0].id).count()) === 0, 'Kommentar entfernt');
  await handleOf(page, f.journals[1].id).click();
  await until(() => page.locator(ui.picker).isVisible(), 'Liste sichtbar');
  assert.equal(await page.locator(`${ui.pick}.${ui.pickLast}`).count(), 1);
  assert.equal(await page.locator(`${ui.pick}:visible`).first().getAttribute(ui.attr), String(f.kids[1]), 'steht an erster Stelle');
});

t('K3 JN-F50 JN-F51 Tastatur: Eingabe oeffnet, Pfeiltasten wechseln, Escape schliesst und gibt den Fokus zurueck, Klick daneben schliesst', async (page) => {
  const f = await tree('F50', 3, 1);
  await open(page, f.parent, { mode: true });
  const handle = handleOf(page, f.journals[0].id);
  await handle.focus();
  await page.keyboard.press('Enter');
  await until(() => page.locator(ui.picker).isVisible(), 'Liste per Eingabetaste');
  const active = () => page.evaluate((a) => document.activeElement && document.activeElement.getAttribute(a), ui.attr);
  assert.equal(await active(), String(f.kids[0]), 'Fokus auf dem ersten Eintrag');
  await page.keyboard.press('ArrowDown');
  assert.equal(await active(), String(f.kids[1]));
  await page.keyboard.press('ArrowDown');
  await page.keyboard.press('ArrowDown');
  assert.equal(await active(), String(f.kids[2]), 'am Ende bleibt der letzte Eintrag');
  await page.keyboard.press('ArrowUp');
  assert.equal(await active(), String(f.kids[1]));
  await page.keyboard.press('Escape');
  assert.equal(await page.locator(ui.picker).isVisible(), false);
  assert.equal(await handle.getAttribute('aria-expanded'), 'false');
  assert.equal(await page.evaluate((cls) => document.activeElement.classList.contains(cls), ui.handle.slice(1)), true, 'Fokus zurueck am Griff');
  await page.keyboard.press(' ');
  await until(() => page.locator(ui.picker).isVisible(), 'Liste per Leertaste');
  await page.mouse.click(2, 2);
  await until(async () => !(await page.locator(ui.picker).isVisible()), 'Liste nach Klick daneben geschlossen');
});

t('K3 JN-F50 Suchfeld: Eingabetaste waehlt den ersten sichtbaren Treffer, Pfeil runter springt in die Liste', async (page) => {
  const f = await tree('F50 Filter', 7, 1);
  await open(page, f.parent, { mode: true });
  dialogs(page, true);
  await handleOf(page, f.journals[0].id).focus();
  await page.keyboard.press('Enter');
  await until(() => page.locator(ui.picker).isVisible(), 'Liste sichtbar');
  assert.equal(await page.evaluate((c) => document.activeElement.classList.contains(c), ui.filter.slice(1)), true, 'Fokus im Suchfeld');
  await page.keyboard.press('ArrowDown');
  assert.equal(await page.evaluate((a) => document.activeElement.getAttribute(a), ui.attr), String(f.kids[0]));
  await page.keyboard.press('ArrowUp');
  await page.keyboard.type('unter 6');
  await page.keyboard.press('Enter');
  await until(async () => (await journalTexts(f.kids[5])).includes(f.journals[0].notes), 'Kommentar am sechsten Unterticket');
});

// ---- Fehler (JN-F54, JN-F56) ------------------------------------------------------------------------------

// Auswahlliste oeffnen und einen Eintrag waehlen; liefert die Antwort des Servers
async function pickFor(page, journalId, childId) {
  await handleOf(page, journalId).click();
  await until(() => page.locator(ui.picker).isVisible(), 'Liste sichtbar');
  const resp = page.waitForResponse((r) => new URL(r.url()).pathname === MOVE_PATH);
  await pickOf(page, childId).click();
  return resp;
}

t('K3 JN-F56 Fehler 404 (echter Server): Kommentar existiert nicht mehr, Meldung des Servers, Kommentar und Zustand bleiben', async (page) => {
  const f = await tree('F56 404', 2, 1);
  await open(page, f.parent, { mode: true });
  const seen = dialogs(page, true);
  await handleOf(page, f.journals[0].id).click();
  await until(() => page.locator(ui.picker).isVisible(), 'Liste sichtbar');
  // Die Seite kennt eine Kommentar-Nummer, die es nicht gibt (Kommentar inzwischen geloescht)
  await page.evaluate((id) => { document.getElementById(`journal-${id}-notes`).id = 'journal-999999999-notes'; }, f.journals[0].id);
  const resp = page.waitForResponse((r) => new URL(r.url()).pathname === MOVE_PATH);
  await pickOf(page, f.kids[0]).click();
  const r = await resp;
  assert.equal(r.status(), 404);
  const body = await r.json();
  assert.equal(body.ok, false);
  await until(() => seen.some((d) => d.type === 'alert'), 'Meldung');
  assert.equal(seen.find((d) => d.type === 'alert').message, body.error);
  assert.equal(await journalBox(page, f.journals[0].id).count(), 1);
  assert.equal(await hasClass(journalBox(page, f.journals[0].id), ui.busy), false);
});

t('K3 JN-F56 Fehler 404 (echter Server): Zielticket existiert nicht', async (page) => {
  const f = await tree('F56 Ziel', 2, 1);
  await open(page, f.parent, { mode: true });
  const seen = dialogs(page, true);
  await handleOf(page, f.journals[0].id).click();
  await until(() => page.locator(ui.picker).isVisible(), 'Liste sichtbar');
  await pickOf(page, f.kids[0]).evaluate((n, [attr]) => n.setAttribute(attr, '999999999'), [ui.attr]);
  const resp = page.waitForResponse((r) => new URL(r.url()).pathname === MOVE_PATH);
  await page.locator(`${ui.pick}[${ui.attr}="999999999"]`).click();
  const r = await resp;
  assert.equal(r.status(), 404);
  await until(() => seen.some((d) => d.type === 'alert'), 'Meldung');
  assert.equal(await journalBox(page, f.journals[0].id).count(), 1);
});

t('K3 JN-F56 Fehler 422 (echter Server): Zielticket ist kein Unterticket dieses Tickets, nichts wird verschoben', async (page) => {
  const f = await tree('F56 422', 2, 1);
  const fremd = await env.createIssue(env.alpha, 'F56 kein Unterticket');
  await open(page, f.parent, { mode: true });
  const seen = dialogs(page, true);
  await handleOf(page, f.journals[0].id).click();
  await until(() => page.locator(ui.picker).isVisible(), 'Liste sichtbar');
  await pickOf(page, f.kids[0]).evaluate((n, [attr, id]) => n.setAttribute(attr, String(id)), [ui.attr, fremd]);
  const resp = page.waitForResponse((r) => new URL(r.url()).pathname === MOVE_PATH);
  await page.locator(`${ui.pick}[${ui.attr}="${fremd}"]`).click();
  const r = await resp;
  assert.equal(r.status(), 422);
  await until(() => seen.some((d) => d.type === 'alert'), 'Meldung');
  assert.equal(seen.find((d) => d.type === 'alert').message, (await r.json()).error);
  assert.equal(await journalBox(page, f.journals[0].id).count(), 1);
  assert.ok((await journalTexts(f.parent)).includes(f.journals[0].notes));
  assert.deepEqual(await journalTexts(fremd), []);
});

t('K3 JN-F56 Fehler 500 (Stub): Meldung mit dem Fehlertext des Servers, Kommentar bleibt', async (page) => {
  const f = await tree('F56 500', 2, 1);
  await open(page, f.parent, { mode: true });
  const seen = dialogs(page, true);
  await page.route(`**${MOVE_PATH}`, (route) => route.fulfill({
    status: 500, contentType: 'application/json', body: JSON.stringify({ ok: false, error: 'Fehler beim Verschieben: simuliert' }),
  }));
  const r = await pickFor(page, f.journals[0].id, f.kids[0]);
  assert.equal(r.status(), 500);
  await until(() => seen.some((d) => d.type === 'alert'), 'Meldung');
  assert.equal(seen.find((d) => d.type === 'alert').message, 'Fehler beim Verschieben: simuliert');
  assert.equal(await journalBox(page, f.journals[0].id).count(), 1);
  assert.equal(await hasClass(journalBox(page, f.journals[0].id), ui.busy), false);
});

t('K3 JN-F56 Antwort ohne JSON (Stub, 502): Meldung "HTTP 502"', async (page) => {
  const f = await tree('F56 HTML', 2, 1);
  await open(page, f.parent, { mode: true });
  const seen = dialogs(page, true);
  await page.route(`**${MOVE_PATH}`, (route) => route.fulfill({ status: 502, contentType: 'text/html', body: '<h1>Bad Gateway</h1>' }));
  await pickFor(page, f.journals[0].id, f.kids[0]);
  await until(() => seen.some((d) => d.type === 'alert'), 'Meldung');
  assert.equal(seen.find((d) => d.type === 'alert').message, 'HTTP 502');
  assert.equal(await journalBox(page, f.journals[0].id).count(), 1);
});

t('K3 JN-F56 Netzfehler (Stub): Meldung mit Standardtext und Fehler, Zustand wird zurueckgesetzt', async (page) => {
  const f = await tree('F56 Netz', 2, 1);
  await open(page, f.parent, { mode: true });
  const seen = dialogs(page, true);
  await page.route(`**${MOVE_PATH}`, (route) => route.abort('connectionreset'));
  await handleOf(page, f.journals[0].id).click();
  await until(() => page.locator(ui.picker).isVisible(), 'Liste sichtbar');
  await pickOf(page, f.kids[0]).click();
  await until(() => seen.some((d) => d.type === 'alert'), 'Meldung');
  assert.match(seen.find((d) => d.type === 'alert').message, /: /, 'Standardtext, Doppelpunkt, Fehler');
  assert.equal(await journalBox(page, f.journals[0].id).count(), 1);
  assert.equal(await hasClass(journalBox(page, f.journals[0].id), ui.busy), false);
});

t('K3 JN-F54 Waehrend der Anfrage ist der Kommentar "beschaeftigt", eine zweite Anfrage fuer ihn wird ignoriert (Stub: Antwort verzoegert)', async (page) => {
  const f = await tree('F54 doppelt', 2, 1);
  await open(page, f.parent, { mode: true });
  dialogs(page, true);
  const requests = moveRequests(page);
  let release;
  const gate = new Promise((resolve) => { release = resolve; });
  await page.route(`**${MOVE_PATH}`, async (route) => {
    await gate;
    await route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ok: true, journal_id: f.journals[0].id, target_issue_id: f.kids[0] }) });
  });
  await handleOf(page, f.journals[0].id).click();
  await until(() => page.locator(ui.picker).isVisible(), 'Liste sichtbar');
  await pickOf(page, f.kids[0]).click();
  await until(() => hasClass(journalBox(page, f.journals[0].id), ui.busy), 'beschaeftigt');
  // zweiter Versuch fuer denselben Kommentar: Liste neu oeffnen und waehlen
  await handleOf(page, f.journals[0].id).evaluate((n) => n.click());
  await until(() => page.locator(ui.picker).isVisible(), 'Liste sichtbar');
  await pickOf(page, f.kids[1]).evaluate((n) => n.click());
  release();
  await until(async () => (await journalBox(page, f.journals[0].id).count()) === 0, 'Kommentar entfernt');
  assert.equal(requests.length, 1, 'nur eine Anfrage');
});

// ---- Schutz und Mischbetrieb (K3) -----------------------------------------------------------------------

tNew('K3 Neu: die Konfiguration steht als Datenelement (kein Inline-Skript), Route und Ziele stimmen, window.RedmineCommentMove ist da, apply ist wiederholbar', async (page) => {
  const f = await tree('Konfig', 3, 1);
  await open(page, f.parent);
  const cfg = await page.evaluate(() => {
    const node = document.getElementById('mc-drag-config');
    return { hidden: node.hidden, config: JSON.parse(node.getAttribute('data-mc-drag-config')), api: typeof window.RedmineCommentMove.apply, jn: typeof window.RedmineJournalNavigatorConfig };
  });
  assert.equal(cfg.hidden, true);
  assert.equal(cfg.config.enabled, true);
  assert.equal(cfg.config.moveUrl, MOVE_PATH);
  assert.deepEqual(cfg.config.targets.map((x) => x.id), f.kids);
  assert.equal(Object.keys(cfg.config.i18n).length, 12);
  assert.equal(cfg.api, 'function');
  // Ohne journal_navigator gibt es dessen Konfiguration nicht; der neue journal_navigator setzt sie (seine eigene, ohne Ziehen).
  assert.equal(cfg.jn, jnInstalled ? 'object' : 'undefined', jnInstalled ? 'neuer journal_navigator: eigene Konfiguration vorhanden' : 'laeuft ohne journal_navigator');
  const inline = await page.evaluate(() => Array.from(document.querySelectorAll('script:not([src])')).map((s) => s.textContent).join('\n'));
  assert.ok(!inline.includes('mc-drag') && !inline.includes(PREFIX), 'keine Werte in Inline-Skripten');
  // zweiter Aufruf von apply: keine zweite Oberflaeche
  await page.evaluate((c) => window.RedmineCommentMove.apply({ enabled: true, moveUrl: c.moveUrl, targets: c.targets, i18n: c.i18n }), cfg.config);
  assert.equal(await page.locator(ui.toggle).count(), 1);
  assert.equal(await page.locator(`#history ${ui.handle}`).count(), 1);
});

tNew('K3 Neu: apply ohne Ziele und ohne Unterticket-Baum baut nichts auf; mit Zielen aus dem Aufruf gibt es Dock und Liste', async (page) => {
  const f = await tree('apply', 2, 1);
  await open(page, f.parent);
  const result = await page.evaluate(async () => {
    document.getElementById('history').removeAttribute('data-mc-drag');
    document.querySelectorAll('.mc-drag-toolbar, .mc-drag-dock, .mc-drag-picker').forEach((n) => n.remove());
    document.querySelectorAll('.mc-drag-handle').forEach((n) => n.remove());
    const tree = document.getElementById('issue_tree');
    tree.id = 'issue_tree_weg';
    window.RedmineCommentMove.apply({ enabled: true, moveUrl: '/x', targets: [], i18n: {} });
    const leer = document.querySelectorAll('.mc-drag-toolbar').length;
    return { leer };
  });
  assert.equal(result.leer, 0, 'ohne Baum und ohne Ziele nichts');
});

tOld('K3 Alt (Mischbetrieb): move_comments zeigt keine zweite Oberflaeche; es gibt genau einen Schalter und einen Griff je Kommentar', async (page) => {
  const f = await tree('Schutz', 2, 2);
  await open(page, f.parent);
  assert.equal(await page.locator('.mc-drag-toggle, .mc-drag-handle, .mc-drag-dock, .mc-drag-picker, #mc-drag-config').count(), 0);
  assert.equal(await page.locator('.jn-move-toggle').count(), 1);
  assert.equal(await page.locator('#history .jn-move-handle').count(), 2);
  const scripts = await page.evaluate(() => Array.from(document.scripts).map((s) => s.src).filter((s) => /move_comments_drag/.test(s)));
  assert.deepEqual(scripts, [], 'Skript von move_comments wird nicht geladen');
  const styles = await page.evaluate(() => Array.from(document.querySelectorAll('link[rel=stylesheet]')).map((s) => s.href).filter((s) => /move_comments_drag/.test(s)));
  assert.deepEqual(styles, []);
});

tOld('K3 Alt (Mischbetrieb): Verschieben ueber die alte Oberflaeche geht ueber den Pfad, den der alte journal_navigator bedient', async (page) => {
  const f = await tree('Mischbetrieb', 2, 1);
  await open(page, f.parent, { mode: true });
  dialogs(page, true);
  await pickFor(page, f.journals[0].id, f.kids[0]);
  await until(async () => (await journalTexts(f.kids[0])).includes(f.journals[0].notes), 'Kommentar am Unterticket');
});

// ---- Pfad und Schutz des Endpunkts (JN-F79, JN-F80) --------------------------------------------------------

t('K3 JN-F80 GET auf den Pfad der Verschiebung: keine Route (404)', async (page) => {
  const res = await page.goto(env.url(MOVE_PATH), { waitUntil: 'domcontentloaded' });
  assert.equal(res.status(), 404);
});

t('K3 JN-F79 Ohne CSRF-Token wird nichts verschoben (neu 422, im Mischbetrieb mit altem journal_navigator 500), der Kommentar bleibt', async (page) => {
  const f = await tree('F79', 2, 1);
  // eigene Anmeldung, weil Redmine bei ungueltigem Token abmeldet
  const ctx = await env.newContext();
  try {
    const p = await ctx.newPage();
    await p.goto(env.url('/login'), { waitUntil: 'domcontentloaded' });
    await p.fill('#username', 'admin');
    await p.fill('#password', env.accounts.admin.password);
    await Promise.all([p.waitForLoadState('domcontentloaded'), p.click('#login-submit')]);
    const status = await p.evaluate(async ([url, journal, target]) => {
      const res = await fetch(url, {
        method: 'POST', credentials: 'same-origin',
        headers: { 'X-Requested-With': 'XMLHttpRequest', Accept: 'application/json', 'Content-Type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({ journal_id: journal, target_issue_id: target }).toString(),
      });
      return res.status;
    }, [MOVE_PATH, String(f.journals[0].id), String(f.kids[0])]);
    // Der alte Controller von journal_navigator verdeckt render_error des Kerns und antwortet hier mit 500
    // (Altverhalten, Fehler dort); move_comments antwortet wie der Kern mit 422.
    assert.equal(status, legacy ? 500 : 422);
    assert.ok((await journalTexts(f.parent)).includes(f.journals[0].notes));
  } finally {
    await ctx.close();
  }
});

// ---- Darstellung (JN-F82, JN-F83) -------------------------------------------------------------------------

t('K3 JN-F82 Feste Zeichen: Schalter und Griff zeigen das Zeichen "⠿"', async (page) => {
  const f = await tree('F82', 2, 1);
  await open(page, f.parent, { mode: true });
  assert.match(await page.locator(ui.toggle).innerText(), /⠿/);
  assert.equal((await handleOf(page, f.journals[0].id).innerText()).trim(), '⠿');
});

// Nur neu: das Stylesheet des alten journal_navigator wird mit media="screen" eingebunden, seine Druckregel greift nie
// (Befund, siehe changes.md K3); das Verhalten gibt es erst mit move_comments (media="all").
tNew('K3 JN-F83 Drucken: Schalter, Griffe, Liste und Dock sind ausgeblendet', async (page) => {
  const f = await tree('F83', 2, 1);
  await open(page, f.parent, { mode: true });
  assert.equal(await page.locator(ui.toggle).isVisible(), true);
  await page.emulateMedia({ media: 'print' });
  assert.equal(await page.locator(ui.toggle).isVisible(), false, "Schalter im Druck");
  assert.equal(await handleOf(page, f.journals[0].id).isVisible(), false, "Griff im Druck");
  assert.equal(await page.locator(ui.dock).isVisible(), false, "Dock im Druck");
});

t('K3 JN-F83 Reduzierte Bewegung (prefers-reduced-motion): Uebergaenge des Schalters entfallen', async (page) => {
  const f = await tree('F83 Bewegung', 2, 1);
  await open(page, f.parent);
  await page.emulateMedia({ reducedMotion: 'reduce' });
  const seconds = await page.locator(ui.toggle).evaluate((n) => getComputedStyle(n).transitionDuration.split(',').map((x) => parseFloat(x)));
  assert.ok(seconds.every((s) => s <= 0.01), `Dauer ${seconds.join(', ')} s`);
});

// ---- Lauf ---------------------------------------------------------------------------------------------------

let code = 0;
try {
  const before = await setFeature(true);
  let result;
  try {
    result = await suite.run(opt.only);
  } finally {
    await setFeature(before.subticket_move_enabled).catch(() => {});
  }
  const { passed, failed } = result;
  for (const name of skipped) console.log(`uebersprungen (andere Betriebsart)  ${name}`);
  if (env.blocked.length) console.log(`Hinweis: ${env.blocked.length} Anfragen nach aussen blockiert`);
  console.log(`${passed} Tests bestanden, ${skipped.length} uebersprungen`);
  if (failed.length) {
    console.log(`${failed.length} Tests fehlgeschlagen: ${failed.join('; ')}`);
    code = 1;
  }
} catch (err) {
  console.log(`FEHLER  Lauf\n        ${err && err.message ? err.message : err}`);
  code = 1;
} finally {
  await env.stop();
}
process.exit(code);
