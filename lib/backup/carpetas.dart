import 'package:aves/widgets/dialogs/aves_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// Selector de carpetas: casillas, "todas / ninguna" y un solo botón.
/// Devuelve las carpetas elegidas, o null si se cancela.
Future<Set<String>?> elegirCarpetas(
  BuildContext context, {
  required String titulo,
  required String accion,
  required List<String> carpetas,
  required Set<String> elegidas,
  String Function(String)? etiqueta,
}) {
  final seleccion = <String>{...elegidas};
  return showDialog<Set<String>>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) {
        final todas = seleccion.length == carpetas.length && carpetas.isNotEmpty;
        return AvesDialog(
          title: titulo,
          scrollableContent: [
            Row(
              children: [
                TextButton(
                  key: const Key('carpetas-todas'),
                  onPressed: () => setState(() {
                    if (todas) {
                      seleccion.clear();
                    } else {
                      seleccion.addAll(carpetas);
                    }
                  }),
                  child: Text(todas ? 'Ninguna' : 'Todas'),
                ),
                const Spacer(),
                Text('${seleccion.length} de ${carpetas.length}'),
              ],
            ),
            ...carpetas.map(
              (carpeta) => ListTile(
                key: Key('carpeta-${carpeta.hashCode}'),
                dense: true,
                title: Text(
                  etiqueta != null ? etiqueta(carpeta) : carpeta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Checkbox(
                  value: seleccion.contains(carpeta),
                  onChanged: (v) => setState(() {
                    if (v == true) {
                      seleccion.add(carpeta);
                    } else {
                      seleccion.remove(carpeta);
                    }
                  }),
                ),
                onTap: () => setState(() {
                  if (seleccion.contains(carpeta)) {
                    seleccion.remove(carpeta);
                  } else {
                    seleccion.add(carpeta);
                  }
                }),
              ),
            ),
          ],
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.maybeOf(dialogContext)?.pop(null),
              child: const Text('Cancelar'),
            ),
            OutlinedButton(
              key: const Key('carpetas-accion'),
              onPressed: seleccion.isEmpty ? null : () => Navigator.maybeOf(dialogContext)?.pop(seleccion),
              child: Text(accion),
            ),
          ],
        );
      },
    ),
  );
}
