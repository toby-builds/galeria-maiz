import 'dart:async';

import 'package:aves/model/filters/container/album_group.dart';
import 'package:aves/model/filters/covered/stored_album.dart';
import 'package:aves/model/filters/filters.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:aves/theme/icons.dart';
import 'package:aves/widgets/collection/collection_page.dart';
import 'package:aves/widgets/common/action_mixins/feedback.dart';
import 'package:aves/widgets/common/action_mixins/vault_aware.dart';
import 'package:aves/widgets/common/extensions/build_context.dart';
import 'package:aves/widgets/navigation/drawer/tile.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class const CollectionNavTile({
  super.key,
  required final Widget? leading,
  required final Widget title,
  final Widget? trailing,
  required final Set<CollectionFilter?>? filters,
  required final bool Function() isSelected,
}) extends StatelessWidget with FeedbackMixin, VaultAwareMixin {
  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      bottom: false,
      child: DrawerCenteredTile(
        leading: leading,
        title: title,
        trailing: trailing,
        selected: context.currentRouteName == CollectionPage.routeName && isSelected(),
        onTap: () => _goToCollection(context),
      ),
    );
  }

  Future<void> _goToCollection(BuildContext context) async {
    final routeFilters = {...?filters?.nonNulls};
    for (final filter in routeFilters) {
      if (!await unlockFilter(context, filter)) return;
    }

    Navigator.maybeOf(context)?.pop();
    CollectionPage.goToTopLevel(
      context: context,
      source: context.read<CollectionSource>(),
      filters: routeFilters,
    );
  }
}

class const AlbumNavTile({
  super.key,
  required final AlbumBaseFilter filter,
  required final bool Function() isSelected,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final _filter = filter;
    final storageVolume = _filter is StoredAlbumFilter ? _filter.storageVolume : null;
    return CollectionNavTile(
      leading: DrawerFilterIcon(filter: _filter),
      title: DrawerFilterTitle(filter: _filter),
      trailing: storageVolume?.isRemovable ?? false
          ? const Icon(
              AIcons.storageCard,
              size: 16,
            )
          : null,
      filters: {_filter},
      isSelected: isSelected,
    );
  }
}
