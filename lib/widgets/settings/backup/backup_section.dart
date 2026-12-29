import 'dart:async';

import 'package:aves/backup/backup_page.dart';
import 'package:aves/theme/colors.dart';
import 'package:aves/theme/icons.dart';
import 'package:aves/widgets/settings/common/tile_leading.dart';
import 'package:aves/widgets/settings/common/tiles/sub_page.dart';
import 'package:aves/widgets/settings/settings_definition.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class BackupSection extends SettingsSection {
  @override
  String get key => 'backup';

  @override
  Widget icon(BuildContext context) => SettingsTileLeading(
    icon: AIcons.restore,
    color: context.select<AvesColorsData, Color>((v) => v.navigation),
  );

  @override
  String title(BuildContext context) => 'Copia de seguridad';

  @override
  Future<List<SettingsTile>> tiles(BuildContext context) => Future.value([
    SettingsTileBackup(),
  ]);
}

class SettingsTileBackup extends SettingsTile {
  @override
  List<String> get settingKeys => const [];

  @override
  String title(BuildContext context) => 'Abrir la copia de seguridad';

  @override
  Widget build(BuildContext context) => SettingsSubPageTile(
    title: title,
    routeName: BackupPage.routeName,
    builder: (context) => const BackupPage(),
  );
}
