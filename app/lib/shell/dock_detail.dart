import 'dart:async';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../account/dock_collection_store.dart';
import '../activities/activity_cache.dart';
import '../activities/activity_catalog.dart';
import '../activities/map_store.dart';
import '../help/menu_animation.dart';
import '../i18n/i18n.dart';
import '../theme/fade_edge.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/scroll_behavior.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import '../theme/motion.dart';
import 'activity_dock.dart';
import 'app_toast.dart';
import 'dock_slot_ops.dart';
import 'fg_icons.dart';
import 'glass_button.dart';
import 'level_bar.dart';
import 'trophy_card.dart';

/// 与顶栏下拉菜单完全一致的玻璃参数：模糊/折射更强，菜单浮在内容之上。
const LiquidGlassSettings _menuGlass = LiquidGlassSettings(
  glassColor: Color(0x33FFFFFF),
  thickness: 16,
  blur: 6,
  refractiveIndex: 1.18,
  lightIntensity: 0.5,
  saturation: 1.3,
  glowIntensity: 0.4,
  rimLight: 0.3,
  rimShade: 0.1,
);

/// 库存详情区：底栏 9 格按合集自由分配。
/// 第 1 列合集列表（默认只读 + 自定义可排序/右键菜单），第 2 列 9 格槽位 + 活动全集。
/// 所有改动先进草稿，取消丢弃，保存一次性写库。
class DockDetail extends StatefulWidget {
  const DockDetail({super.key, required this.onClose});

  final VoidCallback onClose;

  @override
  State<DockDetail> createState() => _DockDetailState();
}

class _DockDetailState extends State<DockDetail> {
  int? _hoverRow;
  int? _editingIndex;
  OverlayEntry? _menuEntry;
  OverlayEntry? _colorEntry;
  final TextEditingController _rename = TextEditingController();
  final GlobalKey _renameFieldKey = GlobalKey();
  final GlobalKey _gridKey = GlobalKey();
  String _autoName = '';

  /// 两个卡片各自持有平滑滚动控制器：滚轮走补间，虚化按实际滚动位置计算。
  final FgScrollController _collectionScroll = FgScrollController();
  final FgScrollController _activityScroll = FgScrollController();

  /// 合集列表长按拖拽排序：源行下标与当前落点下标。落点随拖动实时更新，
  /// 其余行按预览位置让位，松手时统一在 onDragEnd 里真正重排。
  int? _dragIndex;
  int? _dragOver;

  // 拖放落地动画：logo 从鼠标松手的位置直接滑到目标格，不先弹回原处。
  // flight 使用独立 key，落地后换回常规 key，避免切换时二次位移。
  String? _flightId;
  Offset? _flightFrom;
  int _flightTarget = 0;
  bool _flightLanding = false;
  int _flightSeq = 0;

  @override
  void dispose() {
    _removeMenu();
    _rename.dispose();
    _collectionScroll.dispose();
    _activityScroll.dispose();
    super.dispose();
  }

  static const double _rowHeight = FgGrid.cell;
  static const double _halfCell = FgGrid.cell / 2;
  static const double _gap = FgSpacing.gap;

  List<DockCollection> get _items => DockCollectionStore.draft.value;

  int get _active => DockCollectionStore.activeIndex.value;

  bool get _defaultReadOnly => _active <= 0;

  void _changed() => DockCollectionStore.revision.value++;

  void _addCollection() {
    // 上限 30 个自定义合集：满额后 UI 不显示入口，逻辑层也再拦一次。
    if (_items.length >= DockCollectionLimit.max) return;
    final nextColor = DockCollectionStore
        .colorKeys[_items.length % DockCollectionStore.colorKeys.length];
    // 新合集从空开始：分割线上方 9 格全空，下方仍排列全部活动供拖入。
    final list = List<DockCollection>.from(_items);
    list.add(
      DockCollection(
        name: '${I18n.tr('新合集')} ${list.length + 1}',
        color: nextColor,
        activities: const <String>[],
      ),
    );
    DockCollectionStore.draft.value = list;
    DockCollectionStore.activeIndex.value = list.length;
    // 新建即进入输入模式；留空时回车/点外部才采用自动名。
    // _editingIndex 用 0-based 行号：新合集在 list 的最后一行 list.length-1。
    _autoName = '${I18n.tr('新合集')} ${list.length}';
    _rename.text = '';
    _editingIndex = list.length - 1;
    _changed();
  }

