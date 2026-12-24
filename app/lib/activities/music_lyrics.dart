import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 内嵌歌词的一行（已剥离 LRC 时间戳并拆分原文/译文）。
class MusicLyricLine {
  const MusicLyricLine({
    required this.position,
    required this.original,
    this.translation,
  });

  final Duration position;
  final String original;
  final String? translation;
}

/// MP3 内嵌歌词（ID3v2 USLT 帧，兼容以 TXXX:USLT 写入的标签）。
/// 解析 LRC 时间戳及双语行：原文在前、译文在后。
final class MusicLyrics {
  const MusicLyrics(this.lines);

  final List<MusicLyricLine> lines;

  bool get isEmpty => lines.isEmpty;

  /// 是否存在至少一行带译文（用于同一文件多个歌词标签时择优）。
  bool get hasBilingual =>
      lines.any((line) => line.translation != null && line.translation!.isNotEmpty);

  static final RegExp _timeStamp = RegExp(
    r'\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]',
  );
  static final RegExp _metaTag = RegExp(r'^\[[^]]+\]');
  static final RegExp _cjk = RegExp(r'[\u3400-\u9FFF\uF900-\uFAFF]');
  static final RegExp _latin = RegExp(r'[A-Za-z]');
  // 希腊、日文假名、韩文、西里尔字母：这些原文也同样需要按首个汉字拆出中文译文。
  static final RegExp _otherScript = RegExp(
    r'[\u0370-\u03FF\u3040-\u30FF\uAC00-\uD7AF\u0400-\u04FF]',
  );

  /// 读取本地 MP3 的 ID3v2 标签；无歌词或解析失败返回 null。
  static MusicLyrics? parseFile(File file) {
    try {
      final handle = file.openSync();
      try {
        final head = handle.readSync(10);
        if (head.length < 10 ||
            head[0] != 0x49 ||
            head[1] != 0x44 ||
            head[2] != 0x33) {
          return null;
        }
        final tagSize = _synchSafe(head, 6);
        if (tagSize <= 0 || tagSize > 4 * 1024 * 1024) return null;
        final tag = handle.readSync(tagSize);
        if (tag.length < tagSize) return null;
        return _parseTag(tag, head[3]);
      } finally {
        handle.closeSync();
      }
    } catch (_) {
      return null;
    }
  }

  static int _synchSafe(Uint8List data, int offset) =>
      ((data[offset] & 0x7F) << 21) |
      ((data[offset + 1] & 0x7F) << 14) |
      ((data[offset + 2] & 0x7F) << 7) |
      (data[offset + 3] & 0x7F);

  static int _be32(Uint8List data, int offset) =>
      (data[offset] << 24) |
      (data[offset + 1] << 16) |
      (data[offset + 2] << 8) |
      data[offset + 3];

  static bool _isFrameId(Uint8List data, int offset) {
    for (var k = 0; k < 4; k++) {
      final c = data[offset + k];
      if (!((c >= 0x41 && c <= 0x5A) || (c >= 0x30 && c <= 0x39))) {
        return false;
      }
    }
    return true;
  }

  static MusicLyrics? _parseTag(Uint8List tag, int version) {
    final candidates = <MusicLyrics>[];
    String? txxxLyrics;
    var i = 0;
    while (i + 10 <= tag.length) {
      if (!_isFrameId(tag, i)) break;
      final id = String.fromCharCodes(tag.sublist(i, i + 4));
      final size = version >= 4
          ? _synchSafe(tag, i + 4)
          : _be32(tag, i + 4);
      if (size <= 0 || i + 10 + size > tag.length) break;
      final data = Uint8List.sublistView(tag, i + 10, i + 10 + size);
      if (id == 'USLT' && data.isNotEmpty) {
        final lyrics = _parseUslt(data);
        if (lyrics != null && lyrics.lines.isNotEmpty) candidates.add(lyrics);
      } else if (id == 'TXXX' && txxxLyrics == null && data.isNotEmpty) {
        final parsed = _parseTxxxDescription(data);
        if (parsed != null && parsed.$1.toUpperCase().contains('USLT')) {
          txxxLyrics = parsed.$2;
        }
      }
      i += 10 + size;
    }
    if (txxxLyrics != null) {
      final lyrics = _parseLrc(txxxLyrics);
      if (lyrics.lines.isNotEmpty) candidates.add(lyrics);
    }
    if (candidates.isEmpty) return null;
    // 同一文件存在多个歌词标签时优先使用能拆出双语的那份（如间隔行版本）。
    for (final candidate in candidates) {
      if (candidate.hasBilingual) return candidate;
    }
    return candidates.first;
  }

  static MusicLyrics? _parseUslt(Uint8List data) {
    if (data.length < 5) return null;
    final encoding = data[0];
    final width = encoding == 1 || encoding == 2 ? 2 : 1;
    var pos = 4; // 1 byte encoding + 3 bytes language
    final term = _readTerminated(data, pos, width, encoding);
    if (term == null) return null;
    final text = _decodeText(data, term.$2, encoding);
    if (text == null || text.trim().isEmpty) return null;
    return _parseLrc(text);
  }

  static (String, String)? _parseTxxxDescription(Uint8List data) {
    final encoding = data[0];
    final width = encoding == 1 || encoding == 2 ? 2 : 1;
    final desc = _readTerminated(data, 1, width, encoding);
    if (desc == null) return null;
    final text = _decodeText(data, desc.$2, encoding);
    if (text == null) return null;
    return (desc.$1, text);
  }

