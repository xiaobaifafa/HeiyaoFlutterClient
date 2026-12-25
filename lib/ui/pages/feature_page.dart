import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import '../widgets/surface_card.dart';

class FeaturePage extends StatelessWidget {
  const FeaturePage({super.key, required this.title, this.description});

  final String title;
  final String? description;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: HeiyaoColors.background,
    appBar: AppBar(
      backgroundColor: HeiyaoColors.background,
      surfaceTintColor: Colors.transparent,
      title: Text(
        title,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ),
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: SurfaceCard(
            padding: const EdgeInsets.all(27),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 58,
                  height: 58,
                  decoration: const BoxDecoration(
                    color: HeiyaoColors.primarySoft,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.auto_awesome_outlined,
                    color: HeiyaoColors.primary,
                    size: 27,
                  ),
                ),
                const SizedBox(height: 17),
                Text(title, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 7),
                Text(
                  description ?? '该服务入口已预留，后续可直接接入黑曜加速器面板接口。',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(height: 1.6),
                ),
                const SizedBox(height: 18),
                const Text(
                  '即将开放',
                  style: TextStyle(
                    color: HeiyaoColors.primary,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
