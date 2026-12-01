/*
 * redmine_move_comments (K3): Kommentare per Ziehen oder Auswahlliste in ein Unterticket verschieben.
 * Uebernommen aus journal_navigator (comment_move.js); die Schnittstelle window.RedmineCommentMove.apply(opts)
 * und das Verhalten bleiben, damit Aufrufer (auch ein spaeteres journal_navigator) nichts aendern muessen.
 *
 * Technik: reine HTML5-Drag-and-Drop-Ereignisse (dragstart/dragover/dragleave/drop/dragend) an normalen
 * DOM-Elementen, keine Bibliothek. Das Umhaengen selbst macht der Server (POST opts.moveUrl).
 *
 * Die Ansicht ist je Seite zuschaltbar: Ein Knopf ueber dem Verlauf schaltet den Verschiebemodus ein und aus
 * (gemerkt im localStorage). Im Modus zeigt jeder bearbeitbare Kommentar einen Griff, mit zwei Wegen, die beide
 * nur die Untertickets des Tickets anbieten:
 *  - Klick auf den Griff: eine Auswahlliste neben dem Griff (ID und erste Woerter des Titels, filterbar ab
 *    sieben Zielen, per Tastatur bedienbar, zuletzt verwendetes Ziel zuerst);
 *  - Ziehen des Griffs: ein am unteren Rand befestigtes Dock listet die Untertickets als Ablageziele.
 *
 * opts:
 *   enabled   Wahrheitswert, ohne Wirkung wenn falsch
 *   moveUrl   Ziel der POST-Anfrage (journal_id, target_issue_id)
 *   i18n      dragHint, confirmMove, moveError, modeOn, modeOff, modeHint, dockTitle, dockRelease,
 *             pickerTitle, pickerFilter, pickerEmpty, pickerLast  (Platzhalter %{target})
 *   targets   (neu, optional) [{id, label}] vom Server; fehlt es, werden die Ziele aus den Zeilen des
 *             Unterticket-Baums (#issue_tree) gelesen wie bisher
 *
 * Marker: Waehrend des Ziehens steht die Klasse jn-move-active am body (journal_collapse.js von
 * journal_navigator prueft sie und klappt dann keine Kommentare zu), dazu mc-drag-active.
 * Die Funktion apply ist idempotent: ein zweiter Aufruf auf derselben Seite tut nichts.
 */
