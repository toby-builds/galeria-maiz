import 'dart:io';
import 'dart:typed_data';

import 'package:aves/backup/editor_save.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pro_image_editor/pro_image_editor.dart';

/// Editor de fotos completo: el mismo que usa Ente por dentro.
///
/// Recortar y girar con proporciones, enderezar, voltear, filtros, ajustes,
/// dibujo, texto y pegatinas, con capas y deshacer. Al terminar guarda una
/// COPIA al lado del original; el original no se toca nunca.
class EditorFotoPage extends StatelessWidget {
  final String ruta;

  const EditorFotoPage({super.key, required this.ruta});

  /// Los textos que se ven, en castellano.
  static I18n get _textos => I18n(
        cancel: 'Cancelar',
        undo: 'Deshacer',
        redo: 'Rehacer',
        done: 'Listo',
        remove: 'Quitar',
        doneLoadingMsg: 'Aplicando los cambios',
        importStateHistoryMsg: 'Preparando el editor',
        various: const I18nVarious(
          loadingDialogMsg: 'Espera un momento…',
          closeEditorWarningTitle: '¿Cerrar el editor?',
          closeEditorWarningMessage: 'Se perderán los cambios que no hayas guardado.',
          closeEditorWarningConfirmBtn: 'Sí, cerrar',
          closeEditorWarningCancelBtn: 'Seguir editando',
        ),
        cropRotateEditor: const I18nCropRotateEditor(
          bottomNavigationBarText: 'Recortar y girar',
          rotate: 'Girar',
          flip: 'Voltear',
          tilt: 'Enderezar',
          ratio: 'Proporción',
          back: 'Atrás',
          done: 'Listo',
          cancel: 'Cancelar',
          undo: 'Deshacer',
          redo: 'Rehacer',
        ),
        tuneEditor: const I18nTuneEditor(
          bottomNavigationBarText: 'Ajustes',
          back: 'Atrás',
          done: 'Listo',
          brightness: 'Brillo',
          contrast: 'Contraste',
          saturation: 'Saturación',
          exposure: 'Exposición',
          hue: 'Tono',
          temperature: 'Temperatura',
          fade: 'Velo',
          tint: 'Tinte',
          undo: 'Deshacer',
          redo: 'Rehacer',
        ),
        filterEditor: const I18nFilterEditor(bottomNavigationBarText: 'Filtros'),
        paintEditor: const I18nPaintEditor(bottomNavigationBarText: 'Dibujar'),
        textEditor: const I18nTextEditor(bottomNavigationBarText: 'Texto'),
        emojiEditor: const I18nEmojiEditor(bottomNavigationBarText: 'Pegatinas'),
      );

  Future<void> _guardar(BuildContext context, Uint8List bytes) async {
    try {
      final original = File(ruta);
      final destino = await escribirCopia(original, bytes);
      if (!context.mounted) return;
      final enSuCarpeta = destino.parent.path == original.parent.path;
      _avisar(
        context,
        enSuCarpeta
            ? 'Guardada como ${destino.uri.pathSegments.last}'
            : 'Guardada en Pictures/Galería Maíz: ${destino.uri.pathSegments.last}',
      );
      Navigator.maybeOf(context)?.pop();
    } catch (e) {
      if (!context.mounted) return;
      _avisar(context, 'No se pudo guardar: $e');
    }
  }

  void _avisar(BuildContext context, String texto) {
    try {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texto)));
    } catch (e) {
      debugPrint('editor de fotos: $texto ($e)');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ProImageEditor.file(
      File(ruta),
      configs: ProImageEditorConfigs(i18n: _textos),
      callbacks: ProImageEditorCallbacks(
        onImageEditingComplete: (bytes) => _guardar(context, bytes),
        onCloseEditor: (mode) => Navigator.maybeOf(context)?.pop(),
      ),
    );
  }
}
