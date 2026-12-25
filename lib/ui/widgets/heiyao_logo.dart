import 'package:material_ui/material_ui.dart';

class HeiyaoLogo extends StatelessWidget {
  const HeiyaoLogo({super.key, this.size = 32, this.fit = BoxFit.contain});

  final double size;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/images/heiyao_logo.png',
    width: size,
    height: size,
    fit: fit,
    filterQuality: FilterQuality.medium,
    semanticLabel: '黑曜加速器图标',
  );
}
