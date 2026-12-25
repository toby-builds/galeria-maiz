import 'package:aves/backup/vision.dart';
import 'package:aves/model/entry/entry.dart';
import 'package:aves/widgets/dialogs/aves_dialog.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Abre la ventana que lee el texto escrito en la foto y sus códigos QR,
/// con el texto seleccionable y un botón para copiar.
Future<void> leerFoto(BuildContext context, AvesEntry entry) async {
  final ruta = entry.path;
  if (ruta == null) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AvesDialog(
        title: 'Leer la foto',
        content: const Text('Esta foto no se puede leer desde aquí.'),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.maybeOf(dialogContext)?.pop(),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => _LeerDialog(ruta: ruta),
  );
}

class _LeerDialog extends StatefulWidget {
  final String ruta;

  const _LeerDialog({required this.ruta});

  @override
  State<_LeerDialog> createState() => _LeerDialogState();
}

class _LeerDialogState extends State<_LeerDialog> {
  bool _cargando = true;
  String _texto = '';
  List<String> _codigos = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _leer();
  }

  Future<void> _leer() async {
    try {
      final texto = await Vision.texto(widget.ruta);
      final codigos = await Vision.codigos(widget.ruta);
      if (!mounted) return;
      setState(() {
        _texto = texto;
        _codigos = codigos;
        _cargando = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo leer la foto.';
        _cargando = false;
      });
    }
  }

  Future<void> _copiar(String que) async {
    await Clipboard.setData(ClipboardData(text: que));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Copiado.')));
  }

  @override
  Widget build(BuildContext context) {
    final sinNada = !_cargando && _error == null && _texto.isEmpty && _codigos.isEmpty;
    return AvesDialog(
      title: 'Leer la foto',
      scrollableContent: [
        if (_cargando) const ListTile(title: Text('Leyendo…')),
        if (_error != null) ListTile(title: Text(_error!)),
        if (sinNada)
          const ListTile(
            title: Text('No encontré texto ni códigos en esta foto.'),
          ),
        if (_texto.isNotEmpty) ...[
          ListTile(
            title: const Text('Texto'),
            trailing: TextButton(
              key: const Key('leer-copiar-texto'),
              onPressed: () => _copiar(_texto),
              child: const Text('Copiar'),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: SelectableText(_texto, key: const Key('leer-texto')),
          ),
        ],
        if (_codigos.isNotEmpty) ...[
          const ListTile(title: Text('Códigos')),
          ..._codigos.map(
            (codigo) => ListTile(
              title: SelectableText(codigo),
              trailing: TextButton(
                key: Key('leer-copiar-codigo-${codigo.hashCode}'),
                onPressed: () => _copiar(codigo),
                child: const Text('Copiar'),
              ),
            ),
          ),
        ],
      ],
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.maybeOf(context)?.pop(),
          child: const Text('Cerrar'),
        ),
      ],
    );
  }
}
