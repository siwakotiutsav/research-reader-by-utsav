part of 'workspace.dart';

extension _ReaderUI on _Desk {
  void toggle() {
    final p = current!;
    if (player.playing) {
      player.pause();
      return;
    }
    if (p.data['done'] == true) {
      player.jump(p, 0, prefs);
    }
    player.start(p, prefs);
    refresh();
  }

  void step(int delta, {bool section = false}) {
    final p = current!;
    final choices = player
        .sequence(p)
        .where(
          (i) =>
              (i - p.index) * delta > 0 &&
              (!section || p.blocks[i]['kind'] == 'heading'),
        );
    final i = delta > 0 ? choices.firstOrNull : choices.lastOrNull;
    if (i != null) player.jump(p, i, prefs);
  }

  Widget transport(Paper p) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      icon('Previous paragraph', Icons.skip_previous, () => step(-1)),
      IconButton.filled(
        tooltip: player.playing ? 'Pause' : 'Play',
        onPressed: toggle,
        icon: Icon(player.playing ? Icons.pause : Icons.play_arrow),
      ),
      icon('Next paragraph', Icons.skip_next, () => step(1)),
    ],
  );
  Widget controls(Paper p) => Material(
    color: colors.surfaceContainerHigh,
    child: Row(
      children: [
        const SizedBox(width: 10),
        Expanded(
          child: InkWell(
            onTap: () => open(p),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p.title,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(
                  '${p.index + 1} / ${p.blocks.length}  ·  ${prefs['speed'] ?? 1}×',
                ),
              ],
            ),
          ),
        ),
        if (!phone)
          icon(
            'Previous section',
            Icons.first_page,
            () => step(-1, section: true),
          ),
        transport(p),
        if (!phone) ...[
          icon('Next section', Icons.last_page, () => step(1, section: true)),
          icon('Stop', Icons.stop, () => player.jump(p, 0, prefs, play: false)),
        ],
        icon('Expand player', Icons.keyboard_arrow_up, () => expanded(p)),
        const SizedBox(width: 8),
      ],
    ),
  );
  void expanded(Paper p) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              p.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 21),
            ),
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                icon(
                  'Previous section',
                  Icons.first_page,
                  () => step(-1, section: true),
                ),
                icon(
                  'Back one chunk',
                  Icons.fast_rewind,
                  () => player.seek(p, -1, prefs),
                ),
                icon(
                  'Stop',
                  Icons.stop,
                  () => player.jump(p, 0, prefs, play: false),
                ),
                icon(
                  'Forward one chunk',
                  Icons.fast_forward,
                  () => player.seek(p, 1, prefs),
                ),
                icon(
                  'Next section',
                  Icons.last_page,
                  () => step(1, section: true),
                ),
              ],
            ),
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                toggle();
              },
              child: Text(player.playing ? 'Pause' : 'Play'),
            ),
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                show('Settings');
              },
              child: const Text('Voice, speed & volume'),
            ),
          ],
        ),
      ),
    ),
  );
  void outline() {
    final p = current!;
    showDialog<void>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Outline & marks'),
        children: [
          for (final (i, b) in p.blocks.indexed)
            if (i == 0 ||
                b['kind'] == 'heading' ||
                p.marks['$i']?.isNotEmpty == true)
              ListTile(
                contentPadding: EdgeInsets.only(
                  left: b['depth'] == 2 ? 34 : 16,
                  right: 16,
                ),
                leading: Icon(
                  p.marks['$i']?.isNotEmpty == true
                      ? Icons.bookmark
                      : Icons.short_text,
                ),
                title: Text(
                  b['text'],
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(p.marks['$i']?['note'] ?? 'Page ${b['page']}'),
                onTap: () {
                  Navigator.pop(ctx);
                  p.data.remove('selected');
                  player.jump(p, i, prefs);
                },
              ),
        ],
      ),
    );
  }

  void modes() {
    final p = current!;
    final picked = List<int>.from(p.data['selected'] ?? []);
    void mode(BuildContext ctx, List<int>? keys) {
      p.data['selected'] = keys;
      Navigator.pop(ctx);
      player.jump(p, 0, prefs, play: false);
    }

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => SimpleDialog(
          title: const Text('Reading mode'),
          children: [
            ListTile(
              title: const Text('Full paper'),
              onTap: () => mode(ctx, null),
            ),
            for (final (i, b) in p.blocks.indexed)
              if (b['text'] == 'Abstract')
                ListTile(
                  title: const Text('Abstract only'),
                  onTap: () => mode(ctx, [i]),
                ),
            const Divider(),
            for (final (i, b) in p.blocks.indexed)
              if (b['kind'] == 'heading')
                CheckboxListTile(
                  value: picked.contains(i),
                  title: Text(b['text']),
                  onChanged: (v) => update(() {
                    if (v!) {
                      picked.add(i);
                    } else {
                      picked.remove(i);
                    }
                  }),
                ),
            TextButton(
              onPressed: picked.isEmpty ? null : () => mode(ctx, picked),
              child: const Text('Use selected sections'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> annotate(Paper p, int i, String action) async {
    final b = p.blocks[i];
    final m = p.mark(i);
    if (action == 'Edit speech') {
      final result = await editFields(context, 'Adjust narration', {
        'speech': spoken(b, prefs),
      });
      if (result != null) {
        b['override'] = result['speech'];
      }
    } else if (action == 'Reset speech') {
      b.remove('override');
    } else if (action == 'Note') {
      final result = await editFields(context, 'Paragraph note', {
        'note': m['note'] ?? '',
      });
      if (result != null) {
        if (result['note'] == '') {
          m.remove('note');
        } else {
          m.addAll(result);
        }
      }
    } else {
      if (m.containsKey(action)) {
        m.remove(action);
      } else {
        m[action] = true;
      }
    }
    persist(p);
  }

  Widget readerView(Paper p) {
    final page = p.data['page'] ?? p.blocks[p.index]['page'];
    if (original) {
      return Column(
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton(
                onPressed: () async {
                  final n = int.tryParse(
                    (await editFields(context, 'Jump to page', {
                          'Page': '$page',
                        }))?['Page'] ??
                        '',
                  );
                  if (n != null && pdf.isReady) {
                    pdf.goToPage(
                      pageNumber: n.clamp(1, p.data['pages'] as int),
                    );
                  }
                },
                child: Text('$page / ${p.data['pages']}'),
              ),
              if (p.blocks.any((b) => b['boxes'] != null))
                icon(
                  tapToRead ? 'Turn off tap to read' : 'Tap PDF to read',
                  tapToRead
                      ? Icons.record_voice_over
                      : Icons.touch_app_outlined,
                  () => refresh(() => tapToRead = !tapToRead),
                ),
              icon('Zoom out', Icons.remove, () {
                if (pdf.isReady) pdf.zoomDown();
              }),
              icon('Zoom in', Icons.add, () {
                if (pdf.isReady) pdf.zoomUp();
              }),
              icon('Fit page', Icons.fit_screen, () {
                if (pdf.isReady) {
                  pdf.goTo(pdf.calcMatrixForFit(pageNumber: page));
                }
              }),
              icon('Fit width', Icons.width_wide, () {
                if (pdf.isReady) {
                  pdf.goTo(pdf.calcMatrixFitWidthForPage(pageNumber: page));
                }
              }),
              icon('Search PDF', Icons.search, () async {
                final r = await editFields(context, 'Search PDF', {'Find': ''});
                if (r != null) finder?.startTextSearch(r['Find']);
              }),
              icon(
                'Previous match',
                Icons.arrow_upward,
                () => finder?.goToPrevMatch(),
              ),
              icon(
                'Next match',
                Icons.arrow_downward,
                () => finder?.goToNextMatch(),
              ),
            ],
          ),
          Expanded(
            child: Original(
              db.file(p).path,
              pdf,
              page,
              (n) {
                if (n != null && mounted && p.data['page'] != n) {
                  p.data['page'] = n;
                  db.save(p, index: false);
                  refresh();
                }
              },
              password,
              finder,
              (doc, controller) {
                finder?.dispose();
                finder = PdfTextSearcher(controller)
                  ..addListener(() {
                    if (controller.isReady) {
                      controller.invalidate();
                    }
                  });
                refresh();
              },
              paper: p,
              active: player.playing,
              read: tapToRead
                  ? (i) {
                      p.data.remove('selected');
                      player.jump(p, i, prefs, play: true);
                    }
                  : null,
              key: ValueKey(p.id),
            ),
          ),
        ],
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: Column(
          children: [
            if ((p.data['ocr'] as List?)?.isNotEmpty == true)
              const Text('OCR text · confirm numbers against the PDF'),
            if ((p.data['missing'] as List?)?.isNotEmpty == true)
              Text("No text on pages ${p.data['missing'].join(', ')}"),
            if (p.blocks.length == 1)
              const Text('No readable body text found. Use the original PDF.'),
            if (p.data['selected'] != null)
              TextButton(
                onPressed: modes,
                child: const Text('Selected sections · change'),
              ),
            Expanded(
              child: ScrollablePositionedList.builder(
                itemScrollController: scroll,
                itemPositionsListener: visible,
                initialScrollIndex: player.playing
                    ? p.index
                    : (p.data['visual'] ?? p.index),
                padding: EdgeInsets.symmetric(
                  vertical: 24,
                  horizontal: phone ? 8 : 32,
                ),
                itemCount: p.blocks.length,
                itemBuilder: (_, i) {
                  final b = p.blocks[i], m = p.marks['$i'] ?? {};
                  final active = p.index == i;
                  final text = spoken(b, prefs);
                  final heading = b['kind'] == 'heading';
                  return Material(
                    color: active
                        ? colors.primaryContainer
                        : m['Highlight'] == true
                        ? colors.tertiaryContainer
                        : colors.surface,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      onTap: () {
                        if (!player.sequence(p).contains(i)) {
                          p.data.remove('selected');
                        }
                        player.jump(p, i, prefs, play: true);
                      },
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (i == 0 || heading)
                                    Text(
                                      'PAGE ${b['page']}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        letterSpacing: 1.6,
                                        color: colors.primary,
                                      ),
                                    ),
                                  Text(
                                    text.isEmpty
                                        ? '[Skipped · ${b['kind']}]'
                                        : text,
                                    style: TextStyle(
                                      fontFamily: 'serif',
                                      height: 1.55,
                                      fontSize: i == 0
                                          ? 30
                                          : heading
                                          ? 24
                                          : 19,
                                      fontWeight: heading || i == 0
                                          ? FontWeight.bold
                                          : null,
                                      decoration: m['Underline'] == true
                                          ? TextDecoration.underline
                                          : null,
                                    ),
                                  ),
                                  if (m['note'] != null)
                                    Text(
                                      m['note'],
                                      style: TextStyle(color: colors.primary),
                                    ),
                                ],
                              ),
                            ),
                            menu(
                              'Paragraph actions',
                              [
                                'Bookmark',
                                'Highlight',
                                'Underline',
                                'Note',
                                'Edit speech',
                                'Reset speech',
                              ],
                              (s) => annotate(p, i, s),
                              symbol: m['Bookmark'] == true
                                  ? Icons.bookmark
                                  : Icons.more_horiz,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
