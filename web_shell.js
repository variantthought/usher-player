(function () {
  'use strict';
  var KEY = 'usher_web_notice_seen', box = document.getElementById('keep'), seen = false;
  try { seen = localStorage.getItem(KEY) === '1'; } catch (_) {}
  window.addEventListener('flutter-first-frame', function () {
    var l = document.getElementById('loading');
    if (l) l.remove();
    if (!seen) box.hidden = false;
  });
  document.getElementById('keep-ok').addEventListener('click', function () {
    box.hidden = true;
    try { localStorage.setItem(KEY, '1'); } catch (_) {}
    // Ask the browser not to clear Usher's data by itself when space runs low.
    if (navigator.storage && navigator.storage.persist) navigator.storage.persist().catch(function () {});
  });
})();
