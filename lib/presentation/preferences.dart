part of 'workspace.dart';

extension _Preferences on _Desk {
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
  Future<void> snapshot(bool restore) => safe(() async {
    if (restore &&
        !await confirm(
          context,
          'Replace the entire library and settings? Only use a trusted Reader backup.',
        )) {
      return;
    }
    final directory = await FilePicker.platform.getDirectoryPath();
    if (directory == null) return;
    refresh(() => busy = true);
    try {
      if (restore) {
        await player.pause();
        await db.restore(Directory(directory));
        player.current = null;
        current = db.papers[prefs['current']];
        choose('All papers');
        widget.theme();
        notice('Library restored');
      } else {
        final dir = await db.backup(Directory(directory));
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
          if (Platform.isLinux)
            ListTile(
              title: const Text('Clear generated audio'),
              onTap: () => safe(() async {
                await player.pause();
                final dir =
                    (widget.app.voice as LinuxSpeech).generator.directory;
                if (await dir.exists()) {
                  await for (final f in dir.list(followLinks: false)) {
                    if (f is File && f.path.endsWith('.wav')) await f.delete();
                  }
                }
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
          ] else
            const ListTile(title: Text('Folder backup unavailable on Android')),
          const AboutListTile(
            applicationName: 'Research Reader by Utsav',
            applicationVersion: '0.1.0 · Development build',
            applicationLegalese: 'Read research. Naturally.',
          ),
        ],
      ),
    ),
  );
}
