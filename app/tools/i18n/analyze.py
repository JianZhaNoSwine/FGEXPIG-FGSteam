# -*- coding: utf-8 -*-
"""Analyze Flutter UI Chinese literals against the reuse CSV translation map.

Reads all .dart files under app/lib, strips // and /* */ comments, extracts
short Chinese string literals, and reports which can be reused from the CSV
map (csv_map.json) and which need new translations.

Long content text (posts/comments/reviews/chat) is rendered from data models,
not literals, so it is naturally excluded here. Literals containing $ are
dynamic templates and are reported separately.
"""
import os, re, json, sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
LIB = os.path.join(ROOT, 'app', 'lib')
MAP_PATH = os.path.join(os.path.dirname(__file__), 'csv_map.json')

CJK = re.compile(r'[\u4e00-\u9fff]')

def strip_comments(src):
    out = []
    i, n = 0, len(src)
    state = 'code'  # code | line | block | string | str_esc
    quote = None
    while i < n:
        c = src[i]
        nxt = src[i+1] if i+1 < n else ''
        if state == 'code':
            if c == '/' and nxt == '/':
                state = 'line'; i += 2; continue
            if c == '/' and nxt == '*':
                state = 'block'; i += 2; continue
            if c in ('\'', '"'):
                state = 'string'; quote = c; out.append(c); i += 1; continue
            out.append(c); i += 1; continue
        if state == 'line':
            if c == '\n':
                state = 'code'; out.append(c)
            i += 1; continue
        if state == 'block':
            if c == '*' and nxt == '/':
                state = 'code'; i += 2; continue
            if c == '\n': out.append(c)
            i += 1; continue
        if state == 'string':
            if c == '\\':
                out.append(c); out.append(nxt); i += 2; continue
            if c == quote:
                state = 'code'; out.append(c); i += 1; continue
            out.append(c); i += 1; continue
    return ''.join(out)

# Extract string literal contents (single/triple quoted); we only need short ones.
LIT = re.compile(r'''r?(['"])(.*?)(?<!\\)\1''', re.S)

def extract_literals(code):
    res = []
    for m in LIT.finditer(code):
        s = m.group(2)
        if CJK.search(s) and len(s) <= 40:
            res.append(s)
    return res

def main():
    cmap = json.load(open(MAP_PATH, encoding='utf-8'))
    # Data tables that are not UI copy: emoji names (50k lines), etc.
    EXCLUDE = {'theme/emoji_name.dart'}
    KANA = re.compile(r'[\u3040-\u30ff]')  # Japanese kana -> data, not UI copy
    literals = {}
    dynamic = {}
    for dirpath, _, files in os.walk(LIB):
        for fn in files:
            if not fn.endswith('.dart'): continue
            p = os.path.join(dirpath, fn)
            rel = os.path.relpath(p, LIB).replace('\\', '/')
            if rel in EXCLUDE: continue
            code = strip_comments(open(p, encoding='utf-8').read())
            for s in extract_literals(code):
                if KANA.search(s): continue  # skip Japanese/kana data strings
                if '$' in s:
                    dynamic.setdefault(s, set()).add(rel)
                else:
                    literals.setdefault(s, set()).add(rel)
    static_hit = {s: v for s, v in literals.items() if s in cmap}
    static_miss = {s: v for s, v in literals.items() if s not in cmap}
    dyn_hit = {s: v for s, v in dynamic.items() if s in cmap}
    print('== static literals:', len(literals))
    print('   reuse CSV:', len(static_hit), ' need new:', len(static_miss))
    print('== dynamic literals:', len(dynamic), ' exact in CSV:', len(dyn_hit))
    with open(os.path.join(os.path.dirname(__file__), 'analysis.json'), 'w', encoding='utf-8') as f:
        json.dump({
            'hit': {k: sorted(v) for k, v in static_hit.items()},
            'miss': {k: sorted(v) for k, v in static_miss.items()},
            'dynamic': {k: sorted(v) for k, v in dynamic.items()},
        }, f, ensure_ascii=False, indent=1)
    print('\n-- need new translations (short, static) --')
    for s in sorted(static_miss):
        print('  ', repr(s), '|', ','.join(sorted(static_miss[s]))[:80])

if __name__ == '__main__':
    main()
