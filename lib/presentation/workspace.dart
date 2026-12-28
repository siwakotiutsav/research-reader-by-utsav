import '../data/portable.dart';
import '../platform/media.dart';
import '../platform/local_voice.dart';
import '../platform/models.dart';
import 'dart:io';
import 'dart:convert';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import '../core/design.dart';
import '../features/catalog.dart';
import '../features/original.dart';
import '../data/library.dart';
import '../domain/paper.dart';
import '../platform/speech.dart';
import '../services/importer.dart';
import '../services/science.dart';
import '../services/playback.dart';
import '../services/narration.dart';
part 'catalog_ui.dart';
part 'reader.dart';
part 'preferences.dart';

class Research extends StatefulWidget {
  const Research(
    this.db,
    this.voice, {
    super.key,
    this.media,
    this.files = const [],
  });
  final Library db;
  final Speech voice;
  final ReaderMedia? media;
  final List<String> files;
  @override
  State<Research> createState() => _ResearchState();
}

class _ResearchState extends State<Research> {
  @override
  Widget build(BuildContext context) => ReaderApp(
    Workspace(widget, () => setState(() {})),
    mode: ThemeMode.values[widget.db.settings['theme'] ?? 0],
  );
}

class Workspace extends StatefulWidget {
  const Workspace(this.app, this.theme, {super.key});
  final Research app;
  final VoidCallback theme;
  @override
  State<Workspace> createState() => _Desk();
}

class _Desk extends State<Workspace> {
  Library get db => widget.app.db;
  Json get prefs => db.settings;
  ColorScheme get colors => Theme.of(context).colorScheme;
  late final player = Playback(
    widget.app.voice,
    progress,
    (e) => notice('Speech unavailable · $e'),
  );
  final pdf = PdfViewerController();
  PdfTextSearcher? finder;
  final scroll = ItemScrollController();
  final visible = ItemPositionsListener.create();
  String labelsQuery = '';
  void rememberReading() {
    final p = current;
    if (p == null || player.playing || original || screen != 'Reader') return;
    final indices = visible.itemPositions.value
        .where((e) => e.itemTrailingEdge > 0 && e.itemLeadingEdge < 1)
        .map((e) => e.index);
    if (indices.isEmpty) return;
    final i = indices.reduce((a, b) => a < b ? a : b);
    if (i < p.blocks.length && p.data['visual'] != i) {
      p.data['visual'] = i;
      db.save(p, index: false);
    }
  }

  final search = TextEditingController();
  final selected = <Paper>{};
  Paper? focus, current;
  String filter = 'All papers',
      sort = 'imported',
      screen = 'Library',
      query = '';
  Model? downloading;
  double fraction = 0;
  bool tapToRead = false,
      busy = false,
      sidebar = true,
      details = true,
      original = false,
      drag = false;
  double left = 230, right = 312;
  double get width => MediaQuery.sizeOf(context).width;
  bool get phone => width < 760;
  bool get wide => width >= 1110;
  static const shares = MethodChannel('org.utsav.reader/import');
  Future<void> shared(List<String> files) async {
    if (files.isEmpty) {
      notice('Unable to access shared PDF');
      return;
    }
    while (busy && mounted) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (!mounted) return;
    await importFiles(files);
    for (final file in files) {
      final f = File(file);
      if (await f.exists()) await f.delete();
    }
  }

