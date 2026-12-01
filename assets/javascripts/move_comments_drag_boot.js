/*
 * redmine_move_comments (K3): Start der Verschiebe-Oberflaeche auf der Ticketseite.
 * Liest die Konfiguration aus dem Datenattribut data-mc-drag-config des Elements #mc-drag-config (vom Server in
 * MoveCommentsViewHooks gebaut: Route, Beschriftungen, Zielliste) und ruft window.RedmineCommentMove.apply.
 * Kein Inline-Skript, keine Werte im Skript selbst.
 */
(function () {
  'use strict';

  function start() {
    var holder = document.getElementById('mc-drag-config');
    if (!holder || !window.RedmineCommentMove) return;

    var config;
    try {
      config = JSON.parse(holder.getAttribute('data-mc-drag-config') || '');
    } catch (err) {
      return;
    }
    if (!config || !config.enabled) return;

    window.RedmineCommentMove.apply({
      enabled: true,
      moveUrl: config.moveUrl,
      targets: config.targets,
      i18n: config.i18n
    });
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', start);
  } else {
    start();
  }
})();
