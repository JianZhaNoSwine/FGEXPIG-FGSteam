import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../activities/activity_cache.dart';

/// Bridge for messages posted by plugin pages through `window.ipc.postMessage`.
///
/// The native WebView2 host forwards every page message to
/// [PluginHost.handle]; replies are delivered back with `evalScript`, which
/// calls the callback the plugin page registered on `window`.
class PluginHost {
  PluginHost._();

  static const MethodChannel _channel = MethodChannel('fgsteam/plugin');

  static bool _installed = false;
  static int _nextPromptId = 1;
  static final List<Map<String, dynamic>> _prompts = <Map<String, dynamic>>[];
  static bool _liveTipEnabled = false;
  static bool _liveTipDraggable = true;
  static int _cursorSize = 32;
  static bool _cursorActive = false;

  /// Header triangle button state: pink while the custom scheme is applied.
  static final ValueNotifier<bool> cursorActive = ValueNotifier<bool>(false);
  static final ValueNotifier<bool> cursorBusy = ValueNotifier<bool>(false);

  /// Live-tip header buttons: the triangle turns pink while the layer is
  /// enabled, the lock turns pink while the floating tips are locked in place.
  static final ValueNotifier<bool> liveTipEnabled = ValueNotifier<bool>(false);
  static final ValueNotifier<bool> liveTipLocked = ValueNotifier<bool>(false);

  // Every plugin keeps its own user data inside its own folder. The JSON file
  // is authoritative; the JS bootstrap is regenerated before a page opens so
  // the page can synchronously restore localStorage from it.
  static const String _dataFileName = 'user_data.json';
  static const String _bootstrapFileName = 'user_data.js';
  static const String _livePromptsKey = 'fgsteam.livetip.prompts';
  static const String _liveStateKey = 'fgsteam.livetip.state';
  static const String _cursorStateKey = 'fgsteam.zhubiao.state';

  /// Whether the embedded plugins expose a working host bridge. With the
  /// WebView2 host this is always true once the page is loaded.
  static const bool hostReady = true;

  static void install() {
    // 处理器可能被开屏页 dispose 时清空；每次调用都重新注册，
    // 否则插件/活动页的消息会因无处理器而静默丢弃。
    _channel.setMethodCallHandler(_onNativeCall);
    if (_installed) return;
    _installed = true;
    _restoreState();
    // The native side owns the real cursor scheme state. A persisted flag may
    // be stale after a restart, so always confirm it before showing the
    // header button as applied.
    unawaited(refreshCursorStatus());
  }

  static Future<dynamic> _onNativeCall(MethodCall call) async {
    if (call.method == 'onPluginMessage') {
      final message = call.arguments as String?;
      if (message != null) handle(message);
      return null;
    }
    if (call.method == 'onLiveTipEdit') {
      final args = call.arguments;
      if (args is Map) {
        final id = args['id'];
        final text = args['text'];
        if (id is int && text is String) {
          final index = _prompts.indexWhere((p) => p['id'] == id);
          if (index >= 0) _prompts[index]['text'] = text;
          _syncNative();
          _reply(_js('window.fgsteamLiveTipPrompts', _normalizedPrompts()));
        }
      }
      return null;
    }
    return null;
  }

  static void _reply(String script) {
    unawaited(_channel.invokeMethod<void>('evalScript', script));
  }

  static String _js(String callback, Object value) =>
      'if(typeof $callback==="function"){$callback(${jsonEncode(value)});}';

