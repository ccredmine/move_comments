// Browser-Tests (Playwright) fuer redmine_move_comments: Bestandstests (Teilaufgabe 1) und Tests der Fehlerkorrekturen
// (Teilaufgabe 2a). Fehlerhaftes Altverhalten, das noch nicht korrigiert ist, ist mit "Altverhalten (Qxx)" benannt.
//
// Aufruf (nur gegen einen lokalen Wegwerf-Stapel; Stapel mit dem Plugin-Seed starten und behalten, aus test-env):
//
//   scripts/test-variant.sh redmine_move_comments <worktree-move_comments> --keep --slot 8
//   node <worktree-move_comments>/test/browser/move_comments_browser_test.mjs --base http://127.0.0.1:13080 \
//        --tools <pfad-zu>/test-env/tools [--accounts <pfad-zu>/test-env/seed/test-accounts.yml] [Namensfilter ...]
//   scripts/test-variant.sh --down 8
//
// - Playwright kommt aus <tools>/node_modules (test-env/tools), die Konten (Passwoerter, API-Schluessel) aus
//   test-accounts.yml; nichts davon wird ausgegeben. Alternativ MOVE_COMMENTS_BASE, MOVE_COMMENTS_TOOLS, MOVE_COMMENTS_ACCOUNTS.
// - Voraussetzung: Seed test-env/seed/plugins/redmine_move_comments.rb (enable_ticket_search=1) und die Testprojekte
//   testprojekt-alpha / testprojekt-beta des Grundseeds.
// - Testdaten (Betreff und Text beginnen mit [redmine_move_comments]) werden per REST angelegt; Plugin-Einstellungen, die ein
//   Test aendert, werden danach zurueckgesetzt.
// - Netzwerk ausser 127.0.0.1 ist im Browser blockiert. Es werden keine Mails an externe Adressen erzeugt.
// - Je Test eine Zeile `ok` oder `FEHLER` mit der Fxx-Kennung; am Ende `N Tests bestanden`. Exit-Code != 0 bei Fehlern.
// - "Stub" im Namen: Client-Logik gegen Stub-Antwort (page.route), nur dort, wo der echte Server die Antwort nicht
//   liefern kann (Fehlerantwort 500, ungueltiges JSON). Die Such-Endpunkte antworten seit Q10/Q24 echt; alle anderen
//   Tests laufen gegen den echten Server. Das Speichern (PUT /journals/:id) wird in den Pruefungstests F20 bis F24 abgefangen,
//   damit nichts verschoben wird.
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';
import {
  parseArgs, loadPlaywright, Env, Suite, assert, PREFIX, setPluginSettings, openEditForm, openAnotherEditForm, saveButton, until, stubJournalUpdate,
} from './support.mjs';

const opt = parseArgs();
const playwright = await loadPlaywright(opt.tools);
const env = new Env(opt, playwright);
const suite = new Suite(env);
const t =(name, fn, opts) => suite.test(name, fn, opts);

const HEADING = /Move comment to another issue|Kommentar zu anderem Ticket verschieben/;

// Stub fuer GET /move_comments_search/issues (F09: Fehlerantworten)
async function stubJson(page, pattern, status, body) {
  const seen = [];
  await page.route(pattern, (route) => {
    seen.push(new URL(route.request().url()));
    return route.fulfill({ status, contentType: 'application/json', body: typeof body === 'string' ? body : JSON.stringify(body) });
  });
  return seen;
}

// Zeichnet die Aufrufe der Projektpruefung (GET /move_comments_search/check_issue_project) auf; die Antwort kommt vom echten Server.
function watchChecks(page) {
  const seen = [];
  page.on('request', (r) => { const u = new URL(r.url()); if (u.pathname === '/move_comments_search/check_issue_project') seen.push(u); });
  return seen;
}

// ---- Administration (F01 bis F03) ---------------------------------------------------------------------

// Die Versionsnummer steht nur in lib/redmine_move_comments.rb (VERSION); der Test liest sie dort.
const PLUGIN_VERSION = fs.readFileSync(fileURLToPath(new URL('../../lib/redmine_move_comments.rb', import.meta.url)), 'utf8')
  .match(/VERSION = '(\d+\.\d+\.\d+)'/)[1];

t('F01 Administration > Plugins: Eintrag mit Name, Version aus VERSION und Autor', async (page, e) => {
  await page.goto(e.url('/admin/plugins'), { waitUntil: 'domcontentloaded' });
  const row = page.locator('tr#plugin-redmine_move_comments');
  assert.equal(await row.count(), 1);
  const text = await row.innerText();
  assert.match(text, /Redmine Move Comments plugin/);
  assert.ok(text.includes(PLUGIN_VERSION), `Version ${PLUGIN_VERSION} fehlt in der Plugin-Zeile`);
  assert.match(text, /Leander Kretschmer/);
});