  @override
  void initState() {
    super.initState();
    visible.itemPositions.addListener(rememberReading);
    if (Platform.isAndroid) {
      shares.setMethodCallHandler((call) async {
        if (call.method == 'shared') {
          await safe(() => shared(List<String>.from(call.arguments)));
        }
      });
      safe(() async {
        final list = await shares.invokeListMethod<String>('ready');
        if (list != null && list.isNotEmpty) await shared(list);
      });
    }
    final media = widget.app.media;
    if (media != null) {
      media.resumeReading = () {
        if (current != null && !player.playing) toggle();
      };
      media.hold = () {
        if (player.playing) player.pause();
      };
      media.end = () {
        if (current != null) player.jump(current!, 0, prefs, play: false);
      };
      media.move = (d) {
        if (current != null) step(d);
      };
    }
    current = db.papers[prefs['current']];
    focus = current ?? db.papers.values.firstOrNull;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.app.files.isNotEmpty) importFiles(widget.app.files);
    });
  }

  @override
  void dispose() {
    if (Platform.isAndroid) shares.setMethodCallHandler(null);
    visible.itemPositions.removeListener(rememberReading);
    search.dispose();
    finder?.dispose();
    widget.app.voice.stop();
    super.dispose();
  }

  void refresh([VoidCallback? action]) {
    if (mounted) setState(action ?? () {});
  }

  void notice(String s) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(s)));
    }
  }

  Future<void> safe(Future<void> Function() work) async {
    try {
      await work();
    } catch (e) {
      notice('Unable to complete this action · $e');
    }
  }

  Future<String?> password() async => (await editFields(
    context,
    'PDF password',
    {'password': ''},
    secret: true,
  ))?['password'];
  void persist(Paper p) {
    db.save(p);
    refresh();
  }

  void setting(String key, dynamic value) {
    prefs[key] = value;
    db.config();
    refresh();
    widget.theme();
  }

  void show(String name) => refresh(() => screen = name);
  void progress(Paper p) {
    if (!mounted) return;
    widget.app.media?.update(p, player.playing);
    p.data['visual'] = p.index;
    db.save(p, index: false);
    refresh();
    if (current == p && screen == 'Reader') {
      if (scroll.isAttached) {
        scroll.jumpTo(index: p.index, alignment: .15);
      }
      if (original && pdf.isReady) {
        follow(pdf, p.blocks[p.index], MediaQuery.disableAnimationsOf(context));
      }
    }
  }

  Future<void> pick([String mode = 'Copy']) => safe(() async {
    if (mode == 'Folder') {
      final dir = await FilePicker.platform.getDirectoryPath();
      if (dir != null) {
        await importFiles([dir]);
      }
      return;
    }
    final files = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    if (files != null) {
      await importFiles(
        files.paths.whereType<String>().toList(),
        linked: mode == 'Link',
      );
    }
  });
  Future<void> importFiles(List<String> paths, {bool linked = false}) async {
    if (busy) return;
    refresh(() => busy = true);
    int added = 0, duplicates = 0;
    final errors = <String>[];
    try {
      final files = <String>[];
      for (final path in paths) {
        if (await FileSystemEntity.isDirectory(path)) {
          await for (final f in Directory(
            path,
          ).list(recursive: true, followLinks: false)) {
            if (f is File && f.path.toLowerCase().endsWith('.pdf')) {
              files.add(f.path);
            }
          }
        } else {
          files.add(path);
        }
      }
      for (final path in files) {
        try {
          final count = db.papers.length;
          final p = await Importer(
            db,
            ScientificParser(),
          ).add(File(path), linked: linked, password: password);
          if (count == db.papers.length) {
            duplicates++;
          } else {
            added++;
          }
          focus = p;
          if (db.groups[filter] != null && db.groups[filter]['query'] == null) {
            db.assign(p, filter, true);
          }
          refresh();
        } catch (e) {
          errors.add('${File(path).uri.pathSegments.last}: $e');
        }
      }
      notice(
        '$added imported · $duplicates duplicates${errors.isEmpty ? '' : ' · ${errors.join('\n')}'}',
      );
    } catch (e) {
      notice('$e');
    } finally {
      refresh(() => busy = false);
    }
  }

  void open(Paper p) {
    if (player.playing && current != p) player.pause();
    focus = current = p;
    p.data['opened'] = DateTime.now().toIso8601String();
    prefs['current'] = p.id;
    db.config();
    db.save(p, index: false);
    original = p.blocks.length == 1;
    show('Reader');
  }

  Widget icon(String label, IconData data, VoidCallback action) =>
      IconButton(tooltip: label, onPressed: action, icon: Icon(data, size: 21));
  Widget menu(
    String label,
    List<String> choices,
    ValueChanged<String> choose, {
    IconData symbol = Icons.more_horiz,
  }) => PopupMenuButton<String>(
    tooltip: label,
    icon: Icon(symbol),
    onSelected: choose,
    itemBuilder: (_) => [
      for (final s in choices) PopupMenuItem(value: s, child: Text(s)),
    ],
  );
  Widget resize(bool leading) => MouseRegion(
    cursor: SystemMouseCursors.resizeColumn,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (e) => refresh(() {
        if (leading) {
          left = (left + e.delta.dx).clamp(210, 285);
        } else {
          right = (right - e.delta.dx).clamp(270, 355);
        }
      }),
      child: const SizedBox(width: 7, child: VerticalDivider()),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final reader = screen == 'Reader';
    final library = screen == 'Library';
    final side = !phone && sidebar && library;
    final panel = wide && details && library;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): () =>
            pick(),
        const SingleActivator(LogicalKeyboardKey.escape): () => show('Library'),
        if (current != null)
          const SingleActivator(LogicalKeyboardKey.space, control: true):
              toggle,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(
            toolbarHeight: 70,
            leading: library
                ? (phone
                      ? null
                      : icon(
                          'Toggle collections',
                          Icons.menu,
                          () => refresh(() => sidebar = !sidebar),
                        ))
                : icon('Library', Icons.arrow_back, () => show('Library')),
            titleSpacing: phone ? 12 : 0,
            title: Row(
              children: [
                if (library) ...[
                  Image.asset('assets/icon.png', width: 36),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Text(
                    library
                        ? 'Research Reader'
                        : reader
                        ? current?.title ?? screen
                        : screen,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: phone ? 18 : 21,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.55,
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              if (library) ...[
                if (wide)
                  icon(
                    'Toggle details',
                    Icons.vertical_split_outlined,
                    () => refresh(() => details = !details),
                  ),
                if (!phone)
                  icon(
                    'Settings',
                    Icons.settings_outlined,
                    () => show('Settings'),
                  ),
                if (!phone)
                  FilledButton.icon(
                    onPressed: busy ? null : () => pick(),
                    icon: const Icon(Icons.add),
                    label: const Text('Import PDF'),
                  )
                else
                  icon('Import PDF', Icons.add, () => pick()),
                menu(
                  'Import options',
                  [
                    'Copy',
                    'Folder',
                    if (!Platform.isAndroid && !Platform.isMacOS) 'Link',
                  ],
                  (s) async {
                    if (s != 'Link' ||
                        await confirm(
                          context,
                          'Linked files must stay at their original locations. Moving them breaks reading.',
                        )) {
                      pick(s);
                    }
                  },
                  symbol: Icons.expand_more,
                ),
              ],
              if (reader && current != null) ...[
                icon('Outline & bookmarks', Icons.toc, outline),
                icon(
                  original ? 'Clean reading' : 'Original PDF',
                  original
                      ? Icons.article_outlined
                      : Icons.picture_as_pdf_outlined,
                  () => refresh(() => original = !original),
                ),
                icon('Reading mode', Icons.tune, modes),
              ],
              const SizedBox(width: 6),
            ],
          ),
          body: SafeArea(
            child: Column(
              children: [
                if (busy) const LinearProgressIndicator() else const Divider(),
                Expanded(
                  child: Row(
                    children: [
                      if (side) ...[
                        SizedBox(width: left, child: navigation()),
                        resize(true),
                      ],
                      Expanded(
                        child: switch (screen) {
                          'Collections' => navigation(),
                          'Settings' => preferences(),
                          'Reader' =>
                            current == null ? empty() : readerView(current!),
                          'Details' => inspector(focus!),
                          _ => catalog(),
                        },
                      ),
                      if (panel) ...[
                        resize(false),
                        SizedBox(
                          width: right,
                          child: focus == null
                              ? const Center(child: Text('Select a paper'))
                              : inspector(focus!),
                        ),
                      ],
                    ],
                  ),
                ),
                if (current != null) controls(current!),
              ],
            ),
          ),
          bottomNavigationBar: phone
              ? NavigationBar(
                  selectedIndex: [
                    'Library',
                    'Collections',
                    'Reader',
                    'Settings',
                  ].indexOf(screen).clamp(0, 3),
                  onDestinationSelected: (i) =>
                      show(['Library', 'Collections', 'Reader', 'Settings'][i]),
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.library_books_outlined),
                      label: 'Library',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.folder_outlined),
                      label: 'Collections',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.headphones),
                      label: 'Reader',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.tune),
                      label: 'Settings',
                    ),
                  ],
                )
              : null,
        ),
      ),
    );
  }
}
