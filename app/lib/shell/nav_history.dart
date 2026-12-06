import 'package:flutter/foundation.dart';

import 'app_page.dart';

/// 商店当前子页状态：主/子页签、搜索态、商品详情 id。
@immutable
class StoreNav {
  const StoreNav({
    this.section = '商店首页',
    this.searchOpen = false,
    this.detailId,
  });

  final String section;
  final bool searchOpen;
  final String? detailId;

  @override
  bool operator ==(Object other) =>
      other is StoreNav &&
      other.section == section &&
      other.searchOpen == searchOpen &&
      other.detailId == detailId;

  @override
  int get hashCode => Object.hash(section, searchOpen, detailId);
}

/// 社区当前子页状态。
@immutable
class CommunityNav {
  const CommunityNav({this.section = '社区首页'});

  final String section;

  @override
  bool operator ==(Object other) =>
      other is CommunityNav && other.section == section;

  @override
  int get hashCode => section.hashCode;
}

/// 插件当前状态：网页是否打开、打开的插件 code。
@immutable
class PluginNav {
  const PluginNav({
    this.tab = '插件首页',
    this.detailOpen = false,
    this.code,
  });

  final String tab;
  final bool detailOpen;
  final String? code;

  @override
  bool operator ==(Object other) =>
      other is PluginNav &&
      other.tab == tab &&
      other.detailOpen == detailOpen &&
      other.code == code;

  @override
  int get hashCode => Object.hash(tab, detailOpen, code);
}

/// 库存当前状态：详情区是否展开。
@immutable
class LibraryNav {
  const LibraryNav({this.detailOpen = false});

  final bool detailOpen;

  @override
  bool operator ==(Object other) =>
      other is LibraryNav && other.detailOpen == detailOpen;

  @override
  int get hashCode => detailOpen.hashCode;
}

/// 一次完整导航状态。浏览器式历史栈以此为单位逐步回退。
@immutable
class NavSnapshot {
  const NavSnapshot({
    required this.page,
    this.store = const StoreNav(),
    this.community = const CommunityNav(),
    this.plugin = const PluginNav(),
    this.library = const LibraryNav(),
  });

  final AppPage page;
  final StoreNav store;
  final CommunityNav community;
  final PluginNav plugin;
  final LibraryNav library;

  @override
  bool operator ==(Object other) =>
      other is NavSnapshot &&
      other.page == page &&
      other.store == store &&
      other.community == community &&
      other.plugin == plugin &&
      other.library == library;

  @override
  int get hashCode =>
      Object.hash(page, store, community, plugin, library);
}

/// 全局导航服务：AppShell 注册真实实现，各卡片只依赖这里的静态入口，
/// 避免卡片与外壳互相 import 形成循环依赖。
abstract final class NavHistory {
  /// 捕获当前完整导航状态。
  static NavSnapshot Function()? capture;

  /// 恢复到指定快照。
  static void Function(NavSnapshot)? restore;

  /// 记录一次导航（把导航前状态压栈）。
  static VoidCallback? record;

  /// 浏览器式返回（弹栈并恢复）。
  static VoidCallback? back;

  /// 商品详情页左上角返回：回到进入详情前的商店页，并丢弃详情之后产生的
  /// 所有历史记录（含其它主页面），使下一次全局返回回到该商店页的上一步。
  static bool Function()? backFromStoreDetail;

  static NavSnapshot? captureNow() => capture?.call();
  static void restoreTo(NavSnapshot snapshot) => restore?.call(snapshot);
  static void recordStep() => record?.call();
  static void goBack() => back?.call();

  /// 返回 true 表示外壳已处理；false 时调用方应退回本地关闭详情。
  static bool leaveStoreDetail() => backFromStoreDetail?.call() ?? false;
}
