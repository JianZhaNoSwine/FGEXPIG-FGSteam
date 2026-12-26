import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

import '../activities/activity_cache.dart';
import '../mobile/mobile_paths.dart';
import '../activities/store_carousel_store.dart';
import '../help/app_time.dart';
import '../help/menu_animation.dart';
import '../i18n/i18n.dart';
import '../net/api_client.dart';
import '../net/static_cache.dart';
import '../theme/fade_edge.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/image_decode.dart';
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
    required this.sortOrder,
  });

  final String activityId;
  final String activityName;
  final DateTime? releaseDate;
  final String title;
  final String category;
  final File file;
  final int width;
  final int height;

  /// 311_commu_resources.sort_order（数据库自 0 起）。宣发/成绩/规则按降序、
  /// 其它分类按升序展示；本地回退时用发现顺序的索引代替。
  final int sortOrder;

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

  /// 数据库图片顺序：311_commu_resources 按 sort_order 自 0 起升序读取，
  /// 每条同时携带原始 sort_order 供上层按分类决定正序/逆序展示。
  /// 全表一次请求、进程内复用；失败时回退本地 list.js / 文件名顺序。
  static Future<Map<String, List<Map<String, String>>>> _resourceOrder() =>
      _orderFuture ??= _fetchResourceOrder();

  static Future<Map<String, List<Map<String, String>>>> _fetchResourceOrder() async {
    const empty = <String, List<Map<String, String>>>{};
    try {
      final spec = await ApiClient.config();
      final key = spec?.$1 ?? '';
      if (key.isEmpty) return empty;
      final bases = spec?.$2 ?? const <String>[];
      for (final base in bases) {
        final rows = await _getRows(
          '$base/rest/v1/311_commu_resources'
          '?select=activity_id,file,title,category,sort_order'
          '&order=activity_id.asc,sort_order.asc',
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
            'sort_order': '${row['sort_order'] ?? 0}',
          });
        }
        return result;
      }
    } catch (_) {
      // 云端不可用时保留本地顺序，不发布假数据。
    }
    return empty;
  }

  static Future<List<dynamic>?> _getRows(String url, String key) async =>
      StaticCache.rows(url, key);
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
            sortOrder: row['sortOrder'] as int? ?? 0,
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
    final resources = ActivityCache.dir('resources');
    if (!resources.existsSync()) return const <Map<String, String>>[];
    final ids = <String>[];
    for (final entity in resources.listSync()) {
      if (entity is Directory &&
          Directory(MobilePaths.join(entity.path, 'pictures')).existsSync()) {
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
    final dir = ActivityCache.dir('resources/$id/pictures');
    if (!dir.existsSync()) continue;
    void add(File file, String title, String category, int sortOrder) {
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
        'sortOrder': sortOrder,
      });
    }

    final dbRows = order[id];
    if (dbRows != null && dbRows.isNotEmpty) {
      // 数据库按 sort_order 升序返回；file 只用于定位本地图片，
      // 原始 sort_order 交给上层按分类决定正序/逆序展示。
      for (final entry in dbRows) {
        final file = CommunityPictureStore._resolvePicture(dir, entry['file'] ?? '');
        if (file == null) continue;
        final title = entry['title'] ?? '';
        final category = entry['category'] ?? '';
        add(
          file,
          title.isNotEmpty ? title : CommunityPictureStore._stem(entry['file'] ?? ''),
          category.isEmpty ? '宣传文件' : category,
          int.tryParse(entry['sort_order'] ?? '') ?? 0,
        );
      }
      continue;
    }
    final list = CommunityPictureStore._readList(
      ActivityCache.file('resources/$id/list.js'),
      id,
    );
    if (list.isNotEmpty) {
      // 云端不可用时退回本地 list.js：记录顺序即 sort_order。
      for (var i = 0; i < list.length; i++) {
        final entry = list[i];
        final file = CommunityPictureStore._resolvePicture(dir, entry.file);
        if (file == null) continue;
        add(
          file,
          entry.title.isNotEmpty ? entry.title : CommunityPictureStore._stem(entry.file),
          entry.category.isEmpty ? '宣传文件' : entry.category,
          i,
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
    // 无 list.js 时按文件名自然排序，索引即 sort_order。
    for (var i = 0; i < files.length; i++) {
      final file = files[i];
      add(
        file,
        CommunityPictureStore._stem(CommunityPictureStore._name(file.path)),
        '宣传文件',
        i,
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

/// 图片查看器的缩放/平移状态；用独立 notifier，只重建图片区而非整页。
class _ViewTransform {
  const _ViewTransform(this.scale, this.offset);

  final double scale;
  final Offset offset;
}

/// 资源分类固定展示顺序；未列入的分类按名称首字母接在后面。
const List<String> _kCategoryOrder = <String>[
  '宣发',
  '地图',
  '规则',
  '成绩',
  '文件',
  '提名',
  '获奖',
  '对比',
  '开发',
];

/// 这几个分类的资源在网格中逆序展示，其余按数据库 sort_order 顺序展示。
const Set<String> _kReverseCategories = <String>{'宣发', '成绩', '规则'};

/// 当前数据里「其它分类」的拼音首字母，用于首字母顺序排序。
const Map<String, String> _kCategoryInitials = <String, String>{
  '船票': 'C',
  '地铁卡': 'D',
  '驱逐令': 'Q',
  '通缉令': 'T',
};

/// 社区首页：上方图片网格（点击后在图片区内一镜到底放大查看），
/// 底部居中排列四个圆角胶囊——半年日期区间 / 活动 / 分类 / 资源名。
/// 前三个可点开上拉选择框。
class CommunityHomePage extends StatefulWidget {
  const CommunityHomePage({
    super.key,
    required this.controller,
    this.hideBackground = false,
  });

  static Future<void> loadPictures() => CommunityPictureStore.load();

  /// 重复点社区胶囊时重置选择、缩放与滚动位置。
  static final ValueNotifier<int> resetRevision = ValueNotifier<int>(0);

  static void reset() => resetRevision.value++;

  /// 外层持有并负责释放；保留以兼容外壳调用。
  final FgScrollController controller;

  /// 好友卡收起时社区外卡背景透明；放大看图时图片底也须透明，避免多出一层背景。
  final bool hideBackground;

  @override
  State<CommunityHomePage> createState() => _CommunityHomePageState();
}

class _CommunityHomePageState extends State<CommunityHomePage>
    with TickerProviderStateMixin {
  final FgScrollController _gridScroll = FgScrollController();
  final GlobalKey _stageKey = GlobalKey();
  final Map<int, GlobalKey> _tileKeys = <int, GlobalKey>{};

  String? _rangeKey;
  String? _activityId;
  String? _category;
  int? _fullscreenIndex;

  /// 打开放大时的网格索引与滚动位置，用于关闭时精确返回原位。
  int? _openedIndex;
  double _openedScrollOffset = 0;

  final ValueNotifier<_ViewTransform> _transform =
      ValueNotifier<_ViewTransform>(const _ViewTransform(1, Offset.zero));

  /// 缩放补间：滚轮与双击都走带过程的插值，不是瞬间跳变。
  late final AnimationController _zoomCtrl = AnimationController(
    vsync: this,
    duration: FgMotion.of(220),
  );
  double _scaleFrom = 1;
  double _scaleTo = 1;
  Offset _offsetFrom = Offset.zero;
  Offset _offsetTo = Offset.zero;

  /// 放大图与飞行遮罩共用的底色：收起态外卡背景透明时也保持透明，
  /// 避免动画期间出现深色底、放大完成才消失的前后不一致。
  Color get _imageBackdropColor => widget.hideBackground
      ? Colors.transparent
      : const Color(0xFF464649);

  /// 左右滑动切图：横向位移驱动图片平滑滑出/滑入。
  final ValueNotifier<double> _slideX = ValueNotifier<double>(0);
  late final AnimationController _switchCtrl = AnimationController(
    vsync: this,
    duration: FgMotion.of(240),
  );
  double _slideFrom = 0;
  double _slideTo = 0;
  int? _pendingIndex;
  double _slideDir = 0;
  bool _switchApplied = false;
  double _slideWidth = 0;

  /// 一镜到底：网格缩略图 ↔ 图片区的同一张图，用 Overlay 补间矩形。
  AnimationController? _flightCtrl;
  OverlayEntry? _flightEntry;
  OverlayEntry? _selectorEntry;

  /// 视图切换代数令牌：每次打开/关闭递增。飞行的延迟回调（forward().then
  /// 与两级 postFrame）据此判断自己是否已被新一轮切换取代——不匹配就整体
  /// 跳过，避免旧回调 remove 掉新遮罩、或把界面状态设回错误的态（卡死根因）。
  int _flightSeq = 0;

  /// 正在打开/关闭飞行中。此期间忽略新的点击，杜绝静态接住层被覆盖后残留
  /// 带 AbsorbPointer 的 OverlayEntry 吞掉整屏点击。
  bool _viewBusy = false;

  /// 飞行期间底层网格的透明度：打开 1→0（其他图片淡出），关闭 0→1。
  /// 让「其他图片淡出」由网格自身完成，Overlay 遮罩保持透明，收起态才不会
  /// 多出深色背景块；展开态网格淡出后自然露出外卡底色，效果不变。
  final ValueNotifier<double> _gridFade = ValueNotifier<double>(1);

  /// 放大态下切换日期/活动/分类时网格的淡入：不走一镜到底，放大图直接移除，
  /// 网格从 0 淡入到 1，避免残留 _gridFade=0 导致图片消失、界面空白。
  late final AnimationController _filterFadeCtrl = AnimationController(
    vsync: this,
    duration: FgMotion.of(240),
  );

  Offset _dragOrigin = Offset.zero;
  Offset _dragOffsetOrigin = Offset.zero;
  bool? _dragHorizontal;

  /// 上拉选择框固定底色：取玻璃采样大卡片背景后呈现的颜色（项目既定的
  /// 不透明卡片色），而非大卡片底色本身；不实时采样底下内容，避免变暗。
  static const Color _selectorSurface = Palette.cardSolid;
  static const double _tileSide = FgGrid.cell * 4;
  static const double _tileRadius = 6;

  @override
  void initState() {
    super.initState();
    CommunityHomePage.resetRevision.addListener(_reset);
    _filterFadeCtrl.addListener(() {
      _gridFade.value = Curves.easeOutCubic.transform(_filterFadeCtrl.value);
    });
    _zoomCtrl.addListener(() {
      final t = Curves.easeOutCubic.transform(_zoomCtrl.value);
      _transform.value = _ViewTransform(
        _scaleFrom + (_scaleTo - _scaleFrom) * t,
        Offset.lerp(_offsetFrom, _offsetTo, t)!,
      );
    });
    // 切图滑动补间：阶段一滑出当前图，阶段二从反方向滑入下一张。
    _switchCtrl.addListener(() {
      final t = Curves.easeOutCubic.transform(_switchCtrl.value);
      _slideX.value = _slideFrom + (_slideTo - _slideFrom) * t;
    });
    _switchCtrl.addStatusListener((status) {
      if (status != AnimationStatus.completed) return;
      // 视图已切换（网格态/飞行中）时忽略迟到的切图回包，防止把已关闭的
      // 全屏态重新设回来导致状态错乱。
      if (_fullscreenIndex == null || _viewBusy) {
        _pendingIndex = null;
        _switchApplied = false;
        return;
      }
      if (!_switchApplied && _pendingIndex != null) {
        _switchApplied = true;
        final next = _pendingIndex!;
        setState(() {
          _fullscreenIndex = next;
          _transform.value = const _ViewTransform(1, Offset.zero);
        });
        _slideX.value = -_slideDir * _slideWidth;
        _slideFrom = _slideX.value;
        _slideTo = 0;
        _switchCtrl.forward(from: 0);
      } else {
        _pendingIndex = null;
        _switchApplied = false;
      }
    });
  }

  @override
  void dispose() {
    CommunityHomePage.resetRevision.removeListener(_reset);
    _removeFlight();
    _removeSelector();
    _zoomCtrl.dispose();
    _switchCtrl.dispose();
    _filterFadeCtrl.dispose();
    _slideX.dispose();
    _gridFade.dispose();
    _gridScroll.dispose();
    super.dispose();
  }

  /// 放大态下切换日期区间/活动/资源分类：立即回到对应网格视图。
  /// 放大图直接移除（无需一镜到底），网格从 0 淡入到 1；彻底清理飞行/缩放/
  /// 切图状态，避免残留 Overlay 吞点击或 _gridFade 停在 0 导致图片消失。
  void _exitFullscreenForFilter() {
    if (_fullscreenIndex == null) return;
    _flightSeq++; // 作废可能仍在进行的飞行与两级 postFrame 回调
    _viewBusy = false;
    _removeFlight();
    _removeSelector();
    _zoomCtrl.reset();
    _switchCtrl.reset();
    _slideX.value = 0;
    _pendingIndex = null;
    _switchApplied = false;
    _gridFade.value = 0;
    _filterFadeCtrl
      ..reset()
      ..forward(from: 0);
    setState(() {
      _fullscreenIndex = null;
      _openedIndex = null;
      _transform.value = const _ViewTransform(1, Offset.zero);
    });
  }

  void _reset() {
    if (!mounted) return;
    _flightSeq++; // 作废旧飞行的一切延迟回调
    _viewBusy = false;
    _removeFlight();
    _removeSelector();
    _zoomCtrl.reset();
    _switchCtrl.reset();
    _filterFadeCtrl.reset();
    _gridFade.value = 1;
    _slideX.value = 0;
    _pendingIndex = null;
    _switchApplied = false;
    setState(() {
      _rangeKey = null;
      _activityId = null;
      _category = null;
      _fullscreenIndex = null;
      _openedIndex = null;
      _transform.value = const _ViewTransform(1, Offset.zero);
    });
    widget.controller.resetToOffset(0);
    _gridScroll.resetToOffset(0);
  }

  void _selectRange(String key) {
    if (_rangeKey == key) return;
    _exitFullscreenForFilter();
    setState(() {
      _rangeKey = key;
      _activityId = null;
      _category = null;
      _fullscreenIndex = null;
      _transform.value = const _ViewTransform(1, Offset.zero);
    });
    _gridScroll.resetToOffset(0);
  }

  void _selectActivity(String id) {
    if (_activityId == id) return;
    _exitFullscreenForFilter();
    setState(() {
      _activityId = id;
      _category = null;
      _fullscreenIndex = null;
      _transform.value = const _ViewTransform(1, Offset.zero);
    });
    _gridScroll.resetToOffset(0);
  }

  void _selectCategory(String category) {
    if (_category == category) return;
    _exitFullscreenForFilter();
    setState(() {
      _category = category;
      _fullscreenIndex = null;
      _transform.value = const _ViewTransform(1, Offset.zero);
    });
    _gridScroll.resetToOffset(0);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<CommunityPicture>>(
      valueListenable: CommunityPictureStore.items,
      builder: (context, pictures, _) {
        final emptyBar = SizedBox(height: FgGrid.cell);
        if (pictures.isEmpty) {
          return Column(
            children: [Expanded(child: _empty()), emptyBar],
          );
        }
        final activities = _activitiesOf(pictures);
        final ranges = _buildRanges(activities);
        if (ranges.isEmpty) {
          return Column(
            children: [Expanded(child: _empty()), emptyBar],
          );
        }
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
          return Column(
            children: [Expanded(child: _empty()), emptyBar],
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
        final activityPictures =
            pictures.where((item) => item.activityId == activity.id).toList();
        final categories = _categoriesOf(activityPictures);
        if (categories.isEmpty) {
          return Column(
            children: [Expanded(child: _empty()), emptyBar],
          );
        }
        final category = categories.contains(_category)
            ? _category!
            : categories.first;
        final visible = _picturesOf(activityPictures, category);
        final fullIndex = _fullscreenIndex != null &&
                _fullscreenIndex! < visible.length
            ? _fullscreenIndex
            : null;
        final picture = fullIndex == null ? null : visible[fullIndex];

        return Column(
          children: [
            Expanded(
              child: SizedBox.expand(
                key: _stageKey,
                child: picture == null
                    ? ValueListenableBuilder<double>(
                        valueListenable: _gridFade,
                        builder: (context, fade, child) => Opacity(
                          opacity: fade,
                          child: child,
                        ),
                        child: _grid(visible),
                      )
                    : _fullscreen(visible, fullIndex!),
              ),
            ),
            _capsuleRow(
              ranges: ranges,
              range: range,
              activities: inRange,
              activity: activity,
              categories: categories,
              category: category,
              // 网格态显示次要色占位「未选中文件」；放大后才显示当前图片名。
              resourceName: picture?.title ?? '未选中文件',
              resourceMuted: picture == null,
            ),
          ],
        );
      },
    );
  }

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
          ? '${_twoDigitYear(date.year)}/2~${_twoDigitYear(date.year)}/7'
          : '${_twoDigitYear(start.year)}/8~${_twoDigitYear(end.year)}/1';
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

  /// 日期区间年份统一两位显示：2026 → 26、2027 → 27。
  static String _twoDigitYear(int year) =>
      (year % 100).toString().padLeft(2, '0');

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

  String _rangeKeyOf(DateTime date) {
    final firstHalf = date.month >= 2 && date.month <= 7;
    final start = firstHalf
        ? DateTime(date.year, 2, 1)
        : DateTime(date.month == 1 ? date.year - 1 : date.year, 8, 1);
    return '${start.year}-${start.month}';
  }

  List<String> _categoriesOf(List<CommunityPicture> pictures) {
    final set = <String>{};
    for (final picture in pictures) {
      if (picture.category.isNotEmpty) set.add(picture.category);
    }
    final result = set.toList();
    result.sort((a, b) {
      final ia = _kCategoryOrder.indexOf(a);
      final ib = _kCategoryOrder.indexOf(b);
      if (ia >= 0 && ib >= 0) return ia.compareTo(ib);
      if (ia >= 0) return -1;
      if (ib >= 0) return 1;
      return (_kCategoryInitials[a] ?? a).compareTo(
        _kCategoryInitials[b] ?? b,
      );
    });
    return result;
  }

  /// 宣发/成绩/规则按 sort_order 逆序，其余顺序；数据库自 0 起为顺序。
  List<CommunityPicture> _picturesOf(
    List<CommunityPicture> pictures,
    String category,
  ) {
    final result =
        pictures.where((item) => item.category == category).toList();
    final reverse = _kReverseCategories.contains(category);
    result.sort((a, b) => reverse
        ? b.sortOrder.compareTo(a.sortOrder)
        : a.sortOrder.compareTo(b.sortOrder));
    return result;
  }

  Widget _grid(List<CommunityPicture> pictures) {
    if (pictures.isEmpty) return _empty();
    return LayoutBuilder(
      builder: (context, constraints) {
        final gap = FgSpacing.gap;
        var columns =
            ((constraints.maxWidth + gap) / (_tileSide + gap)).floor();
        if (columns < 1) columns = 1;
        final gridWidth = columns * _tileSide + (columns - 1) * gap;
        // 上下 1 间距放在滚动区之外：滚动区内部的 padding 会被滚动虚化遮罩
        // 一起裁掉，导致第一/末行贴边；放在外面则始终保留完整间距。
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: FgSpacing.gap),
          child: Center(
            child: FgScrollFade(
              controller: _gridScroll,
              builder: (scrollController) => SizedBox(
                width: gridWidth,
                child: GridView.builder(
                  controller: scrollController,
                  physics: const FgScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: gap,
                    crossAxisSpacing: gap,
                    childAspectRatio: 1,
                  ),
                  itemCount: pictures.length,
                  itemBuilder: (context, i) => _tile(i, pictures[i]),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _tile(int index, CommunityPicture picture) {
    final key = _tileKeys.putIfAbsent(index, () => GlobalKey());
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openImage(index, picture),
        child: Container(
          key: key,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(_tileRadius),
            image: DecorationImage(
              image: FgImageDecode.file(picture.file),
              fit: BoxFit.cover,
            ),
          ),
        ),
      ),
    );
  }

  Widget _fullscreen(List<CommunityPicture> pictures, int index) {
    final picture = pictures[index];
    return LayoutBuilder(
      builder: (context, constraints) {
        // 上下各保留 1 间距：上与网格上边距一致，下与底部圆角卡片相隔 1 间距。
        // 手势坐标均相对该图片区。
        final area = Size(
          constraints.maxWidth,
          constraints.maxHeight - FgSpacing.gap * 2,
        );
        // 静态图片子树只构建一次，作为 child 交给逐帧重建的 builder 复用：
        // 滚轮缩放/切图每帧只重建 Transform，不再新建 Image.file provider 与
        // ColoredBox/SizedBox，避免解码抖动（看图卡顿的性能根因）。
        final imageLayer = ColoredBox(
          // 收起态外卡背景已透明，放大图底也透明，不再多出一层深色背景。
          color: _imageBackdropColor,
          child: SizedBox(
            width: area.width,
            height: area.height,
            child: Image(
              image: FgImageDecode.original(picture.file),
              fit: BoxFit.contain,
              gaplessPlayback: true,
            ),
          ),
        );
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: FgSpacing.gap),
          child: ClipRect(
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
                  _dragOffsetOrigin = _transform.value.offset;
                  _dragHorizontal = null;
                },
                onPanUpdate: (details) {
                  final delta = details.globalPosition - _dragOrigin;
                  // 首次超过阈值时锁定方向：横向切图，纵向平移（仅放大态）。
                  _dragHorizontal ??= delta.dx.abs() > delta.dy.abs();
                  if (_dragHorizontal!) {
                    _slideX.value = delta.dx;
                    return;
                  }
                  if (_transform.value.scale <= 1.01) return;
                  _setTransform(
                    _transform.value.scale,
                    _clampOffset(_dragOffsetOrigin + delta, area, picture),
                  );
                },
                onPanEnd: (details) {
                  if (_dragHorizontal == true) {
                    _finishSlide(area.width, pictures.length, index);
                  }
                  _dragHorizontal = null;
                },
                onPanCancel: () {
                  if (_dragHorizontal == true) _snapSlideBack();
                  _dragHorizontal = null;
                },
                onDoubleTap: () => _toggleZoom(area, picture),
                onTap: () => _closeImage(index, picture),
                child: ValueListenableBuilder<double>(
                  valueListenable: _slideX,
                  builder: (context, slide, _) => ValueListenableBuilder<_ViewTransform>(
                    valueListenable: _transform,
                    // 静态图片子树作为 child 传入，逐帧只重建外层 Transform。
                    child: imageLayer,
                    builder: (context, transform, staticChild) => Transform.translate(
                      offset: transform.offset + Offset(slide, 0),
                      child: Transform.scale(
                        scale: transform.scale,
                        child: staticChild!,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 滑动结束：超过阈值则切换到上一张/下一张，否则回弹。
  void _finishSlide(double width, int count, int index) {
    final dx = _slideX.value;
    final threshold = width * 0.18;
    if (dx.abs() > threshold && count > 1) {
      final toNext = dx < 0;
      final target = index + (toNext ? 1 : -1);
      if (target >= 0 && target < count) {
        _startSwitch(target: target, dir: toNext ? -1 : 1, width: width);
        return;
      }
    }
    _snapSlideBack();
  }

  /// 阶段一：当前图沿滑动方向滑出，触及边界时由状态监听切到新图并滑入。
  void _startSwitch({
    required int target,
    required double dir,
    required double width,
  }) {
    _pendingIndex = target;
    _slideDir = dir;
    _slideWidth = width;
    _switchApplied = false;
    _slideFrom = _slideX.value;
    _slideTo = dir * width;
    _switchCtrl.forward(from: 0);
  }

  /// 未达切换阈值：平滑回到原位。
  void _snapSlideBack() {
    _pendingIndex = null;
    _switchApplied = false;
    _slideFrom = _slideX.value;
    _slideTo = 0;
    if (FgMotion.instant) {
      _slideX.value = 0;
      return;
    }
    _switchCtrl.forward(from: 0);
  }

  void _setTransform(double scale, Offset offset) =>
      _transform.value = _ViewTransform(scale, offset);

  void _animateTransform(double scale, Offset offset) {
    if (FgMotion.instant) {
      _setTransform(scale, offset);
      return;
    }
    final current = _transform.value;
    _scaleFrom = current.scale;
    _offsetFrom = current.offset;
    _scaleTo = scale;
    _offsetTo = offset;
    _zoomCtrl.forward(from: 0);
  }

  void _zoomAt(
    Offset local,
    Size area,
    double deltaY,
    CommunityPicture picture,
  ) {
    if (area.width <= 0 || area.height <= 0) return;
    final factor = deltaY > 0 ? 0.9 : 1.1;
    final next =
        (_transform.value.scale * factor).clamp(1.0, _maxScale(area, picture));
    if ((next - _transform.value.scale).abs() < 0.0001) return;
    final pointer = local - Offset(area.width / 2, area.height / 2);
    final ratio = next / _transform.value.scale;
    final target = pointer + (_transform.value.offset - pointer) * ratio;
    _animateTransform(
      next,
      _clampOffset(target, area, picture, scale: next),
    );
  }

  void _toggleZoom(Size area, CommunityPicture picture) {
    final current = _transform.value.scale;
    if (current > 1.01) {
      _animateTransform(1, Offset.zero);
      return;
    }
    final fit = math.min(
      area.width / (picture.width > 0 ? picture.width : area.width),
      area.height / (picture.height > 0 ? picture.height : area.height),
    );
    final naturalHeight =
        (picture.height > 0 ? picture.height : area.height) * fit;
    final scale = _maxScale(area, picture);
    _animateTransform(
      scale,
      Offset(0, math.max(0.0, (naturalHeight * scale - area.height) / 2)),
    );
  }

  /// 最大放大倍数：恰好让图片宽度等于图片区宽度。
  /// 此时横向已无可平移空间，左右滑动手势专用于切换图片，不会冲突。
  double _maxScale(Size area, CommunityPicture picture) {
    if (area.width <= 0) return 1;
    final contain = _containRect(
      Rect.fromLTWH(0, 0, area.width, area.height),
      picture,
    );
    if (contain.width <= 0) return 1;
    return math.max(1.0, area.width / contain.width);
  }

  /// [scale] 传入本轮缩放的目标值，避免连续滚轮时用旧值算边界导致越界。
  Offset _clampOffset(
    Offset offset,
    Size area,
    CommunityPicture picture, {
    double? scale,
  }) {
    if (area.width <= 0 || area.height <= 0) return Offset.zero;
    final factor = scale ?? _transform.value.scale;
    final sourceWidth = picture.width > 0 ? picture.width.toDouble() : area.width;
    final sourceHeight =
        picture.height > 0 ? picture.height.toDouble() : area.height;
    final fit = math.min(area.width / sourceWidth, area.height / sourceHeight);
    final maxX = math.max(0.0, (sourceWidth * fit * factor - area.width) / 2);
    final maxY = math.max(0.0, (sourceHeight * fit * factor - area.height) / 2);
    return Offset(
      offset.dx.clamp(-maxX, maxX),
      offset.dy.clamp(-maxY, maxY),
    );
  }

  Rect? _rectOf(GlobalKey key) {
    final render = key.currentContext?.findRenderObject();
    if (render is! RenderBox || !render.hasSize) return null;
    return globalBoxRect(render);
  }

  /// 图片区：舞台上下各留出 1 间距——上与网格上边距一致，下与底部圆角卡片相隔 1 间距。
  /// 一镜到底终点与全屏绘制区共用此矩形，保证末帧位置完全重合。
  Rect _imageArea(Rect stage) => Rect.fromLTWH(
        stage.left,
        stage.top + FgSpacing.gap,
        stage.width,
        stage.height - FgSpacing.gap * 2,
      );

  /// contain 后图片在图片区内的真实矩形（全局 Overlay 坐标），
  /// 作为一镜到底的终点，使动画末帧（cover）与查看态（contain）画面完全重合。
  Rect _containRect(Rect area, CommunityPicture picture) {
    final ratio = picture.width > 0 && picture.height > 0
        ? picture.width / picture.height
        : 16 / 9;
    var width = area.width;
    var height = width / ratio;
    if (height > area.height) {
      height = area.height;
      width = height * ratio;
    }
    return Rect.fromCenter(
      center: area.center,
      width: width,
      height: height,
    );
  }

  /// 网格列数：与 _grid 的 LayoutBuilder 完全同款，供关闭时定位所在行。
  int _gridColumns(double width) {
    final gap = FgSpacing.gap;
    var columns = ((width + gap) / (_tileSide + gap)).floor();
    if (columns < 1) columns = 1;
    return columns;
  }

  /// 让第 index 项所在行在滚动视口内垂直居中时的滚动偏移。
  /// 网格 padding 已移到滚动区外，视口内第 row 行顶部即 row*(边长+间距)。
  double _rowCenterOffset(int index, double stageWidth, double stageHeight) {
    final columns = _gridColumns(stageWidth);
    final row = index ~/ columns;
    final rowTop = row * (_tileSide + FgSpacing.gap);
    final viewport = stageHeight - FgSpacing.gap * 2;
    return rowTop + _tileSide / 2 - viewport / 2;
  }

  void _openImage(int index, CommunityPicture picture) {
    // 飞行中忽略新的打开/关闭请求：否则静态接住层会被第二次点击覆盖成孤儿
    // OverlayEntry，其 AbsorbPointer 吞掉整屏点击，表现为「卡死」。
    if (_viewBusy) return;
    final seq = ++_flightSeq;
    _viewBusy = true;
    // 记录进入放大态前的索引与滚动位置，关闭时据此返回原位。
    _openedIndex = index;
    _openedScrollOffset = _gridScroll.currentOffset;
    final from = _rectOf(_tileKeys.putIfAbsent(index, () => GlobalKey()));
    final stage = _rectOf(_stageKey);
    if (from == null || stage == null || from.isEmpty || stage.isEmpty) {
      if (!mounted || seq != _flightSeq) return;
      _viewBusy = false;
      setState(() => _fullscreenIndex = index);
      return;
    }
    _runFlight(
      seq: seq,
      image: FgImageDecode.original(picture.file),
      from: from,
      to: _containRect(_imageArea(stage), picture),
      stage: stage,
      opening: true,
      onEnd: () {
        if (!mounted || seq != _flightSeq) return;
        _switchCtrl.reset();
        _slideX.value = 0;
        _pendingIndex = null;
        _switchApplied = false;
        setState(() {
          _fullscreenIndex = index;
          _transform.value = const _ViewTransform(1, Offset.zero);
        });
      },
    );
  }

  void _closeImage(int index, CommunityPicture picture) {
    if (_viewBusy) return;
    final seq = ++_flightSeq;
    _viewBusy = true;
    // 停掉缩放补间，避免其 listener 在切回网格后继续改写 _transform。
    _zoomCtrl.stop();
    final stage = _rectOf(_stageKey);
    if (stage == null || stage.isEmpty) {
      if (!mounted || seq != _flightSeq) return;
      _viewBusy = false;
      setState(() => _fullscreenIndex = null);
      return;
    }
    final from = _containRect(_imageArea(stage), picture);
    _removeFlight();
    // 先用与查看态末帧一致的静态画面接住，避免先闪回网格。
    _flightEntry = _insertFlight(
      image: FgImageDecode.original(picture.file),
      from: from,
      to: from,
      stage: stage,
      opening: false,
      animation: const AlwaysStoppedAnimation<double>(0),
    );

    // 离开放大态前先把网格定位好：
    // - 未左右滑动：回到打开时的原滚动位置；
    // - 滑动到其它图片：把该图片所在行滚动到垂直居中，飞行终点才可见。
    final targetIndex = _openedIndex ?? index;
    final double offset = index == targetIndex
        ? _openedScrollOffset
        : _rowCenterOffset(index, stage.width, stage.height);
    setState(() => _fullscreenIndex = null);
    // 必须等网格重新挂载、ScrollPosition 附着后再定位；随后再等一帧读取
    // 目标卡片的屏幕矩形，保证一镜到底末帧落在实际可见位置。
    // 两级回调都校验 seq：期间若发生新一轮切换（或 _reset），整段作废，
    // 绝不再 remove 新飞行遮罩、也不再启动一次多余的关闭飞行。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || seq != _flightSeq) return;
      _gridScroll.resetToOffset(offset);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || seq != _flightSeq) return;
        final target =
            _rectOf(_tileKeys.putIfAbsent(index, () => GlobalKey()));
        _removeFlight();
        if (target == null || target.isEmpty) {
          _viewBusy = false;
          return;
        }
        _runFlight(
          seq: seq,
          image: FgImageDecode.original(picture.file),
          from: from,
          to: target,
          stage: stage,
          opening: false,
          onEnd: () {},
        );
      });
    });
  }

  void _runFlight({
    required int seq,
    required ImageProvider image,
    required Rect from,
    required Rect to,
    required Rect stage,
    required bool opening,
    required VoidCallback onEnd,
  }) {
    _removeFlight();
    final controller = AnimationController(
      vsync: this,
      duration: FgMotion.of(420),
    );
    _flightCtrl = controller;
    final curved = CurvedAnimation(
      parent: controller,
      curve: Curves.easeInOutCubic,
    );
    // 底层网格随飞行淡出/淡入：打开 geometry 0→1 时网格 1→0，关闭反之。
    // 让「其他图片淡出」由网格自身完成，Overlay 遮罩保持透明，收起态才不会
    // 多出深色背景块；展开态网格淡出后露出外卡底色，视觉与之前一致。
    void syncGridFade() {
      final t = curved.value;
      final geometry = opening ? t : 1 - t;
      _gridFade.value = 1 - geometry;
    }

    curved.addListener(syncGridFade);
    syncGridFade();
    _flightEntry = _insertFlight(
      image: image,
      from: from,
      to: to,
      stage: stage,
      opening: opening,
      animation: curved,
    );
    controller.forward().then((_) {
      // 只有仍是当前这一代飞行才收尾；否则新飞行已被 _removeFlight 接手，
      // 此处只需释放 busy，绝不能调用 onEnd 或 remove 新飞行遮罩。
      if (!mounted || seq != _flightSeq) return;
      onEnd();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || seq != _flightSeq) return;
        _removeFlight();
        _viewBusy = false;
      });
    });
  }

  OverlayEntry _insertFlight({
    required ImageProvider image,
    required Rect from,
    required Rect to,
    required Rect stage,
    required bool opening,
    required Animation<double> animation,
  }) {
    final entry = OverlayEntry(
      builder: (context) => Positioned.fill(
        child: Container(
          color: Colors.transparent,
          child: AbsorbPointer(
            child: AnimatedBuilder(
              animation: animation,
              // 飞行图片 provider 只构建一次，逐帧只更新矩形/圆角/遮罩。
              child: Image(
                image: image,
                fit: BoxFit.cover,
                gaplessPlayback: true,
              ),
              builder: (context, flyingImage) {
                final t = animation.value;
                final rect = Rect.lerp(from, to, t)!;
                // geometry：0=缩略图态，1=大图态。打开 0→1，关闭 1→0。
                final geometry = opening ? t : 1 - t;
                // 圆角→直角平滑过渡：缩略图 _tileRadius 圆角，大图为直角。
                final radius = _tileRadius * (1 - geometry);
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    // 底层网格已随飞行自行淡出（见 _gridFade），"其他图片淡出"
                    // 由网格自身完成，不再需要不透明遮罩覆盖。此前用 0xFF464649
                    // 遮罩盖住网格，在收起态（外卡透明）会多出一块深色背景。
                    Positioned.fromRect(
                      rect: rect,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(radius),
                        child: flyingImage!,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    Overlay.of(context).insert(entry);
    return entry;
  }

  void _removeFlight() {
    _flightEntry?.remove();
    _flightEntry = null;
    _flightCtrl?.dispose();
    _flightCtrl = null;
  }

  void _removeSelector() {
    _selectorEntry?.remove();
    _selectorEntry = null;
  }

  /// 底部四价签：底对齐、水平居中；占位 1 格，圆角矩形本体 0.8 格。
  /// 每个价签按当前语言实测宽度自适应，最长不超过大卡片宽度的 1/3。
  Widget _capsuleRow({
    required List<_DateRange> ranges,
    required _DateRange range,
    required List<_CommunityActivity> activities,
    required _CommunityActivity activity,
    required List<String> categories,
    required String category,
    required String resourceName,
    required bool resourceMuted,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 大卡片宽度取本页可用宽度（社区大卡片内容区），单个价签上限 1/3。
        final maxWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth / 3
            : _tileSide / 3;
        return SizedBox(
          height: FgGrid.cell,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _Capsule(
                label: range.label,
                enabled: true,
                maxWidth: maxWidth,
                onTap: (anchor) {
                  final labels = [for (final item in ranges) item.label];
                  _showSelector(
                    anchor: anchor,
                    labels: labels,
                    selected: range.label,
                    onSelected: (i) => _selectRange(ranges[i].key),
                  );
                },
              ),
              const SizedBox(width: FgGrid.cell * 0.2),
              _Capsule(
                label: activity.name,
                enabled: true,
                maxWidth: maxWidth,
                onTap: (anchor) {
                  final labels = [for (final item in activities) item.name];
                  _showSelector(
                    anchor: anchor,
                    labels: labels,
                    selected: activity.name,
                    onSelected: (i) => _selectActivity(activities[i].id),
                  );
                },
              ),
              const SizedBox(width: FgGrid.cell * 0.2),
              _Capsule(
                label: category,
                enabled: categories.isNotEmpty,
                maxWidth: maxWidth,
                onTap: (anchor) {
                  _showSelector(
                    anchor: anchor,
                    labels: categories,
                    selected: category,
                    onSelected: (i) => _selectCategory(categories[i]),
                  );
                },
              ),
              const SizedBox(width: FgGrid.cell * 0.2),
              _Capsule(
                label: resourceName,
                enabled: false,
                muted: resourceMuted,
                maxWidth: maxWidth,
              ),
            ],
          ),
        );
      },
    );
  }

  void _showSelector({
    required RenderBox anchor,
    required List<String> labels,
    required String selected,
    required ValueChanged<int> onSelected,
  }) {
    if (labels.isEmpty) return;
    _removeSelector();
    final screen = MediaQuery.of(context).size;
    final anchorRect = globalBoxRect(anchor);
    final width = FgMenuSpec.widthFor(labels);
    final height = FgMenuSpec.heightFor(labels.length);
    final left = (anchorRect.center.dx - width / 2).clamp(
      8.0,
      (screen.width - width - 8).clamp(8.0, screen.width - 8.0),
    );
    final top = (anchorRect.top - height - FgSpacing.gap / 2).clamp(
      8.0,
      (screen.height - height - 8).clamp(8.0, screen.height - 8.0),
    );
    final entry = OverlayEntry(
      builder: (context) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (_) => _removeSelector(),
            ),
          ),
          Positioned(
            left: left,
            top: top,
            child: MenuPopAnimation(
              direction: MenuPopDirection.bottomUp,
              // 固定底色取玻璃采样大卡片背景后呈现的颜色，不实时采样，避免变暗。
              child: Container(
                decoration: BoxDecoration(
                  color: _selectorSurface,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SizedBox(
                  width: width,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: FgMenuSpec.verticalGap,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < labels.length; i++)
                          _MenuRow(
                            label: labels[i],
                            selected: labels[i] == selected,
                            onTap: () {
                              _removeSelector();
                              onSelected(i);
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    _selectorEntry = entry;
    Overlay.of(context, rootOverlay: true).insert(entry);
  }
}

/// 底部价签式圆角矩形：占位 1 格、本体 0.8 格、圆角 5，宽度按当前语言实测
/// 文本自适应，最长 [maxWidth]（大卡片宽度的 1/3）；超出省略，悬停可滚动。
class _Capsule extends StatefulWidget {
  const _Capsule({
    required this.label,
    required this.enabled,
    required this.maxWidth,
    this.muted = false,
    this.onTap,
  });

  final String label;
  final bool enabled;
  final double maxWidth;
  final bool muted;
  final ValueChanged<RenderBox>? onTap;

  /// 按实际渲染语言测量文本宽度；与 Text 内部 I18n.tr + FgText.spaced 一致。
  static double widthFor(String label) {
    final painter = TextPainter(
      text: TextSpan(
        text: FgText.spaced(I18n.tr(label)),
        style: FgText.regular(fontSize: FgType.small),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    // 左右各 0.5 间距（8px），与商店价签 StorePriceTag 完全一致。
    return painter.width + FgSpacing.gap;
  }

  @override
  State<_Capsule> createState() => _CapsuleState();
}

class _CapsuleState extends State<_Capsule> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled && widget.onTap != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: enabled ? (_) => setState(() => _hover = true) : null,
      onExit: enabled ? (_) => setState(() => _hover = false) : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? () {
                final render = context.findRenderObject();
                if (render is RenderBox) widget.onTap!(render);
              }
            : null,
        // 价签同款圆角矩形：固定半透明底色，不做实时背景采样。
        child: AnimatedContainer(
          duration: FgMotion.of(160),
          width: math.min(_Capsule.widthFor(widget.label), widget.maxWidth),
          height: FgGrid.cell * 0.8,
          decoration: BoxDecoration(
            color: _hover ? const Color(0x50FFFFFF) : Palette.chatWhiteGlass,
            borderRadius: BorderRadius.circular(FgRadius.small),
          ),
          alignment: Alignment.center,
          child: Padding(
            // 与商店价签同款左右留白：0.5 间距，不再用半格。
            padding: const EdgeInsets.symmetric(
              horizontal: FgSpacing.gap * 0.5,
            ),
            child: Text(
              widget.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: FgText.regular(
                fontSize: FgType.small,
                color: widget.muted ? Palette.muted : Palette.text,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 上拉选择框的一行：与项目其它下拉菜单同规格。
class _MenuRow extends StatefulWidget {
  const _MenuRow({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_MenuRow> createState() => _MenuRowState();
}

class _MenuRowState extends State<_MenuRow> {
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
        height: FgMenuSpec.itemHeight,
        padding: const EdgeInsets.symmetric(
          horizontal: FgMenuSpec.horizontalPad,
        ),
        color: widget.selected || _hover
            ? Palette.chatWhiteGlass
            : Colors.transparent,
        alignment: Alignment.centerLeft,
        child: Text(
          widget.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          marquee: false,
          style: FgText.regular(fontSize: FgType.small, color: Palette.text),
        ),
      ),
    ),
  );
}