  /// 点击输入区外任意空白处结束命名；点在输入框内不处理。
  void _finishNameOnOutsideTap(PointerDownEvent event) {
    final editing = _editingIndex;
    if (editing == null) return;
    final box =
        _renameFieldKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null) {
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (rect.contains(event.position)) return;
    }
    _setName(editing, _rename.text);
  }

  void _setName(int index, String value) {
    final list = List<DockCollection>.from(_items);
    final name = value.trim();
    if (name.isNotEmpty) list[index] = list[index].copyWith(name: name);
    DockCollectionStore.draft.value = list;
    _editingIndex = null;
    _changed();
  }

  void _setColor(int index, String color) {
    final list = List<DockCollection>.from(_items);
    list[index] = list[index].copyWith(color: color);
    DockCollectionStore.draft.value = list;
    _changed();
  }

  void _delete(int index) {
    final list = List<DockCollection>.from(_items)..removeAt(index);
    DockCollectionStore.draft.value = list;
    if (DockCollectionStore.activeIndex.value > list.length) {
      DockCollectionStore.activeIndex.value = list.length;
    }
    _changed();
  }

  void _reorder(int from, int to) {
    if (from == to || from < 0 || from >= _items.length) return;
    final list = List<DockCollection>.from(_items);
    final moved = list.removeAt(from);
    list.insert(to.clamp(0, list.length), moved);
    DockCollectionStore.draft.value = list;
    // 选中项跟随移动，避免合集内容在眼前换掉。
    if (_active == from + 1) {
      DockCollectionStore.activeIndex.value = to + 1;
    } else if (_active > from + 1 && _active <= to + 1) {
      DockCollectionStore.activeIndex.value = _active - 1;
    } else if (_active >= to + 1 && _active < from + 1) {
      DockCollectionStore.activeIndex.value = _active + 1;
    }
    _changed();
  }

  /// 长按拖拽预览：第 k 行此刻应显示的槽位。
  /// 与 _reorder 的「先摘出再插入」完全一致，让其余行实时让位。
  int _previewSlot(int k) {
    final from = _dragIndex;
    final to = _dragOver ?? from;
    if (from == null || to == null || from == to) return k;
    if (k == from) return to;
    if (from < to && k > from && k <= to) return k - 1;
    if (from > to && k >= to && k < from) return k + 1;
    return k;
  }

  /// 拖动的 feedback = 整行（含名字与颜色点），粉色高亮，
  /// 不另建圆角矩形 tag。
  Widget _dragRowFeedback(int index) {
    final item = _items[index];
    return SizedBox(
      width: TrophyCard.width,
      height: _rowHeight,
      child: Material(
        color: const Color(0x00000000),
        child: Container(
          height: _rowHeight,
          padding: const EdgeInsets.symmetric(horizontal: _gap),
          color: Palette.chatPinkGlass,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  item.name,
                  // 用户已建好的自定义合集名保持原样，禁止 i18n 改写。
                  translate: false,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: FgText.regular(
                    fontSize: FgType.small,
                    color: Palette.text,
                  ),
                ),
              ),
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: Color(DockCollectionStore.colorValue(item.color)),
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 详情页第二列的完整展示顺序：前 9 位是合集槽位（可含空串占位），
  /// 其余为规则外的活动，统一按新→旧排列。
  /// 默认合集只读且规则固定，槽位按新→旧展示；自定义合集保留存储顺序，
  /// 使网格前 9 格与库存页底栏卡片顺序一致。
  /// 自定义合集下方全集只显示账号已拥有的活动；未拥有的一律不显示，
  /// 但仍可把已拥有、未入合集的活动拖进槽位。默认合集照常显示全部。
  List<String> _gridOrder() {
    final slots = DockCollectionStore.currentSlots;
    final inSlots = slots.where((id) => id.isNotEmpty).toSet();
    final head = _defaultReadOnly ? slots.reversed.toList() : slots;
    final owned = MapStore.ownedActivityIds;
    final rest = DockCollectionStore.allActivities.value.reversed
        .where((id) => !inSlots.contains(id))
        .where((id) => _defaultReadOnly || owned.isEmpty || owned.contains(id))
        .toList();
    return <String>[...head, ...rest];
  }

  /// 用户一开始拖动 logo / 点击格子就结束合集命名，编辑态不再滞留。
  void _finishNaming() {
    final editing = _editingIndex;
    if (editing == null) return;
    _setName(editing, _rename.text);
  }

  /// 把 9 个固定槽位写回当前自定义合集。空串=空槽，槽位不参与插入顺移。
  void _applySlots(List<String> slots) {
    _finishNaming();
    if (_defaultReadOnly || _active < 1 || _active > _items.length) return;
    final fixed = <String>[
      for (var i = 0; i < 9; i++) i < slots.length ? slots[i] : '',
    ];
    final list = List<DockCollection>.from(_items);
    list[_active - 1] = list[_active - 1].copyWith(activities: fixed);
    DockCollectionStore.draft.value = list;
    _changed();
  }

  /// 写回槽位后启动落地动画。目标格取活动在新顺序里的真实位置，避免
  /// 插入/后移后动画停在旧格位、消失时跳一下。
  void _applyMove(List<String> slots, String id, Offset? dropOffset) {
    _applySlots(slots);
    if (dropOffset == null) return;
    final finalIndex = _gridOrder().indexOf(id);
    if (finalIndex < 0) return;
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    // Flutter 的 DragTargetDetails.offset == avatar._lastOffset ==
    // 全局鼠标位置 - dragStartPoint，正好是 feedback 左上角在屏幕上的坐标。
    // 转成网格局部坐标即为松手瞬间 logo 的实际位置，无需再减任何偏移。
    final local = box.globalToLocal(dropOffset);
    _flightSeq++;
    _flightId = id;
    _flightTarget = finalIndex;
    _flightFrom = local;
    _flightLanding = false;
    // 下一帧再改成目标坐标，AnimatedPositioned 才会从松手处开始插值。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _flightId != id) return;
      setState(() => _flightLanding = true);
      Future<void>.delayed(const Duration(milliseconds: 300), () {
        if (!mounted || _flightId != id) return;
        setState(() {
          _flightId = null;
          _flightFrom = null;
          _flightLanding = false;
        });
      });
    });
  }

  /// 落在某个 logo 上：前 9 格内两 logo 交换；目标是空槽则直接占据；
  /// 落在下方非槽位区域则放回全集。
  void _swapOrReturn(String id, int target, Offset dropOffset) {
    final slots = DockCollectionStore.currentSlots;
    _applyMove(
      target < 9 ? dockSwapSlots(slots, id, target) : dockRemoveSlot(slots, id),
      id,
      dropOffset,
    );
  }

  /// 落在格子前面的空距：插入到该格，其后的 logo 后移到第一个空槽为止；
  /// 没有空槽则末位被挤出。
  void _insertOrReturn(String id, int target, Offset dropOffset) {
    _applyMove(
      dockInsertSlots(DockCollectionStore.currentSlots, id, target),
      id,
      dropOffset,
    );
  }

  /// 落在下方非槽位的空距：放回全集（清掉来源槽位）。
  void _returnToPool(String id, Offset dropOffset) {
    _applyMove(
      dockRemoveSlot(DockCollectionStore.currentSlots, id),
      id,
      dropOffset,
    );
  }

  /// 点有 logo 的格子 -> 清空该槽。空格点击不做任何事（无移除空格设定）。
  void _tapSlot(int index) {
    if (_defaultReadOnly) return;
    final slots = List<String>.from(DockCollectionStore.currentSlots);
    while (slots.length < 9) slots.add('');
    if (index < 0 || index >= 9 || slots[index].isEmpty) return;
    slots[index] = '';
    _applySlots(slots);
  }

  void _save() {
    // saveEdit 会同步完成本地提交（saved=draft、editing=false），之后才 await RPC。
    // 必须先启动保存：onClose 现在统一走 _closeDockDetail，里面会 cancelEdit 丢弃草稿，
    // 如果先关详情再保存，新合集会在写库前就被回滚掉。
    final savedCount = DockCollectionStore.draft.value.length;
    unawaited(
      DockCollectionStore.saveEdit().then((ok) {
        if (ok) {
          AppToasts.show('合集已保存', '$savedCount个合集已更新');
        } else {
          AppToasts.showError('合集保存失败', '请检查你的网络连接');
        }
      }),
    );
    // 立即收起详情回库存页；网络写入仍在后台进行。
    widget.onClose();
  }

  // ---- 右键菜单 ----

  void _removeMenu() {
    _colorEntry?.remove();
    _colorEntry = null;
    _menuEntry?.remove();
    _menuEntry = null;
  }

  void _showMenu(int index, Offset position) {
    _removeMenu();
    final screen = MediaQuery.of(context).size;
    const labels = <String>['重命名', '颜色', '删除'];
    // 「颜色」带下一级，预留与地图列表同款箭头 + 半个间距的宽度。
    final width = FgMenuSpec.widthFor(
      labels,
      trailingWidth: FgGrid.cell * 0.5 + FgSpacing.gap / 2,
    );
    final height = FgMenuSpec.heightFor(labels.length);
    final left =
        (position.dx + width > screen.width - 8
                ? screen.width - width - 8
                : position.dx)
            .clamp(8.0, screen.width - width - 8.0);
    final top =
        (position.dy + height > screen.height - 8
                ? screen.height - height - 8
                : position.dy)
            .clamp(8.0, screen.height - height - 8.0);

    final entry = OverlayEntry(
      builder: (context) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (_) => _removeMenu(),
            ),
          ),
          Positioned(
            left: left,
            top: top,
            child: MenuPopAnimation(
              direction: MenuPopDirection.topDown,
              child: _buildMenu(index, width, Offset(left, top)),
            ),
          ),
        ],
      ),
    );
    _menuEntry = entry;
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  Widget _buildMenu(int index, double width, Offset origin) {
    // 与顶栏下拉菜单一致：standard 玻璃 + 上下 0.5 格内边距 + 整行 hover。
    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      settings: _menuGlass,
      shape: const LiquidRoundedSuperellipse(borderRadius: 12),
      child: SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: FgMenuSpec.verticalGap),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _MenuRow(
                label: '重命名',
                onTap: () {
                  _removeMenu();
                  setState(() {
                    _editingIndex = index;
                    _autoName = _items[index].name;
                    _rename.text = _items[index].name;
                  });
                },
              ),
              _MenuRow(
                label: '颜色',
                hasSubmenu: true,
                onTap: () => _showColorMenu(index, origin, width),
              ),
              _MenuRow(
                label: '删除',
                onTap: () {
                  _removeMenu();
                  _delete(index);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showColorMenu(int index, Offset parentOrigin, double parentWidth) {
    _colorEntry?.remove();
    final screen = MediaQuery.of(context).size;
    // 各级菜单之间固定间隔 0.2 格。
    const levelGap = FgGrid.cell * 0.2;
    final labels = DockCollectionStore.colorLabels;
    const dot = 10.0;
    final width = FgMenuSpec.widthFor(
      labels,
      trailingWidth: dot + FgMenuSpec.horizontalPad,
    );
    final height = FgMenuSpec.heightFor(labels.length);
    final anchorX = parentOrigin.dx + parentWidth + levelGap;
    final direction = submenuDirection(
      anchorX: anchorX,
      menuWidth: width,
      screenWidth: screen.width,
    );
    var left = direction == MenuPopDirection.leftToRight
        ? anchorX
        : parentOrigin.dx - width - levelGap;
    var top = parentOrigin.dy + FgMenuSpec.verticalGap + FgMenuSpec.itemHeight;
    left = left.clamp(8.0, screen.width - width - 8.0);
    top = top.clamp(8.0, screen.height - height - 8.0);

    final entry = OverlayEntry(
      builder: (context) => Positioned(
        left: left,
        top: top,
        child: MenuPopAnimation(
          direction: direction,
          child: GlassContainer(
            useOwnLayer: true,
            quality: GlassQuality.standard,
            settings: _menuGlass,
            shape: const LiquidRoundedSuperellipse(borderRadius: 12),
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
                        trailingDot: Color(
                          DockCollectionStore.colorValue(
                            DockCollectionStore.colorKeys[i],
                          ),
                        ),
                        onTap: () {
                          _removeMenu();
                          _setColor(index, DockCollectionStore.colorKeys[i]);
                        },
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    _colorEntry = entry;
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  // ---- 构建 ----

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: DockCollectionStore.revision,
      builder: (context, _, __) {
        final active = DockCollectionStore.activeIndex.value;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: TrophyCard.width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _bigCard(
                      child: Padding(
                        // 左右不设内边距：整行 hover/选中底色贴到卡片边缘。
                        padding: const EdgeInsets.symmetric(vertical: _gap),
                        child: _buildCollectionList(),
                      ),
                    ),
                  ),
                  // 按钮移出大卡片：上 1 间距、左右/下无间距、按钮之间 1 间距。
                  const SizedBox(height: _gap),
                  _buildButtons(),
                ],
              ),
            ),
            const SizedBox(width: _gap),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) => _bigCard(
                  // 左边距移入网格内部（见 _buildActivityArea 的 leftInset），
                  // 这样第 1 列的插入提示线能落在真实间距里而不被父级裁剪。
                  child: Padding(
                    padding: const EdgeInsets.only(
                      top: _gap,
                      right: _gap,
                      bottom: _gap,
                    ),
                    child: _buildActivityArea(
                      constraints.maxWidth - _gap,
                      active,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// 详情区统一的大卡片，与库存左列卡片同一套玻璃参数/圆角。
  Widget _bigCard({required Widget child}) {
    return AdaptiveGlass(
      isInteractive: false,
      quality: GlassQuality.minimal,
      settings: kSurfaceGlassSettings,
      shape: LiquidRoundedRectangle(borderRadius: TrophyCard.radius),
      child: child,
    );
  }

  Widget _buildCollectionList() {
    // 满 30 个自定义合集后不再占位「添加新合集...」行。
    final canAdd = _items.length < DockCollectionLimit.max;
    final rowCount = _items.length + (canAdd ? 2 : 1);
    final customTop = _rowHeight + _halfCell;
    return Listener(
      // 点输入区外任意空白处结束命名；Listener 不与子级抢点击。
      behavior: HitTestBehavior.translucent,
      onPointerDown: _finishNameOnOutsideTap,
      // 平滑滚轮 + 规则虚化（上下有隐藏内容才渐隐），与全局滚动一致。
      child: FgScrollFade(
        controller: _collectionScroll,
        builder: (controller) => SingleChildScrollView(
          controller: controller,
          physics: const FgScrollPhysics(),
          child: SizedBox(
            height: rowCount * _rowHeight + _halfCell,
            child: Stack(
              children: [
                // 默认行也必须撑满整行：hover/选中的玻璃底色覆盖整行而非内容宽。
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: _rowHeight,
                  child: _collectionRow(
                    index: -1,
                    label: '默认',
                    color: Palette.accent.toARGB32(),
                    selected: _active == 0,
                  ),
                ),
                // 默认与自定义合集之间：0.5 格高的间距，中间一条分割线。
                Positioned(
                  left: 0,
                  right: 0,
                  top: _rowHeight,
                  height: _halfCell,
                  child: Padding(
                    // 分割线左右各留 1 间距。
                    padding: const EdgeInsets.symmetric(horizontal: _gap),
                    child: Center(
                      child: Divider(
                        height: 1,
                        thickness: 1,
                        color: Palette.text.withValues(alpha: 0.22),
                      ),
                    ),
                  ),
                ),
                for (var i = 0; i < _items.length; i++)
                  AnimatedPositioned(
                    key: ValueKey('collection-${_items[i].id ?? 'new-$i'}'),
                    // 拖动时让位要跟手，缩短到 150ms；松手后恢复常规时长。
                    duration: FgMotion.of(_dragIndex != null ? 150 : 280),
                    curve: Curves.easeOutCubic,
                    left: 0,
                    right: 0,
                    top: customTop + _previewSlot(i) * _rowHeight,
                    height: _rowHeight,
                    child: LongPressDraggable<int>(
                      data: i,
                      // 长按满 1 秒才进入拖动；整行粉色 feedback 跟手移动，
                      // 原位置留空让其它行让位，不再叠加一层粉色占位行。
                      delay: const Duration(seconds: 1),
                      hapticFeedbackOnStart: true,
                      maxSimultaneousDrags: 1,
                      feedback: _dragRowFeedback(i),
                      childWhenDragging: const SizedBox.shrink(),
                      onDragStarted: () => setState(() {
                        _dragIndex = i;
                        _dragOver = i;
                      }),
                      onDragEnd: (_) {
                        final from = _dragIndex;
                        final to = _dragOver;
                        setState(() {
                          _dragIndex = null;
                          _dragOver = null;
                        });
                        if (from != null && to != null && from != to) {
                          _reorder(from, to);
                        }
                      },
                      child: DragTarget<int>(
                        onWillAcceptWithDetails: (details) {
                          if (_dragIndex == null || _dragIndex == i)
                            return false;
                          // 用「当前视觉槽位」而非行的原始下标作落点：拖动中其它行
                          // 已按预览让位，悬停在原位置上下两行之间时必须能把它选回来。
                          final slot = _previewSlot(i);
                          if (_dragOver != slot)
                            setState(() => _dragOver = slot);
                          return true;
                        },
                        builder: (context, candidate, rejected) =>
                            _collectionRow(
                              index: i,
                              label: _items[i].name,
                              // 已建好的自定义合集名不再翻译，显示用户输入原文。
                              translate: false,
                              color: DockCollectionStore.colorValue(
                                _items[i].color,
                              ),
                              selected: _active == i + 1,
                              editing: _editingIndex == i,
                              // 拖动期间落点由跟手的粉色整行标示，不再叠加候选底色。
                              dragging:
                                  candidate.isNotEmpty && _dragIndex == null,
                            ),
                      ),
                    ),
                  ),
                if (canAdd)
                  AnimatedPositioned(
                    key: const ValueKey('collection-add'),
                    duration: FgMotion.of(280),
                    curve: Curves.easeOutCubic,
                    left: 0,
                    right: 0,
                    top: customTop + _items.length * _rowHeight,
                    height: _rowHeight,
                    // 最后一个合集与「添加新合集...」之间没有合集行，这里补一个
                    // 落点：拖到这里视为插到最后一个合集位（紧贴添加行上方）。
                    child: DragTarget<int>(
                      onWillAcceptWithDetails: (details) {
                        if (_dragIndex == null || _items.isEmpty) return false;
                        final last = _items.length - 1;
                        if (_dragOver != last) setState(() => _dragOver = last);
                        return true;
                      },
                      builder: (context, candidate, rejected) => _addRow(),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _collectionRow({
    required int index,
    required String label,
    required int color,
    required bool selected,
    bool editing = false,
    bool dragging = false,
    bool translate = true,
  }) {
    final hover = _hoverRow == index;
    return MouseRegion(
      onEnter: (_) => setState(() => _hoverRow = index),
      onExit: (_) => setState(() => _hoverRow = null),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: editing
            ? null
            : () {
                DockCollectionStore.activeIndex.value = index + 1;
                _changed();
              },
        onSecondaryTapDown: index < 0
            ? null
            : (details) => _showMenu(index, details.globalPosition),
        child: AnimatedContainer(
          duration: FgMotion.of(160),
          curve: Curves.easeOutCubic,
          color: dragging || selected || hover
              ? Palette.chatWhiteGlass
              : const Color(0x00000000),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: _gap),
            child: Row(
              children: [
                Expanded(
                  child: editing
                      ? TextField(
                          key: _renameFieldKey,
                          controller: _rename,
                          autofocus: true,
                          maxLines: 1,
                          style: FgText.regular(
                            fontSize: FgType.small,
                            color: Palette.text,
                          ),
                          // 右键不弹 Material 的粘贴/剪贴黑色菜单。
                          contextMenuBuilder: (context, state) =>
                              const SizedBox.shrink(),
                          decoration: InputDecoration(
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding: EdgeInsets.zero,
                            hintText: I18n.tr(_autoName),
                            hintStyle: FgText.regular(
                              fontSize: FgType.small,
                              color: Palette.muted,
                            ),
                          ),
                          onSubmitted: (value) => _setName(index, value),
                        )
                      : Text(
                          label,
                          translate: translate,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: FgText.regular(
                            fontSize: FgType.small,
                            color: Palette.text,
                          ),
                        ),
                ),
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: Color(color),
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _addRow() {
    final hover = _hoverRow == -2;
    return MouseRegion(
      onEnter: (_) => setState(() => _hoverRow = -2),
      onExit: (_) => setState(() => _hoverRow = null),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _addCollection,
        child: AnimatedContainer(
          duration: FgMotion.of(160),
          color: hover ? Palette.chatWhiteGlass : const Color(0x00000000),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: _gap),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '添加新合集...',
                style: FgText.regular(
                  fontSize: FgType.small,
                  color: Palette.muted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 左下角只保留一个「保存并返回」：不保存则返回时点顶栏库存胶囊。
  Widget _buildButtons() {
    return FgPinkCapsuleFeedback(
      enabled: true,
      onPressed: _save,
      builder: (hovered, _) => _button(
        label: '保存并返回',
        color: Colors.white,
        opaquePink: true,
        hover: hovered,
      ),
    );
  }

  Widget _button({
    required String label,
    LiquidGlassSettings? settings,
    required Color color,
    bool opaquePink = false,
    bool hover = false,
  }) {
    final shape = LiquidRoundedSuperellipse(borderRadius: FgGrid.cell * 0.75);
    final content = SizedBox(
      height: FgGrid.cell * 1.5,
      child: Center(
        child: Text(
          label,
          marquee: false,
          textAlign: TextAlign.center,
          style: FgText.regular(fontSize: FgType.medium, color: color),
        ),
      ),
    );
    final body = opaquePink
        ? DecoratedBox(
            decoration: BoxDecoration(
              // hover 只在实心粉底上提亮，不叠加半透明层，避免玻璃发灰。
              color: hover
                  ? (Color.lerp(Palette.accent, Colors.white, 0.16) ??
                        Palette.accent)
                  : Palette.accent,
              borderRadius: BorderRadius.circular(FgGrid.cell * 0.75),
            ),
            child: content,
          )
        : AdaptiveGlass(
            isInteractive: true,
            quality: GlassQuality.minimal,
            settings: settings ?? kSurfaceGlassSettings,
            shape: shape,
            child: content,
          );
    return body;
  }

  /// 第二列：一张统一网格，前 9 格是有圆角卡片底的合集槽位，其余只有 logo。
  /// 卡片底固定不动；logo 以 id 为稳定 key，拖动插入后由 AnimatedPositioned
  /// 平滑滑到新格位，实现插入排序动画而不会带动卡片底。
  Widget _buildActivityArea(double width, int active) {
    // 在网格内部预留左侧 1 间距：卡片整体右移，第 1 列的插入提示线
    // 就能落在这段间距正中，既可见也可命中，且不被父级裁剪。
    const leftInset = _gap;
    final gridWidth = width - leftInset;
    final slot = ActivityDock.cardWidth + _gap;
    final columns = ((gridWidth + _gap) / slot).floor().clamp(1, 12);
    final rowH = ActivityDock.cardHeight + _gap;
    final order = _gridOrder();
    final rows = (order.length / columns).ceil();
    // 自定义合集里未拥有的活动一律不显示：槽位按空槽呈现，logo 不渲染。
    // 槽位索引保持不变，拖拽写回仍对应原格位。默认合集照常全部显示。
    final owned = MapStore.ownedActivityIds;
    bool visibleId(String id) =>
        _defaultReadOnly || owned.isEmpty || owned.contains(id);
    // 已放进其它自定义合集、但不在当前合集里的 logo 显示为半透明，
    // 让用户一眼分辨哪些活动已被别的合集占用。默认合集（active=0）
    // 展示的是全部活动，不套用跨合集占用态。
    final elsewhereIds = <String>{};
    if (!_defaultReadOnly) {
      final currentIds = DockCollectionStore.currentSlots.toSet();
      for (var i = 0; i < _items.length; i++) {
        if (i + 1 == active) continue;
        for (final id in _items[i].activities) {
          if (id.isNotEmpty && !currentIds.contains(id)) elsewhereIds.add(id);
        }
      }
    }

    // 平滑滚轮 + 规则虚化，与第一列卡片同一套全局滚动规则。
    return FgScrollFade(
      controller: _activityScroll,
      builder: (controller) => SingleChildScrollView(
        controller: controller,
        physics: const FgScrollPhysics(),
        child: SizedBox(
          height: rows * rowH + _gap,
          child: Stack(
            key: _gridKey,
            children: [
              // 前 9 格卡片底：位置恒定，与 logo 分离。
              for (var i = 0; i < 9 && i < order.length; i++)
                Positioned(
                  left: leftInset + (i % columns) * slot,
                  top: (i ~/ columns) * rowH,
                  width: ActivityDock.cardWidth,
                  height: ActivityDock.cardHeight,
                  child: _slotCard(
                    index: i,
                    empty: order[i].isEmpty || !visibleId(order[i]),
                  ),
                ),
              // logo：拖动即可重排，顺序变化走 280ms 平滑插入动画。
              // 落地中的 logo 单独渲染，避免它先回到原位再滑过去。
              for (var i = 0; i < order.length; i++)
                if (order[i].isNotEmpty &&
                    order[i] != _flightId &&
                    visibleId(order[i]))
                  AnimatedPositioned(
                    key: ValueKey('detail-logo-${order[i]}'),
                    duration: FgMotion.of(280),
                    curve: Curves.easeOutCubic,
                    left: leftInset + (i % columns) * slot,
                    top: (i ~/ columns) * rowH,
                    width: ActivityDock.cardWidth,
                    height: ActivityDock.cardHeight,
                    child: _logoCell(
                      id: order[i],
                      index: i,
                      dimmed: elsewhereIds.contains(order[i]),
                    ),
                  ),
              if (_flightId != null && _flightFrom != null)
                AnimatedPositioned(
                  key: ValueKey('detail-flight-$_flightSeq-$_flightId'),
                  duration: FgMotion.of(280),
                  curve: Curves.easeOutCubic,
                  left: _flightLanding
                      ? leftInset + (_flightTarget % columns) * slot
                      : _flightFrom!.dx,
                  top: _flightLanding
                      ? (_flightTarget ~/ columns) * rowH
                      : _flightFrom!.dy,
                  width: ActivityDock.cardWidth,
                  height: ActivityDock.cardHeight,
                  child: IgnorePointer(
                    child: _logoImage(
                      _flightId!,
                      dimmed: elsewhereIds.contains(_flightId!),
                    ),
                  ),
                ),
              // 落在 logo 本体：前 9 格两 logo 交换，下方非槽位放回全集。
              for (var i = 0; i < order.length; i++)
                Positioned(
                  left: leftInset + (i % columns) * slot,
                  top: (i ~/ columns) * rowH,
                  width: ActivityDock.cardWidth,
                  height: ActivityDock.cardHeight,
                  child: DragTarget<String>(
                    onWillAcceptWithDetails: (details) =>
                        !_defaultReadOnly &&
                        details.data.isNotEmpty &&
                        details.data != order[i],
                    onAcceptWithDetails: (details) =>
                        _swapOrReturn(details.data, i, details.offset),
                    builder: (context, candidate, rejected) =>
                        const SizedBox.expand(),
                  ),
                ),
              // 落在格子前面的空距：前 9 格插入（竖线提示），后面非槽位放回全集。
              // 网格内预留了左侧 1 间距（leftInset），第 1 列的提示线正好落在这段
              // 间距正中；其余列在上一格与本格之间的间距正中。竖线取好友卡提示条
              // 旋转 90° 的尺寸。
              for (var i = 0; i < order.length; i++)
                Positioned(
                  left: leftInset + (i % columns) * slot - _gap,
                  top: (i ~/ columns) * rowH,
                  width: _gap,
                  height: ActivityDock.cardHeight,
                  child: DragTarget<String>(
                    onWillAcceptWithDetails: (details) =>
                        !_defaultReadOnly && details.data.isNotEmpty,
                    onAcceptWithDetails: (details) => i < 9
                        ? _insertOrReturn(details.data, i, details.offset)
                        : _returnToPool(details.data, details.offset),
                    builder: (context, candidate, rejected) => Center(
                      child: AnimatedContainer(
                        duration: FgMotion.of(150),
                        curve: Curves.easeOutCubic,
                        width: FriendCard.hintHeight,
                        height: FriendCard.hintWidth,
                        decoration: BoxDecoration(
                          color: i < 9 && candidate.isNotEmpty
                              ? Palette.accent
                              : const Color(0x00000000),
                          borderRadius: BorderRadius.circular(
                            FriendCard.hintHeight / 2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 槽位卡片底：纯背景，不承载点击（空格不再可点掉）。
  Widget _slotCard({required int index, required bool empty}) {
    return Container(
      width: ActivityDock.cardWidth,
      height: ActivityDock.cardHeight,
      child: AdaptiveGlass(
        isInteractive: false,
        quality: GlassQuality.minimal,
        settings: kSurfaceGlassSettings,
        shape: LiquidRoundedSuperellipse(borderRadius: 12),
        child: const SizedBox.shrink(),
      ),
    );
  }

  Widget _logoImage(String id, {bool dimmed = false}) {
    return Opacity(
      // 被其它合集占用的 logo 半透明；不覆盖整块背景，不走全局透明度层。
      opacity: dimmed ? 0.4 : 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Image(
          image: ActivityCache.provider(ActivityCatalog.logo(id)),
          fit: BoxFit.contain,
          errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
        ),
      ),
    );
  }

  Widget _logoCell({
    required String id,
    required int index,
    bool dimmed = false,
  }) {
    final child = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: index < 9 && !_defaultReadOnly ? () => _tapSlot(index) : null,
      child: _logoImage(id, dimmed: dimmed),
    );
    if (_defaultReadOnly) return child;
    // 直接拖 logo，不用长按；反馈里只有 logo，没有卡片背景。
    return Draggable<String>(
      data: id,
      feedback: Material(
        color: const Color(0x00000000),
        child: SizedBox(
          width: ActivityDock.cardWidth,
          height: ActivityDock.cardHeight,
          child: _logoImage(id),
        ),
      ),
      childWhenDragging: const SizedBox.shrink(),
      child: child,
    );
  }
}

/// 右键菜单项：hover 时整行淡白玻璃底、文字保持白色（不变粉）。
class _MenuRow extends StatefulWidget {
  const _MenuRow({
    required this.label,
    required this.onTap,
    this.hasSubmenu = false,
    this.trailingDot,
  });

  final String label;
  final VoidCallback onTap;

  /// 有下一级菜单时右对齐一个 chevron_right 图标（形状为「>」）。
  final bool hasSubmenu;

  /// 颜色菜单用的右对齐彩色圆点。
  final Color? trailingDot;

  @override
  State<_MenuRow> createState() => _MenuRowState();
}

class _MenuRowState extends State<_MenuRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Container(
          height: FgMenuSpec.itemHeight,
          padding: const EdgeInsets.symmetric(
            horizontal: FgMenuSpec.horizontalPad,
          ),
          color: _hover ? Palette.chatWhiteGlass : null,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.label,
                  style: FgText.regular(
                    fontSize: FgType.small,
                    height: 1.0,
                    color: Palette.text,
                  ),
                ),
              ),
              if (widget.trailingDot != null)
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: widget.trailingDot,
                    shape: BoxShape.circle,
                  ),
                ),
              // 与地图列表展开箭头完全同款（同色、同尺寸、同间距）。
              if (widget.hasSubmenu) ...[
                const SizedBox(width: FgSpacing.gap / 2),
                // 地图的 chevron 尖角朝上，菜单下级标记顺时针转 90° 朝右。
                const FgChevronIcon(quarterTurns: 1),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
