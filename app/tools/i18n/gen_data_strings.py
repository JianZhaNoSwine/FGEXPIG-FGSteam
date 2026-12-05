# -*- coding: utf-8 -*-
"""Generate data-name translations from the legacy client i18n archive.

Source: tools/i18n/csv_map.json, extracted from
C:/Users/Hachi/Documents/fgexpig/i18n/*.csv (map names, titles, resource names,
achievement names, shop data, etc.). The archive is read-only and MUST NOT be
deleted; it is the only source of hand-confirmed data-name translations.

Output: app/lib/i18n/data_strings.dart with 11 locales (zh-hans == key).
Generated file is consumed by I18n.tr as a fallback after UI strings/templates.
"""
import json, os

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '..', '..'))
SRC = os.path.join(HERE, 'csv_map.json')
OUT = os.path.join(ROOT, 'app', 'lib', 'i18n', 'data_strings.dart')

LOCALES = ['ja', 'en', 'fr', 'it', 'de', 'es', 'ko', 'pt', 'ru', 'zh-hant', 'pl']


def dart_escape(s):
    return (s.replace('\\', '\\\\').replace('$', '\\$').replace("'", "\\'")
             .replace('\n', '\\n').replace('\r', '\\r').replace('\t', '\\t'))


def main():
    raw = json.load(open(SRC, encoding='utf-8'))
    lines = [
        '/// 自动生成：由 tools/i18n/gen_data_strings.py 从旧客户端翻译存档生成。',
        '/// 请勿手改；存档 C:/Users/Hachi/Documents/fgexpig/i18n 禁止删除。',
        '/// key = 简体中文数据名，value = 11 种语言译文（zh-hans 即原文，不存）。',
        'library;',
        '',
        'const Map<String, Map<String, String>> kDataStrings = '
        '<String, Map<String, String>>{',
    ]
    count = 0
    for key in sorted(raw.keys()):
        row = raw[key]
        parts = []
        for loc in LOCALES:
            value = row.get(loc) or row.get('en') or ''
            parts.append("'%s': '%s'" % (loc, dart_escape(value)))
        lines.append("  '%s': <String, String>{%s}," % (dart_escape(key), ', '.join(parts)))
        count += 1
    lines.append('};')
    lines.append('')
    open(OUT, 'w', encoding='utf-8').write('\n'.join(lines))
    print('WROTE', OUT, 'entries=', count)


if __name__ == '__main__':
    main()