t('F02 Einstellungsseite: Kontrollkaestchen nach Namen (die sechs des Altstands, der Schalter fuers Ziehen, die zwei Schalter aus 0.4.0), Vorgaben des Seeds', async (page, e) => {
  await page.goto(e.url('/settings/plugin/redmine_move_comments'), { waitUntil: 'domcontentloaded' });
  const names = await page.locator('input[type="checkbox"][name^="settings["]').evaluateAll((els) => els.map((x) => x.name));
  // Die sechs Kontrollkaestchen des Altstands (0.2.1) muessen da sein, in dieser Reihenfolge zueinander
  const altstand = [
    'settings[show_user_tickets]', 'settings[enable_ticket_search]', 'settings[redirect_after_move]',
    'settings[show_owned_tickets]', 'settings[show_commented_tickets]', 'settings[show_project_info]',
  ];
  // Neue Schalter, einzeln benannt: Ziehen auf Untertickets (K3), Benachrichtigungen beim Verschieben unterdruecken,
  // fuer das Verschieben eine private Notiz verlangen (beide 0.4.0)
  const neu = [
    'settings[subticket_move_enabled]', 'settings[suppress_move_notifications]',
    'settings[require_private_note_permission_on_move]',
  ];
  assert.deepEqual(names.filter((n) => altstand.includes(n)), altstand, 'die Kaestchen des Altstands fehlen oder stehen anders');
  for (const n of neu) assert.ok(names.includes(n), `neuer Schalter fehlt: ${n}`);
  assert.equal(new Set(names).size, names.length, 'kein Kaestchen doppelt');
  assert.deepEqual(names.filter((n) => !altstand.includes(n) && !neu.includes(n)), [], 'unbekannte weitere Kaestchen');
  assert.equal(await page.locator('input[name="settings[enable_ticket_search]"]').isChecked(), true); // Seed
  assert.equal(await page.locator('input[name="settings[redirect_after_move]"]').isChecked(), false);
});

t('F03 Einstellungen speichern: Haken bleiben nach dem Neuladen erhalten und werden zurueckgesetzt', async (page, e) => {
  const prev = await setPluginSettings(e, { show_project_info: true });
  try {
    await page.goto(e.url('/settings/plugin/redmine_move_comments'), { waitUntil: 'domcontentloaded' });
    assert.equal(await page.locator('input[name="settings[show_project_info]"]').isChecked(), true);
  } finally {
    await setPluginSettings(e, prev);
  }
  await page.goto(e.url('/settings/plugin/redmine_move_comments'), { waitUntil: 'domcontentloaded' });
  assert.equal(await page.locator('input[name="settings[show_project_info]"]').isChecked(), prev.show_project_info);
});

// ---- Bearbeiten-Formular (F05 bis F07, F17 bis F19) ------------------------------------------------------

t('F05 Bearbeiten-Formular: Ueberschrift, Feld "new_issue_id" mit Platzhalter "ID..." vor dem Speichern-Button', async (page, e) => {
  const f = await e.fixture('F05');
  await openEditForm(page, e, f.source, f.journal);
  const form = page.locator(`#journal-${f.journal}-form`);
  assert.match(await form.innerText(), HEADING);
  const field = form.locator('input[name="new_issue_id"]');
  assert.equal(await field.getAttribute('placeholder'), 'ID...');
  assert.equal(await field.getAttribute('name'), 'new_issue_id');
  const order = await form.evaluate((el) => {
    const all = Array.from(el.querySelectorAll('input[name="new_issue_id"], input[type="submit"]'));
    return all.map((x) => x.id || x.type);
  });
  assert.deepEqual(order.slice(0, 2), [`new_issue_id_${f.journal}`, 'submit']);
});

t('F06 Ohne Bearbeitungsrecht (Reporter) gibt es keinen Bearbeiten-Link und die Aktion antwortet 403', async (page, e) => {
  const f = await e.fixture('F06');
  await page.goto(e.url(`/issues/${f.source}`), { waitUntil: 'domcontentloaded' });
  assert.equal(await page.locator(`#change-${f.journal}`).count(), 1, 'Kommentar muss fuer den Reporter sichtbar sein');
  assert.equal(await page.locator(`#change-${f.journal} a.icon-edit`).count(), 0);
  const status = await page.evaluate(async (id) => {
    const r = await fetch(`/journals/${id}/edit`, { headers: { 'X-Requested-With': 'XMLHttpRequest', Accept: 'text/javascript' } });
    return r.status;
  }, f.journal);
  assert.equal(status, 403);
}, { user: 'reporter' });

t('F07 Mit enable_ticket_search=1 (Seed) erscheint das Suchfeld mit Platzhalter und leerem versteckten Ergebnis-Container', async (page, e) => {
  const f = await e.fixture('F07');
  await openEditForm(page, e, f.source, f.journal);
  const search = page.locator(`input#ticket_search_${f.journal}`);
  assert.equal(await search.count(), 1);
  assert.match(await search.getAttribute('placeholder'), /Search tickets\.\.\.|Tickets durchsuchen\.\.\./);
  assert.equal(await search.getAttribute('autocomplete'), 'off');
  assert.equal(await page.locator(`#ticket-autocomplete-list-${f.journal}`).isVisible(), false);
});

t('F17 F18 F19 Ticketliste (show_user_tickets=1, show_project_info=1): Quellprojekt, aufsteigend nach ID, hoechstens 15, Projektname, Klick uebernimmt die ID', async (page, e) => {
  const f = await e.fixture('F17');
  await e.addNote(f.sameTarget, `${PREFIX} F17 Kommentar im gleichen Projekt`); // Autor admin: Basis der Liste (F18)
  const prev = await setPluginSettings(e, { show_user_tickets: true, show_project_info: true });
  try {
    await openEditForm(page, e, f.source, f.journal);
    const list = page.locator(`#ticket-list-${f.journal} .mc-ticket-item`);
    const n = await list.count();
    assert.ok(n >= 2 && n <= 15, `Anzahl ${n}`);
    const ids = await list.evaluateAll((els) => els.map((x) => Number(x.querySelector('div').textContent.trim().slice(1))));
    assert.deepEqual(ids, [...ids].sort((a, b) => a - b), 'aufsteigend nach ID');
    assert.equal(new Set(ids).size, ids.length, 'ohne Dubletten');
    assert.ok(!ids.includes(f.otherTarget), 'Tickets anderer Projekte gehoeren nicht in die Liste (F18)');
    // Auf einem Stapel mit vielen Testtickets verdraengt das Limit von 15 neue Tickets (aufsteigende Sortierung)
    const projects = await list.evaluateAll((els) => els.map((x) => x.querySelectorAll('div')[2] && x.querySelectorAll('div')[2].textContent));
    assert.ok(projects.every((p) => p === e.alpha.name), projects.join(','));
    assert.match(await page.locator(`#journal-${f.journal}-form`).innerText(), /Click to select|Klicken zum Ausw[aä]hlen/);
    await list.first().click();
    assert.equal(await page.inputValue(`#new_issue_id_${f.journal}`), String(ids[0]));
  } finally {
    await setPluginSettings(e, prev);
  }
});

