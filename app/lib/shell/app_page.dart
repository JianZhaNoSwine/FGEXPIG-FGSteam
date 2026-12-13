enum AppPage {
  store('商店', '商店', 'store', '商店'),
  library('库存', '库存', 'library', '库存'),
  community('社区', '社区', 'community', '社区'),
  plugins('插件', '插件', 'plugin', '插件'),
  profile('我的', '我的', 'profile', '我的'),
  changelog('日志', '日志', 'changelog', '更新日志'),
  message('邮箱', '邮箱', 'message', '个人邮箱'),
  // 活动：胶囊文案「活动」，页标题由当前活动名动态渲染（见 ActivityPage.title）。
  // 宠物：胶囊入口已就位，页面内容暂为空（PageContent 默认空页）。
  activity('活动', '活动', 'activity', '活动中心'),
  pet('宠物', '宠物', 'pet', '宠物'),
  downloads('下载', '下载', 'downloads', '下载');

  const AppPage(this.title, this.shortLabel, this.rail, this.heading);

  final String title;
  final String shortLabel;

  /// 旧客户端 rail 图标名（assets/rail 下的同名 PNG 及其 -gray 变体）。
  final String rail;

  /// 页面居中大标题（非导航页时替代胶囊显示）。
  final String heading;

  static const List<AppPage> navPages = [store, library, community, plugins];
}
