import '../theme/fg_ui.dart';

/// 旧客户端 rail 图标：彩色为激活态，灰色图为未激活态（直接使用素材原图）。
class RailIcon extends StatelessWidget {
  const RailIcon(this.rail, {super.key, this.selected = true, this.size = 22});

  final String rail;
  final bool selected;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'assets/rail/$rail${selected ? '' : '-gray'}.png',
      width: size,
      height: size,
      filterQuality: FilterQuality.medium,
    );
  }
}
