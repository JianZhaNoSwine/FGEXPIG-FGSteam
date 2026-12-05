import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import '../activities/activity_cache.dart';
import '../activities/store_carousel_store.dart';
import '../help/app_time.dart';
import '../theme/fade_edge.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/scroll_behavior.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';

/// 社区首页的一张图片资源。
///
/// 活动顺序沿用 StoreCarouselStore.products（全部 display=1 活动，新→旧），
/// 活动内图片顺序按数据库 311_commu_resources 的 sort_order 整体反转读取（末张到首张）；
/// 云端不可用时回退为本地 list.js 逆序、再回退为 pictures 目录文件名自然序逆序。
class CommunityPicture {
  const CommunityPicture({
    required this.activityId,
    required this.activityName,
    required this.releaseDate,
    required this.title,
    required this.category,
    required this.file,
    required this.width,
    required this.height,
  });

  final String activityId;
  final String activityName;
  final DateTime? releaseDate;
  final String title;
  final String category;
  final File file;
  final int width;
  final int height;

  double get ratio => width > 0 && height > 0 ? width / height : 16 / 9;
}

class _ListEntry {
  const _ListEntry({
    required this.file,
    required this.title,
    required this.category,
  });

  final String file;
  final String title;
  final String category;
}

/// 社区图片资源缓存。只读 `%APPDATA%\FGSteam\resources\<id>\pictures`
/// 与可选的同级 `list.js`，不联网、不落假数据。
abstract final class CommunityPictureStore {
  static final ValueNotifier<List<CommunityPicture>> items =
      ValueNotifier<List<CommunityPicture>>(
    const <CommunityPicture>[],
  );

  static bool _loading = false;
  static String _signature = '';
  static Future<Map<String, List<Map<String, String>>>>? _orderFuture;

  /// 数据库图片顺序：311_commu_resources 按 sort_order 顺序写入（普通在前、星标在后）。
  /// 全表一次请求、进程内复用；失败时回退本地 list.js / 文件名顺序。
  static Future<Map<String, List<Map<String, String>>>> _resourceOrder() =>
      _orderFuture ??= _fetchResourceOrder();

  static Future<Map<String, List<Map<String, String>>>> _fetchResourceOrder() async {
    const empty = <String, List<Map<String, String>>>{};
    try {
      final config = jsonDecode(
        await rootBundle.loadString('assets/supabase.json'),
      ) as Map<String, dynamic>;
      final key = config['anon_key'] as String? ?? '';
      if (key.isEmpty) return empty;
      final bases = <String>[
            (config['url'] as String? ?? '').trim(),
            (config['fallback_url'] as String? ?? '').trim(),
          ]
          .map((base) => base.replaceAll(RegExp(r'/+$'), ''))
          .where((base) => base.isNotEmpty)
          .toList();
      for (final base in bases) {
        final rows = await _getRows(
          '$base/rest/v1/311_commu_resources'
          '?select=activity_id,file,title,category,sort_order'
          '&order=activity_id.asc,sort_order.desc',
          key,
        );
        if (rows == null) continue;
        final result = <String, List<Map<String, String>>>{};
        for (final row in rows) {
          final id = '${row['activity_id'] ?? ''}';
          final file = '${row['file'] ?? ''}';
          if (id.isEmpty || file.isEmpty) continue;
          result.putIfAbsent(id, () => <Map<String, String>>[]).add({
            'file': file,
            'title': '${row['title'] ?? ''}',
            'category': '${row['category'] ?? ''}',
          });
        }
        return result;
      }
    } catch (_) {
      // 云端不可用时保留本地顺序，不发布假数据。
    }
    return empty;
  }