// ---- Mehrere Formulare (Q08) ---------------------------------------------------------------------------

t('Q08 Zwei offene Bearbeitungsformulare: keine doppelten IDs, Auswahl und Projektwarnung wirken nur im eigenen Formular', async (page, e) => {
  const f = await e.fixture('Q08');
  const second = await e.addNote(f.source, `${PREFIX} Q08 zweiter Kommentar ${Date.now()}`);
  await openEditForm(page, e, f.source, f.journal);
  await openAnotherEditForm(page, second);
  const dups = await page.evaluate(() => {
    const count = {};
    document.querySelectorAll('[id]').forEach((x) => { count[x.id] = (count[x.id] || 0) + 1; });
    // nur IDs dieses Plugins (die Kern-Checkbox journal_private_notes doppelt sich im Kern)
    return Object.keys(count).filter((k) => count[k] > 1 && /new_issue_id|ticket|^mc-/.test(k));
  });
  assert.deepEqual(dups, [], 'doppelte IDs auf der Seite');
  // Suche und Auswahl im zweiten Formular fuellen nur dessen Feld
  await page.locator(`#ticket_search_${second}`).pressSequentially(String(f.sameTarget));
  await until(() => page.locator(`#ticket-autocomplete-list-${second}`).isVisible(), 'Trefferliste im zweiten Formular');
  assert.equal(await page.locator(`#ticket-autocomplete-list-${f.journal}`).isVisible(), false);
  await page.locator(`#ticket-autocomplete-list-${second} > div`).first().click();
  assert.equal(await page.inputValue(`#new_issue_id_${second}`), String(f.sameTarget));
  assert.equal(await page.inputValue(`#new_issue_id_${f.journal}`), '');
  // Die Projektwarnung gilt auch im zweiten Formular, das erste sendet ohne Rueckfrage
  const callsFirst = await stubJournalUpdate(page, f.journal);
  const callsSecond = await stubJournalUpdate(page, second);
  await page.fill(`#new_issue_id_${second}`, String(f.otherTarget));
  await saveButton(page, second).click();
  await until(() => page.locator('#mc-warn-overlay').isVisible(), 'Warn-Dialog fuer das zweite Formular');
  assert.equal(callsSecond.length, 0);
  await page.click('#mc-warn-cancel');
  await saveButton(page, f.journal).click();
  await until(() => callsFirst.length === 1, 'erstes Formular sendet ohne Ziel');
  assert.ok(!callsFirst[0].get('new_issue_id'));
  assert.equal(await page.locator('#mc-warn-overlay').count(), 1, 'der Dialog existiert nur einmal');
});

// ---- Assets, Beschriftung, Tastatur, Dialog (Q12) ---------------------------------------------------------

t('Q12 Stil und Skript kommen als Plugin-Assets nur auf Ticketseiten; der Formularblock hat weder Inline-Skript noch Inline-Style', async (page, e) => {
  const f = await e.fixture('Q12a');
  const css = 'link[href*="/plugin_assets/redmine_move_comments/move_comments"]';
  const js = 'script[src*="/plugin_assets/redmine_move_comments/move_comments"]';
  await page.goto(e.url('/projects'), { waitUntil: 'domcontentloaded' });
  assert.equal(await page.locator(css).count(), 0, 'Projektliste ist keine Ticketseite');
  assert.equal(await page.locator(js).count(), 0);
  await openEditForm(page, e, f.source, f.journal);
  assert.equal(await page.locator(css).count(), 1);
  assert.equal(await page.locator(js).count(), 1);
  const block = page.locator(`#mc-move-${f.journal}`);
  assert.equal(await block.locator('script').count(), 0, 'kein Inline-Skript im Block');
  assert.equal(await block.locator('[style]').count(), 0, 'keine Inline-Styles im Block');
  assert.equal(await block.locator('[onclick], [onmouseover], [onmouseout]').count(), 0, 'keine Inline-Ereignisattribute');
  assert.equal(await block.evaluate((x) => getComputedStyle(x).borderTopStyle), 'solid', 'das Stylesheet greift');
});

t('Q12 Beschriftung: Ueberschrift und Platzhalter sind label zu den Feldern, ein Klick auf das label fokussiert das Feld', async (page, e) => {
  const f = await e.fixture('Q12b');
  await openEditForm(page, e, f.source, f.journal);
  // label.control ist das Feld, das der Browser dem label zuordnet (for=...)
  const controlOf = (selector) => page.locator(selector).evaluate((l) => l.control && l.control.id);
  assert.equal(await controlOf(`label[for="new_issue_id_${f.journal}"]`), `new_issue_id_${f.journal}`);
  assert.equal(await controlOf(`label[for="ticket_search_${f.journal}"]`), `ticket_search_${f.journal}`);
  await page.locator(`label[for="new_issue_id_${f.journal}"]`).click();
  assert.equal(await page.evaluate(() => document.activeElement.id), `new_issue_id_${f.journal}`, 'Klick auf die Ueberschrift fokussiert das Feld');
  const search = page.locator(`#ticket_search_${f.journal}`);
  assert.equal(await search.getAttribute('role'), 'combobox');
  assert.equal(await search.getAttribute('aria-expanded'), 'false');
});

