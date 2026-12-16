(function () {
  'use strict';

  function isFullTabContext() {
    try {
      var params = new URLSearchParams(window.location.search);
      if (params.get('mode') === 'tab') {
        return true;
      }
    } catch (_) {}

    // Chrome extension popups are capped at 800x600. Larger viewports are full tabs.
    return window.innerWidth > 800 || window.innerHeight > 620;
  }

  function applyLayoutMode() {
    var root = document.documentElement;
    if (isFullTabContext()) {
      root.classList.add('usher-full-tab');
    } else {
      root.classList.remove('usher-full-tab');
    }
  }

  function openInFullTab() {
    var targetPath = 'index.html?mode=tab';
    try {
      if (
        typeof chrome !== 'undefined' &&
        chrome.tabs &&
        typeof chrome.tabs.create === 'function' &&
        chrome.runtime &&
        typeof chrome.runtime.getURL === 'function'
      ) {
        chrome.tabs.create({ url: chrome.runtime.getURL(targetPath) });
        return;
      }
    } catch (_) {}

    window.open(targetPath, '_blank', 'noopener,noreferrer');
  }

  applyLayoutMode();
  window.addEventListener('resize', applyLayoutMode);

  var openTabBtn = document.getElementById('usher-open-tab-btn');
  if (openTabBtn) {
    openTabBtn.addEventListener('click', openInFullTab);
  }
})();
