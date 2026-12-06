# -*- coding: utf-8 -*-
"""Merge reused CSV translations + translated JSON into app/lib/i18n/strings.dart.

Sources:
  reuse.json  - 47 entries reused verbatim from the hand-confirmed CSV (has all 12 cols)
  trans_a.json / trans_b.json - translations for the remaining 348 keys (11 cols, no zh-hans)
  trans_c.json - incremental additions after the first generation (same 11-col shape)

Output Dart:
  const Map<String, Map<String, String>> kStrings = { ... };
"""
import json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
# Script lives in <Flutter app>/tools/i18n; strings.dart lives in <Flutter app>/lib/i18n.
ROOT = os.path.abspath(os.path.join(HERE, '..', '..'))
OUT = os.path.join(ROOT, 'lib', 'i18n', 'strings.dart')

LOCALES = ['ja', 'en', 'fr', 'it', 'de', 'es', 'ko', 'pt', 'ru', 'zh-hant', 'pl']

def load(name):
    p = os.path.join(HERE, name)
    if not os.path.exists(p):
        return None
    return json.load(open(p, encoding='utf-8'))

def dart_escape(s):
    # Order matters: escape backslash and dollar before quotes so the emitted
    # Dart single-quoted literal is constant (no $ interpolation).
    return (s.replace('\\', '\\\\').replace('$', '\\$').replace("'", "\\'")
             .replace('\n', '\\n').replace('\r', '\\r').replace('\t', '\\t'))

def main():
    reuse = load('reuse.json') or {}
    a = load('trans_a.json') or {}
    b = load('trans_b.json') or {}
    c = load('trans_c.json') or {}
    todo = load('todo_keys.json') or {'keys': []}
    todo_keys = list(todo['keys']) + [k for k in c if k not in todo['keys']]

    trans = {}
    trans.update(a)
    trans.update(b)
    trans.update(c)

    # Validate: every todo key must be translated with all 11 locales.
    # Translator emitted 'zh-Hant'; normalize before checking against lowercase list.
    def lower_key(lk):
        return 'zh-hant' if lk.lower() == 'zh-hant' else lk.lower()
    missing = []
    for k in todo_keys:
        row = trans.get(k)
        if not row:
            missing.append((k, 'MISSING'))
            continue
        normalized = {lower_key(lk): lv for lk, lv in row.items()}
        for loc in LOCALES:
            if not normalized.get(loc):
                missing.append((k, loc))
    if missing:
        print('INCOMPLETE translations:', len(missing))
        for k, loc in missing[:30]:
            print('  ', repr(k), loc)
        sys.exit(1)

    # Merge: final table = reuse (12 cols) + translated (11 cols, zh-hans implicit).
    # Normalize locale codes to lowercase-hyphen form used by I18n.kI18nLocales
    # (e.g. 'zh-Hant' from the translator -> 'zh-hant'); otherwise lookup misses.
    def norm_row(row):
        return {
            ('zh-hant' if lk.lower() == 'zh-hant' else lk.lower()): lv
            for lk, lv in row.items()
        }
    final = {}
    for k, row in reuse.items():
        final[k] = norm_row(row)
    for k in todo_keys:
        final[k] = norm_row(trans[k])

    lines = []
    lines.append('/// 自动生成：由 tools/i18n/gen_strings.py 合并真人确认 CSV + 翻译词条生成。')
    lines.append('/// 请勿手改；修改词条请改 tools/i18n/*.json 后重新生成。')
    lines.append('/// key = 简体中文原文（Text 的 data），value = 11 种语言译文（zh-hans 即原文，不存）。')
    lines.append('library;')
    lines.append('')
    lines.append('const Map<String, Map<String, String>> kStrings = <String, Map<String, String>>{')
    for k in sorted(final.keys()):
        row = final[k]
        parts = []
        for loc in LOCALES:
            v = row.get(loc, '')
            parts.append("'%s': '%s'" % (loc, dart_escape(v)))
        lines.append("  '%s': <String, String>{%s}," % (dart_escape(k), ', '.join(parts)))
    lines.append('};')
    lines.append('')

    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    open(OUT, 'w', encoding='utf-8').write('\n'.join(lines))
    print('WROTE', OUT, 'entries=', len(final))

if __name__ == '__main__':
    main()