  static (String, int)? _readTerminated(
    Uint8List data,
    int start,
    int width,
    int encoding,
  ) {
    var i = start;
    while (i + width <= data.length) {
      final zero = width == 1
          ? data[i] == 0
          : data[i] == 0 && data[i + 1] == 0;
      if (zero) {
        final text = _decodeText(data, start, encoding, end: i);
        if (text == null) return null;
        return (text, i + width);
      }
      i += width;
    }
    return null;
  }

  static String? _decodeText(
    Uint8List data,
    int start,
    int encoding, {
    int? end,
  }) {
    final stop = end ?? data.length;
    if (stop <= start) return '';
    final bytes = Uint8List.sublistView(data, start, stop);
    switch (encoding) {
      case 0:
        return latin1.decode(bytes);
      case 3:
        return utf8.decode(bytes, allowMalformed: true);
      case 1:
      case 2:
        var littleEndian = encoding == 1;
        var offset = 0;
        if (bytes.length >= 2) {
          if (bytes[0] == 0xFF && bytes[1] == 0xFE) {
            littleEndian = true;
            offset = 2;
          } else if (bytes[0] == 0xFE && bytes[1] == 0xFF) {
            littleEndian = false;
            offset = 2;
          }
        }
        final units = <int>[];
        for (var i = offset; i + 1 < bytes.length; i += 2) {
          units.add(
            littleEndian
                ? bytes[i] | (bytes[i + 1] << 8)
                : (bytes[i] << 8) | bytes[i + 1],
          );
        }
        return String.fromCharCodes(units);
      default:
        return null;
    }
  }

  static MusicLyrics _parseLrc(String text) {
    final clean = text.replaceAll('\ufeff', '');
    // 仅保留中英文与数字，忽略时间戳、BOM、全角空格、标点与换行。
    final normalized = String.fromCharCodes(
      clean.replaceAll(_timeStamp, '').codeUnits.where(
        (c) =>
            (c >= 0x4E00 && c <= 0x9FFF) ||
            (c >= 0x41 && c <= 0x5A) ||
            (c >= 0x61 && c <= 0x7A) ||
            (c >= 0x30 && c <= 0x39),
      ),
    ).toLowerCase();
    // 纯音乐占位说明不是歌词，按「没歌词就不显示」处理。
    if (normalized.isEmpty ||
        normalized == '纯音乐' ||
        normalized == '纯音乐请欣赏' ||
        normalized == 'instrumental') {
      return MusicLyrics(const <MusicLyricLine>[]);
    }
    final lines = <MusicLyricLine>[];
    // 间隔式 LRC：一行「[时间戳]原文」，紧随其后的无时间戳行即该句译文。
    MusicLyricLine? pending;
    for (final raw in clean.split(RegExp(r'\r\n|\n|\r'))) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      final stamps = _timeStamp.allMatches(trimmed).toList();
      final content = trimmed.replaceAll(_timeStamp, '').trim();
      if (content.isEmpty) continue;
      if (stamps.isEmpty) {
        if (_metaTag.hasMatch(trimmed)) continue;
        if (pending != null && pending.translation == null) {
          final index = lines.lastIndexOf(pending);
          if (index >= 0) {
            lines[index] = MusicLyricLine(
              position: pending.position,
              original: pending.original,
              translation: content,
            );
          }
          pending = null;
        } else if (lines.isEmpty) {
          final split = _split(content);
          lines.add(
            MusicLyricLine(
              position: Duration.zero,
              original: split.$1,
              translation: split.$2,
            ),
          );
        }
        continue;
      }
      final split = _split(content);
      for (final stamp in stamps) {
        final minutes = int.parse(stamp.group(1)!);
        final seconds = int.parse(stamp.group(2)!);
        final frac = stamp.group(3) ?? '0';
        final millis = (frac.padRight(3, '0').substring(0, 3));
        final position = Duration(
          minutes: minutes,
          seconds: seconds,
          milliseconds: int.parse(millis),
        );
        final line = MusicLyricLine(
          position: position,
          original: split.$1,
          translation: split.$2,
        );
        lines.add(line);
        pending = split.$2 == null ? line : null;
      }
    }
    lines.sort((a, b) => a.position.compareTo(b.position));
    return MusicLyrics(List<MusicLyricLine>.unmodifiable(lines));
  }

  /// 同行双语拆分：拉丁/希腊/假名等原文 + 中文译文时以首个汉字为界；
  /// 若译文侧仍含原文语种字符说明本行只有原文（译文在下一行），则不拆。
  static (String, String?) _split(String text) {
    final cjk = _cjk.firstMatch(text);
    if (cjk != null && cjk.start > 0) {
      final original = text.substring(0, cjk.start).trim();
      final translation = text.substring(cjk.start).trim();
      final latinOriginal = _latin.hasMatch(original);
      final otherOriginal = _otherScript.hasMatch(original);
      if (original.isNotEmpty &&
          translation.isNotEmpty &&
          (latinOriginal || otherOriginal) &&
          !(latinOriginal && _latin.hasMatch(translation)) &&
          !(otherOriginal && _otherScript.hasMatch(translation))) {
        return (original, translation);
      }
    }
    return (text, null);
  }

  MusicLyricLine? lineAt(Duration position) {
    for (var i = lines.length - 1; i >= 0; i--) {
      if (lines[i].position <= position) return lines[i];
    }
    return null;
  }
}