t('Q12 Tastatur in der Trefferliste: Pfeil unten waehlt, Enter uebernimmt die ID ohne zu speichern, Escape schliesst', async (page, e) => {
  const f = await e.fixture('Q12c');
  const calls = await stubJournalUpdate(page, f.journal);
  await openEditForm(page, e, f.source, f.journal);
  const search = page.locator(`#ticket_search_${f.journal}`);
  const list = page.locator(`#ticket-autocomplete-list-${f.journal}`);
  await search.pressSequentially(String(f.sameTarget));
  await until(() => list.isVisible(), 'Trefferliste');
  assert.equal(await search.getAttribute('aria-expanded'), 'true');
  await page.keyboard.press('ArrowDown');
  const active = list.locator('.mc-option[aria-selected="true"]');
  assert.equal(await active.count(), 1);
  assert.equal(await search.getAttribute('aria-activedescendant'), await active.getAttribute('id'));
  // Escape schliesst die Liste, ohne den Fokus zu verlieren
  await page.keyboard.press('Escape');
  assert.equal(await list.isVisible(), false);
  assert.equal(await search.getAttribute('aria-expanded'), 'false');
  assert.equal(await page.evaluate(() => document.activeElement.id), `ticket_search_${f.journal}`);
  // erneut suchen, auswaehlen, mit Enter uebernehmen
  await search.fill('');
  await search.pressSequentially(String(f.sameTarget));
  await until(() => list.isVisible(), 'Trefferliste (zweiter Versuch)');
  await page.keyboard.press('ArrowDown');
  await page.keyboard.press('Enter');
  assert.equal(await page.inputValue(`#new_issue_id_${f.journal}`), String(f.sameTarget));
  assert.equal(await list.isVisible(), false);
  await page.waitForTimeout(300);
  assert.equal(calls.length, 0, 'Enter in der Trefferliste sendet das Formular nicht ab');
});

t('Q12 Tastatur in der Ticketliste: Eintraege sind fokussierbar, Pfeiltasten wechseln, Enter uebernimmt die ID', async (page, e) => {
  const f = await e.fixture('Q12d');
  await e.addNote(f.sameTarget, `${PREFIX} Q12d Kommentar im gleichen Projekt`);
  const prev = await setPluginSettings(e, { show_user_tickets: true });
  try {
    await openEditForm(page, e, f.source, f.journal);
    const items = page.locator(`#ticket-list-${f.journal} .mc-ticket-item`);
    assert.ok((await items.count()) >= 2);
    assert.equal(await page.locator(`#ticket-list-${f.journal}`).getAttribute('role'), 'listbox');
    assert.equal(await items.first().getAttribute('role'), 'option');
    await items.first().focus();
    await page.keyboard.press('ArrowDown');
    const secondId = await items.nth(1).getAttribute('data-issue-id');
    assert.equal(await page.evaluate(() => document.activeElement.getAttribute('data-issue-id')), secondId);
    await page.keyboard.press('ArrowUp');
    assert.equal(await page.evaluate(() => document.activeElement === document.querySelector('.mc-ticket-item')), true);
    await page.keyboard.press('ArrowDown');
    await page.keyboard.press('Enter');
    assert.equal(await page.inputValue(`#new_issue_id_${f.journal}`), secondId);
    assert.equal(await items.nth(1).getAttribute('aria-selected'), 'true');
  } finally {
    await setPluginSettings(e, prev);
  }
});

t('Q12 Warndialog: role=dialog, aria-modal, aria-labelledby, Fokus im Dialog, Tab bleibt darin, Escape bricht ab und gibt den Fokus zurueck', async (page, e) => {
  const f = await e.fixture('Q12e');
  const calls = await stubJournalUpdate(page, f.journal);
  await openEditForm(page, e, f.source, f.journal);
  await page.fill(`#new_issue_id_${f.journal}`, String(f.otherTarget));
  await saveButton(page, f.journal).click();
  await until(() => page.locator('#mc-warn-overlay').isVisible(), 'Warn-Dialog');
  const dialog = page.locator('#mc-warn-overlay [role="dialog"]');
  assert.equal(await dialog.count(), 1);
  assert.equal(await dialog.getAttribute('aria-modal'), 'true');
  const labelledby = await dialog.getAttribute('aria-labelledby');
  assert.equal(await page.locator(`#${labelledby}`).innerText(), await page.locator('#mc-warn-title').innerText());
  assert.ok((await page.locator(`#${labelledby}`).innerText()).length > 0);
  assert.equal(await page.evaluate(() => document.activeElement.id), 'mc-warn-cancel', 'Fokus liegt im Dialog (auf Abbrechen)');
  await page.keyboard.press('Tab');
  assert.equal(await page.evaluate(() => document.activeElement.id), 'mc-warn-ok');
  await page.keyboard.press('Tab');
  assert.equal(await page.evaluate(() => document.activeElement.id), 'mc-warn-cancel', 'Tab springt im Dialog zurueck an den Anfang');
  await page.keyboard.press('Shift+Tab');
  assert.equal(await page.evaluate(() => document.activeElement.id), 'mc-warn-ok');
  await page.keyboard.press('Escape');
  assert.equal(await page.locator('#mc-warn-overlay').isVisible(), false);
  assert.equal(calls.length, 0, 'Escape bricht das Verschieben ab');
  assert.equal(await page.evaluate((id) => document.activeElement.closest(`#journal-${id}-form`) !== null, f.journal), true, 'Fokus kehrt ins Formular zurueck');
  // nach dem Abbruch laesst sich das Formular erneut absenden
  await saveButton(page, f.journal).click();
  await until(() => page.locator('#mc-warn-overlay').isVisible(), 'Warn-Dialog beim zweiten Versuch');
  await page.click('#mc-warn-ok');
  await until(() => calls.length === 1, 'gesendete Anfrage');
});

