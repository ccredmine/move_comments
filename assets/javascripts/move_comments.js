/*
 * redmine_move_comments: Verhalten des Formularblocks "Kommentar zu anderem Ticket verschieben" (Q12).
 *
 * Der Block (div.mc-move, Partial journals/_notes_edit) wird per AJAX in die Ticketseite eingefuegt, je
 * Bearbeitungsformular einmal. Dieses Skript wird deshalb nur einmal ueber den Layout-Hook geladen und arbeitet
 * mit Ereignis-Delegation am document. Die Konfiguration kommt aus den data-Attributen des Blocks:
 *   data-mc-check-url, data-mc-search-url, data-mc-origin-project-id, data-mc-origin-project-name, data-mc-labels
 */
(function () {
  'use strict';

  if (window.MoveComments) { return; }
  window.MoveComments = { version: 1 };

  var BLOCK = '.mc-move';
  var overlay = null;
  var modalState = null;

  // ── Hilfsfunktionen ────────────────────────────────────────────────────────

  function closest(el, selector) {
    return el && el.closest ? el.closest(selector) : null;
  }

  function blockOf(el) {
    return closest(el, BLOCK);
  }

  function issueField(block) {
    return block ? block.querySelector('input.mc-issue-id') : null;
  }

  function searchField(block) {
    return block ? block.querySelector('input.mc-search-input') : null;
  }

  function suggestions(block) {
    return block ? block.querySelector('.mc-suggestions') : null;
  }

  function labelsOf(block) {
    try {
      return JSON.parse(block.getAttribute('data-mc-labels') || '{}');
    } catch (e) {
      return {};
    }
  }

  function replaceAll(text, token, value) {
    return String(text).split(token).join(String(value));
  }

  // Ausblenden ueber die Kernklasse "hidden" (Design-Standard X2), nicht ueber das Attribut oder style
  function setHidden(el, hidden) {
    el.classList.toggle('hidden', hidden);
  }

  function isHidden(el) {
    return el.classList.contains('hidden');
  }

  function selectIssue(block, issueId) {
    var field = issueField(block);
    if (field) { field.value = issueId; }
  }

  // ── Warndialog ─────────────────────────────────────────────────────────────

  function ensureModal() {
    if (overlay && document.body.contains(overlay)) { return overlay; }

    overlay = document.createElement('div');
    overlay.id = 'mc-warn-overlay';
    overlay.className = 'mc-overlay';
    setHidden(overlay, true);

    var box = document.createElement('div');
    box.id = 'mc-warn-dialog';
    box.className = 'mc-dialog';
    box.setAttribute('role', 'dialog');
    box.setAttribute('aria-modal', 'true');
    box.setAttribute('aria-labelledby', 'mc-warn-title');
    box.setAttribute('aria-describedby', 'mc-warn-text');
    box.tabIndex = -1;

    var title = document.createElement('p');
    title.id = 'mc-warn-title';
    title.className = 'mc-dialog-title';

    var text = document.createElement('p');
    text.id = 'mc-warn-text';
    text.className = 'mc-dialog-text';

    var row = document.createElement('div');
    row.className = 'mc-dialog-buttons';

    var cancel = document.createElement('button');
    cancel.id = 'mc-warn-cancel';
    cancel.type = 'button';
    cancel.className = 'mc-dialog-cancel';

    var ok = document.createElement('button');
    ok.id = 'mc-warn-ok';
    ok.type = 'button';
    ok.className = 'mc-dialog-ok';

    row.appendChild(cancel);
    row.appendChild(ok);
    box.appendChild(title);
    box.appendChild(text);
    box.appendChild(row);
    overlay.appendChild(box);
    document.body.appendChild(overlay);
    return overlay;
  }

  function closeModal(confirmed) {
    if (!modalState) { return; }
    var state = modalState;
    modalState = null;
    setHidden(overlay, true);
    if (state.previousFocus && state.previousFocus.focus && document.body.contains(state.previousFocus)) {
      state.previousFocus.focus();
    }
    if (confirmed) { state.onConfirm(); } else { state.onCancel(); }
  }

  function showWarningModal(block, targetProjectName, targetIssueId, onConfirm, onCancel) {
    var labels = labelsOf(block);
    var el = ensureModal();
    var warning = labels.warning_text || '';
    warning = replaceAll(warning, '%{issue_id}', targetIssueId);
    warning = replaceAll(warning, '%{target_project}', targetProjectName);
    warning = replaceAll(warning, '%{source_project}', block.getAttribute('data-mc-origin-project-name') || '');

    document.getElementById('mc-warn-title').textContent = labels.warning_title || '';
    document.getElementById('mc-warn-text').textContent = warning;
    document.getElementById('mc-warn-cancel').textContent = labels.cancel || '';
    document.getElementById('mc-warn-ok').textContent = labels.ok || '';

    modalState = {
      previousFocus: document.activeElement,
      onConfirm: onConfirm,
      onCancel: onCancel
    };
    setHidden(el, false);
    // Fokus auf die ungefaehrliche Aktion (Abbrechen), nicht auf "Verschieben".
    document.getElementById('mc-warn-cancel').focus();
  }

  // Tastatur im Dialog: Escape bricht ab, Tab bleibt im Dialog.
  function onModalKeydown(e) {
    if (!modalState) { return false; }
    if (e.key === 'Escape') {
      e.preventDefault();
      e.stopPropagation();
      closeModal(false);
      return true;
    }
    if (e.key === 'Tab') {
      var cancel = document.getElementById('mc-warn-cancel');
      var ok = document.getElementById('mc-warn-ok');
      var first = cancel;
      var last = ok;
      var active = document.activeElement;
      if (e.shiftKey && (active === first || !overlay.contains(active))) {
        e.preventDefault();
        last.focus();
      } else if (!e.shiftKey && (active === last || !overlay.contains(active))) {
        e.preventDefault();
        first.focus();
      }
      return true;
    }
    return false;
  }

  // ── Absenden mit Projektpruefung ───────────────────────────────────────────

  var confirmedForms = typeof WeakSet === 'function' ? new WeakSet() : null;
  var pendingForms = typeof WeakSet === 'function' ? new WeakSet() : null;

  function proceedWithSubmit(form) {
    if (pendingForms) { pendingForms.delete(form); }
    if (confirmedForms) { confirmedForms.add(form); }
    if (typeof form.requestSubmit === 'function') {
      form.requestSubmit();
    } else {
      form.submit();
    }
  }

  function checkProjectAndProceed(form, block) {
    var field = issueField(block);
    var issueId = field ? field.value.trim() : '';
    if (!issueId) {
      proceedWithSubmit(form);
      return;
    }
    if (pendingForms.has(form)) { return; }
    pendingForms.add(form);

    var originProject = block.getAttribute('data-mc-origin-project-id');
    var url = block.getAttribute('data-mc-check-url') + '?issue_id=' + encodeURIComponent(issueId);

    fetch(url, {
      headers: { 'Accept': 'application/json', 'X-Requested-With': 'XMLHttpRequest' },
      credentials: 'same-origin'
    })
      .then(function (res) { return res.json(); })
      .then(function (data) {
        if (data.project_id && originProject && String(originProject) !== '0' &&
            String(data.project_id) !== String(originProject)) {
          showWarningModal(
            block,
            data.project_name,
            data.issue_id,
            function () { proceedWithSubmit(form); },
            function () { pendingForms.delete(form); }
          );
        } else {
          proceedWithSubmit(form);
        }
      })
      .catch(function () {
        proceedWithSubmit(form);
      });
  }

  // Capture-Phase am document: vor rails-ujs (remote-Formular), das den Submit sonst sofort abschickt.
  document.addEventListener('submit', function (e) {
    var form = e.target;
    if (!form || !form.querySelector) { return; }
    var block = form.querySelector(BLOCK);
    var field = issueField(block);
    if (!field || !field.value.trim()) { return; }

    if (confirmedForms.has(form)) {
      confirmedForms.delete(form);
      return;
    }

    e.preventDefault();
    e.stopPropagation();
    checkProjectAndProceed(form, block);
  }, true);

  // ── Ticketsuche (Trefferliste) ─────────────────────────────────────────────

  var requestCounter = 0;

  function options(list) {
    return Array.prototype.slice.call(list.querySelectorAll('.mc-option'));
  }

  function setActive(block, index) {
    var list = suggestions(block);
    var input = searchField(block);
    if (!list || !input) { return; }
    var items = options(list);
    items.forEach(function (item, i) {
      var active = i === index;
      item.classList.toggle('mc-active', active);
      item.setAttribute('aria-selected', active ? 'true' : 'false');
    });
    if (index >= 0 && items[index]) {
      input.setAttribute('aria-activedescendant', items[index].id);
      if (items[index].scrollIntoView) { items[index].scrollIntoView({ block: 'nearest' }); }
    } else {
      input.removeAttribute('aria-activedescendant');
    }
  }

  function activeIndex(list) {
    var items = options(list);
    for (var i = 0; i < items.length; i++) {
      if (items[i].classList.contains('mc-active')) { return i; }
    }
    return -1;
  }

  function closeSuggestions(block) {
    var list = suggestions(block);
    var input = searchField(block);
    if (!list) { return; }
    setHidden(list, true);
    list.innerHTML = '';
    if (input) {
      input.setAttribute('aria-expanded', 'false');
      input.removeAttribute('aria-activedescendant');
    }
  }

  function isOpen(block) {
    var list = suggestions(block);
    return !!list && !isHidden(list);
  }

  function chooseSuggestion(block, item) {
    selectIssue(block, item.getAttribute('data-issue-id'));
    closeSuggestions(block);
  }

  function renderSuggestions(block, data) {
    var list = suggestions(block);
    var input = searchField(block);
    if (!list) { return; }
    list.innerHTML = '';
    data.forEach(function (item, i) {
      var row = document.createElement('div');
      row.className = 'mc-option';
      row.setAttribute('role', 'option');
      row.setAttribute('aria-selected', 'false');
      row.id = list.id + '-opt-' + i;
      row.setAttribute('data-issue-id', item.id);
      var project = item.project ? (' — ' + item.project) : '';
      row.textContent = '#' + item.id + ' ' + (item.subject || '') + project;
      list.appendChild(row);
    });
    setHidden(list, data.length === 0);
    if (input) {
      input.setAttribute('aria-expanded', data.length ? 'true' : 'false');
      input.removeAttribute('aria-activedescendant');
    }
  }

  function autocomplete(block, term) {
    var trimmed = (term || '').trim();
    var token = ++requestCounter;
    block.setAttribute('data-mc-request', String(token));
    if (trimmed.length < 1) {
      closeSuggestions(block);
      return;
    }
    var originProject = block.getAttribute('data-mc-origin-project-id');
    var projectParam = (originProject && originProject !== '0') ? ('&project_id=' + encodeURIComponent(originProject)) : '';
    var url = block.getAttribute('data-mc-search-url') + '?term=' + encodeURIComponent(trimmed) + projectParam;

    fetch(url, { headers: { 'Accept': 'application/json' }, credentials: 'same-origin' })
      .then(function (res) { if (!res.ok) { throw new Error('status ' + res.status); } return res.json(); })
      .then(function (data) {
        // Veraltete Antworten (schnelles Tippen) verwerfen, sonst ueberschreibt eine langsame Antwort die neuere.
        if (block.getAttribute('data-mc-request') !== String(token)) { return; }
        renderSuggestions(block, data);
      })
      .catch(function () {
        if (block.getAttribute('data-mc-request') !== String(token)) { return; }
        closeSuggestions(block);
      });
  }

  document.addEventListener('input', function (e) {
    var input = e.target;
    if (!input.classList || !input.classList.contains('mc-search-input')) { return; }
    var block = blockOf(input);
    if (block) { autocomplete(block, input.value); }
  });

  // Klick in die Trefferliste, in die eigene Ticketliste; Klick daneben schliesst die Trefferliste.
  document.addEventListener('click', function (e) {
    if (closest(e.target, '#mc-warn-ok')) { closeModal(true); return; }
    if (closest(e.target, '#mc-warn-cancel')) { closeModal(false); return; }

    var option = closest(e.target, '.mc-option');
    var block = blockOf(e.target);
    if (option && block) {
      if (closest(option, '.mc-suggestions')) {
        chooseSuggestion(block, option);
      } else if (closest(option, '.mc-ticket-list')) {
        selectOwnTicket(block, option);
      }
    }
    var blocks = document.querySelectorAll(BLOCK);
    for (var i = 0; i < blocks.length; i++) {
      var b = blocks[i];
      var input = searchField(b);
      var list = suggestions(b);
      if (list && !isHidden(list) && !list.contains(e.target) && !(input && input.contains(e.target))) {
        closeSuggestions(b);
      }
    }
  });

  function selectOwnTicket(block, option) {
    selectIssue(block, option.getAttribute('data-issue-id'));
    var items = options(closest(option, '.mc-ticket-list'));
    items.forEach(function (item) {
      item.setAttribute('aria-selected', item === option ? 'true' : 'false');
    });
  }

  // ── Tastatur ───────────────────────────────────────────────────────────────

  document.addEventListener('keydown', function (e) {
    if (onModalKeydown(e)) { return; }

    var target = e.target;
    var block = blockOf(target);
    if (!block) { return; }

    // Feld "Ticket-Nr.": Enter prueft das Zielprojekt und sendet das Formular ab.
    if (target.classList.contains('mc-issue-id') && e.key === 'Enter') {
      e.preventDefault();
      var form = closest(target, 'form');
      if (form) { checkProjectAndProceed(form, block); }
      return;
    }

    // Suchfeld mit Trefferliste (Combobox): Pfeile, Enter, Escape.
    if (target.classList.contains('mc-search-input')) {
      var list = suggestions(block);
      var items = list ? options(list) : [];
      var current = list ? activeIndex(list) : -1;

      if (e.key === 'ArrowDown' && items.length) {
        e.preventDefault();
        if (isHidden(list)) { setHidden(list, false); target.setAttribute('aria-expanded', 'true'); }
        setActive(block, current + 1 >= items.length ? 0 : current + 1);
      } else if (e.key === 'ArrowUp' && items.length) {
        e.preventDefault();
        setActive(block, current <= 0 ? items.length - 1 : current - 1);
      } else if (e.key === 'Enter' && isOpen(block) && current >= 0) {
        e.preventDefault();
        chooseSuggestion(block, items[current]);
      } else if (e.key === 'Escape' && isOpen(block)) {
        e.preventDefault();
        e.stopPropagation();
        closeSuggestions(block);
      }
      return;
    }

    // Eigene Tickets (Listbox): Pfeile bewegen den Fokus, Enter/Leertaste waehlt.
    if (target.classList.contains('mc-ticket-item')) {
      var all = options(closest(target, '.mc-ticket-list'));
      var pos = all.indexOf(target);
      if (e.key === 'ArrowDown') {
        e.preventDefault();
        all[Math.min(pos + 1, all.length - 1)].focus();
      } else if (e.key === 'ArrowUp') {
        e.preventDefault();
        all[Math.max(pos - 1, 0)].focus();
      } else if (e.key === 'Home') {
        e.preventDefault();
        all[0].focus();
      } else if (e.key === 'End') {
        e.preventDefault();
        all[all.length - 1].focus();
      } else if (e.key === 'Enter' || e.key === ' ') {
        e.preventDefault();
        selectOwnTicket(block, target);
        var field = issueField(block);
        if (field) { field.focus(); }
      }
    }
  }, true);
})();
