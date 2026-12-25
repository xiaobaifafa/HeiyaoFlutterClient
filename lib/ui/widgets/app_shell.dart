import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../theme/app_theme.dart';
import 'heiyao_logo.dart';
import 'press_scale.dart';

const heiyaoPageLabels = ['连接', '我的', '设置', '更多'];
const heiyaoPageIcons = [
  Icons.power_settings_new_rounded,
  Icons.all_inclusive_rounded,
  Icons.tune_rounded,
  Icons.more_horiz_rounded,
];

class AppShell extends StatelessWidget {
  const AppShell({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
    required this.child,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final desktop = constraints.maxWidth >= 760;
      return Scaffold(
        backgroundColor: HeiyaoColors.background,
        body: Row(
          children: [
            if (desktop)
              _SideNavigation(
                selectedIndex: selectedIndex,
                onSelected: onSelected,
              ),
            Expanded(
              child: SafeArea(
                bottom: !desktop,
                child: Column(
                  children: [
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 240),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: SlideTransition(
                            position: Tween<Offset>(
                              begin: const Offset(.018, .006),
                              end: Offset.zero,
                            ).animate(animation),
                            child: child,
                          ),
                        ),
                        child: KeyedSubtree(
                          key: ValueKey<int>(selectedIndex),
                          child: child,
                        ),
                      ),
                    ),
                    if (!desktop)
                      _BottomNavigation(
                        selectedIndex: selectedIndex,
                        onSelected: onSelected,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _SideNavigation extends StatelessWidget {
  const _SideNavigation({
    required this.selectedIndex,
    required this.onSelected,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final navigation = Container(
      width: 88,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(right: BorderSide(color: HeiyaoColors.border)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 17),
          const HeiyaoLogo(size: 38),
          const SizedBox(height: 25),
          for (var index = 0; index < heiyaoPageLabels.length; index++)
            _NavigationItem(
              index: index,
              selectedIndex: selectedIndex,
              onSelected: onSelected,
            ),
        ],
      ),
    );
    return Platform.isWindows ? DragToMoveArea(child: navigation) : navigation;
  }
}

class _NavigationItem extends StatefulWidget {
  const _NavigationItem({
    required this.index,
    required this.selectedIndex,
    required this.onSelected,
  });

  final int index;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  State<_NavigationItem> createState() => _NavigationItemState();
}

class _NavigationItemState extends State<_NavigationItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.index == widget.selectedIndex;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: PressScale(
        child: InkWell(
          onTap: () => widget.onSelected(widget.index),
          borderRadius: BorderRadius.circular(17),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 72,
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(vertical: 9),
            decoration: BoxDecoration(
              color: selected || _hovered
                  ? HeiyaoColors.primarySoft
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(17),
            ),
            child: Column(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: selected ? HeiyaoColors.primary : Colors.transparent,
                    shape: BoxShape.circle,
                    boxShadow: selected
                        ? [
                            BoxShadow(
                              color: HeiyaoColors.primary.withValues(
                                alpha: .22,
                              ),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ]
                        : const [],
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    heiyaoPageIcons[widget.index],
                    color: selected ? Colors.white : HeiyaoColors.text,
                    size: 20,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  heiyaoPageLabels[widget.index],
                  style: TextStyle(
                    color: selected ? HeiyaoColors.primary : HeiyaoColors.text,
                    fontSize: 10,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BottomNavigation extends StatelessWidget {
  const _BottomNavigation({
    required this.selectedIndex,
    required this.onSelected,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) => Container(
    height: 67,
    decoration: const BoxDecoration(
      color: Colors.white,
      border: Border(top: BorderSide(color: HeiyaoColors.border)),
    ),
    child: Row(
      children: [
        for (var index = 0; index < heiyaoPageLabels.length; index++)
          Expanded(
            child: PressScale(
              child: InkWell(
                onTap: () => onSelected(index),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      heiyaoPageIcons[index],
                      color: selectedIndex == index
                          ? HeiyaoColors.primary
                          : HeiyaoColors.muted,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      heiyaoPageLabels[index],
                      style: TextStyle(
                        fontSize: 10,
                        color: selectedIndex == index
                            ? HeiyaoColors.primary
                            : HeiyaoColors.muted,
                        fontWeight: selectedIndex == index
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