  static Future<List<dynamic>?> _getRows(String url, String key) async {
    final client = HttpClient()
      ..userAgent = 'FGSteam/1.0'
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set('apikey', key);
      request.headers.set('Authorization', 'Bearer $key');
      final response = await request.close();
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(await response.transform(utf8.decoder).join());
      return decoded is List<dynamic> ? decoded : null;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  static Future<void> load([List<StoreProduct>? products]) async {
    final root = ActivityCache.root;
    if (root == null) {
      items.value = const <CommunityPicture>[];
      return;
    }
    final sourceProducts = products ?? StoreCarouselStore.products.value;
    // 社区图片全在本地 resources 目录：商店商品数据尚未加载时，
    // 也直接枚举本地活动目录，不让社区页空等云端往返。
    final source = sourceProducts.isNotEmpty
        ? [
            for (final product in sourceProducts)
              {
                'id': product.id,
                'name': product.name,
                'releaseDate': product.releaseDate,
              },
          ]
        : _localSources(root);
    final signature =
        source.map((row) => '${row['id']}|${row['name']}|${row['releaseDate']}').join('|');
    if (_loading || signature == _signature) return;
    _loading = true;
    try {
      // 目录枚举、list.js 解析和每张图的头部读取都放到后台 isolate，
      // 避免进入社区页时阻塞 UI 线程、拖慢其它页面。
      final order = await _resourceOrder();
      final rows = await compute(_scanPictures, {
        'root': root,
        'source': source,
        'order': order,
      });
      final loaded = <CommunityPicture>[
        for (final row in rows)
          CommunityPicture(
            activityId: row['activityId']!,
            activityName: row['activityName']!,
            releaseDate: AppTime.parseBusinessDate(row['releaseDate']!),
            title: row['title']!,
            category: row['category']!,
            file: File(row['path']!),
            width: row['width']!,
            height: row['height']!,
          ),
      ];
      _signature = signature;
      items.value = List<CommunityPicture>.unmodifiable(loaded);
    } catch (_) {
      // 保留上一轮成功结果，不把读取失败发布成空列表。
    } finally {
      _loading = false;
    }
  }

  /// 本地资源目录兜底：商店商品数据未就绪时，按 resources 下的活动目录
  /// 就地构造扫描源，名称用目录 id、发行日期留空（归入未定档）。
  static List<Map<String, String>> _localSources(String root) {
    final resources = Directory('$root\\resources');
    if (!resources.existsSync()) return const <Map<String, String>>[];
    final ids = <String>[];
    for (final entity in resources.listSync()) {
      if (entity is Directory &&
          Directory('${entity.path}\\pictures').existsSync()) {
        ids.add(_name(entity.path));
      }
    }
    ids.sort(_compareNatural);
    return [for (final id in ids) {'id': id, 'name': id, 'releaseDate': ''}];
  }

  static List<_ListEntry> _readList(File file, String id) {
    try {
      if (!file.existsSync()) return const <_ListEntry>[];
      final text = file.readAsStringSync();
      final at = text.indexOf('= {');
      if (at < 0) return const <_ListEntry>[];
      final decoded = jsonDecode(text.substring(at + 2));
      final lists = decoded['lists'];
      if (lists is! Map<String, dynamic>) return const <_ListEntry>[];
      final rows = lists[id];
      if (rows is! List) return const <_ListEntry>[];
      return [
        for (final row in rows)
          if (row is Map<String, dynamic>)
            _ListEntry(
              file: '${row['file'] ?? ''}',
              title: '${row['title'] ?? ''}',
              category: '${row['category'] ?? ''}',
            ),
      ];
    } catch (_) {
      return const <_ListEntry>[];
    }
  }

  /// 与旧客户端 resolve_picture 一致：先取同 stem 的 webp，再取原文件。
  static File? _resolvePicture(Directory dir, String raw) {
    final name = _name(raw);
    if (name.isEmpty) return null;
    final webp = File('${dir.path}\\${_stem(name)}.webp');
    if (webp.existsSync() && webp.lengthSync() > 0) return webp;
    final original = File('${dir.path}\\$name');
    if (original.existsSync() && original.lengthSync() > 0) return original;
    return null;
  }

  static bool _isImage(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.webp') ||
        lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.bmp');
  }

  static String _name(String path) {
    final normalized = path.replaceAll('/', '\\');
    final slash = normalized.lastIndexOf('\\');
    return slash < 0 ? normalized : normalized.substring(slash + 1);
  }

  static String _stem(String name) =>
      name.replaceFirst(RegExp(r'\.[^.]+$'), '');

  /// 文件名自然排序：数字段按数值比较，避免「旧10图」排在「旧2图」前。
  static int _compareNatural(String a, String b) {
    final left = a.split(RegExp(r'(\d+)'));
    final right = b.split(RegExp(r'(\d+)'));
    final count = left.length < right.length ? left.length : right.length;
    for (var i = 0; i < count; i++) {
      final la = left[i];
      final rb = right[i];
      final ln = int.tryParse(la);
      final rn = int.tryParse(rb);
      if (ln != null && rn != null) {
        if (ln != rn) return ln.compareTo(rn);
      } else {
        final byText = la.compareTo(rb);
        if (byText != 0) return byText;
      }
    }
    return a.compareTo(b);
  }

  /// 直接读文件头拿画布尺寸，避免为了排版把每张图都完整解码一遍。
  static (int, int)? _dimensions(File file) {
    try {
      final bytes = file.readAsBytesSync();
      if (bytes.length < 24) return null;
      // PNG
      if (bytes[0] == 0x89 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x4E &&
          bytes[3] == 0x47) {
        return (
          _be32(bytes, 16),
          _be32(bytes, 20),
        );
      }
      // WebP（RIFF....WEBP）
      if (_has(bytes, 0, 'RIFF') && _has(bytes, 8, 'WEBP')) {
        if (_has(bytes, 12, 'VP8X') && bytes.length >= 30) {
          return (
            1 + bytes[24] + (bytes[25] << 8) + (bytes[26] << 16),
            1 + bytes[27] + (bytes[28] << 8) + (bytes[29] << 16),
          );
        }
        if (_has(bytes, 12, 'VP8 ') && bytes.length >= 30) {
          return (
            _le16(bytes, 26) & 0x3FFF,
            _le16(bytes, 28) & 0x3FFF,
          );
        }
        if (_has(bytes, 12, 'VP8L') && bytes.length >= 25) {
          final b0 = bytes[21];
          final b1 = bytes[22];
          final b2 = bytes[23];
          final b3 = bytes[24];
          return (
            1 + (((b1 & 0x3F) << 8) | b0),
            1 + (((b3 & 0x0F) << 10) | (b2 << 2) | ((b1 & 0xC0) >> 6)),
          );
        }
      }
      // JPEG
      if (bytes[0] == 0xFF && bytes[1] == 0xD8) {
        return _jpegDimensions(bytes);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static (int, int)? _jpegDimensions(List<int> bytes) {
    var i = 2;
    while (i + 9 < bytes.length) {
      if (bytes[i] != 0xFF) {
        i++;
        continue;
      }
      var marker = bytes[i + 1];
      while (marker == 0xFF && i + 2 < bytes.length) {
        i++;
        marker = bytes[i + 1];
      }
      if (marker == 0xD8 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
        i += 2;
        continue;
      }
      final length = (bytes[i + 2] << 8) | bytes[i + 3];
      if (length < 2) return null;
      final sof = (marker >= 0xC0 && marker <= 0xC3) ||
          (marker >= 0xC5 && marker <= 0xC7) ||
          (marker >= 0xC9 && marker <= 0xCB) ||
          (marker >= 0xCD && marker <= 0xCF);
      if (sof) {
        return (_be16(bytes, i + 7), _be16(bytes, i + 5));
      }
      i += 2 + length;
    }
    return null;
  }

  static bool _has(List<int> bytes, int offset, String text) {
    if (offset + text.length > bytes.length) return false;
    for (var i = 0; i < text.length; i++) {
      if (bytes[offset + i] != text.codeUnitAt(i)) return false;
    }
    return true;
  }

  static int _le16(List<int> bytes, int offset) =>
      bytes[offset] | (bytes[offset + 1] << 8);

  static int _be16(List<int> bytes, int offset) =>
      (bytes[offset] << 8) | bytes[offset + 1];

  static int _be32(List<int> bytes, int offset) =>
      (bytes[offset] << 24) |
      (bytes[offset + 1] << 16) |
      (bytes[offset + 2] << 8) |
      bytes[offset + 3];
}

/// 在后台 isolate 扫描本地图片资源，只回传可序列化的数据。
List<Map<String, dynamic>> _scanPictures(Map<String, dynamic> args) {
  final root = args['root'] as String;
  final source = (args['source'] as List).cast<Map<String, dynamic>>();
  final rawOrder = args['order'];
  final order = rawOrder is Map<String, List<Map<String, String>>>
      ? rawOrder
      : <String, List<Map<String, String>>>{};
  final loaded = <Map<String, dynamic>>[];
  for (final product in source) {
    final id = product['id'] as String;
    final dir = Directory('$root\\resources\\$id\\pictures');
    if (!dir.existsSync()) continue;
    void add(File file, String title, String category) {
      final size = CommunityPictureStore._dimensions(file);
      loaded.add({
        'activityId': id,
        'activityName': product['name'] as String,
        'releaseDate': product['releaseDate'] as String,
        'title': title,
        'category': category,
        'path': file.path,
        'width': size?.$1 ?? 16,
        'height': size?.$2 ?? 9,
      });
    }

    final dbRows = order[id];
    if (dbRows != null && dbRows.isNotEmpty) {
      // 数据库按 sort_order 逆序返回（整体反转），直接依次展示；file 只用于定位本地图片。
      for (final entry in dbRows) {
        final file = CommunityPictureStore._resolvePicture(dir, entry['file'] ?? '');
        if (file == null) continue;
        final title = entry['title'] ?? '';
        final category = entry['category'] ?? '';
        add(
          file,
          title.isNotEmpty ? title : CommunityPictureStore._stem(entry['file'] ?? ''),
          category.isEmpty ? '宣传文件' : category,
        );
      }
      continue;
    }
    final list = CommunityPictureStore._readList(
      File('$root\\resources\\$id\\list.js'),
      id,
    );
    if (list.isNotEmpty) {
      // 云端不可用时退回本地 list.js，同样按记录逆序展示。
      for (final entry in list.reversed) {
        final file = CommunityPictureStore._resolvePicture(dir, entry.file);
        if (file == null) continue;
        add(
          file,
          entry.title.isNotEmpty ? entry.title : CommunityPictureStore._stem(entry.file),
          entry.category.isEmpty ? '宣传文件' : entry.category,
        );
      }
      continue;
    }
    final files =
        dir
            .listSync()
            .whereType<File>()
            .where((file) => CommunityPictureStore._isImage(file.path))
            .toList()
          ..sort(
            (a, b) => CommunityPictureStore._compareNatural(
              CommunityPictureStore._name(a.path),
              CommunityPictureStore._name(b.path),
            ),
          );
    // 无 list.js 时按文件名自然排序后同样逆序，保持展示顺序一致。
    for (final file in files.reversed) {
      add(
        file,
        CommunityPictureStore._stem(CommunityPictureStore._name(file.path)),
        '宣传文件',
      );
    }
  }
  return loaded;
}

/// 社区页的活动项：完全由本地图片派生，不依赖云端商品数据。
class _CommunityActivity {
  const _CommunityActivity({
    required this.id,
    required this.name,
    required this.releaseDate,
  });

  final String id;
  final String name;
  final DateTime? releaseDate;
}

/// 半年一档的日期区间：2~7 月、8~次年 1 月；[end] 为开区间右端。
class _DateRange {
  const _DateRange({
    required this.key,
    required this.label,
    required this.start,
    required this.end,
  });

  final String key;
  final String label;
  final DateTime? start;
  final DateTime? end;

  bool contains(DateTime? date) {
    if (start == null || date == null) return start == null && date == null;
    return !date.isBefore(start!) && date.isBefore(end!);
  }
}

/// 社区首页：带分割线的 1 格间距把内容分成 1/1/2 三列。
/// 第一列半年日期区间、第二列由新至旧的活动、第三列图片查看器（底部预览条）。
class CommunityHomePage extends StatefulWidget {
  const CommunityHomePage({super.key, required this.controller});

  static Future<void> loadPictures() => CommunityPictureStore.load();

  /// 重复点社区胶囊时重置三列的选择、缩放与滚动位置。
  static final ValueNotifier<int> resetRevision = ValueNotifier<int>(0);

  static void reset() => resetRevision.value++;

  /// 外层持有并负责释放；用作第一列列表的控制器。
  final FgScrollController controller;

  @override
  State<CommunityHomePage> createState() => _CommunityHomePageState();
}

class _CommunityHomePageState extends State<CommunityHomePage> {
  final FgScrollController _activityScroll = FgScrollController();
  final FgScrollController _stripScroll = FgScrollController();

  String? _rangeKey;
  String? _activityId;
  int _imageIndex = 0;

  double _scale = 1;
  Offset _offset = Offset.zero;
  Offset _dragOrigin = Offset.zero;
  Offset _dragOffsetOrigin = Offset.zero;
  double _swipeDx = 0;

  /// iPad 相册式缩略图：高度统一 2 格，宽度按各图自身比例，极限 1:2 ~ 2:1；
  /// 超出该区间的图片按原比例裁切，横屏取中间、竖屏取最上边。
  static const double _thumbHeight = FgGrid.cell * 2;
  static const double _thumbGap = FgGrid.cell / 4;
  static const double _thumbOuterPad = FgGrid.cell / 2;
  static const double _zoomMax = 6;
  static const double _thumbRadius = 6;

  static double _thumbWidthFor(CommunityPicture picture) =>
      (_thumbHeight * picture.ratio.clamp(0.5, 2.0)).toDouble();

  Timer? _stripPressTimer;
  bool _stripDragging = false;

  @override
  void initState() {
    super.initState();
    CommunityHomePage.resetRevision.addListener(_reset);
  }

  @override
  void dispose() {
    _stripPressTimer?.cancel();
    CommunityHomePage.resetRevision.removeListener(_reset);
    _activityScroll.dispose();
    _stripScroll.dispose();
    super.dispose();
  }

  void _reset() {
    if (!mounted) return;
    setState(() {
      _rangeKey = null;
      _activityId = null;
      _imageIndex = 0;
      _scale = 1;
      _offset = Offset.zero;
    });
    widget.controller.resetToOffset(0);
    _activityScroll.resetToOffset(0);
    _stripScroll.resetToOffset(0);
  }

  void _selectRange(String key) {
    if (_rangeKey == key) return;
    setState(() {
      _rangeKey = key;
      _activityId = null;
      _imageIndex = 0;
      _scale = 1;
      _offset = Offset.zero;
    });
    _activityScroll.resetToOffset(0);
    _stripScroll.resetToOffset(0);
  }

  void _selectActivity(String id) {
    if (_activityId == id) return;
    setState(() {
      _activityId = id;
      _imageIndex = 0;
      _scale = 1;
      _offset = Offset.zero;
    });
    // 切换活动时缩略图预览条进度归零；用 resetToOffset 避免布局恢复把旧进度带回。
    _stripScroll.resetToOffset(0);
  }

  void _selectImage(int index, List<CommunityPicture> images) {
    setState(() {
      _imageIndex = index;
      _scale = 1;
      _offset = Offset.zero;
    });
    _scrollStripTo(index, images);
  }

  void _endStripDrag() {
    _stripPressTimer?.cancel();
    _stripPressTimer = null;
    if (_stripDragging) setState(() => _stripDragging = false);
  }

  void _scrollStripTo(int index, List<CommunityPicture> images) {
    if (!_stripScroll.hasClients || images.isEmpty) return;
    final viewport = _stripScroll.position.viewportDimension;
    final itemExtent = _thumbWidthFor(images[index]) + _thumbGap;
    var offset = 0.0;
    for (var i = 0; i < index; i++) {
      offset += _thumbWidthFor(images[i]) + _thumbGap;
    }
    final target = offset + itemExtent / 2 - viewport / 2;
    _stripScroll.animateTo(
      target.clamp(
        _stripScroll.position.minScrollExtent,
        _stripScroll.position.maxScrollExtent,
      ).toDouble(),
      duration: FgMotion.of(260),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<CommunityPicture>>(
      valueListenable: CommunityPictureStore.items,
      builder: (context, pictures, _) {
        // 活动、日期区间全部来自本地图片资源，不依赖商店云端商品数据。
        final activities = _activitiesOf(pictures);
        final ranges = _buildRanges(activities);
        if (ranges.isEmpty) {
          return Padding(
            padding: const EdgeInsets.only(top: FgSpacing.gap),
            child: _empty(),
          );
        }
        // 默认选中下一个未发行活动（含其所在半年区间）。
        final next = _nextUnreleased(activities);
        final preferredRangeKey =
            _rangeKey ?? (next == null ? null : _rangeKeyOf(_dateOf(next)!));
        final range = ranges.firstWhere(
          (item) => item.key == preferredRangeKey,
          orElse: () => ranges.first,
        );
        final inRange =
            activities.where((item) => range.contains(_dateOf(item))).toList();
        if (inRange.isEmpty) {
          return _columns(
            left: _rangeList(ranges, range.key),
            middle: _empty(),
            right: const SizedBox.expand(),
          );
        }
        final preferredActivityId = _activityId ??
            (next != null && inRange.any((item) => item.id == next.id)
                ? next.id
                : null);
        final activity = inRange.firstWhere(
          (item) => item.id == preferredActivityId,
          orElse: () => inRange.first,
        );
        final images =
            pictures.where((item) => item.activityId == activity.id).toList();
        final index = images.isEmpty
            ? 0
            : _imageIndex.clamp(0, images.length - 1);
        return _columns(
          left: _rangeList(ranges, range.key),
          middle: _activityList(inRange, activity.id),
          right: _viewer(images, index),
        );
      },
    );
  }

  /// 1/1/2：第 1、2 列等宽（各占内容区 1/4），第 3 列占剩余；
  /// 分割线本身不占间距，只是一条 1px 线，第 2/3 列之间的线
  /// 强制落在内容区中线，与日历页两列之间的分割线同一位置。
  ///
  /// 分割线移除后的左右间距已并入每一行自身的左右内边距（各 0.5 格）；
  /// 卡片最左边额外留 0.5 格，右侧仍抵消外层 CommunityCard 的 padding，
  /// hover/选中底色铺满整行直达分割线。
  static const Widget _divider = VerticalDivider(
    width: 1,
    thickness: 1,
    color: Color(0x38FFFFFF),
  );

  Widget _columns({
    required Widget left,
    required Widget middle,
    required Widget right,
  }) => Padding(
    padding: const EdgeInsets.only(top: FgSpacing.gap),
    child: LayoutBuilder(
      builder: (context, constraints) {
        // 卡片最左边留 0.5 格间距：三列整体右移，右侧仍顶到卡片边缘。
        final total =
            constraints.maxWidth + FgSpacing.gap * 2 - FgGrid.cell / 2;
        // 第 2/3 列分割线强制落在卡片内容区中线：与日历页两列分割线
        // （left=(W-cell)/2、width=cell，细线在 W/2）完全同一位置。
        // 第 1/2 列仍等宽，各占 W/4；右侧列吃掉多出的右边缘补正。
        final narrow = constraints.maxWidth / 4;
        final leftWidth = narrow;
        final middleWidth = narrow;
        final rightWidth = total - leftWidth - middleWidth;
        return Transform.translate(
          offset: const Offset(-FgSpacing.gap + FgGrid.cell / 2, 0),
          child: SizedBox(
            width: total,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: leftWidth, child: left),
                    SizedBox(width: middleWidth, child: middle),
                    SizedBox(width: rightWidth, child: right),
                  ],
                ),
                Positioned(
                  left: narrow - 0.5,
                  top: 0,
                  bottom: 0,
                  width: 1,
                  child: _divider,
                ),
                Positioned(
                  left: narrow * 2 - 0.5,
                  top: 0,
                  bottom: 0,
                  width: 1,
                  child: _divider,
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  /// 与「暂无购物车商品」完全同款：显式可见高度 + Center，单行小字号次要色。
  Widget _empty() => LayoutBuilder(
    builder: (context, constraints) => SizedBox(
      height: constraints.maxHeight.isFinite ? constraints.maxHeight : 0,
      width: constraints.maxWidth,
      child: Center(
        child: Text(
          '暂无内容',
          maxLines: 1,
          marquee: false,
          textAlign: TextAlign.center,
          style: FgText.regular(fontSize: FgType.small, color: Palette.muted),
        ),
      ),
    ),
  );

  /// 从本地图片派生活动列表：同一活动取首张图的名称与发行日期，按发行日期
  /// 由新至旧排列，无日期的排最后。
  List<_CommunityActivity> _activitiesOf(List<CommunityPicture> pictures) {
    final byId = <String, _CommunityActivity>{};
    for (final picture in pictures) {
      byId.putIfAbsent(
        picture.activityId,
        () => _CommunityActivity(
          id: picture.activityId,
          name: picture.activityName,
          releaseDate: picture.releaseDate,
        ),
      );
    }
    final result = byId.values.toList();
    result.sort((a, b) {
      final da = a.releaseDate;
      final db = b.releaseDate;
      if (da == null && db == null) return a.id.compareTo(b.id);
      if (da == null) return 1;
      if (db == null) return -1;
      return db.compareTo(da);
    });
    return result;
  }

  List<_DateRange> _buildRanges(List<_CommunityActivity> activities) {
    final buckets = <String, _DateRange>{};
    for (final product in activities) {
      final date = _dateOf(product);
      if (date == null) {
        buckets.putIfAbsent(
          'none',
          () => const _DateRange(
            key: 'none',
            label: '未定档',
            start: null,
            end: null,
          ),
        );
        continue;
      }
      final bool firstHalf = date.month >= 2 && date.month <= 7;
      final start = firstHalf
          ? DateTime.utc(date.year, 2, 1)
          : DateTime.utc(date.month == 1 ? date.year - 1 : date.year, 8, 1);
      final end = firstHalf
          ? DateTime.utc(date.year, 8, 1)
          : DateTime.utc(date.month == 1 ? date.year : date.year + 1, 2, 1);
      final label = firstHalf
          ? '${date.year}/2~${date.year}/7'
          : '${start.year}/8~${end.year}/1';
      final key = '${start.year}-${start.month}';
      buckets.putIfAbsent(
        key,
        () => _DateRange(key: key, label: label, start: start, end: end),
      );
    }
    final ranges = buckets.values.toList();
    ranges.sort((a, b) {
      if (a.start == null) return 1;
      if (b.start == null) return -1;
      return b.start!.compareTo(a.start!);
    });
    return ranges;
  }

  DateTime? _dateOf(_CommunityActivity product) => product.releaseDate;

  /// 下一个未发行活动：发行日期晚于当前时间且最近的一个。
  _CommunityActivity? _nextUnreleased(List<_CommunityActivity> products) {
    final now = AppTime.businessDay();
    _CommunityActivity? next;
    DateTime? nextDate;
    for (final product in products) {
      final date = _dateOf(product);
      if (date == null || !date.isAfter(now)) continue;
      if (nextDate == null || date.isBefore(nextDate)) {
        next = product;
        nextDate = date;
      }
    }
    return next;
  }

  /// 与 [_buildRanges] 同一套半年区间键。
  String _rangeKeyOf(DateTime date) {
    final firstHalf = date.month >= 2 && date.month <= 7;
    final start = firstHalf
        ? DateTime(date.year, 2, 1)
        : DateTime(date.month == 1 ? date.year - 1 : date.year, 8, 1);
    return '${start.year}-${start.month}';
  }

  Widget _rangeList(List<_DateRange> ranges, String selected) => _columnList(
    controller: widget.controller,
    children: [
      for (final range in ranges)
        _ListRow(
          label: range.label,
          selected: range.key == selected,
          onTap: () => _selectRange(range.key),
        ),
    ],
  );

  Widget _activityList(List<_CommunityActivity> activities, String selected) =>
      _columnList(
        controller: _activityScroll,
        children: [
          for (final activity in activities)
            _ListRow(
              label: activity.name,
              selected: activity.id == selected,
              onTap: () => _selectActivity(activity.id),
            ),
        ],
      );

  Widget _columnList({
    required FgScrollController controller,
    required List<Widget> children,
  }) => FgScrollFade(
    controller: controller,
    builder: (scrollController) => SingleChildScrollView(
      controller: scrollController,
      physics: const FgScrollPhysics(),
      // 行的 hover 底色要越过列边界吃进分割线所在的间距，
      // ScrollView 默认的硬裁切会把这部分切掉。
      clipBehavior: Clip.none,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );

  Widget _viewer(List<CommunityPicture> images, int index) {
    if (images.isEmpty) {
      // 与购物车空态一致：占满整列可见高度，不再为预览条预留空间。
      return _empty();
    }
    final picture = images[index];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 第 1 行居中资源名：固定 1 格高并垂直居中，小字号主要色、关闭跑马灯。
        SizedBox(
          height: FgGrid.cell,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                picture.title,
                maxLines: 1,
                marquee: false,
                textAlign: TextAlign.center,
                style: FgText.regular(fontSize: FgType.small, color: Palette.text),
              ),
            ),
          ),
        ),
        SizedBox(height: FgGrid.cell * 0.2),
        Expanded(
          // 主图左右各留 0.5 格间距；缩放/拖动区域同步收进内边距内。
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: FgGrid.cell / 2),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final area = Size(constraints.maxWidth, constraints.maxHeight);
                return ClipRect(
                child: Listener(
                  onPointerSignal: (event) {
                    if (event is PointerScrollEvent) {
                      _zoomAt(
                        event.localPosition,
                        area,
                        event.scrollDelta.dy,
                        picture,
                      );
                    }
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanStart: (details) {
                      _dragOrigin = details.globalPosition;
                      _dragOffsetOrigin = _offset;
                      _swipeDx = 0;
                    },
                    onPanUpdate: (details) {
                      if (_scale > 1.01) {
                        final delta = details.globalPosition - _dragOrigin;
                        setState(
                          () => _offset = _clampOffset(
                            _dragOffsetOrigin + delta,
                            area,
                            picture,
                          ),
                        );
                      } else {
                        _swipeDx = details.globalPosition.dx - _dragOrigin.dx;
                      }
                    },
                    onPanEnd: (_) {
                      if (_scale <= 1.01 && _swipeDx.abs() > FgGrid.cell * 2) {
                        _selectImage(
                          (_swipeDx < 0 ? index + 1 : index - 1)
                              .clamp(0, images.length - 1),
                          images,
                        );
                      }
                      _swipeDx = 0;
                    },
                    onDoubleTap: () {
                      // 放大时让图片宽度正好匹配图片区宽度；已放大则还原。
                      final sourceWidth = picture.width > 0
                          ? picture.width.toDouble()
                          : area.width;
                      final sourceHeight = picture.height > 0
                          ? picture.height.toDouble()
                          : area.height;
                      final fit = math.min(
                        area.width / sourceWidth,
                        area.height / sourceHeight,
                      );
                      final naturalWidth = sourceWidth * fit;
                      final naturalHeight = sourceHeight * fit;
                      final widthFitScale = naturalWidth > 0
                          ? area.width / naturalWidth
                          : 1.0;
                      setState(() {
                        if (_scale > 1.01) {
                          _scale = 1;
                          _offset = Offset.zero;
                        } else {
                          _scale = widthFitScale.clamp(1.0, _zoomMax).toDouble();
                          // 放大后从顶部开始显示：把图片上溢出的部分平移下来。
                          final scaledHeight = naturalHeight * _scale;
                          _offset = Offset(
                            0,
                            math.max(0.0, (scaledHeight - area.height) / 2),
                          );
                        }
                      });
                    },
                    child: Transform.translate(
                      offset: _offset,
                      child: Transform.scale(
                        scale: _scale,
                        child: SizedBox(
                          width: area.width,
                          height: area.height,
                          child: Image.file(
                            picture.file,
                            fit: BoxFit.contain,
                            gaplessPlayback: true,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: FgSpacing.gap),
        // 缩略图栏总高 2 格、宽度按各自比例；左右间距放在滚动区外侧，
        // 滚动时不会跟着内容滑走。
        SizedBox(
          height: _thumbHeight,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: _thumbOuterPad,
            ),
            child: Listener(
              onPointerSignal: (event) {
                if (event is! PointerScrollEvent ||
                    !_stripScroll.hasClients) {
                  return;
                }
                final delta = event.scrollDelta.dy != 0
                    ? event.scrollDelta.dy
                    : event.scrollDelta.dx;
                if (delta == 0) return;
                final position = _stripScroll.position;
                _stripScroll.animateTo(
                  (position.pixels + delta).clamp(
                    position.minScrollExtent,
                    position.maxScrollExtent,
                  ).toDouble(),
                  duration: FgScrollController.wheelDuration,
                  curve: FgScrollController.wheelCurve,
                );
              },
              onPointerDown: (_) {
                _stripPressTimer?.cancel();
                _stripPressTimer = Timer(
                  const Duration(milliseconds: 280),
                  () {
                    if (!mounted) return;
                    setState(() => _stripDragging = true);
                  },
                );
              },
              onPointerMove: (event) {
                if (!_stripDragging || !_stripScroll.hasClients) return;
                final position = _stripScroll.position;
                _stripScroll.jumpTo(
                  (position.pixels - event.delta.dx).clamp(
                    position.minScrollExtent,
                    position.maxScrollExtent,
                  ).toDouble(),
                );
              },
              onPointerUp: (_) => _endStripDrag(),
              onPointerCancel: (_) => _endStripDrag(),
              child: _StripFade(
                controller: _stripScroll,
                child: ListView.builder(
                  controller: _stripScroll,
                  physics: const FgScrollPhysics(),
                  scrollDirection: Axis.horizontal,
                  itemCount: images.length,
                  itemBuilder: (context, i) => Center(
                    child: _ThumbTile(
                      picture: images[i],
                      selected: i == index,
                      onTap: () {
                        if (!_stripDragging) _selectImage(i, images);
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _zoomAt(
    Offset local,
    Size area,
    double deltaY,
    CommunityPicture picture,
  ) {
    if (area.width <= 0 || area.height <= 0) return;
    final factor = deltaY > 0 ? 0.9 : 1.1;
    final next = (_scale * factor).clamp(1.0, _zoomMax).toDouble();
    if ((next - _scale).abs() < 0.0001) return;
    final center = Offset(area.width / 2, area.height / 2);
    final pointer = local - center;
    final ratio = next / _scale;
    final nextOffset = pointer + (_offset - pointer) * ratio;
    setState(() {
      _scale = next;
      _offset = _clampOffset(nextOffset, area, picture);
    });
  }

  Offset _clampOffset(Offset offset, Size area, CommunityPicture picture) {
    if (area.width <= 0 || area.height <= 0) return Offset.zero;
    final sourceWidth = picture.width > 0 ? picture.width.toDouble() : area.width;
    final sourceHeight =
        picture.height > 0 ? picture.height.toDouble() : area.height;
    final fit = math.min(area.width / sourceWidth, area.height / sourceHeight);
    final scaledWidth = sourceWidth * fit * _scale;
    final scaledHeight = sourceHeight * fit * _scale;
    final maxX = math.max(0.0, (scaledWidth - area.width) / 2);
    final maxY = math.max(0.0, (scaledHeight - area.height) / 2);
    return Offset(
      offset.dx.clamp(-maxX, maxX),
      offset.dy.clamp(-maxY, maxY),
    );
  }
}

/// 第一/二列的整行项：与好友选中项同色的底色铺满整列。
/// 列边界正好落在分割线中线上，底色直达分割线且不会被裁切。
class _ListRow extends StatefulWidget {
  const _ListRow({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_ListRow> createState() => _ListRowState();
}

class _ListRowState extends State<_ListRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) => setState(() => _hover = true),
    onExit: (_) => setState(() => _hover = false),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: AnimatedContainer(
        duration: FgMotion.of(160),
        curve: Curves.easeOutCubic,
        // 与好友选中项同色：淡白玻璃；hover 与选中共用。
        color: widget.selected || _hover
            ? Palette.chatWhiteGlass
            : Colors.transparent,
        height: FgGrid.cell,
        child: Padding(
          // 分割线移除后的左右间距并入已有内边距：每侧 0.5 格。
          padding: const EdgeInsets.symmetric(horizontal: FgGrid.cell / 2),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              widget.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: FgText.regular(
                fontSize: FgType.small,
                color: Palette.text,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _ThumbTile extends StatelessWidget {
  const _ThumbTile({
    required this.picture,
    required this.selected,
    required this.onTap,
  });

  final CommunityPicture picture;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // 高统一 2 格，宽随源图比例变化，极限 1:2 ~ 2:1；
    // 源图比例超出区间时裁切：横屏超宽取中间，竖屏超高取最上边。
    final width = _CommunityHomePageState._thumbWidthFor(picture);
    const height = _CommunityHomePageState._thumbHeight;
    const radius = Radius.circular(_CommunityHomePageState._thumbRadius);
    final alignment = picture.ratio < 1 ? Alignment.topCenter : Alignment.center;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.only(
            right: _CommunityHomePageState._thumbGap,
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: width,
                height: height,
                clipBehavior: Clip.antiAlias,
                decoration: const BoxDecoration(
                  borderRadius: BorderRadius.all(radius),
                ),
                child: Image.file(
                  picture.file,
                  fit: BoxFit.cover,
                  alignment: alignment,
                  // 缩略图只按显示宽度解码，避免大图占满图片缓存拖慢整机。
                  cacheWidth: 320,
                  gaplessPlayback: true,
                ),
              ),
              // 选中框沿图片内边缘描边，与图片同尺寸同圆角，不占外部空间。
              if (selected)
                IgnorePointer(
                  child: Container(
                    width: width,
                    height: height,
                    decoration: BoxDecoration(
                      borderRadius: const BorderRadius.all(radius),
                      border: Border.all(color: Palette.accent, width: 2),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 缩略图条的左右滚动虚化：只在对应侧还有隐藏内容时渐隐，
/// 与全局 [FgFadeEdges] 同一套 280ms 补间规则，方向改为水平。
class _StripFade extends StatefulWidget {
  const _StripFade({required this.controller, required this.child});

  final ScrollController controller;
  final Widget child;

  @override
  State<_StripFade> createState() => _StripFadeState();
}

class _StripFadeState extends State<_StripFade> with TickerProviderStateMixin {
  static const Duration _duration = Duration(milliseconds: 280);
  static const double _extent = 0.14;

  late final AnimationController _leftCtrl = AnimationController(
    vsync: this,
    duration: _duration,
  );
  late final AnimationController _rightCtrl = AnimationController(
    vsync: this,
    duration: _duration,
  );
  late final Animation<double> _leftAnim = CurvedAnimation(
    parent: _leftCtrl,
    curve: Curves.easeOutCubic,
  );
  late final Animation<double> _rightAnim = CurvedAnimation(
    parent: _rightCtrl,
    curve: Curves.easeOutCubic,
  );

  bool _fadeLeft = false;
  bool _fadeRight = false;

  void _update() {
    if (!widget.controller.hasClients) return;
    final position = widget.controller.position;
    final left = position.extentBefore > 1;
    final right = position.extentAfter > 1;
    if (left != _fadeLeft) {
      setState(() => _fadeLeft = left);
      left ? _leftCtrl.forward() : _leftCtrl.reverse();
    }
    if (right != _fadeRight) {
      setState(() => _fadeRight = right);
      right ? _rightCtrl.forward() : _rightCtrl.reverse();
    }
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_update);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _update();
    });
  }

  @override
  void didUpdateWidget(covariant _StripFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_update);
      widget.controller.addListener(_update);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _update();
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_update);
    _leftCtrl.dispose();
    _rightCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([_leftAnim, _rightAnim]),
    builder: (context, child) {
      final leftStop = _extent * _leftAnim.value;
      final rightStop = _extent * _rightAnim.value;
      return ShaderMask(
        shaderCallback: (bounds) => LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            _leftAnim.value > 0 ? Colors.transparent : Colors.white,
            Colors.white,
            Colors.white,
            _rightAnim.value > 0 ? Colors.transparent : Colors.white,
          ],
          stops: [0.0, leftStop, 1.0 - rightStop, 1.0],
        ).createShader(bounds),
        blendMode: BlendMode.dstIn,
        child: child,
      );
    },
    child: widget.child,
  );
}
