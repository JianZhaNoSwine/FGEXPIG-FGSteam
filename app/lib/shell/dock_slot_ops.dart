/// 底栏合集 9 格槽位的纯数据操作。无 Flutter 依赖，便于独立验证。
const int kDockSlotCount = 9;

List<String> _fixed(List<String> slots) => <String>[
  for (var i = 0; i < kDockSlotCount; i++) i < slots.length ? slots[i] : '',
];

/// 拖到另一个 logo 上：前 9 格内两 logo 交换；目标为空则直接占据；
/// 来源在下方全集时占据目标槽，被顶掉的活动自然回到全集。
List<String> dockSwapSlots(List<String> slots, String id, int target) {
  final result = _fixed(slots);
  if (target < 0 || target >= kDockSlotCount) return result;
  final from = result.indexOf(id);
  if (from < 0) {
    result[target] = id;
    return result;
  }
  if (from == target) return result;
  final displaced = result[target];
  result[target] = id;
  result[from] = displaced;
  return result;
}

/// 拖到格子前面的空距：插入到 [target]，其后的 logo 依次后移到第一个空槽
/// 为止；若 [target] 之后没有空槽，则整段后移一位、末位被挤出。
/// 来源在下方全集时不会留下空位。
List<String> dockInsertSlots(List<String> slots, String id, int target) {
  final result = _fixed(slots);
  if (target < 0 || target >= kDockSlotCount) return result;
  final from = result.indexOf(id);
  if (from >= 0) result[from] = '';
  var firstEmpty = kDockSlotCount;
  for (var k = target; k < kDockSlotCount; k++) {
    if (result[k].isEmpty) {
      firstEmpty = k;
      break;
    }
  }
  final last = firstEmpty < kDockSlotCount ? firstEmpty : kDockSlotCount - 1;
  for (var k = last; k > target; k--) {
    result[k] = result[k - 1];
  }
  result[target] = id;
  return result;
}

/// 放回下方全集：只清掉来源槽位。
List<String> dockRemoveSlot(List<String> slots, String id) {
  final result = _fixed(slots);
  final from = result.indexOf(id);
  if (from >= 0) result[from] = '';
  return result;
}