(function () {
  'use strict';

  // Bereits geladen (zum Beispiel vom alten journal_navigator): das erste Skript gewinnt, keine doppelte Oberflaeche.
  if (window.RedmineCommentMove) return;

  // Derselbe Schluessel wie im alten journal_navigator, damit ein gemerkter Modus erhalten bleibt.
  var MODE_STORAGE_KEY = 'jn_move_mode';
  var TITLE_WORDS = 5;       // words of the sub-ticket title shown in picker/dock
  var FILTER_MIN_TARGETS = 7; // show the picker's filter field from this many sub-tickets

  function journalIdFromContainer(journal) {
    var notes = journal.querySelector('[id^="journal-"][id$="-notes"]');
    if (!notes) return null;
    var m = /^journal-(\d+)-notes$/.exec(notes.id);
    return m ? m[1] : null;
  }

  // A journal is only draggable if Redmine itself rendered an edit link for
  // it, which core only does when journal.editable_by?(User.current) is
  // true -- this mirrors that same permission check without duplicating it.
  function isEditable(journal) {
    return !!journal.querySelector('a.icon-edit[href*="/journals/"]');
  }

  // The handle sits right next to the comment's header line ("Von X vor Y
  // aktualisiert ..."), not on the whole comment -- makes it obvious and avoids
  // accidentally starting a drag while selecting text inside the comment.
  //
  // ".journal-info" is the span that wraps exactly that "Von ... aktualisiert"
  // text; inserting right after it puts the handle next to it instead of at
  // the very end of the header (past the edit/delete/quote icons).
  function insertHandle(journal, handle) {
    var info = journal.querySelector('.journal-info');
    if (info && info.parentNode) {
      info.parentNode.insertBefore(handle, info.nextSibling);
      return;
    }

    var header = journal.querySelector('h4.note-header')
      || journal.querySelector('.journal-header')
      || journal.querySelector('h4');
    if (header) {
      header.appendChild(handle);
      return;
    }

    journal.insertBefore(handle, journal.firstChild);
  }

  function createHandle(opts) {
    var handle = document.createElement('span');
    handle.className = 'mc-drag-handle';
    handle.setAttribute('draggable', 'true');
    // keyboard alternative to dragging: Enter/Space opens the picker
    handle.setAttribute('role', 'button');
    handle.setAttribute('tabindex', '0');
    handle.setAttribute('aria-haspopup', 'dialog');
    handle.setAttribute('aria-expanded', 'false');
    handle.title = opts.i18n.dragHint;
    handle.textContent = '⠿';
    return handle;
  }

  // Core's render_descendants_tree is supposed to render each row with both
  // id="issue-<id>" and a "issue-<id>" class token, but some Redmine
  // builds/themes (confirmed on staging) only render the class, not the id --
  // the same kind of markup drift already seen with the journal notes div.
  // Falling back to the row's own checkbox value and, failing that, its
  // class list / subject link means this still works either way.
  function targetIdFor(row) {
    var checkbox = row.querySelector('input[name="ids[]"]');
    if (checkbox && /^\d+$/.test(checkbox.value)) return checkbox.value;

    var classMatch = /\bissue-(\d+)\b/.exec(row.className);
    if (classMatch) return classMatch[1];

    var idMatch = /^issue-(\d+)$/.exec(row.id);
    if (idMatch) return idMatch[1];

    var link = row.querySelector('td.subject a[href*="/issues/"]');
    if (link) {
      var hrefMatch = /\/issues\/(\d+)/.exec(link.getAttribute('href'));
      if (hrefMatch) return hrefMatch[1];
    }

    return null;
  }

  function subtaskRows(tree) {
    return Array.prototype.filter.call(tree.querySelectorAll('tr.issue'), function (row) {
      return targetIdFor(row) !== null;
    });
  }

  function targetLabelFor(row) {
    var cell = row.querySelector('td.subject');
    return cell ? cell.textContent.replace(/\s+/g, ' ').trim() : null;
  }

  // The tree cell reads "Aufgabe #203: Der eigentliche Titel" -> keep what
  // follows the "#203" (and the colon), or the whole text if it doesn't match.
  function subjectFromLabel(label, id) {
    var m = new RegExp('#' + id + '\\s*:?\\s*([\\s\\S]*)$').exec(label);
    var subject = m ? m[1].trim() : label;
    return subject || label;
  }

  function firstWords(text, count) {
    var words = text.split(/\s+/).filter(Boolean);
    if (words.length <= count) return words.join(' ');
    return words.slice(0, count).join(' ') + ' …';
  }

  // Das CSRF-Token liefert die Basis (rb_request.js, ueber den Head-Hook geladen).
  function csrfToken() {
    return window.RedmineBase.csrfToken();
  }

  function readStoredMode() {
    try { return window.localStorage.getItem(MODE_STORAGE_KEY) === '1'; } catch (err) { return false; }
  }

  function storeMode(on) {
    try { window.localStorage.setItem(MODE_STORAGE_KEY, on ? '1' : '0'); } catch (err) { /* private mode etc. */ }
  }

  // Ziele vom Server: [{id, label}] mit ganzzahliger ID; alles andere wird ignoriert.
  function serverTargetList(list) {
    if (!Array.isArray(list)) return [];
    return list.filter(function (item) {
      return item && /^\d+$/.test(String(item.id)) && typeof item.label === 'string' && item.label !== '';
    }).map(function (item) {
      return { id: String(item.id), label: item.label };
    });
  }

  function el(tag, className, text) {
    var node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined) node.textContent = text;
    return node;
  }

  // "#203  first few words of the title" -- same look in picker and dock
  function fillTargetLabel(node, target) {
    node.appendChild(el('span', 'mc-drag-target-id', '#' + target.id));
    node.appendChild(el('span', 'mc-drag-target-title', target.short));
  }

  function createToggle(opts) {
    var toolbar = el('div', 'mc-drag-toolbar');
    var button = el('button', 'mc-drag-toggle');
    button.type = 'button';
    button.title = opts.i18n.modeHint;
    button.setAttribute('aria-pressed', 'false');
    button.appendChild(el('span', 'mc-drag-toggle-icon', '⠿'));
    var label = el('span', 'mc-drag-toggle-label', opts.i18n.modeOn);
    button.appendChild(label);
    toolbar.appendChild(button);
    return { toolbar: toolbar, button: button, label: label };
  }

  // Fixed to the viewport, shown only while a comment is being dragged.
  // Every chip is a drop target for one sub-ticket.
  function createDock(targets, opts) {
    var dock = el('div', 'mc-drag-dock');
    dock.setAttribute('role', 'region');

    var status = el('div', 'mc-drag-dock-status', opts.i18n.dockTitle);
    status.setAttribute('aria-live', 'polite');
    dock.appendChild(status);

    var list = el('div', 'mc-drag-dock-list');
    targets.forEach(function (target) {
      var chip = el('div', 'mc-drag-chip mc-drag-drop');
      chip.setAttribute('data-mc-target-id', target.id);
      chip.title = target.label;
      fillTargetLabel(chip, target);
      list.appendChild(chip);
    });
    dock.appendChild(list);

    return { el: dock, status: status };
  }

  // Opened by clicking a handle; one shared element, positioned next to the
  // handle that opened it.
  function createPicker(targets, opts) {
    var root = el('div', 'mc-drag-picker');
    root.setAttribute('role', 'dialog');
    root.setAttribute('aria-label', opts.i18n.pickerTitle);
    root.hidden = true;

    root.appendChild(el('div', 'mc-drag-picker-title', opts.i18n.pickerTitle));

    var filter = null;
    if (targets.length >= FILTER_MIN_TARGETS) {
      filter = el('input', 'mc-drag-picker-filter');
      filter.type = 'text';
      filter.autocomplete = 'off';
      filter.placeholder = opts.i18n.pickerFilter;
      filter.setAttribute('aria-label', opts.i18n.pickerFilter);
      root.appendChild(filter);
    }

    var list = el('div', 'mc-drag-picker-list');
    var items = targets.map(function (target) {
      var item = el('button', 'mc-drag-pick');
      item.type = 'button';
      item.setAttribute('data-mc-target-id', target.id);
      item.title = target.label;
      fillTargetLabel(item, target);
      list.appendChild(item);
      return item;
    });
    root.appendChild(list);

    var empty = el('div', 'mc-drag-picker-empty', opts.i18n.pickerEmpty);
    empty.hidden = true;
    root.appendChild(empty);

    return { el: root, filter: filter, list: list, items: items, empty: empty };
  }

  function apply(opts) {
    if (!opts.enabled) return;

    var historyEl = document.getElementById('history');
    var tree = document.getElementById('issue_tree');
    if (!historyEl || historyEl.hasAttribute('data-mc-drag')) return;

    var rows = tree ? subtaskRows(tree) : [];
    var serverTargets = serverTargetList(opts.targets);
    if (rows.length === 0 && serverTargets.length === 0) return;

    var journals = Array.prototype.slice.call(historyEl.querySelectorAll('.journal.has-notes'));
    var draggable = journals.filter(isEditable);
    if (draggable.length === 0) return;

    historyEl.setAttribute('data-mc-drag', '1');
    draggable.forEach(function (journal) {
      insertHandle(journal, createHandle(opts));
    });

    // Ziele: vom Server, sonst aus den Zeilen des Baums. Zeilen des Baums sind in beiden Faellen Ablageflaechen,
    // sofern ihr Ticket ein Ziel ist.
    var targets = [];
    var targetsById = {};
    function addTarget(id, label) {
      if (targetsById[id]) return;
      var subject = subjectFromLabel(label, id);
      targetsById[id] = { id: id, label: label, title: subject, short: firstWords(subject, TITLE_WORDS) };
      targets.push(targetsById[id]);
    }
    serverTargets.forEach(function (target) { addTarget(target.id, target.label); });
    rows.forEach(function (row) {
      var id = targetIdFor(row);
      if (serverTargets.length > 0 && !targetsById[id]) return;
      row.classList.add('mc-drag-drop');
      row.setAttribute('data-mc-target-id', id);
      addTarget(id, targetLabelFor(row) || ('#' + id));
    });

    var dock = createDock(targets, opts);
    document.body.appendChild(dock.el);

    var picker = createPicker(targets, opts);
    document.body.appendChild(picker.el);

    var toggle = createToggle(opts);
    historyEl.insertBefore(toggle.toolbar, historyEl.firstChild);

    var pickerHandle = null;  // the handle the picker is currently open for
    var lastTargetId = null;  // most recent successful target, offered first
    var dragJournal = null;

    // ---- mode toggle ------------------------------------------------------

    function setMode(on) {
      if (!on) closePicker(false);
      historyEl.classList.toggle('mc-drag-mode', on);
      toggle.button.setAttribute('aria-pressed', on ? 'true' : 'false');
      toggle.label.textContent = on ? opts.i18n.modeOff : opts.i18n.modeOn;
    }

    toggle.button.addEventListener('click', function () {
      var on = !historyEl.classList.contains('mc-drag-mode');
      setMode(on);
      storeMode(on);
    });

    function modeOn() {
      return historyEl.classList.contains('mc-drag-mode');
    }

    // ---- picker (click on a handle) --------------------------------------

    // in DOM order: markLastUsed() reorders the list, picker.items does not follow
    function visibleItems() {
      return Array.prototype.filter.call(picker.list.children, function (item) { return !item.hidden; });
    }

    function applyFilter() {
      var query = picker.filter ? picker.filter.value.trim().toLowerCase().replace(/^#/, '') : '';
      var shown = 0;
      picker.items.forEach(function (item) {
        var target = targetsById[item.getAttribute('data-mc-target-id')];
        var hit = !query || target.id.indexOf(query) !== -1 || target.title.toLowerCase().indexOf(query) !== -1;
        item.hidden = !hit;
        if (hit) shown += 1;
      });
      picker.empty.hidden = shown !== 0;
    }

    // last used target goes to the top, so moving many comments into the same
    // sub-ticket is one click each
    function markLastUsed() {
      picker.items.forEach(function (item) {
        var isLast = item.getAttribute('data-mc-target-id') === lastTargetId;
        item.classList.toggle('mc-drag-pick-last', isLast);
        if (isLast) {
          picker.list.insertBefore(item, picker.list.firstChild);
          item.title = targetsById[lastTargetId].label + ' – ' + opts.i18n.pickerLast;
        } else {
          item.title = targetsById[item.getAttribute('data-mc-target-id')].label;
        }
      });
    }

    function positionPicker() {
      if (!pickerHandle) return;
      var handleRect = pickerHandle.getBoundingClientRect();
      // the handle scrolled out of sight: the picker has nothing to point at
      if (handleRect.bottom < 0 || handleRect.top > window.innerHeight) {
        closePicker(false);
        return;
      }

      var margin = 8;
      var pickerRect = picker.el.getBoundingClientRect();
      var below = window.innerHeight - handleRect.bottom - margin;
      var above = handleRect.top - margin;
      var top = (pickerRect.height <= below || below >= above)
        ? handleRect.bottom + 4
        : handleRect.top - pickerRect.height - 4;
      top = Math.max(margin, Math.min(top, window.innerHeight - pickerRect.height - margin));
      var left = Math.max(margin, Math.min(handleRect.left, window.innerWidth - pickerRect.width - margin));
      picker.el.style.top = top + 'px';
      picker.el.style.left = left + 'px';
    }

    function openPicker(handle) {
      if (pickerHandle === handle) { closePicker(true); return; }
      closePicker(false);

      pickerHandle = handle;
      handle.setAttribute('aria-expanded', 'true');
      if (picker.filter) picker.filter.value = '';
      applyFilter();
      markLastUsed();
      picker.el.hidden = false;
      positionPicker();

      var first = picker.filter || visibleItems()[0];
      if (first) first.focus({ preventScroll: true });
    }

    function closePicker(restoreFocus) {
      if (!pickerHandle) return;
      var handle = pickerHandle;
      pickerHandle = null;
      picker.el.hidden = true;
      handle.setAttribute('aria-expanded', 'false');
      if (restoreFocus) handle.focus({ preventScroll: true });
    }

    function choose(targetId) {
      var handle = pickerHandle;
      var journal = handle && handle.closest('.journal');
      var journalId = journal && journalIdFromContainer(journal);
      closePicker(false);
      if (!journal || !journalId) return;
      moveComment(journal, journalId, targetId, rowFor(targetId));
    }

    historyEl.addEventListener('click', function (e) {
      var handle = e.target.closest && e.target.closest('.mc-drag-handle');
      if (handle && modeOn()) openPicker(handle);
    });

    historyEl.addEventListener('keydown', function (e) {
      if (e.key !== 'Enter' && e.key !== ' ') return;
      if (!e.target.classList || !e.target.classList.contains('mc-drag-handle') || !modeOn()) return;
      e.preventDefault();
      openPicker(e.target);
    });

    picker.list.addEventListener('click', function (e) {
      var item = e.target.closest('.mc-drag-pick');
      if (item) choose(item.getAttribute('data-mc-target-id'));
    });

    if (picker.filter) picker.filter.addEventListener('input', function () {
      applyFilter();
      positionPicker();
    });

    picker.el.addEventListener('keydown', function (e) {
      if (e.key === 'Escape') {
        e.preventDefault();
        closePicker(true);
      } else if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        var focusable = (picker.filter ? [picker.filter] : []).concat(visibleItems());
        var index = focusable.indexOf(document.activeElement);
        var next = Math.max(0, Math.min(focusable.length - 1, index + (e.key === 'ArrowDown' ? 1 : -1)));
        if (focusable[next]) { e.preventDefault(); focusable[next].focus(); }
      } else if (e.key === 'Enter' && e.target === picker.filter) {
        var firstHit = visibleItems()[0];
        if (firstHit) { e.preventDefault(); choose(firstHit.getAttribute('data-mc-target-id')); }
      }
    });

    document.addEventListener('pointerdown', function (e) {
      if (!pickerHandle) return;
      if (picker.el.contains(e.target) || pickerHandle.contains(e.target)) return;
      closePicker(false);
    }, true);

    window.addEventListener('scroll', positionPicker, { passive: true, capture: true });
    window.addEventListener('resize', positionPicker);

    // ---- drag & drop ------------------------------------------------------

    function targetElementFor(e) {
      return e.target && e.target.closest ? e.target.closest('.mc-drag-drop') : null;
    }

    function labelForTarget(node) {
      var id = node.getAttribute('data-mc-target-id');
      return targetsById[id] ? targetsById[id].label : ('#' + id);
    }

    function rowFor(targetId) {
      return tree ? tree.querySelector('tr.mc-drag-drop[data-mc-target-id="' + targetId + '"]') : null;
    }

    function clearOver() {
      Array.prototype.forEach.call(document.querySelectorAll('.mc-drag-over'), function (node) {
        node.classList.remove('mc-drag-over');
      });
      dock.status.textContent = opts.i18n.dockTitle;
    }

    function endDrag() {
      Array.prototype.forEach.call(historyEl.querySelectorAll('.mc-drag-dragging'), function (node) {
        node.classList.remove('mc-drag-dragging');
      });
      dragJournal = null;
      document.body.classList.remove('jn-move-active', 'mc-drag-active');
      clearOver();
    }

    historyEl.addEventListener('dragstart', function (e) {
      // Only our own handle starts a move; native drags of links, images or
      // selected text inside the history must keep working, so don't cancel them.
      var handle = e.target.closest && e.target.closest('.mc-drag-handle');
      if (!handle || !modeOn()) return;
      var journal = handle.closest('.journal');
      if (!journal) { e.preventDefault(); return; }
      closePicker(false);
      dragJournal = journal;
      handle.classList.add('mc-drag-dragging');
      document.body.classList.add('jn-move-active', 'mc-drag-active');
      e.dataTransfer.effectAllowed = 'move';
      try { e.dataTransfer.setData('text/plain', journalIdFromContainer(journal) || ''); } catch (err) { /* IE */ }
    });

    historyEl.addEventListener('dragend', endDrag);

    // Targets are the tree rows and the dock chips, which live in different
    // places in the DOM -> delegate on the document.
    document.addEventListener('dragover', function (e) {
      if (!dragJournal) return;
      var target = targetElementFor(e);
      if (!target) return;
      e.preventDefault();
      e.dataTransfer.dropEffect = 'move';
      if (!target.classList.contains('mc-drag-over')) {
        clearOver();
        target.classList.add('mc-drag-over');
        dock.status.textContent = opts.i18n.dockRelease.replace('%{target}', labelForTarget(target));
      }
    });

    document.addEventListener('dragleave', function (e) {
      var target = targetElementFor(e);
      if (!target) return;
      if (e.relatedTarget && target.contains(e.relatedTarget)) return;
      target.classList.remove('mc-drag-over');
      if (!document.querySelector('.mc-drag-over')) dock.status.textContent = opts.i18n.dockTitle;
    });

    document.addEventListener('drop', function (e) {
      if (!dragJournal) return;
      var target = targetElementFor(e);
      if (!target) return;
      e.preventDefault();

      var journal = dragJournal;
      var journalId = journalIdFromContainer(journal);
      var targetId = target.getAttribute('data-mc-target-id');
      var targetLabel = labelForTarget(target);
      endDrag();
      if (!journalId || !targetId) return;

      if (!window.confirm(opts.i18n.confirmMove.replace('%{target}', targetLabel))) return;

      moveComment(journal, journalId, targetId, rowFor(targetId));
    });

    // ---- the move itself (shared by drop and picker) ----------------------

    function moveComment(journal, journalId, targetId, row) {
      if (journal.classList.contains('mc-drag-busy')) return;
      journal.classList.add('mc-drag-busy');

      var body = new URLSearchParams();
      body.append('journal_id', journalId);
      body.append('target_issue_id', targetId);

      fetch(opts.moveUrl, {
        method: 'POST',
        credentials: 'same-origin',
        headers: {
          'X-CSRF-Token': csrfToken(),
          'X-Requested-With': 'XMLHttpRequest',
          'Accept': 'application/json',
          'Content-Type': 'application/x-www-form-urlencoded'
        },
        body: body.toString()
      }).then(function (res) {
        return res.json().catch(function () { return { ok: false, error: 'HTTP ' + res.status }; });
      }).then(function (data) {
        journal.classList.remove('mc-drag-busy');
        if (!data.ok) {
          window.alert(data.error || opts.i18n.moveError);
          return;
        }

        lastTargetId = targetId;

        if (row) {
          row.classList.add('mc-drag-done');
          setTimeout(function () { row.classList.remove('mc-drag-done'); }, 900);
        }

        // Ausblenden: feste Hoehe setzen, Uebergang einschalten, dann auf 0 fahren (dynamische Zahl, daher inline).
        journal.style.maxHeight = journal.offsetHeight + 'px';
        void journal.offsetWidth; // Reflow erzwingen, damit der Uebergang greift
        journal.classList.add('mc-drag-removing');
        journal.style.maxHeight = '0';
        setTimeout(function () {
          if (journal.parentNode) journal.parentNode.removeChild(journal);
        }, 260);
      }).catch(function (err) {
        journal.classList.remove('mc-drag-busy');
        window.alert(opts.i18n.moveError + ': ' + err);
      });
    }

    setMode(readStoredMode());
  }

  window.RedmineCommentMove = { apply: apply };
})();