t('Q25 Die Trefferliste haengt direkt unter dem Suchfeld, ueberdeckt weder Feld noch ID-Feld und verschiebt die Ticketliste nicht', async (page, e) => {
  const f = await e.fixture('Q25');
  await e.addNote(f.sameTarget, `${PREFIX} Q25 Kommentar im gleichen Projekt`);
  const prev = await setPluginSettings(e, { show_user_tickets: true });
  try {
    await openEditForm(page, e, f.source, f.journal);
    const search = page.locator(`#ticket_search_${f.journal}`);
    const list = page.locator(`#ticket-autocomplete-list-${f.journal}`);
    const staticList = page.locator(`#ticket-list-${f.journal}`);
    const box = (loc) => loc.evaluate((x) => { const r = x.getBoundingClientRect(); return { top: r.top, bottom: r.bottom, left: r.left, width: r.width }; });
    const before = { static: await box(staticList), search: await box(search) };
    await search.pressSequentially(String(f.sameTarget));
    await until(() => list.isVisible(), 'Trefferliste');
    const s = await box(search);
    const l = await box(list);
    assert.ok(Math.abs(l.top - s.bottom) <= 2, `Liste beginnt direkt unter dem Feld (${l.top} gegen ${s.bottom})`);
    assert.ok(Math.abs(l.left - s.left) <= 2, 'Liste ist am linken Rand des Feldes ausgerichtet');
    assert.ok(l.width >= s.width - 2, 'Liste ist mindestens so breit wie das Feld');
    // Layout bleibt stehen: Suchfeld und Ticketliste haben dieselbe Lage wie vorher
    assert.deepEqual(await box(search), before.search);
    assert.deepEqual(await box(staticList), before.static);
    // Suchfeld und ID-Feld werden nicht ueberdeckt: an ihrer Mitte liegt das Feld selbst oben
    for (const id of [`ticket_search_${f.journal}`, `new_issue_id_${f.journal}`]) {
      const top = await page.evaluate((x) => {
        const el = document.getElementById(x);
        const r = el.getBoundingClientRect();
        return document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2) === el;
      }, id);
      assert.ok(top, `${id} liegt nicht unter der Trefferliste`);
    }
    const z = await page.locator(`#ticket-autocomplete-${f.journal}`).evaluate((x) => Number(getComputedStyle(x).zIndex));
    assert.ok(z > 0 && z < 1000, `massvoller z-index (${z})`);
  } finally {
    await setPluginSettings(e, prev);
  }
});

// ---- Autocomplete (F08, F09, Q24) -------------------------------------------------------------------------

t('F08 Tippen im Suchfeld fragt /move_comments_search/issues mit term und project_id ab, Trefferliste vom echten Server, Klick setzt die ID', async (page, e) => {
  const f = await e.fixture('F08');
  const seen = [];
  page.on('request', (r) => { const u = new URL(r.url()); if (u.pathname === '/move_comments_search/issues') seen.push(u); });
  await openEditForm(page, e, f.source, f.journal);
  await page.locator(`#ticket_search_${f.journal}`).pressSequentially(String(f.sameTarget));
  await until(() => page.locator(`#ticket-autocomplete-list-${f.journal}`).isVisible(), 'Trefferliste');
  const last = seen[seen.length - 1];
  assert.equal(last.searchParams.get('term'), String(f.sameTarget));
  assert.equal(last.searchParams.get('project_id'), String(e.alpha.id));
  assert.ok(seen.length >= String(f.sameTarget).length, 'bei jedem Zeichen eine Anfrage, ohne Verzoegerung');
  const row = page.locator(`#ticket-autocomplete-list-${f.journal} > div`).first();
  assert.equal(await row.innerText(), `#${f.sameTarget} ${PREFIX} F08 Ziel gleiches Projekt \u2014 ${e.alpha.name}`);
  await row.click();
  assert.equal(await page.inputValue(`#new_issue_id_${f.journal}`), String(f.sameTarget));
  assert.equal(await page.locator(`#ticket-autocomplete-list-${f.journal}`).isVisible(), false);
  // leeres Feld (nach trim) versteckt die Liste und fragt nichts ab
  const before = seen.length;
  await page.locator(`#ticket_search_${f.journal}`).fill('   ');
  assert.equal(seen.length, before);
});

t('F08 Textsuche im Betreff liefert nur Tickets des Quellprojekts; Klick ausserhalb versteckt die Trefferliste', async (page, e) => {
  const f = await e.fixture('F08b');
  await openEditForm(page, e, f.source, f.journal);
  await page.locator(`#ticket_search_${f.journal}`).fill('F08b Ziel');
  await until(() => page.locator(`#ticket-autocomplete-list-${f.journal}`).isVisible(), 'Trefferliste');
  const texts = await page.locator(`#ticket-autocomplete-list-${f.journal} > div`).allInnerTexts();
  assert.ok(texts.some((x) => x.startsWith(`#${f.sameTarget} `)), 'Ticket im Quellprojekt gefunden');
  assert.ok(!texts.some((x) => x.startsWith(`#${f.otherTarget} `)), 'Ticket eines anderen Projekts bleibt aussen vor (project_id)');
  await page.locator('h2').first().click();
  await until(async () => !(await page.locator(`#ticket-autocomplete-list-${f.journal}`).isVisible()), 'Liste versteckt');
});

