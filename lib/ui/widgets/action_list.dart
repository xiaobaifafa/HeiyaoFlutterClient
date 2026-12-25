import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'press_scale.dart';
import 'surface_card.dart';

class ActionEntry {
  const ActionEntry({
    required this.icon,
    required this.title,
    required this.color,
    required this.onTap,
    this.subtitle,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Color color;
  final VoidCallback onTap;
  final Widget? trailing;
}

class ActionList extends StatelessWidget {
  const ActionList({super.key, required this.entries, this.compact = false});

  final List<ActionEntry> entries;
  final bool compact;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    padding: EdgeInsets.zero,
    child: Column(
      children: [
        for (var index = 0; index < entries.length; index++) ...[
          _ActionRow(entry: entries[index], compact: compact),
          if (index != entries.length - 1)
            const Divider(height: 1, indent: 64, color: HeiyaoColors.border),
        ],
      ],
    ),
  );
}

class _ActionRow extends StatefulWidget {
  const _ActionRow({required this.entry, required this.compact});

  final ActionEntry entry;
  final bool compact;

  @override
  State<_ActionRow> createState() => _ActionRowState();
}

class _ActionRowState extends State<_ActionRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: PressScale(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.entry.onTap,
          borderRadius: BorderRadius.circular(15),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              color: _hovered
                  ? HeiyaoColors.primary.withValues(alpha: .035)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(15),
            ),
            padding: EdgeInsets.symmetric(
              horizontal: widget.compact ? 12 : 15,
              vertical: widget.compact ? 5 : 12,
            ),
            child: Row(
              children: [
                IconTile(
                  icon: widget.entry.icon,
                  color: widget.entry.color,
                  size: widget.compact ? 30 : 36,
                ),
                SizedBox(width: widget.compact ? 9 : 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.entry.title,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (widget.entry.subtitle != null && !widget.compact) ...[
                        const SizedBox(height: 3),
                        Text(
                          widget.entry.subtitle!,
                          style: const TextStyle(
                            color: HeiyaoColors.muted,
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                widget.entry.trailing ??
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: HeiyaoColors.primary,
                      size: 21,
                    ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
