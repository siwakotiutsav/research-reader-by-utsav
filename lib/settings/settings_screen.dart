import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../ai_engine/ollama_service.dart';
import '../audio_player/audio_cache_manager.dart';
import '../audio_player/narration_controller.dart';
import '../backup/backup_service.dart';
import '../core/constants/app_constants.dart';
import '../core/models/app_settings.dart';
import '../design_system/widgets/brand_logo.dart';
import '../library/library_controller.dart';
import '../reading_engine/pronunciation_dictionary.dart';
import '../speech_engine/model_download_manager.dart';
import '../speech_engine/widgets/kokoro_setup_dialog.dart';
import '../updater/github_updater.dart';
import '../updater/update_dialog.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.embeddedInTab = false});

  final bool embeddedInTab;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  List<VoiceProfile> _voices = const [];
  final Map<String, ModelDownloadProgress> _downloads = {};
  int _cacheBytes = 0;

  OllamaStatus? _ollamaStatus;
  bool _checkingOllama = false;
  bool _checkingUpdate = false;
  String? _updateStatusMessage;

  @override
  void initState() {
    super.initState();
    _refreshVoiceAndCacheState();
  }

  Future<void> _refreshVoiceAndCacheState() async {
    try {
      final manager = context.read<VoiceModelManager>();
      final cache = context.read<AudioCacheManager>();
      final voices = await manager.listProfilesWithInstallState();
      final bytes = await cache.getTotalCacheSizeBytes();
      if (mounted) {
        setState(() {
          _voices = voices;
          _cacheBytes = bytes;
        });
      }
    } catch (_) {}
  }

  Future<void> _detectOllama() async {
    final ollama = context.read<OllamaAiService>();
    final library = context.read<LibraryController>();
    final narration = context.read<NarrationController>();
    setState(() => _checkingOllama = true);
    final status = await ollama.detectLocalOllama(
      baseUrl: library.settings.narration.ollamaBaseUrl,
    );
    if (!mounted) return;
    setState(() {
      _checkingOllama = false;
      _ollamaStatus = status;
    });
    if (status.isAvailable && status.recommendedInstalledModel != null) {
      final updatedNarration = library.settings.narration.copyWith(
        ollamaModel: status.recommendedInstalledModel!,
      );
      await library.updateSettings(
        library.settings.copyWith(narration: updatedNarration),
      );
      narration.updateSettings(updatedNarration);
    }
  }

  Future<void> _checkForUpdates() async {
    final updater = context.read<GitHubUpdater>();
    setState(() {
      _checkingUpdate = true;
      _updateStatusMessage = null;
    });
    final result = await updater.checkForUpdates();
    if (!mounted) return;
    setState(() => _checkingUpdate = false);

    if (result.error != null) {
      setState(() => _updateStatusMessage = result.error);
      return;
    }
    if (result.isUpdateAvailable) {
      await showDialog<void>(
        context: context,
        builder: (_) => UpdateAvailableDialog(result: result, updater: updater),
      );
    } else {
      setState(() {
        _updateStatusMessage =
            'You are up to date (v${result.currentVersion}).';
      });
    }
  }

  Future<void> _downloadVoice(VoiceProfile voice) async {
    final manager = context.read<VoiceModelManager>();
    final narration = context.read<NarrationController>();
    narration.setDownloadingVoiceState(true);
    try {
      await manager.downloadAndInstall(
        voice,
        onProgress: (p) {
          if (mounted) {
            setState(() => _downloads[voice.id] = p);
          }
        },
      );
      narration.setDownloadingVoiceState(false);
      if (mounted) {
        setState(() => _downloads.remove(voice.id));
        await _refreshVoiceAndCacheState();
        await narration.prewarmActiveVoice();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Installed offline voice: ${voice.displayName}'),
            ),
          );
        }
      }
    } catch (e) {
      narration.setDownloadingVoiceState(false);
      if (mounted) {
        setState(() => _downloads.remove(voice.id));
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Voice download error: $e')));
      }
    }
  }

  Future<void> _deleteVoice(VoiceProfile voice) async {
    final manager = context.read<VoiceModelManager>();
    await manager.deleteModel(voice);
    await _refreshVoiceAndCacheState();
  }

  Future<void> _exportBackup() async {
    final backup = context.read<BackupService>();
    final path = await FilePicker.platform.saveFile(
      dialogTitle: 'Export Research Library Backup',
      fileName: 'research_reader_backup.zip',
    );
    if (path == null || path.isEmpty) return;
    final summary = await backup.exportBackup(destinationZipPath: path);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Backed up ${summary.papersCount} papers, ${summary.collectionsCount} collections, ${summary.notesCount} notes.',
          ),
        ),
      );
    }
  }

  Future<void> _restoreBackup() async {
    final backup = context.read<BackupService>();
    final library = context.read<LibraryController>();
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    final path = picked?.files.single.path;
    if (path == null || path.isEmpty) return;
    final summary = await backup.restoreBackup(path);
    await library.reloadAll();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Restored ${summary.papersCount} papers and ${summary.notesCount} notes.',
          ),
        ),
      );
    }
  }

  Future<void> _addCustomPronunciation(LibraryController library) async {
    final termCtrl = TextEditingController();
    final spokenCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Pronunciation Rule'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: termCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Scientific Term / Acronym',
                hintText: 'e.g., LoRA, fMRI, ResNet',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: spokenCtrl,
              decoration: const InputDecoration(
                labelText: 'Spoken Pronunciation',
                hintText: 'e.g., low rah, functional M R I, rez net',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok == true &&
        termCtrl.text.trim().isNotEmpty &&
        spokenCtrl.text.trim().isNotEmpty) {
      final updated = Map<String, String>.from(
        library.settings.narration.customPronunciations,
      );
      updated[termCtrl.text.trim()] = spokenCtrl.text.trim();
      final newSettings = library.settings.copyWith(
        narration: library.settings.narration.copyWith(
          customPronunciations: updated,
        ),
      );
      await library.updateSettings(newSettings);
      if (mounted) {
        context.read<NarrationController>().updateSettings(
          newSettings.narration,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final library = context.watch<LibraryController>();
    final narration = context.watch<NarrationController>();
    final settings = library.settings;
    final nSet = settings.narration;

    void saveNarration(NarrationSettings updated) {
      final newApp = settings.copyWith(narration: updated);
      library.updateSettings(newApp);
      narration.updateSettings(updated);
    }

    final ollamaModels = <String>{
      ...AppConstants.recommendedOllamaModels,
      ...?_ollamaStatus?.installedModels,
      nSet.ollamaModel,
    }.toList();

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.embeddedInTab,
        title: const Text('Settings, Voices & Updates'),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              // Branding Banner
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Row(
                    children: [
                      const Expanded(
                        child: BrandLogo(showTagline: true, iconSize: 44),
                      ),
                      Chip(label: Text('v${AppConstants.version}')),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // 1. APPEARANCE & ACCESSIBILITY
              Text(
                'Appearance & Accessibility',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 10),
              Card(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Theme Mode'),
                          const SizedBox(height: 8),
                          SegmentedButton<ThemeMode>(
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(
                                value: ThemeMode.system,
                                label: Text('System'),
                              ),
                              ButtonSegment(
                                value: ThemeMode.light,
                                label: Text('Light'),
                              ),
                              ButtonSegment(
                                value: ThemeMode.dark,
                                label: Text('Dark'),
                              ),
                            ],
                            selected: {settings.themeMode},
                            onSelectionChanged: (s) => library.updateSettings(
                              settings.copyWith(themeMode: s.first),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(),
                    SwitchListTile(
                      title: const Text('High Contrast Mode'),
                      subtitle: const Text(
                        'Stronger borders and foreground contrast',
                      ),
                      value: settings.highContrast,
                      onChanged: (v) => library.updateSettings(
                        settings.copyWith(highContrast: v),
                      ),
                    ),
                    SwitchListTile(
                      title: const Text('Reduced Motion'),
                      subtitle: const Text(
                        'Minimize transitions and scroll animations',
                      ),
                      value: settings.reduceMotion,
                      onChanged: (v) => library.updateSettings(
                        settings.copyWith(reduceMotion: v),
                      ),
                    ),
                    ListTile(
                      title: const Text('Clean Reading Font Size'),
                      subtitle: Slider(
                        value: settings.cleanViewFontSize,
                        min: 13,
                        max: 26,
                        divisions: 13,
                        label: '${settings.cleanViewFontSize.round()} pt',
                        onChanged: (v) => library.updateSettings(
                          settings.copyWith(cleanViewFontSize: v),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 22),
              // 2. SCIENTIFIC NARRATION & RESEARCH PAPER MODE
              Text(
                'Scientific Narration & Research Paper Mode',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 10),
              Card(
                child: Column(
                  children: [
                    SwitchListTile(
                      title: const Text('Research Paper Mode (Default)'),
                      subtitle: const Text(
                        'Reads Paper Title → "<First Author> et al." → Abstract (or First Section), skipping affiliations, emails & ORCIDs',
                      ),
                      value: nSet.researchPaperMode,
                      onChanged: (v) =>
                          saveNarration(nSet.copyWith(researchPaperMode: v)),
                    ),
                    SwitchListTile(
                      title: const Text('Figure & Table Spoken Summaries'),
                      subtitle: const Text(
                        'Skips raw table cells, highlights figure/table bounding boxes in the PDF, and speaks concise caption/AI summaries',
                      ),
                      value: nSet.summarizeFiguresAndTables,
                      onChanged: (v) => saveNarration(
                        nSet.copyWith(summarizeFiguresAndTables: v),
                      ),
                    ),
                    SwitchListTile(
                      title: const Text('Filter Bibliographic Citations'),
                      subtitle: const Text(
                        'Removes [12], [12, 15, 18], and (Author, 2021) interruptions while preserving numbers & grammar',
                      ),
                      value: nSet.skipCitations,
                      onChanged: (v) =>
                          saveNarration(nSet.copyWith(skipCitations: v)),
                    ),
                    SwitchListTile(
                      title: const Text(
                        'Stop Before References / Bibliography',
                      ),
                      value: nSet.skipReferencesSection,
                      onChanged: (v) => saveNarration(
                        nSet.copyWith(skipReferencesSection: v),
                      ),
                    ),
                    SwitchListTile(
                      title: const Text(
                        'Skip Running Headers, Footers, Watermarks & Page Numbers',
                      ),
                      value: nSet.skipHeadersFooters,
                      onChanged: (v) =>
                          saveNarration(nSet.copyWith(skipHeadersFooters: v)),
                    ),
                    const Divider(),
                    ListTile(
                      title: const Text('Equation Handling Mode'),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: SegmentedButton<EquationReadingMode>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(
                              value: EquationReadingMode.skip,
                              label: Text('Skip'),
                            ),
                            ButtonSegment(
                              value: EquationReadingMode.announce,
                              label: Text('Announce'),
                            ),
                            ButtonSegment(
                              value: EquationReadingMode.readSimple,
                              label: Text('Read Simple'),
                            ),
                          ],
                          selected: {nSet.equationMode},
                          onSelectionChanged: (s) => saveNarration(
                            nSet.copyWith(equationMode: s.first),
                          ),
                        ),
                      ),
                    ),
                    ListTile(
                      title: Text(
                        'Paragraph Pause (${nSet.paragraphPauseMs} ms)',
                      ),
                      subtitle: Slider(
                        value: nSet.paragraphPauseMs.toDouble(),
                        min: 200,
                        max: 1400,
                        divisions: 12,
                        onChanged: (v) => saveNarration(
                          nSet.copyWith(paragraphPauseMs: v.round()),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 22),
              // 3. FREE LOCAL AI (STAGE B — OLLAMA)
              Text(
                'Local AI Smart Reading (Free · Ollama)',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                'Optional Stage B preprocessing powered by local Ollama (no paid APIs). Summarizes figures & tables from context and gracefully falls back to Stage A when Ollama is offline.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 10),
              Card(
                child: Column(
                  children: [
                    SwitchListTile(
                      title: const Text('Enable Local AI Smart Reading'),
                      subtitle: Text(
                        _ollamaStatus == null
                            ? 'Tap "Detect Local Ollama" to check installed models'
                            : (_ollamaStatus!.isAvailable
                                  ? 'Ollama connected · ${_ollamaStatus!.installedModels.length} local models found'
                                  : (_ollamaStatus!.error ??
                                        'Ollama offline — using Stage A fallback')),
                      ),
                      value: nSet.enableAiSmartReading,
                      onChanged: (v) =>
                          saveNarration(nSet.copyWith(enableAiSmartReading: v)),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                      child: Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: nSet.ollamaModel,
                              decoration: const InputDecoration(
                                labelText: 'Local Ollama Model',
                              ),
                              items: ollamaModels
                                  .map(
                                    (m) => DropdownMenuItem(
                                      value: m,
                                      child: Text(m),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (m) {
                                if (m != null) {
                                  saveNarration(nSet.copyWith(ollamaModel: m));
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          OutlinedButton.icon(
                            onPressed: _checkingOllama ? null : _detectOllama,
                            icon: _checkingOllama
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.radar_rounded, size: 18),
                            label: const Text('Detect Ollama'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 22),
              // 4. OFFLINE VOICE MODELS (KOKORO af_heart DEFAULT)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Offline Text-to-Speech Voices',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      await showDialog<bool>(
                        context: context,
                        builder: (_) => const KokoroSetupDialog(),
                      );
                      await _refreshVoiceAndCacheState();
                    },
                    icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
                    label: const Text('Kokoro Setup Wizard'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Kokoro-ONNX (af_heart) is the default preferred voice. All Kokoro v1.0 voices share one singleton in-memory model for instant non-blocking voice switching.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 10),
              Card(
                child: Column(
                  children: _voices.map((voice) {
                    final selected = nSet.selectedVoiceId == voice.id;
                    final dl = _downloads[voice.id];
                    return ListTile(
                      leading: Icon(
                        selected
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_unchecked_rounded,
                        color: selected ? theme.colorScheme.primary : null,
                      ),
                      title: Text(voice.displayName),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(voice.subtitle),
                          const SizedBox(height: 2),
                          Text(
                            '${voice.language} · ${voice.license}${voice.downloadSizeMb > 0 ? ' · ${voice.downloadSizeMb.round()} MB' : ''}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 11.5,
                            ),
                          ),
                          if (dl != null) ...[
                            const SizedBox(height: 6),
                            LinearProgressIndicator(value: dl.fraction),
                            Text(dl.stage, style: theme.textTheme.bodySmall),
                          ],
                        ],
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (voice.isInstalled) ...[
                            IconButton(
                              tooltip: 'Preview voice',
                              icon: const Icon(
                                Icons.play_circle_outline_rounded,
                              ),
                              onPressed: () => narration.previewVoice(voice),
                            ),
                            if (voice.engineType !=
                                VoiceEngineType.systemNative)
                              IconButton(
                                tooltip: 'Delete downloaded model',
                                icon: const Icon(Icons.delete_outline_rounded),
                                onPressed: () => _deleteVoice(voice),
                              ),
                          ] else if (dl != null)
                            IconButton(
                              tooltip: 'Cancel download',
                              icon: const Icon(Icons.cancel_outlined),
                              onPressed: () => context
                                  .read<VoiceModelManager>()
                                  .cancelDownload(voice.id),
                            )
                          else
                            OutlinedButton.icon(
                              onPressed: () => _downloadVoice(voice),
                              icon: const Icon(
                                Icons.download_rounded,
                                size: 17,
                              ),
                              label: const Text('Download'),
                            ),
                        ],
                      ),
                      onTap: voice.isInstalled
                          ? () async {
                              final updated = nSet.copyWith(
                                selectedVoiceId: voice.id,
                              );
                              await library.updateSettings(
                                settings.copyWith(narration: updated),
                              );
                              await narration.setVoice(voice.id);
                            }
                          : null,
                    );
                  }).toList(),
                ),
              ),

              const SizedBox(height: 22),
              // 5. SCIENTIFIC PRONUNCIATION DICTIONARY
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Scientific Pronunciation Dictionary',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => _addCustomPronunciation(library),
                    icon: const Icon(Icons.add_rounded, size: 17),
                    label: const Text('Add Rule'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Built-in scientific terms (${PronunciationDictionary.defaultTerms.length}): EEG, ECG, MRI, FFT, GPU, CPU, CNN, RNN, DNA, AI, REM, NREM, and more.',
                        style: theme.textTheme.bodySmall,
                      ),
                      if (nSet.customPronunciations.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        const Divider(),
                        ...nSet.customPronunciations.entries.map(
                          (e) => ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text('${e.key}  →  "${e.value}"'),
                            trailing: IconButton(
                              icon: const Icon(Icons.close_rounded, size: 16),
                              onPressed: () {
                                final copy = Map<String, String>.from(
                                  nSet.customPronunciations,
                                )..remove(e.key);
                                saveNarration(
                                  nSet.copyWith(customPronunciations: copy),
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 22),
              // 6. SOFTWARE UPDATES (GITHUB AUTO-UPDATER)
              Text('Software Updates', style: theme.textTheme.titleMedium),
              const SizedBox(height: 10),
              Card(
                child: Column(
                  children: [
                    SwitchListTile(
                      title: const Text('Check for Updates on Startup'),
                      subtitle: const Text(
                        'Checks GitHub Releases (siwakotiutsav/research-reader-by-utsav) for new versions',
                      ),
                      value: settings.autoCheckUpdates,
                      onChanged: (v) => library.updateSettings(
                        settings.copyWith(autoCheckUpdates: v),
                      ),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.system_update_alt_rounded),
                      title: const Text(
                        'Current Version: v${AppConstants.version}',
                      ),
                      subtitle: Text(
                        _updateStatusMessage ?? 'Verify checksums and install new releases directly',
                      ),
                      trailing: FilledButton.tonal(
                        onPressed: _checkingUpdate ? null : _checkForUpdates,
                        child: _checkingUpdate
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('Check for Updates'),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 22),
              // 7. LOCAL STORAGE, BACKUP & PRIVACY
              Text(
                'Backup, Cache & Privacy',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 10),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.backup_outlined),
                      title: const Text('Export Full Library Backup (.zip)'),
                      subtitle: const Text(
                        'Includes SQLite metadata, collections, tags, notes, bookmarks, progress, and PDFs',
                      ),
                      trailing: OutlinedButton(
                        onPressed: _exportBackup,
                        child: const Text('Export'),
                      ),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.restore_rounded),
                      title: const Text('Restore Library from Backup (.zip)'),
                      trailing: OutlinedButton(
                        onPressed: _restoreBackup,
                        child: const Text('Restore'),
                      ),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.cleaning_services_outlined),
                      title: const Text('Offline Audio Cache'),
                      subtitle: Text(
                        '${(_cacheBytes / (1024 * 1024)).toStringAsFixed(1)} MB cached locally',
                      ),
                      trailing: TextButton(
                        onPressed: () async {
                          await context.read<AudioCacheManager>().clearAll();
                          await _refreshVoiceAndCacheState();
                        },
                        child: const Text('Clear Cache'),
                      ),
                    ),
                    const Divider(),
                    const ListTile(
                      leading: Icon(Icons.lock_outline_rounded),
                      title: Text('Local-First Privacy'),
                      subtitle: Text(
                        'Zero telemetry, zero paid APIs, and your research PDFs never leave your device.',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 28),
            ],
          ),
        ),
      ),
    );
  }
}