t('F09 Stub: Fehlerantwort (500) und ungueltiges JSON verstecken die Liste ohne Meldung (Client-Logik gegen Stub-Antwort)', async (page, e) => {
  const f = await e.fixture('F09');
  await openEditForm(page, e, f.source, f.journal);
  for (const [status, body] of [[500, '{"error":"x"}'], [200, 'kein json']]) {
    await page.unroute('**/move_comments_search/issues**').catch(() => {});
    await stubJson(page, '**/move_comments_search/issues**', status, body);
    await page.locator(`#ticket_search_${f.journal}`).fill('');
    await page.locator(`#ticket_search_${f.journal}`).pressSequentially('ab');
    await page.waitForTimeout(300);
    assert.equal(await page.locator(`#ticket-autocomplete-list-${f.journal}`).isVisible(), false, `Status ${status}`);
    assert.equal(await page.locator(`#ticket-autocomplete-list-${f.journal}`).innerHTML(), '');
  }
  assert.equal(page.dialogs.length, 0);
});

t('Q24 F08 F23 Die Such-Endpunkte sind erreichbar: JSON-Antworten mit Anmeldung, 404 fuer unbekannte Tickets', async (page, e) => {
  const f = await e.fixture('Q24');
  const r1 = await page.request.get(e.url(`/move_comments_search/issues?term=${f.sameTarget}`), { headers: { Accept: 'application/json' } });
  assert.equal(r1.status(), 200);
  assert.deepEqual((await r1.json()).map((x) => x.id), [f.sameTarget]);
  const r2 = await page.request.get(e.url(`/move_comments_search/check_issue_project?issue_id=${f.otherTarget}`), { headers: { Accept: 'application/json' } });
  assert.equal(r2.status(), 200);
  assert.equal((await r2.json()).project_id, e.beta.id);
  const r3 = await page.request.get(e.url('/move_comments_search/check_issue_project?issue_id=99999999'), { headers: { Accept: 'application/json' } });
  assert.equal(r3.status(), 404);
  await openEditForm(page, e, f.source, f.journal);
  await page.locator(`#ticket_search_${f.journal}`).pressSequentially(String(f.sameTarget));
  await until(() => page.locator(`#ticket-autocomplete-list-${f.journal}`).isVisible(), 'Trefferliste (vorher blieb das Suchfeld wegen 404 leer)');
});

// ---- Pruefung beim Speichern (F20 bis F24) -----------------------------------------------------------------

t('F21 Ziel in anderem Projekt: Warn-Dialog mit Texten (Pruefung am echten Server), nichts wird gesendet; "Abbrechen" laesst das Formular offen', async (page, e) => {
  const f = await e.fixture('F21');
  const calls = await stubJournalUpdate(page, f.journal);
  const checks = watchChecks(page);
  await openEditForm(page, e, f.source, f.journal);
  await page.fill(`#new_issue_id_${f.journal}`, String(f.otherTarget));
  await saveButton(page, f.journal).click();
  await until(() => page.locator('#mc-warn-overlay').isVisible(), 'Warn-Dialog');
  assert.equal(checks[0].searchParams.get('issue_id'), String(f.otherTarget));
  const text = await page.locator('#mc-warn-text').innerText();
  assert.ok(text.includes(String(f.otherTarget)) && text.includes(e.beta.name) && text.includes(e.alpha.name), text);
  assert.ok((await page.locator('#mc-warn-title').innerText()).length > 0);
  assert.equal(calls.length, 0, 'vor der Bestaetigung wird nichts gesendet');
  await page.click('#mc-warn-cancel');
  assert.equal(await page.locator('#mc-warn-overlay').isVisible(), false);
  assert.equal(await page.inputValue(`#new_issue_id_${f.journal}`), String(f.otherTarget));
  assert.equal(calls.length, 0);
  assert.equal(await page.locator(`#journal-${f.journal}-form`).isVisible(), true);
});

t('F22 "Trotzdem verschieben" sendet das Formular mit new_issue_id (Pruefung am echten Server)', async (page, e) => {
  const f = await e.fixture('F22');
  const calls = await stubJournalUpdate(page, f.journal);
  await openEditForm(page, e, f.source, f.journal);
  await page.fill(`#new_issue_id_${f.journal}`, String(f.otherTarget));
  await saveButton(page, f.journal).click();
  await until(() => page.locator('#mc-warn-overlay').isVisible(), 'Warn-Dialog');
  await page.click('#mc-warn-ok');
  await until(() => calls.length === 1, 'gesendete Anfrage');
  assert.equal(calls[0].get('new_issue_id'), String(f.otherTarget));
  assert.equal(await page.locator('#mc-warn-overlay').isVisible(), false);
});

t('F20 Ziel im selben Projekt: keine Rueckfrage, das Formular wird sofort gesendet (Pruefung am echten Server)', async (page, e) => {
  const f = await e.fixture('F20');
  const calls = await stubJournalUpdate(page, f.journal);
  const checks = watchChecks(page);
  await openEditForm(page, e, f.source, f.journal);
  await page.fill(`#new_issue_id_${f.journal}`, String(f.sameTarget));
  await saveButton(page, f.journal).click();
  await until(() => calls.length === 1, 'gesendete Anfrage');
  assert.equal(checks.length, 1);
  assert.equal(calls[0].get('new_issue_id'), String(f.sameTarget));
  assert.equal(await page.locator('#mc-warn-overlay').count(), 0);
});

t('F20 Ohne Ziel-ID wird sofort normal gespeichert, ohne Pruefung (echter Server)', async (page, e) => {
  const f = await e.fixture('F20b');
  const calls = await stubJournalUpdate(page, f.journal);
  let checks = 0;
  page.on('request', (r) => { if (r.url().includes('/move_comments_search/')) checks++; });
  await openEditForm(page, e, f.source, f.journal);
  await saveButton(page, f.journal).click();
  await until(() => calls.length === 1, 'gesendete Anfrage');
  assert.equal(checks, 0);
  assert.ok(!calls[0].get('new_issue_id'));
});

