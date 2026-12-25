import 'dart:io';

import 'package:aves/backup/index_engine.dart';
import 'package:aves/backup/personas.dart';
import 'package:aves/theme/icons.dart';
import 'package:aves/widgets/dialogs/aves_dialog.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// La lista de personas: las caras ya agrupadas, con su nombre y sus fotos.
///
/// Todo sale del índice que ya está en el teléfono: no se sube nada y no hace
/// falta internet. Se puede poner el nombre una vez, corregirlo, unir dos
/// personas que sean la misma y sacar de una persona la foto que no es.
class PersonasView extends StatefulWidget {
  static const routeName = '/personas';

  const PersonasView({super.key});

  @override
  State<PersonasView> createState() => _PersonasViewState();
}

class _PersonasViewState extends State<PersonasView> {
  Personas get _personas => Personas.instance;

  bool _cargando = true;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      await IndexEngine.instance.load();
      await _personas.agrupar(IndexEngine.instance.photos);
    } catch (e) {
      debugPrint('personas: $e');
    }
    if (mounted) setState(() => _cargando = false);
  }

  Future<void> _ponerNombre(Persona persona) async {
    final controller = TextEditingController(text: persona.nombre ?? '');
    final puesto = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AvesDialog(
        title: '¿Quién es?',
        content: TextField(
          key: const Key('persona-nombre'),
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Nombre'),
          textCapitalization: TextCapitalization.words,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.maybeOf(dialogContext)?.pop(''),
            child: const Text('Cancelar'),
          ),
          TextButton(
            key: const Key('persona-nombre-guardar'),
            onPressed: () => Navigator.maybeOf(dialogContext)?.pop(controller.text),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    if (puesto == null) return;
    await _personas.ponerNombre(persona, puesto);
    if (mounted) setState(() {});
  }

  Future<void> _unir(Persona persona) async {
    final otras = _personas.lista.where((p) => p.id != persona.id).toList();
    if (otras.isEmpty) {
      _avisar('Todavía no hay otra persona con la que unirla.');
      return;
    }
    final elegida = await showDialog<Persona>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text('¿Con quién es la misma persona que «${persona.etiqueta}»?'),
        children: [
          for (final otra in otras)
            SimpleDialogOption(
              onPressed: () => Navigator.maybeOf(dialogContext)?.pop(otra),
              child: Row(
                children: [
                  _retrato(otra, 40),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text('${otra.etiqueta} · ${_personas.fotosDeUna(otra)} fotos'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    if (elegida == null) return;
    await _personas.unir(persona, elegida);
    if (mounted) setState(() {});
  }

  void _avisar(String texto) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AvesDialog(
        title: 'Personas',
        content: Text(texto),
        actions: [
          TextButton(
            onPressed: () => Navigator.maybeOf(dialogContext)?.pop(),
            child: const Text('Vale'),
          ),
        ],
      ),
    );
  }

  Future<void> _abrirFotos(Persona persona) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _FotosDePersona(persona: persona),
      ),
    );
    if (mounted) setState(() {});
  }

  Widget _retrato(Persona persona, double lado) {
    final retrato = _personas.retratoDe(persona);
    final relleno = Container(
      width: lado,
      height: lado,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Icon(AIcons.authorPerson, size: lado * 0.6),
    );
    if (retrato == null) {
      return ClipOval(child: relleno);
    }
    return ClipOval(
      child: SizedBox(
        width: lado,
        height: lado,
        child: Transform.scale(
          scale: 2.6,
          alignment: FractionalOffset(
            retrato.x.clamp(0.0, 1.0).toDouble(),
            retrato.y.clamp(0.0, 1.0).toDouble(),
          ),
          child: Image.file(
            File(retrato.ruta),
            fit: BoxFit.cover,
            cacheWidth: 256,
            errorBuilder: (_, __, ___) => relleno,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Personas'),
        actions: [
          IconButton(
            key: const Key('personas-agrupar'),
            tooltip: 'Volver a agrupar',
            onPressed: _personas.agrupando
                ? null
                : () async {
                    await _cargar();
                  },
            icon: const Icon(AIcons.refresh),
          ),
        ],
      ),
      body: _cuerpo(context),
    );
  }

  Widget _cuerpo(BuildContext context) {
    if (_cargando) {
      return const Center(child: CircularProgressIndicator());
    }
    final personas = _personas.lista;
    return ListView(
      key: const Key('personas-lista'),
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            _personas.mensaje.isEmpty
                ? 'Las caras se agrupan solas dentro del teléfono, sin internet. '
                    'Toca una persona para ver sus fotos y el lápiz para ponerle el nombre.'
                : '${_personas.mensaje} Toca una para ver sus fotos; el lápiz le pone el nombre.',
            key: const Key('personas-estado'),
          ),
        ),
        if (personas.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(
              'Para ver personas hay que preparar antes las fotos en Inteligencia, '
              'y que algunas tengan caras.',
              key: const Key('personas-vacio'),
            ),
          ),
        for (final persona in personas)
          ListTile(
            key: Key('persona-${persona.id}'),
            leading: _retrato(persona, 48),
            title: Row(
              children: [
                Expanded(
                  child: Text(persona.etiqueta, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                IconButton(
                  key: Key('persona-nombre-${persona.id}'),
                  tooltip: 'Poner el nombre',
                  icon: const Icon(AIcons.edit, size: 20),
                  onPressed: () => _ponerNombre(persona),
                ),
              ],
            ),
            subtitle: Text('${_personas.fotosDeUna(persona)} fotos · toca para verlas'),
            onTap: () => _abrirFotos(persona),
            trailing: PopupMenuButton<String>(
              key: Key('persona-menu-${persona.id}'),
              icon: const Icon(AIcons.more),
              onSelected: (opcion) {
                switch (opcion) {
                  case 'nombre':
                    _ponerNombre(persona);
                  case 'unir':
                    _unir(persona);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'nombre', child: Text('Poner el nombre')),
                PopupMenuItem(value: 'unir', child: Text('Es la misma que otra persona')),
              ],
            ),
          ),
      ],
    );
  }
}

/// Las fotos de una persona. Si una no es suya, se saca desde aquí.
class _FotosDePersona extends StatefulWidget {
  final Persona persona;

  const _FotosDePersona({required this.persona});

  @override
  State<_FotosDePersona> createState() => _FotosDePersonaState();
}

class _FotosDePersonaState extends State<_FotosDePersona> {
  late Set<String> _rutas;

  /// Cuando está en true, tocar una foto la saca de la persona (sin tener que
  /// adivinar que hay que mantener pulsado).
  bool _quitando = false;

  @override
  void initState() {
    super.initState();
    _rutas = Personas.instance.fotosDe(widget.persona);
  }

  Future<void> _sacarFoto(String ruta) async {
    String? fotoId;
    for (final foto in IndexEngine.instance.photos) {
      if (foto.path == ruta) {
        fotoId = foto.id;
        break;
      }
    }
    if (fotoId == null) return;
    final seguro = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AvesDialog(
        title: '¿No es ${widget.persona.etiqueta}?',
        content: const Text('Esta foto se saca de la persona y no vuelve a entrar sola.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.maybeOf(dialogContext)?.pop(false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            key: const Key('persona-sacar'),
            onPressed: () => Navigator.maybeOf(dialogContext)?.pop(true),
            child: const Text('Sacarla'),
          ),
        ],
      ),
    );
    if (seguro != true) return;
    await Personas.instance.separarFoto(widget.persona, fotoId);
    if (!mounted) return;
    setState(() => _rutas = Personas.instance.fotosDe(widget.persona));
  }

  @override
  Widget build(BuildContext context) {
    final rutas = _rutas.toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.persona.etiqueta),
        actions: [
          TextButton(
            key: const Key('persona-quitar-modo'),
            onPressed: () => setState(() => _quitando = !_quitando),
            child: Text(_quitando ? 'Listo' : 'Sacar fotos'),
          ),
          IconButton(
            key: const Key('persona-renombrar'),
            tooltip: 'Poner el nombre',
            onPressed: () async {
              final controller = TextEditingController(text: widget.persona.nombre ?? '');
              final puesto = await showDialog<String>(
                context: context,
                builder: (dialogContext) => AvesDialog(
                  title: '¿Quién es?',
                  content: TextField(
                    key: const Key('persona-nombre'),
                    controller: controller,
                    autofocus: true,
                    decoration: const InputDecoration(labelText: 'Nombre'),
                    textCapitalization: TextCapitalization.words,
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.maybeOf(dialogContext)?.pop(''),
                      child: const Text('Cancelar'),
                    ),
                    TextButton(
                      key: const Key('persona-nombre-guardar'),
                      onPressed: () => Navigator.maybeOf(dialogContext)?.pop(controller.text),
                      child: const Text('Guardar'),
                    ),
                  ],
                ),
              );
              if (puesto == null) return;
              await Personas.instance.ponerNombre(widget.persona, puesto);
              if (mounted) setState(() {});
            },
            icon: const Icon(AIcons.edit),
          ),
        ],
      ),
      body: rutas.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Esta persona ya no tiene fotos.', key: Key('persona-sin-fotos')),
              ),
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Text(
                    _quitando
                        ? 'Toca las fotos que NO son de ${widget.persona.etiqueta}. Salen del grupo y no vuelven a entrar solas.'
                        : 'Toca una foto para verla. Para sacarla del grupo, toca "Sacar fotos" arriba.',
                    key: const Key('persona-quitar-aviso'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                Expanded(child: _rejilla(rutas)),
              ],
            ),
    );
  }

  Widget _rejilla(List<String> rutas) {
    return GridView.builder(
              key: const Key('persona-fotos'),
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
                  onTap: _quitando ? () => _sacarFoto(ruta) : null,
                  onLongPress: () => _sacarFoto(ruta),
                  child: Image.file(
                    File(ruta),
                    fit: BoxFit.cover,
                    cacheWidth: 256,
                    errorBuilder: (_, __, ___) => Container(
                      color: Theme.of(context).colorScheme.surfaceContainerHighest,
                      child: const Icon(AIcons.broken),
                    ),
                  ),
                );
              },
    );
  }
}
