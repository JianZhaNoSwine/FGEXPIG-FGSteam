(function () {
  'use strict';

  var promptList = document.getElementById('prompt-list');
  var addPrompt = document.getElementById('add-prompt');
  var pendingMessages = [];
  var enabled = false;
  var draggableState = true;
  var fontList = [];
  var rows = new Map();
  var promptText = new Map();
  var emptyRow = null;
  var SIZE_PRESETS = [12, 16, 20, 24, 32, 40, 48, 64, 80, 96, 128, 160];
  var OPACITY_PRESETS = [0, 25, 50, 55, 75, 100];
  var FORMATS = [
    ['bold', 'B', '加粗'],
    ['italic', 'I', '倾斜'],
    ['underline', 'U', '下划线'],
    ['strike', 'S', '删除线']
  ];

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
      // The next status poll will resynchronize the page.
    }
  }

  function flushPending() {
    if (!ipcBridge()) return;
    while (pendingMessages.length) {
      send(pendingMessages.shift());
    }
  }

  function make(tag, className) {
    var element = document.createElement(tag);
    if (className) element.className = className;
    return element;
  }

  // Native <select> popups are OS windows: they escape the WebView bounds and
  // stay put when the app window is dragged. Render the menu inside the page
  // instead so it is clipped to the card and moves with the window.
  var openMenu = null;

  function closeMenu() {
    if (!openMenu) return;
    openMenu.panel.remove();
    openMenu.trigger.classList.remove('is-open');
    openMenu = null;
  }

  document.addEventListener('pointerdown', function (event) {
    if (openMenu && !openMenu.root.contains(event.target) &&
        !openMenu.panel.contains(event.target)) closeMenu();
  }, true);
  // Scrolling the open menu itself is normal use. Only scrolls outside the
  // menu dismiss it, otherwise the first wheel tick closes the dropdown.
  window.addEventListener('scroll', function (event) {
    if (openMenu && event.target === openMenu.panel) return;
    closeMenu();
  }, true);
  window.addEventListener('resize', closeMenu);

  function makeDropdown(className, options, value, onChange) {
    var root = make('div', 'dropdown ' + className);
    var trigger = make('button', 'dropdown-trigger');
    trigger.type = 'button';
    var label = make('span', 'dropdown-label');
    trigger.appendChild(label);
    trigger.appendChild(make('span', 'dropdown-arrow'));
    root.appendChild(trigger);

    var values = [];
    var labels = {};
    var current = value;

    function renderLabel() {
      label.textContent = labels[current] != null ? labels[current] : current;
    }

    function setOptions(list, nextValue) {
      values = [];
      labels = {};
      list.forEach(function (item) {
        values.push(item.value);
        labels[item.value] = item.label;
      });
      if (nextValue !== undefined) current = nextValue;
      renderLabel();
    }

    function ensureOption(optionValue, optionLabel) {
      if (values.indexOf(optionValue) < 0) values.push(optionValue);
      labels[optionValue] = optionLabel != null ? optionLabel : optionValue;
    }

    function setValue(next) {
      current = next;
      renderLabel();
    }

    function open() {
      if (openMenu && openMenu.root === root) {
        closeMenu();
        return;
      }
      closeMenu();
      var panel = make('div', 'dropdown-menu');
      values.forEach(function (optionValue) {
        var item = make('button', 'dropdown-option');
        item.type = 'button';
        item.textContent = labels[optionValue] != null ? labels[optionValue] : optionValue;
        if (optionValue === current) item.classList.add('is-selected');
        item.addEventListener('click', function () {
          setValue(optionValue);
          closeMenu();
          onChange(optionValue);
        });
        panel.appendChild(item);
      });
      // Panel lives on the page (not inside the scrolling list) and is
      // positioned against the trigger, so it stays inside the WebView and
      // follows the app window while dragging.
      document.body.appendChild(panel);
      var rect = trigger.getBoundingClientRect();
      var below = window.innerHeight - rect.bottom - 8;
      var above = rect.top - 8;
      panel.style.left = Math.max(8, Math.min(rect.left, window.innerWidth - rect.width - 8)) + 'px';
      panel.style.width = rect.width + 'px';
      if (below >= 120 || below >= above) {
        panel.style.top = (rect.bottom + 4) + 'px';
        panel.style.bottom = 'auto';
        panel.style.maxHeight = Math.max(80, Math.min(240, below)) + 'px';
      } else {
        panel.style.bottom = (window.innerHeight - rect.top + 4) + 'px';
        panel.style.top = 'auto';
        panel.style.maxHeight = Math.max(80, Math.min(240, above)) + 'px';
      }
      trigger.classList.add('is-open');
      openMenu = { root: root, panel: panel, trigger: trigger };
    }

    trigger.addEventListener('click', function (event) {
      event.stopPropagation();
      open();
    });
    setOptions(options || [], value);
    return {
      root: root,
      get value() { return current; },
      set value(next) { setValue(next); },
      setOptions: setOptions,
      ensureOption: ensureOption,
      setValue: setValue,
    };
  }

  function ensureNumberOption(select, value, suffix) {
    var text = String(value);
    select.ensureOption(text, text + (suffix || ''));
    if (select.value !== text) select.setValue(text);
  }

  function fillFontOptions(select, value) {
    var names = fontList.slice();
    if (value && names.indexOf(value) < 0) names.push(value);
    select.setOptions(names.map(function (name) {
      return { value: name, label: name };
    }), value || (names.length ? names[0] : ''));
  }

  function ensureFontOption(select, value) {
    if (!value) return;
    select.ensureOption(value, value);
    if (select.value !== value) select.setValue(value);
  }

  function sendPrompt(id, patch) {
    // Flat key/value messages avoid nested JSON escaping through the WebView2
    // bridge, which used to swallow style patches such as opacity changes.
    Object.keys(patch).forEach(function (key) {
      var value = patch[key];
      var encoded = typeof value === 'boolean' ? (value ? '1' : '0') : String(value);
      send('fgsteam-livetip:prompt-set:' + id + ':' + key + ':' + encoded);
    });
  }

  function createRow(id) {
    var rowElement = make('div', 'prompt-row');
    rowElement.setAttribute('data-id', String(id));

    var textZone = make('div', 'zone text-zone');
    var text = make('span', 'prompt-text');
    // Editing happens inside the floating tip itself: double-click the tip,
    // Bare Enter finishes, Shift+Enter or Ctrl+Enter inserts a newline.
    text.title = '双击屏幕上的提示窗编辑，回车完成，Shift/Ctrl+Enter 换行';
    var remove = make('button', 'prompt-delete');
    remove.type = 'button';
    remove.textContent = '删除';
    remove.title = '删除';
    remove.setAttribute('aria-label', '删除');
    remove.addEventListener('click', function () {
      send('fgsteam-livetip:prompt-delete:' + id);
    });
    textZone.appendChild(text);

    var styleZone = make('div', 'zone style-zone');
    var font = makeDropdown('font-select', [], '', function (value) {
      sendPrompt(id, { font: value });
    });
    font.root.title = '字体';
    fillFontOptions(font, '');
    var color = document.createElement('input');
    color.type = 'color';
    color.className = 'color-input';
    color.value = '#ffffff';
    color.title = '文本颜色';
    color.addEventListener('input', function () {
      sendPrompt(id, { color: color.value });
    });
    var align = makeDropdown('align-select', [
      { value: 'left', label: '左对齐' },
      { value: 'center', label: '居中对齐' },
      { value: 'right', label: '右对齐' },
    ], 'left', function (value) {
      sendPrompt(id, { align: value });
    });
    align.root.title = '对齐';
    var size = makeDropdown('size-select', SIZE_PRESETS.map(function (value) {
      return { value: String(value), label: String(value) };
    }), '32', function (value) {
      sendPrompt(id, { size: Number(value) });
    });
    size.root.title = '文本大小';
    var opacity = makeDropdown('opacity-select', OPACITY_PRESETS.map(function (value) {
      return { value: String(value), label: value + '%' };
    }), '55', function (value) {
      sendPrompt(id, { opacity: Number(value) / 100 });
    });
    opacity.root.title = '背景透明度';
    styleZone.appendChild(font.root);
    styleZone.appendChild(color);
    styleZone.appendChild(align.root);
    styleZone.appendChild(size.root);
    styleZone.appendChild(opacity.root);

    // 所有选项与格式按钮同处一个右对齐区域，删除紧随其后不留空间。
    var formats = {};
    FORMATS.forEach(function (item) {
      var button = make('button', 'format-btn');
      button.type = 'button';
      button.setAttribute('data-format', item[0]);
      button.textContent = item[1];
      button.title = item[2];
      button.setAttribute('aria-label', item[2]);
      button.addEventListener('click', function () {
        var active = button.classList.toggle('is-active');
        var patch = {};
        patch[item[0]] = active;
        sendPrompt(id, patch);
      });
      formats[item[0]] = button;
      styleZone.appendChild(button);
    });
    styleZone.appendChild(remove);

    rowElement.appendChild(textZone);
    rowElement.appendChild(styleZone);
    promptList.appendChild(rowElement);

    var row = {
      element: rowElement,
      text: text,
      font: font,
      color: color,
      align: align,
      size: size,
      opacity: opacity,
      formats: formats
    };
    rows.set(String(id), row);
    return row;
  }

  function renderText(row, value) {
    row.text.textContent = value && value.trim() ? value : '（空提示）';
  }

  function updateRow(row, prompt) {
    var value = typeof prompt.text === 'string' ? prompt.text : '';
    promptText.set(String(row.element.getAttribute('data-id')), value);
    renderText(row, value);
    row.text.title = '双击屏幕上的提示窗编辑，回车完成，Shift/Ctrl+Enter 换行';

    var font = typeof prompt.font === 'string' && prompt.font ? prompt.font : 'Microsoft YaHei UI';
    if (!row.font.root.contains(document.activeElement)) {
      ensureFontOption(row.font, font);
    }

    var color = /^#[0-9a-f]{6}$/i.test(prompt.color || '') ? prompt.color : '#ffffff';
    if (document.activeElement !== row.color && row.color.value !== color) {
      row.color.value = color;
    }

    var alignValue = ['left', 'center', 'right'].indexOf(prompt.align) >= 0 ? prompt.align : 'left';
    if (!row.align.root.contains(document.activeElement) && row.align.value !== alignValue) {
      row.align.setValue(alignValue);
    }

    var size = Number(prompt.size);
    if (!isFinite(size) || size <= 0) size = 32;
    if (!row.size.root.contains(document.activeElement)) {
      ensureNumberOption(row.size, Math.round(size), '');
    }

    var opacity = Number(prompt.opacity);
    if (!isFinite(opacity)) opacity = 0.55;
    opacity = Math.max(0, Math.min(1, opacity));
    if (!row.opacity.root.contains(document.activeElement)) {
      ensureNumberOption(row.opacity, Math.round(opacity * 100), '%');
    }

    FORMATS.forEach(function (item) {
      row.formats[item[0]].classList.toggle('is-active', !!prompt[item[0]]);
    });
  }

  function renderPrompts(prompts) {
    if (!Array.isArray(prompts)) prompts = [];
    var seen = Object.create(null);
    prompts.forEach(function (prompt) {
      if (!prompt || typeof prompt !== 'object' || prompt.id === undefined) return;
      var key = String(prompt.id);
      seen[key] = true;
      var row = rows.get(key) || createRow(prompt.id);
      updateRow(row, prompt);
    });
    Array.from(rows.keys()).forEach(function (key) {
      if (!seen[key]) {
        var row = rows.get(key);
        if (row) row.element.remove();
        rows.delete(key);
      }
    });
    if (!prompts.length) {
      if (!emptyRow) {
        emptyRow = make('div', 'empty-list');
        emptyRow.textContent = '暂无提示文本';
        promptList.appendChild(emptyRow);
      }
    } else if (emptyRow) {
      emptyRow.remove();
      emptyRow = null;
    }
  }

  function renderState(state) {
    if (!state || typeof state !== 'object') return;
    enabled = !!state.enabled;
    if (typeof state.draggable === 'boolean') draggableState = state.draggable;
    renderPrompts(state.prompts);
  }

  function setFonts(list) {
    if (!Array.isArray(list) || !list.length) return;
    fontList = list.filter(function (name) {
      return typeof name === 'string' && name;
    });
    rows.forEach(function (row) {
      var current = row.font.value;
      fillFontOptions(row.font, current);
    });
  }

  window.fgsteamLiveTipState = renderState;
  window.fgsteamLiveTipPrompts = renderPrompts;
  window.fgsteamLiveTipFonts = setFonts;

  addPrompt.addEventListener('click', function () {
    send('fgsteam-livetip:prompt-add');
  });

  send('fgsteam-livetip:status');
  send('fgsteam-livetip:fonts');
  setInterval(flushPending, 100);
  setInterval(function () {
    if (document.visibilityState !== 'hidden') send('fgsteam-livetip:prompts');
  }, 1200);
})();