  /// 用系统默认浏览器打开链接。原生活动页的投票卡直接调用这里，
  /// 只放行 http/https，避免把任意 scheme 交给本地程序。
  static void openExternal(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      unawaited(_channel.invokeMethod<void>('openUrl', uri.toString()));
    }
  }

  /// Parse and dispatch a raw protocol message coming from a plugin page.
  static void handle(String message) {
    final raw = message.trim();
    if (raw.startsWith('fgsteam-cursor:')) {
      _handleCursor(raw.substring('fgsteam-cursor:'.length));
      return;
    }
    if (raw.startsWith('fgsteam-livetip:')) {
      _handleLiveTip(raw.substring('fgsteam-livetip:'.length));
      return;
    }
    if (raw.startsWith('fgsteam-data:')) {
      _handleData(raw.substring('fgsteam-data:'.length));
    }
  }

  // ---- 猪标 (system cursor) -------------------------------------------

  static void _handleCursor(String action) {
    if (action == 'status') {
      unawaited(() async {
        await refreshCursorStatus();
        _reply(
          _js('window.fgsteamCursorResult', <String, dynamic>{
            'size': _cursorSize,
            'active': _cursorActive,
          }),
        );
      }());
      return;
    }
    if (action.startsWith('size:')) {
      final size = (int.tryParse(action.substring(5)) ?? _cursorSize)
          .clamp(32, 256)
          .toInt();
      unawaited(() async {
        int? applied;
        try {
          applied = await _channel.invokeMethod<int>('cursorSize', size);
        } catch (_) {
          applied = -1;
        }
        final ok = applied != null && applied >= 32;
        if (ok) _cursorSize = applied.clamp(32, 256).toInt();
        _saveCursorState();
        _reply(
          _js('window.fgsteamCursorSize', <String, dynamic>{
            'size': _cursorSize,
            if (!ok) 'error': '无法调整系统指针大小',
          }),
        );
      }());
      return;
    }
    if (action == 'apply') {
      unawaited(toggleCursor(target: true));
      return;
    }
    if (action == 'restore') {
      unawaited(toggleCursor(target: false));
      return;
    }
    if (action == 'bilibili') {
      unawaited(
        _channel.invokeMethod<void>(
          'openUrl',
          'https://space.bilibili.com/677792657',
        ),
      );
    }
  }

  /// Ask the native host for the real cursor scheme state and mirror it into
  /// the header button. The on-disk flag is refreshed as a side effect.
  static Future<void> refreshCursorStatus() async {
    if (cursorBusy.value) return;
    try {
      final result = await _channel.invokeMethod<dynamic>('cursorStatus');
      if (result is Map) {
        final size = result['size'];
        if (size is int) _cursorSize = size.clamp(32, 256).toInt();
        final active = result['active'];
        if (active is bool) {
          _cursorActive = active;
          cursorActive.value = active;
        }
      }
      _saveCursorState();
    } catch (_) {
      // Keep the last known state when the native channel is unavailable.
    }
  }

  /// Apply or restore the custom cursor scheme. Shared by the page protocol
  /// and the triangle button in the plugin card header.
  static Future<void> toggleCursor({bool? target}) async {
    if (cursorBusy.value) return;
    final next = target ?? !_cursorActive;
    cursorBusy.value = true;
    // Give immediate feedback; the native state is re-read below and will
    // correct this if the operation did not actually take effect.
    cursorActive.value = next;
    bool ok = false;
    try {
      ok = next
          ? await _invokeBool('cursorApply', _cursorSize)
          : await _invokeBool('cursorRestore', null);
    } finally {
      cursorBusy.value = false;
    }
    // The native registry state is authoritative: a call may report success
    // while the custom scheme is still installed (or vice versa). Re-read it
    // before updating the header button and the page.
    await refreshCursorStatus();
    final reached = _cursorActive == next;
    _saveCursorState();
    _reply(
      _js('window.fgsteamCursorResult', <String, dynamic>{
        'size': _cursorSize,
        'active': _cursorActive,
        if (!ok || !reached)
          'error': next ? '无法应用系统指针' : '无法恢复系统默认指针',
      }),
    );
  }

  static Future<bool> _invokeBool(String method, Object? argument) async {
    try {
      final result = await _channel.invokeMethod<bool>(method, argument);
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Trigger one draw in the embedded 抽签 page from the header triangle
  /// button. The page exposes `fgsteamDrawTrigger` and guards repeated taps
  /// while an animation is running.
  static Future<void> triggerDraw() => _triggerPageHook('fgsteamDrawTrigger');

  /// Trigger one draw in the embedded 抽卡 page from the header triangle
  /// button. The page exposes `fgsteamGachaTrigger` and guards repeated taps
  /// while the reel is spinning.
  static Future<void> triggerGacha() => _triggerPageHook('fgsteamGachaTrigger');

  static Future<void> _triggerPageHook(String hook) async {
    try {
      await _channel.invokeMethod<void>(
        'evalScript',
        'if(typeof window.$hook==="function"){window.$hook();}',
      );
    } catch (_) {
      // Page not ready or channel unavailable: the next tap will work.
    }
  }

  // ---- 直播提示 -------------------------------------------------------

  /// Always encode opacity as a real double in [0, 1]. MethodChannel encodes
  /// an int as int64, and a whole-number opacity (0% / 100%) used to arrive
  /// at the native side as a different type.
  static double _opacityOf(dynamic value) {
    if (value is num) return value.toDouble().clamp(0.0, 1.0).toDouble();
    return 0.55;
  }

  static List<Map<String, dynamic>> _normalizedPrompts() => _prompts
      .map((p) => <String, dynamic>{...p, 'opacity': _opacityOf(p['opacity'])})
      .toList();

  static Map<String, dynamic> _state() => <String, dynamic>{
    'enabled': _liveTipEnabled,
    'draggable': _liveTipDraggable,
    'prompts': _normalizedPrompts(),
  };

  /// Push the full live-tip state to the native overlay so text, style and
  /// position changes are reflected immediately.
  static void _syncNative() {
    _saveLiveTipState();
    liveTipEnabled.value = _liveTipEnabled;
    liveTipLocked.value = !_liveTipDraggable;
    unawaited(_channel.invokeMethod<void>('liveTipSync', _state()));
  }

  /// Toggle the tip layer from the header triangle button. Mirrors the web
  /// protocol so the page state and native overlay stay in lockstep.
  static void toggleLiveTip() {
    _liveTipEnabled = !_liveTipEnabled;
    _syncNative();
    _reply(_js('window.fgsteamLiveTipState', _state()));
  }

  /// Reset the tip layer to off every time the plugin page is opened. The
  /// overlay must never linger from a previous view, and the flag is never
  /// written to disk.
  static void resetLiveTipOnOpen() {
    if (!_liveTipEnabled) return;
    _liveTipEnabled = false;
    _syncNative();
  }

  /// Toggle the lock from the header lock button. Locked means not draggable.
  static void toggleLiveTipLock() {
    _liveTipDraggable = !_liveTipDraggable;
    _syncNative();
    _reply(_js('window.fgsteamLiveTipState', _state()));
  }

  static void _handleLiveTip(String action) {
    if (action == 'status') {
      liveTipEnabled.value = _liveTipEnabled;
      liveTipLocked.value = !_liveTipDraggable;
      _reply(_js('window.fgsteamLiveTipState', _state()));
      return;
    }
    if (action == 'fonts') {
      unawaited(() async {
        List<String> fonts = <String>[];
        try {
          final result = await _channel.invokeMethod<dynamic>('fontList');
          if (result is List) {
            fonts = result.whereType<String>().toList();
          }
        } catch (_) {
          // Fall back to the bundled list when the native channel is absent.
        }
        if (fonts.isEmpty) {
          fonts = <String>[
            'Microsoft YaHei UI',
            'SimHei',
            'SimSun',
            'Segoe UI',
          ];
        }
        _reply(_js('window.fgsteamLiveTipFonts', fonts));
      }());
      return;
    }
    if (action == 'prompts') {
      _reply(_js('window.fgsteamLiveTipPrompts', _normalizedPrompts()));
      return;
    }
    if (action == 'prompt-add') {
      _prompts.add(<String, dynamic>{
        'id': _nextPromptId++,
        'text': '新提示文本',
        'font': 'Microsoft YaHei UI',
        'size': 32,
        'color': '#ffffff',
        'bold': false,
        'italic': false,
        'underline': false,
        'strike': false,
        'opacity': 0.55,
      });
      _reply(_js('window.fgsteamLiveTipPrompts', _normalizedPrompts()));
      _syncNative();
      return;
    }
    if (action.startsWith('prompt-delete:')) {
      final id = int.tryParse(action.substring(14));
      if (id != null) _prompts.removeWhere((p) => p['id'] == id);
      _reply(_js('window.fgsteamLiveTipPrompts', _normalizedPrompts()));
      _syncNative();
      return;
    }
    if (action.startsWith('prompt-set:')) {
      // Flat "id:key:value" style updates from the plugin page. Kept as a
      // dedicated protocol so a background opacity change can never be lost
      // to JSON escaping in the WebView2 message bridge.
      final parts = action.substring(11).split(':');
      if (parts.length >= 3) {
        final id = int.tryParse(parts[0]);
        final key = parts[1];
        final value = parts.sublist(2).join(':');
        final index = _prompts.indexWhere((p) => p['id'] == id);
        if (index >= 0) {
          final prompt = _prompts[index];
          switch (key) {
            case 'opacity':
              prompt['opacity'] = _opacityOf(num.tryParse(value));
              break;
            case 'size':
              prompt['size'] = int.tryParse(value) ?? prompt['size'];
              break;
            case 'bold':
            case 'italic':
            case 'underline':
            case 'strike':
              prompt[key] = value == '1';
              break;
            case 'font':
            case 'color':
            case 'align':
            case 'text':
              prompt[key] = value;
              break;
          }
        }
      }
      _reply(_js('window.fgsteamLiveTipPrompts', _normalizedPrompts()));
      _syncNative();
      return;
    }
    if (action.startsWith('prompt-update:')) {
      final rest = action.substring(14);
      final split = rest.indexOf(':');
      if (split > 0) {
        final id = int.tryParse(rest.substring(0, split));
        try {
          final patch =
              jsonDecode(rest.substring(split + 1)) as Map<String, dynamic>;
          final index = _prompts.indexWhere((p) => p['id'] == id);
          if (index >= 0) _prompts[index].addAll(patch);
        } catch (_) {
          // Ignore malformed patches.
        }
      }
      _reply(_js('window.fgsteamLiveTipPrompts', _normalizedPrompts()));
      _syncNative();
      return;
    }
    if (action.startsWith('enabled:')) {
      _liveTipEnabled = action.substring(8) == '1';
      _syncNative();
      _reply(_js('window.fgsteamLiveTipState', _state()));
      return;
    }
    if (action.startsWith('settings:')) {
      try {
        final settings =
            jsonDecode(action.substring(9)) as Map<String, dynamic>;
        if (settings['draggable'] is bool) {
          _liveTipDraggable = settings['draggable'] as bool;
        }
      } catch (_) {
        // Ignore malformed settings.
      }
      _syncNative();
      _reply(_js('window.fgsteamLiveTipState', _state()));
    }
  }

  // ---- Per-plugin user data --------------------------------------------
  //
  // All plugin-owned data is kept inside the plugin's own folder, as
  // %APPDATA%\FGSteam\plugins\<id>\user_data.json. WebView2 pages mirror
  // their localStorage into that file through the injected Storage hook;
  // livetip and zhubiao states are written to it as well.

  static String get _pluginsRoot {
    final cache = ActivityCache.root;
    if (cache == null || cache.isEmpty) return 'plugins';
    return ActivityCache.path('plugins');
  }

  static bool _validCode(String code) =>
      code.isNotEmpty &&
      !code.contains('\\') &&
      !code.contains('/') &&
      !code.contains(':') &&
      !code.contains('..');

  static File _dataFile(String code) =>
      File('$_pluginsRoot\\$code\\$_dataFileName');

  static File _bootstrapFile(String code) =>
      File('$_pluginsRoot\\$code\\$_bootstrapFileName');

  static Map<String, String> _readData(String code) {
    try {
      final file = _dataFile(code);
      if (!file.existsSync()) return <String, String>{};
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map) {
        return decoded.map(
          (key, value) => MapEntry<String, String>('$key', '$value'),
        );
      }
    } catch (_) {
      // A damaged file is treated as empty instead of breaking the plugin.
    }
    return <String, String>{};
  }

  /// Encode a JSON value as an ASCII-only JavaScript literal. Non-ASCII user
  /// text becomes \uXXXX escapes, and '<' is escaped so a value can never
  /// terminate an inline script tag.
  static String _asciiJson(Object value) {
    final buffer = StringBuffer();
    for (final rune in jsonEncode(value).runes) {
      if (rune < 0x80) {
        buffer.writeCharCode(rune);
      } else if (rune <= 0xFFFF) {
        buffer.write('\\u${rune.toRadixString(16).padLeft(4, '0')}');
      } else {
        final scalar = rune - 0x10000;
        final high = 0xD800 + (scalar >> 10);
        final low = 0xDC00 + (scalar & 0x3FF);
        buffer.write('\\u${high.toRadixString(16).padLeft(4, '0')}');
        buffer.write('\\u${low.toRadixString(16).padLeft(4, '0')}');
      }
    }
    return buffer.toString().replaceAll('<', r'\u003C');
  }

  static void _writeData(String code, Map<String, String> data) {
    if (!_validCode(code)) return;
    try {
      final file = _dataFile(code);
      file.parent.createSync(recursive: true);
      final encoded = jsonEncode(data);
      final temp = File('${file.path}.tmp');
      temp.writeAsStringSync(encoded, flush: true);
      try {
        temp.renameSync(file.path);
      } catch (_) {
        // Some Windows builds refuse to rename over an existing file.
        file.writeAsStringSync(encoded, flush: true);
        if (temp.existsSync()) temp.deleteSync();
      }
      // The page loads this file synchronously before its own scripts run.
      // ASCII-only JS avoids any file:// charset ambiguity for user text.
      _bootstrapFile(code).writeAsStringSync(
        'window.__fgsteamData=${_asciiJson(data)};',
        flush: true,
      );
    } catch (_) {
      // Never let a storage error break plugin interaction.
    }
  }

  /// Called before a plugin page is shown, so the page can restore its
  /// localStorage synchronously from this plugin folder's data file.
  static void preparePlugin(String code) {
    if (!_validCode(code)) return;
    _writeData(code, _readData(code));
  }

  static void _handleData(String action) {
    final split = action.indexOf(':');
    if (split <= 0) return;
    final code = action.substring(0, split);
    if (!_validCode(code)) return;
    final rest = action.substring(split + 1);
    try {
      if (rest.startsWith('set:')) {
        final parts = rest.substring(4).split(':');
        if (parts.length < 2) return;
        final key = Uri.decodeComponent(parts[0]);
        final value = Uri.decodeComponent(parts.sublist(1).join(':'));
        final data = _readData(code);
        data[key] = value;
        _writeData(code, data);
        return;
      }
      if (rest.startsWith('remove:')) {
        final key = Uri.decodeComponent(rest.substring(7));
        final data = _readData(code)..remove(key);
        _writeData(code, data);
        return;
      }
      if (rest == 'clear') {
        _writeData(code, <String, String>{});
        return;
      }
      if (rest.startsWith('export:')) {
        // Migrate data that was already stored in WebView2's shared
        // localStorage. Live writes always win, so only missing keys are added.
        final decoded = jsonDecode(Uri.decodeComponent(rest.substring(7)));
        if (decoded is! Map) return;
        final grouped = <String, Map<String, String>>{};
        for (final entry in decoded.entries) {
          final key = '${entry.key}';
          final owner = _ownerOf(key);
          if (owner == null) continue;
          final target = grouped.putIfAbsent(owner, () => _readData(owner));
          target.putIfAbsent(key, () => '${entry.value}');
        }
        for (final entry in grouped.entries) {
          _writeData(entry.key, entry.value);
        }
      }
    } catch (_) {
      // Ignore malformed bridge messages.
    }
  }

  static String? _ownerOf(String key) {
    if (!key.startsWith('fgsteam.')) return null;
    final parts = key.split('.');
    if (parts.length < 3) return null;
    final owner = parts[1];
    if (owner.isEmpty || !_validCode(owner)) return null;
    if (!Directory('$_pluginsRoot\\$owner').existsSync()) return null;
    return owner;
  }

  static void _restoreState() {
    var dirty = false;
    try {
      final live = _readData('livetip');
      final prompts = live[_livePromptsKey];
      if (prompts != null) {
        final decoded = jsonDecode(prompts);
        if (decoded is List) {
          _prompts.clear();
          for (final row in decoded) {
            if (row is Map) {
              final prompt = Map<String, dynamic>.from(row);
              _prompts.add(prompt);
              final id = prompt['id'];
              if (id is int && id >= _nextPromptId) _nextPromptId = id + 1;
            }
          }
          dirty = true;
        }
      }
      final state = live[_liveStateKey];
      if (state != null) {
        final decoded = jsonDecode(state);
        if (decoded is Map) {
          // The tip layer always starts off after a launch. Only the lock
          // flag survives a restart; restoring "enabled" would resurrect the
          // overlay before the user asks for it.
          _liveTipEnabled = false;
          _liveTipDraggable = decoded['draggable'] != false;
          dirty = true;
        }
      }
      final cursor = _readData('zhubiao')[_cursorStateKey];
      if (cursor != null) {
        final decoded = jsonDecode(cursor);
        if (decoded is Map && decoded['size'] is int) {
          _cursorSize = (decoded['size'] as int).clamp(32, 256).toInt();
        }
      }
    } catch (_) {
      // Corrupted state falls back to defaults.
    }
    liveTipEnabled.value = _liveTipEnabled;
    liveTipLocked.value = !_liveTipDraggable;
    if (dirty) _syncNative();
  }

  static void _saveLiveTipState() {
    final data = _readData('livetip');
    data[_livePromptsKey] = jsonEncode(_normalizedPrompts());
    // Persist only the lock flag. The enabled flag must not survive a restart
    // so the overlay is always off when the client opens.
    data[_liveStateKey] = jsonEncode(<String, dynamic>{
      'draggable': _liveTipDraggable,
    });
    _writeData('livetip', data);
  }

  static void _saveCursorState() {
    final data = _readData('zhubiao');
    data[_cursorStateKey] = jsonEncode(<String, dynamic>{
      'size': _cursorSize,
      'active': _cursorActive,
    });
    _writeData('zhubiao', data);
  }
}