t('F23 Scheitert die Pruefung (unbekanntes Ticket, 404), wird das Formular ohne Rueckfrage gesendet', async (page, e) => {
  const f = await e.fixture('F23');
  const calls = await stubJournalUpdate(page, f.journal);
  const checks = watchChecks(page);
  await openEditForm(page, e, f.source, f.journal);
  await page.fill(`#new_issue_id_${f.journal}`, '99999999');
  await saveButton(page, f.journal).click();
  await until(() => calls.length === 1, 'gesendete Anfrage');
  assert.equal(calls[0].get('new_issue_id'), '99999999');
  assert.equal(checks.length, 1);
  assert.equal(await page.locator('#mc-warn-overlay').count(), 0, 'ohne Treffer gibt es keine Warnung');
});

t('F24 Enter im ID-Feld verhindert den Standard-Submit und startet die Pruefung (echter Server), leeres Feld speichert normal', async (page, e) => {
  const f = await e.fixture('F24');
  const calls = await stubJournalUpdate(page, f.journal);
  const checks = watchChecks(page);
  await openEditForm(page, e, f.source, f.journal);
  await page.fill(`#new_issue_id_${f.journal}`, String(f.otherTarget));
  await page.press(`#new_issue_id_${f.journal}`, 'Enter');
  await until(() => page.locator('#mc-warn-overlay').isVisible(), 'Warn-Dialog nach Enter');
  assert.equal(checks.length, 1);
  assert.equal(calls.length, 0);
  await page.click('#mc-warn-cancel');
  await page.fill(`#new_issue_id_${f.journal}`, '');
  await page.press(`#new_issue_id_${f.journal}`, 'Enter');
  await until(() => calls.length === 1, 'normale Speicherung bei leerem Feld');
  assert.equal(checks.length, 1, 'bei leerem Feld keine Pruefung');
});

// ---- Verschieben (F25 bis F29, F34 bis F38, F43) -----------------------------------------------------------

t('F25 F26 Verschieben ueber die Oberflaeche: Kommentar verschwindet im Quellticket und erscheint mit neuem Text im Zielticket', async (page, e) => {
  const f = await e.fixture('F25');
  await openEditForm(page, e, f.source, f.journal);
  const edited = `${f.notes} bearbeitet`;
  await page.fill(`#journal_${f.journal}_notes`, edited);
  await page.fill(`#new_issue_id_${f.journal}`, String(f.sameTarget));
  await saveButton(page, f.journal).click();
  await until(async () => (await page.locator(`#change-${f.journal}`).count()) === 0, 'Kommentar im Quellticket entfernt');
  assert.equal(page.dialogs.length, 0, 'keine Erfolgsmeldung und kein Alert');
  assert.equal(new URL(page.url()).pathname, `/issues/${f.source}`);
  const source = await e.journals(f.source);
  assert.ok(!source.some((j) => (j.notes || '').includes(f.notes)));
  const target = await e.journals(f.sameTarget);
  const moved = target.find((j) => j.notes === edited);
  assert.ok(moved, 'Kommentar im Zielticket');
  assert.notEqual(moved.id, f.journal, 'neue Journal-ID (F27)');
  const me = (await e.api('/users/current.json')).user;
  assert.equal(moved.user.id, me.id, 'Autor bleibt der urspruengliche Autor (F26)');
  await page.goto(e.url(`/issues/${f.sameTarget}`), { waitUntil: 'domcontentloaded' });
  assert.match(await page.locator('#history').innerText(), new RegExp(edited.replace(/[[\]]/g, '\\$&')));
});

t('F36 Verschieben legt keinen Verschiebe-Eintrag an: weder im Quell- noch im Zielticket', async (page, e) => {
  const f = await e.fixture('F36');
  await openEditForm(page, e, f.source, f.journal);
  await page.fill(`#new_issue_id_${f.journal}`, String(f.sameTarget));
  await saveButton(page, f.journal).click();
  await until(async () => (await page.locator(`#change-${f.journal}`).count()) === 0, 'Kommentar entfernt');
  const source = await e.journals(f.source);
  const target = await e.journals(f.sameTarget);
  assert.equal(source.length, 0, 'Quellticket ohne Journal');
  assert.equal(target.length, 1, 'Zielticket nur mit dem verschobenen Kommentar');
  assert.equal(target[0].notes, f.notes);
});

t('F37 redirect_after_move=1: Nach dem Verschieben wechselt der Browser auf das Zielticket', async (page, e) => {
  const f = await e.fixture('F37');
  const prev = await setPluginSettings(e, { redirect_after_move: true });
  try {
    await openEditForm(page, e, f.source, f.journal);
    await page.fill(`#new_issue_id_${f.journal}`, String(f.sameTarget));
    await saveButton(page, f.journal).click();
    await until(() => new URL(page.url()).pathname === `/issues/${f.sameTarget}`, 'Weiterleitung auf das Zielticket');
  } finally {
    await setPluginSettings(e, prev);
  }
});

t('F37 redirect_after_move=0 (Vorgabe): Der Browser bleibt auf dem Quellticket', async (page, e) => {
  const f = await e.fixture('F37b');
  await openEditForm(page, e, f.source, f.journal);
  await page.fill(`#new_issue_id_${f.journal}`, String(f.sameTarget));
  await saveButton(page, f.journal).click();
  await until(async () => (await page.locator(`#change-${f.journal}`).count()) === 0, 'Kommentar entfernt');
  await page.waitForTimeout(300);
  assert.equal(new URL(page.url()).pathname, `/issues/${f.source}`);
});

