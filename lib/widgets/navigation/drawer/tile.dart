import 'package:aves/model/filters/filters.dart';
import 'package:aves/theme/colors.dart';
import 'package:aves/theme/icons.dart';
import 'package:aves/widgets/debug/app_debug_page.dart';
import 'package:aves/widgets/navigation/nav_display.dart';
import 'package:material_ui/material_ui.dart';

class const DrawerFilterIcon({
  super.key,
  required final CollectionFilter? filter,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    final iconSize = textScaler.scale(24);

    final _filter = filter;
    if (_filter == null) return Icon(AIcons.allCollection, size: iconSize);
    return _filter.iconBuilder(context, iconSize) ?? const SizedBox();
  }
}

class const DrawerFilterTitle({
  super.key,
  required final CollectionFilter? filter,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Text(NavigationDisplay.getFilterTitle(context, filter));
}

class const DrawerPageIcon({
  super.key,
  required final String route,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final icon = NavigationDisplay.getPageIcon(route);
    if (icon != null) {
      switch (route) {
        case AppDebugPage.routeName:
          return ShaderMask(
            shaderCallback: AvesColorsData.debugGradient.createShader,
            blendMode: BlendMode.srcIn,
            child: Icon(icon),
          );
        default:
          return Icon(icon);
      }
    }
    return const SizedBox();
  }
}

class const DrawerPageTitle({
  super.key,
  required final String route,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Text(NavigationDisplay.getPageTitle(context, route));
}

/// Drawer item with its icon and label centered, as Toby asked for the index
/// ("el índice o barra lateral, centrado, como en Ente").
class DrawerCenteredTile extends StatelessWidget {
  final Widget? leading;
  final Widget? title;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool selected;

  const DrawerCenteredTile({
    super.key,
    this.leading,
    this.title,
    this.trailing,
    this.onTap,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final fg = selected ? colorScheme.primary : null;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (leading != null) IconTheme.merge(data: IconThemeData(color: fg), child: leading!),
            if (leading != null) const SizedBox(width: 12),
            Flexible(
              child: DefaultTextStyle.merge(
                style: TextStyle(
                  color: fg,
                  fontSize: 15,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
                textAlign: TextAlign.center,
                child: title ?? const SizedBox(),
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              DefaultTextStyle.merge(
                style: TextStyle(color: IconTheme.of(context).color!.withValues(alpha: .6), fontSize: 12),
                child: trailing!,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
