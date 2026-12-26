import 'package:flutter/widgets.dart';

import '../theme/motion.dart';

/// Android 启动遮罩：白底 + Win 同款绿猪图标（与桌面图标一致），
/// 居中留白、不顶边；首帧后淡出。跳过 Windows 开屏图/视频。
class AndroidBootMask extends StatefulWidget {
  const AndroidBootMask({super.key, required this.child});

  final Widget child;

  @override
  State<AndroidBootMask> createState() => _AndroidBootMaskState();
}

class _AndroidBootMaskState extends State<AndroidBootMask> {
  bool _mountedMask = true;
  bool _fading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Future<void>.delayed(FgMotion.of(420), () {
        if (!mounted) return;
        setState(() => _fading = true);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (_mountedMask)
            AnimatedOpacity(
              opacity: _fading ? 0 : 1,
              duration: FgMotion.of(320),
              curve: Curves.easeOutCubic,
              onEnd: () {
                if (mounted) setState(() => _mountedMask = false);
              },
              child: const ColoredBox(
                color: Color(0xFFFFFFFF),
                child: Center(
                  child: Image(
                    image: AssetImage('assets/opening/pig.png'),
                    width: 96,
                    height: 96,
                    filterQuality: FilterQuality.high,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