t('F38 Q27 Ungueltige Ziel-ID: Hinweis (flash error) im Kommentar statt Alert, Bearbeitung bleibt gespeichert, nichts wird verschoben', async (page, e) => {
  const f = await e.fixture('F38');
  await openEditForm(page, e, f.source, f.journal);
  const edited = `${f.notes} nur bearbeitet`;
  await page.fill(`#journal_${f.journal}_notes`, edited);
  await page.fill(`#new_issue_id_${f.journal}`, '99999999');
  await saveButton(page, f.journal).click();
  const flash = page.locator(`#journal-${f.journal}-notes #mc-flash-${f.journal}`);
  await until(() => flash.isVisible(), 'Hinweis im Kommentar');
  assert.equal(page.dialogs.length, 0, 'kein Browser-Alert mehr');
  const text = await flash.innerText();
  assert.match(text, /99999999/);
  assert.match(text, /Wrong target issue ID specified|Falsche Ziel/);
  assert.match(await flash.getAttribute('class'), /flash.*error/);
  assert.equal(await flash.getAttribute('role'), 'alert');
  const source = await e.journals(f.source);
  assert.ok(source.some((j) => j.notes === edited), 'Bearbeitung bleibt am Quell-Kommentar');
  // ein zweiter Fehlversuch ersetzt den Hinweis, er stapelt sich nicht
  await openAnotherEditForm(page, f.journal);
  await page.fill(`#new_issue_id_${f.journal}`, '99999998');
  await saveButton(page, f.journal).click();
  await until(async () => /99999998/.test(await page.locator(`#mc-flash-${f.journal}`).first().innerText().catch(() => '')), 'neuer Hinweis');
  assert.equal(await page.locator(`#mc-flash-${f.journal}`).count(), 1);
});

t('Q27 Ungueltige Ziel-ID und leerer Text: der Kommentar entfaellt, der Hinweis erscheint im Verlauf; HTML in der ID wird als Text gezeigt', async (page, e) => {
  const f = await e.fixture('Q27b');
  await openEditForm(page, e, f.source, f.journal);
  await page.fill(`#journal_${f.journal}_notes`, '');
  await page.fill(`#new_issue_id_${f.journal}`, '<b>zzz</b>');
  await saveButton(page, f.journal).click();
  const flash = page.locator(`#history #mc-flash-${f.journal}`);
  await until(() => flash.isVisible(), 'Hinweis im Verlauf');
  assert.equal(page.dialogs.length, 0);
  assert.equal(await flash.locator('b').count(), 0, 'HTML wird nicht interpretiert');
  assert.match(await flash.innerText(), /<b>zzz<\/b>/);
});

t('F43 Speichern ohne Ziel-ID: Kommentar wird nur bearbeitet, bleibt im Quellticket, keine Meldung', async (page, e) => {
  const f = await e.fixture('F43');
  await openEditForm(page, e, f.source, f.journal);
  const edited = `${f.notes} geaendert`;
  await page.fill(`#journal_${f.journal}_notes`, edited);
  await saveButton(page, f.journal).click();
  await until(async () => (await e.journals(f.source)).some((j) => j.notes === edited), 'Bearbeitung gespeichert');
  assert.equal(page.dialogs.length, 0);
  assert.equal(new URL(page.url()).pathname, `/issues/${f.source}`);
  const source = await e.journals(f.source);
  assert.equal(source.find((j) => j.notes === edited).id, f.journal, 'Journal-ID unveraendert');
});

// ---- Sonstiges (F44, F45) -----------------------------------------------------------------------------------

t('F44 Ticketseite und Bearbeiten-Formular laden ohne Fehler (Partial-Platzhalter vom mail_handler oder Kompat-Pfad, keine JavaScript-Fehler)', async (page, e) => {
  const f = await e.fixture('F44');
  const res = await page.goto(e.url(`/issues/${f.source}`), { waitUntil: 'domcontentloaded' });
  assert.equal(res.status(), 200);
  await openEditForm(page, e, f.source, f.journal);
  assert.equal(await page.locator('input[name="new_issue_id"]').count(), 1);
  assert.equal(await page.locator(`input#new_issue_id_${f.journal}`).count(), 1);
});

t('F45 Sprachen: deutsche und englische Oberflaeche zeigen die jeweilige Ueberschrift (Benutzersprache des Kontos admin)', async (page, e) => {
  const f = await e.fixture('F45');
  const me = (await e.api('/users/current.json')).user;
  const original = me.language || 'en';
  try {
    for (const [lang, expected] of [['de', 'Kommentar zu anderem Ticket verschieben'], ['en', 'Move comment to another issue']]) {
      await e.api(`/users/${me.id}.json`, { method: 'PUT', body: { user: { language: lang } } });
      await openEditForm(page, e, f.source, f.journal);
      assert.match(await page.locator(`#journal-${f.journal}-form`).innerText(), new RegExp(expected));
    }
  } finally {
    await e.api(`/users/${me.id}.json`, { method: 'PUT', body: { user: { language: original } } });
  }
});

// ---- Lauf ---------------------------------------------------------------------------------------------------

let code = 0;
try {
  await env.start();
  await env.resolveProjects();
  const { passed, failed } = await suite.run(opt.only);
  if (env.blocked.length) console.log(`Hinweis: ${env.blocked.length} Anfragen nach aussen blockiert`);
  console.log(`${passed} Tests bestanden`);
  if (failed.length) {
    console.log(`${failed.length} Tests fehlgeschlagen: ${failed.join('; ')}`);
    code = 1;
  }
} catch (err) {
  console.log(`FEHLER  Vorbereitung\n        ${err && err.message ? err.message : err}`);
  code = 1;
} finally {
  await env.stop();
}
process.exit(code);
