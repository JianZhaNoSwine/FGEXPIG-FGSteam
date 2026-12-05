(function () {
  'use strict';

  var slider = document.getElementById('cursor-size');
  var sizeValue = document.getElementById('cursor-size-value');
  var bilibili = document.getElementById('bilibili');
  var sizeTimer = 0;
  var pendingMessages = [];

  function sizeToLevel(size) {
    var value = Math.max(32, Math.min(256, Number(size) || 32));
    return Math.max(1, Math.min(15, Math.round((value - 32) / 16) + 1));
  }

  function levelToSize(level) {
    var value = Math.max(1, Math.min(15, Number(level) || 1));
    return 32 + (value - 1) * 16;
  }

  function sizeText(level, size) {
    return '指针大小：' + level + '（' + size + ' px）';
  }

  function showSize(size) {
    var level = sizeToLevel(size);
    slider.value = String(level);
    sizeValue.textContent = sizeText(level, levelToSize(level));
    slider.disabled = false;
  }

  function render(result) {
    if (result && typeof result.size === 'number') showSize(result.size);
    sizeValue.title = result && result.error ? String(result.error) : '';
  }

  window.fgsteamCursorResult = render;
  window.fgsteamCursorSize = function (result) {
    if (result && typeof result.size === 'number') showSize(result.size);
    slider.title = result && result.error ? String(result.error) : '';
  };

  function ipcBridge() {
    if (window.ipc && typeof window.ipc.postMessage === 'function') {
      return window.ipc;
    }
    // The injected bridge may be missing on some WebView2 builds. The native
    // host object is always available on the page, so use it directly.
    if (window.chrome && window.chrome.webview &&
        typeof window.chrome.webview.postMessage === 'function') {
      return {
        postMessage: function (message) {
          window.chrome.webview.postMessage(String(message));
        }
      };
    }
    return null;
  }

  function send(message) {
    var bridge = ipcBridge();
    if (!bridge) {
      pendingMessages.push(message);
      return;
    }
    try {
      bridge.postMessage(message);
    } catch (error) {
      sizeValue.title = '无法调用客户端：' + String(error);
    }
  }

  function flushPending() {
    if (!ipcBridge()) return;
    while (pendingMessages.length) {
      send(pendingMessages.shift());
    }
  }

  function sendSize(size) {
    send('fgsteam-cursor:size:' + size);
  }

  slider.addEventListener('input', function () {
    var level = Number(slider.value);
    var size = levelToSize(level);
    sizeValue.textContent = sizeText(level, size);
    clearTimeout(sizeTimer);
    sizeTimer = setTimeout(function () {
      sendSize(size);
    }, 140);
  });

  slider.addEventListener('change', function () {
    clearTimeout(sizeTimer);
    sendSize(levelToSize(Number(slider.value)));
  });

  bilibili.addEventListener('click', function () {
    send('fgsteam-cursor:bilibili');
  });

  send('fgsteam-cursor:status');
  setInterval(flushPending, 100);
})();
