import 'package:flutter/material.dart';

import '../app_state.dart';
import '../theme.dart';
import '../widgets/guide_avatar.dart';
import 'assistant_screen.dart';
import 'map_tab.dart';
import 'more_tab.dart';
import 'sos_screen.dart';
import 'trip_tab.dart';

/// Selected bottom tab (0 map, 1 trip, 2 Guide AI, 3 SOS, 4 more) - other screens switch tabs with it.
final shellTab = ValueNotifier<int>(0);

/// Height the floating bar takes from the bottom of the screen (screens pad their content by it).
const double navBarSpace = 96;

class Shell extends StatelessWidget {
  const Shell({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final sosHot = s.sos.s.state == 'armed' || s.alarmActive;
    return ValueListenableBuilder<int>(
      valueListenable: shellTab,
      builder: (context, tab, _) => Scaffold(
        extendBody: true,
        body: IndexedStack(index: tab, children: const [
          MapTab(),
          TripTab(),
          AssistantScreen(),
          SosScreen(),
          MoreTab(),
        ]),
        bottomNavigationBar: _GlassNavBar(
          selected: tab,
          onSelect: (i) => shellTab.value = i,
          items: [
            _NavItem(Icons.map_outlined, Icons.map_rounded, s.t('Карта', 'Карта', 'Map')),
            _NavItem(Icons.route_outlined, Icons.route_rounded, s.t('Поездка', 'Сапар', 'Trip')),
            _NavItem(null, null, s.guideName, custom: const GuideAvatar(size: 26)),
            _NavItem(Icons.sos_outlined, Icons.sos_rounded, 'SOS', tint: sosHot ? SafeTripTheme.danger : null),
            _NavItem(Icons.more_horiz_rounded, Icons.more_horiz_rounded, s.t('Ещё', 'Тағы', 'More')),
          ],
        ),
      ),
    );
  }
}

class _NavItem {
  const _NavItem(this.icon, this.selectedIcon, this.label, {this.custom, this.tint});
  final IconData? icon;
  final IconData? selectedIcon;
  final String label;
  final Widget? custom;
  final Color? tint;
}

/// Floating frosted-glass tab bar (Apple Maps / 2GIS style): pill-shaped, blurred, with a soft
/// highlight behind the selected tab.
class _GlassNavBar extends StatelessWidget {
  const _GlassNavBar({required this.selected, required this.onSelect, required this.items});
  final int selected;
  final ValueChanged<int> onSelect;
  final List<_NavItem> items;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(14, 0, 14, bottom > 0 ? bottom : 12),
      child: Glass(
        radius: 30,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        opacity: 0.78,
        child: Row(children: [
          for (var i = 0; i < items.length; i++)
            Expanded(child: _NavButton(item: items[i], selected: i == selected, onTap: () => onSelect(i))),
        ]),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({required this.item, required this.selected, required this.onTap});
  final _NavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = item.tint ?? (selected ? SafeTripTheme.greenDark : SafeTripTheme.muted);
    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: selected ? SafeTripTheme.green.withValues(alpha: 0.13) : Colors.transparent,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              height: 26,
              child: Center(
                child: item.custom ??
                    Icon(selected ? item.selectedIcon : item.icon, color: color, size: 24),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, fontWeight: selected ? FontWeight.w700 : FontWeight.w500, color: color),
            ),
          ]),
        ),
      ),
    );
  }
}
