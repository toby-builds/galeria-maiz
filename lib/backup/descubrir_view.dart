import 'dart:io';

import 'package:aves/backup/descubrir.dart';
import 'package:aves/backup/personas.dart';
import 'package:aves/backup/personas_view.dart';
import 'package:aves/theme/icons.dart';
import 'package:aves/widgets/dialogs/aves_dialog.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Descubrir: lo que la app ya reconoce en las fotos, en entradas.
///
/// Arriba, Personas. Debajo, un montón por cosa: capturas, documentos,
/// tarjetas, recibos, bebés, comida, animales, vehículos y paisajes. Se toca
/// una entrada y salen sus fotos, sin escribir nada en la lupa.
class DescubrirView extends StatefulWidget {
  static const routeName = '/descubrir';

  const DescubrirView({super.key});

  @override
  State<DescubrirView> createState() => _DescubrirViewState();
}

class _DescubrirViewState extends State<DescubrirView> {
  @override
  void initState() {
    super.initState();
    final descubrir = Descubrir.instance;
    descubrir.cargar().then((_) {
      if (!mounted) return;
      descubrir.mirarTodas();
    });
  }

  @override
  Widget build(BuildContext context) {
    final descubrir = Descubrir.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('Descubrir')),
      body: AnimatedBuilder(
        animation: Listenable.merge([descubrir, Personas.instance]),
        builder: (context, _) {
          final personas = Personas.instance.lista;
          return ListView(
            key: const Key('descubrir-lista'),
            padding: const EdgeInsets.all(12),
            children: [
              if (descubrir.mirando)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const LinearProgressIndicator(),
                      const SizedBox(height: 6),
                      Text(
                        'Mirando las fotos: ${descubrir.miradas} de ${descubrir.porMirar}. Se puede seguir usando.',
                        key: const Key('descubrir-mirando'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              if (personas.isNotEmpty)
                _Entrada(
                  key: const Key('descubrir-personas'),
                  titulo: 'Personas',
                  pista: 'Las caras que ya agrupaste',
                  cuantas: personas.length,
                  portada: _retratoDePrimera(personas.first),
                  onTap: () => Navigator.maybeOf(context)?.push(
                    MaterialPageRoute<void>(
                      settings: const RouteSettings(name: PersonasView.routeName),
                      builder: (context) => const PersonasView(),
                    ),
                  ),
                ),
              for (final categoria in Descubrir.todas)
                _Entrada(
                  key: Key('descubrir-${categoria.id}'),
                  titulo: categoria.nombre,
                  pista: categoria.pista,
                  cuantas: descubrir.cuantas(categoria),
                  portada: descubrir.fotosDe(categoria).isEmpty ? null : descubrir.fotosDe(categoria).first,
                  onTap: () => Navigator.maybeOf(context)?.push(
                    MaterialPageRoute<void>(
                      builder: (context) => _FotosDeCategoriaPage(categoria: categoria),
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                'Nada de esto sale del teléfono. Si una foto no va en su entrada, entra y tócala con "Sacar fotos".',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          );
        },
      ),
    );
  }

  String? _retratoDePrimera(Persona persona) {
    return Personas.instance.retratoDe(persona)?.ruta;
  }
}

class _Entrada extends StatelessWidget {
  final String titulo;
  final String pista;
  final int cuantas;
  final String? portada;
  final VoidCallback onTap;

  const _Entrada({
    super.key,
    required this.titulo,
    required this.pista,
    required this.cuantas,
    required this.portada,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 56,
                  height: 56,
                  child: portada == null
                      ? Container(
                          color: theme.colorScheme.surfaceContainerHighest,
                          child: Icon(AIcons.image, color: theme.colorScheme.onSurfaceVariant),
                        )
                      : Image.file(
                          File(portada!),
                          fit: BoxFit.cover,
                          cacheWidth: 168,
                          errorBuilder: (_, __, ___) => Container(color: theme.colorScheme.surfaceContainerHighest),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(titulo, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(pista, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text('$cuantas', style: theme.textTheme.titleMedium),
            ],
          ),
        ),
      ),
    );
  }
}

class _FotosDeCategoriaPage extends StatefulWidget {
  final Categoria categoria;

  const _FotosDeCategoriaPage({required this.categoria});

  @override
  State<_FotosDeCategoriaPage> createState() => _FotosDeCategoriaPageState();
}

class _FotosDeCategoriaPageState extends State<_FotosDeCategoriaPage> {
  late Set<String> _rutas = Descubrir.instance.fotosDe(widget.categoria);
  bool _quitando = false;

  Future<void> _sacar(String ruta) async {
    final seguro = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AvesDialog(
        title: '¿Sacarla?',
        content: Text('Esta foto sale de ${widget.categoria.nombre}. No se borra: solo deja de aparecer aquí.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.maybeOf(dialogContext)?.pop(false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.maybeOf(dialogContext)?.pop(true),
            child: const Text('Sacarla'),
          ),
        ],
      ),
    );
    if (seguro != true) return;
    await Descubrir.instance.sacar(widget.categoria, ruta);
    if (!mounted) return;
    setState(() => _rutas = Descubrir.instance.fotosDe(widget.categoria));
  }

  @override
  Widget build(BuildContext context) {
    final rutas = _rutas.toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.categoria.nombre),
        actions: [
          if (rutas.isNotEmpty)
            TextButton(
              key: const Key('categoria-quitar-modo'),
              onPressed: () => setState(() => _quitando = !_quitando),
              child: Text(_quitando ? 'Listo' : 'Sacar fotos'),
            ),
        ],
      ),
      body: rutas.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Todavía no hay fotos aquí.', key: Key('categoria-sin-fotos')),
              ),
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Text(
                    _quitando
                        ? 'Toca las fotos que NO van en ${widget.categoria.nombre}.'
                        : 'Toca una foto para verla. Para sacarla, toca "Sacar fotos" arriba.',
                    key: const Key('categoria-aviso'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                Expanded(
                  child: GridView.builder(
                    key: const Key('categoria-fotos'),
                    padding: const EdgeInsets.all(4),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      mainAxisSpacing: 4,
                      crossAxisSpacing: 4,
                    ),
                    itemCount: rutas.length,
                    itemBuilder: (context, i) {
                      final ruta = rutas[i];
                      return GestureDetector(
                        onTap: () {
                          if (_quitando) {
                            _sacar(ruta);
                          } else {
                            Navigator.maybeOf(context)?.push(
                              MaterialPageRoute<void>(
                                builder: (context) => _FotoPage(ruta: ruta),
                              ),
                            );
                          }
                        },
                        child: Image.file(
                          File(ruta),
                          fit: BoxFit.cover,
                          cacheWidth: 256,
                          errorBuilder: (_, __, ___) => Container(
                            color: Theme.of(context).colorScheme.surfaceContainerHighest,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}

class _FotoPage extends StatelessWidget {
  final String ruta;

  const _FotoPage({required this.ruta});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(),
      body: GestureDetector(
        onTap: () => Navigator.maybeOf(context)?.pop(),
        child: Center(
          child: InteractiveViewer(
            maxScale: 5,
            child: Image.file(
              File(ruta),
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const Text('No se pudo abrir la foto.'),
            ),
          ),
        ),
      ),
    );
  }
}
