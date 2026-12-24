import 'package:aves/widgets/common/extensions/build_context.dart';
import 'package:aves/widgets/navigation/drawer/tile.dart';
import 'package:aves/widgets/navigation/nav_item.dart';
import 'package:material_ui/material_ui.dart';

typedef TileRouteBuilder = Route Function(BuildContext context, String routeName, bool topLevel);

class const PageNavTile({
  super.key,
  final Widget? leading,
  final Widget? title,
  final Widget? trailing,
  required final AvesNavItem navItem,
  final bool Function()? isSelected,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final routeName = navItem.routeName;
    return SafeArea(
      top: false,
      bottom: false,
      child: DrawerCenteredTile(
        // key is expected by test driver
        key: Key('$routeName-tile'),
        leading: leading ?? DrawerPageIcon(route: routeName),
        title: title ?? DrawerPageTitle(route: routeName),
        trailing: trailing,
        selected: context.currentRouteName == routeName && (isSelected?.call() ?? true),
        onTap: () {
          Navigator.maybeOf(context)?.pop();
          navItem.goTo(context);
        },
      ),
    );
  }
}
