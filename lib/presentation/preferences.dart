part of 'workspace.dart';

extension _Preferences on _Desk {
  Widget pack(Model m, LocalVoice voice) {
    final installed = m.folder(voice.models).existsSync();
    final active = downloading == m;
    return ListTile(
      title: Text(m.label),
      subtitle: active
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  fraction >= 1
                      ? 'Verifying and unpacking…'
                      : '${(100 * fraction).floor()}%',
                ),
                LinearProgressIndicator(value: fraction >= 1 ? null : fraction),
              ],
            )
          : Text(
              installed
                  ? 'Installed · ${m.count} local voice(s)'
                  : '${(m.bytes / 1000000).ceil()} MB · English · CPU',
            ),
      trailing: TextButton(
        onPressed: downloading != null
            ? null
            : () => safe(() async {
                if (installed) {
                  if (!await confirm(
                    context,
                    'Remove ${m.label} from this device?',
                  )) {
                    return;
                  }
                  await player.pause();
                  await voice.remove(m);
                  if (Model.from(prefs['voice']) == m) setting('voice', null);
                  refresh();
                  return;
                }
                if (!await confirm(
                  context,
                  'Download ${m.label} from k2-fsa/sherpa-onnx on GitHub? The download uses ${(m.bytes / 1000000).ceil()} MB. Allow 500 MB free during installation. Only model files are requested.',
                )) {
                  return;
                }
                refresh(() {
                  downloading = m;
                  fraction = 0;
                });
                try {
                  await m.download(voice.models, (v) {
                    if (v - fraction >= .01 || v == 1) {
                      refresh(() => fraction = v);
                    }
                  });
                  await player.pause();
                  setting('voice', m.voices.first);
                  notice('Voice installed and selected');
                } finally {
                  refresh(() => downloading = null);
                }
              }),
        child: Text(installed ? 'Remove' : 'Install'),
      ),
    );
  }

  Widget option(String name, String key, List<String> entries) => ListTile(
    title: Text(name),
    trailing: DropdownButton<String>(
      value: prefs[key] ?? entries.first,
      items: [
        for (final e in entries) DropdownMenuItem(value: e, child: Text(e)),
      ],
      onChanged: (s) => setting(key, s),
    ),
  );
  Future<void> voicePicker() => safe(() async {
    final voices = await widget.app.voice.voices();
    if (voices.isEmpty) {
      notice('No offline voices installed');
      return;
    }
    if (!mounted) return;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Local voices'),
        children: [
          for (final v in voices)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, v),
              child: Text(v),
            ),
        ],
      ),
    );
    if (result != null) setting('voice', result);
  });
  Future<void> snapshot(bool restore, {bool zip = false}) => safe(() async {
    if (restore &&
        !await confirm(
          context,
          'Replace the entire library and settings? Only use a trusted Reader backup.',
        )) {
      return;
    }
    String? directory;
    if (!zip) {
      directory = await FilePicker.platform.getDirectoryPath();
      if (directory == null) return;
    }
    refresh(() => busy = true);
    try {
      if (restore) {
        await player.pause();
        if (zip) {
          final path = (await FilePicker.platform.pickFiles(
            type: FileType.custom,
            allowedExtensions: ['zip'],
          ))?.files.single.path;
          if (path == null) return;
          await db.importZip(File(path));
        } else {
          await db.restore(Directory(directory!));
        }
        player.current = null;
        current = db.papers[prefs['current']];
        choose('All papers');
        widget.theme();
        notice('Library restored');
      } else {
        if (zip) {
          final tmp = await Directory.systemTemp.createTemp('export');
          try {
            final archive = File('${tmp.path}/reader.zip');
            await db.exportZip(archive);
            if (Platform.isAndroid &&
                await archive.length() > 128 * 1024 * 1024) {
              throw StateError('Android export limit is 128 MiB');
            }
            final path = await FilePicker.platform.saveFile(
              fileName: 'research-library.zip',
              bytes: Platform.isAndroid ? await archive.readAsBytes() : null,
            );
            if (path == null) return;
            if (!Platform.isAndroid) await archive.copy(path);
            notice('Saved portable backup');
          } finally {
            await tmp.delete(recursive: true);
          }
          return;
        }
        final dir = await db.backup(Directory(directory!));
        notice('Saved to ${dir.path}');
      }
    } finally {
      refresh(() => busy = false);
    }
  });
  Widget preferences() => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ListTile(
            title: const Text('Appearance'),
            trailing: DropdownButton<int>(
              value: prefs['theme'] ?? 0,
              items: [
                for (final t in ThemeMode.values)
                  DropdownMenuItem(value: t.index, child: Text(t.name)),
              ],
              onChanged: (i) => setting('theme', i),
            ),
          ),
          const Divider(),
          if (widget.app.voice case final LocalVoice voice) ...[
            const ListTile(
              title: Text('Optional neural voices'),
              subtitle: Text('Sherpa-ONNX · downloaded once, then offline'),
            ),
            for (final m in Model.values) pack(m, voice),
          ],

          ListTile(
            title: Text(
              Platform.isLinux
                  ? 'eSpeak NG · local'
                  : 'Installed system voices',
            ),
            subtitle: Text(prefs['voice'] ?? 'Default English'),
            onTap: voicePicker,
            trailing: icon(
              'Preview voice',
              Icons.volume_up,
              () => safe(() async {
                await player.pause();
                await widget.app.voice.say(
                  'Research Reader by Utsav. Read research naturally.',
                  prefs,
                );
              }),
            ),
          ),
          for (final key in ['speed', 'volume'])
            ListTile(
              title: Text('$key · ${(prefs[key] ?? 1.0).toStringAsFixed(1)}'),
              subtitle: Slider(
                value: prefs[key] ?? 1.0,
                min: key == 'speed' ? 0.5 : 0,
                max: key == 'speed' ? 2 : 1,
                divisions: key == 'speed' ? 15 : 10,
                onChanged: (v) => setting(key, v),
              ),
            ),
          option('Equations', 'math', ['Skip', 'Announce', 'Simple']),
          ListTile(
            title: const Text('Custom pronunciation'),
            subtitle: Text((prefs['terms'] ?? {}).keys.join(' · ')),
            trailing: const Icon(Icons.add),
            onTap: () async {
              final r = await editFields(
                context,
                'Leave speech blank to remove',
                {'term': '', 'speech': ''},
              );
              if (r == null || r['term'] == '') return;
              final terms = Json.from(prefs['terms'] ?? {});
              if (r['speech'] == '') {
                terms.remove(r['term']);
              } else {
                terms[r['term']] = r['speech'];
              }
              setting('terms', terms);
            },
          ),
          if (widget.app.voice case final LocalVoice voice)
            ListTile(
              title: const Text('Clear generated audio'),
              onTap: () => safe(() async {
                await player.pause();
                final dir = voice.cache;
                if (await dir.exists()) {
                  await for (final f in dir.list(followLinks: false)) {
                    if (f is File && f.path.endsWith('.wav')) await f.delete();
                  }
                }
                db.clearAudioIndex();
                notice('Audio cache cleared');
              }),
            ),
          const Divider(),
          if (!Platform.isAndroid) ...[
            ListTile(
              title: const Text('Back up library'),
              subtitle: const Text(
                'Includes copies of linked PDFs. Keep the folder private.',
              ),
              leading: const Icon(Icons.save_alt),
              onTap: busy ? null : () => snapshot(false),
            ),
            ListTile(
              title: const Text('Restore from backup folder'),
              leading: const Icon(Icons.restore),
              onTap: busy ? null : () => snapshot(true),
            ),
          ],
          ListTile(
            title: const Text('Export library ZIP'),
            subtitle: const Text(
              'Includes PDFs and private notes. Store securely.',
            ),
            leading: const Icon(Icons.archive_outlined),
            onTap: busy ? null : () => snapshot(false, zip: true),
          ),
          ListTile(
            title: const Text('Restore library ZIP'),
            leading: const Icon(Icons.unarchive_outlined),
            onTap: busy ? null : () => snapshot(true, zip: true),
          ),
          const AboutListTile(
            applicationName: 'Research Reader by Utsav',
            applicationVersion: '0.2.0 · Development build',
            applicationLegalese: 'Read research. Naturally.',
          ),
        ],
      ),
    ),
  );
}
