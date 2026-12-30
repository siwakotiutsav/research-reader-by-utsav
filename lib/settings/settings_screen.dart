import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../ai_engine/android_litert_lm_service.dart';
import '../ai_engine/android_mlkit_genai_service.dart';
import '../ai_engine/ollama_service.dart';
import '../ai_engine/widgets/narration_ai_download_card.dart';
import '../audio_player/audio_cache_manager.dart';
import '../audio_player/narration_controller.dart';
import '../backup/backup_service.dart';
import '../core/constants/app_constants.dart';
import '../core/models/app_settings.dart';
import '../design_system/color_palettes.dart';
import '../design_system/widgets/brand_logo.dart';
import '../design_system/widgets/palette_switcher_button.dart';
import '../library/library_controller.dart';
import '../reading_engine/pronunciation_dictionary.dart';
import '../speech_engine/model_download_manager.dart';
import '../speech_engine/widgets/kokoro_setup_dialog.dart';
import '../updater/github_updater.dart';
import '../updater/update_dialog.dart';
import 'reading_rules_screen.dart';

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
  bool _pullingOllamaModel = false;
  double _ollamaPullFraction = 0.0;
  String _ollamaPullStage = '';
  AiCoreStatusResult? _aiCoreStatus;
  LiteRtModelStatus? _liteRtStatus;
  bool _checkingAiCore = false;
  bool _downloadingLiteRt = false;
  double _liteRtProgress = 0.0;
  String _liteRtStage = '';
  bool _checkingUpdate = false;
  String? _updateStatusMessage;
  late final TextEditingController _lanOllamaController;

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  @override
  void initState() {
    super.initState();
    _lanOllamaController = TextEditingController(
      text: context
          .read<LibraryController>()
          .settings
          .narration
          .androidLanOllamaUrl,
    );
    _refreshVoiceAndCacheState();
    if (_isAndroid) {
      _checkAiCore();
    }
  }

  @override
  void dispose() {
    _lanOllamaController.dispose();
    super.dispose();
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
      await narration.warmupPlatformAi();
    }
  }

  Future<void> _pullOllamaModel(String model) async {
    final ollama = context.read<OllamaAiService>();
    final library = context.read<LibraryController>();
    final narration = context.read<NarrationController>();
    setState(() {
      _pullingOllamaModel = true;
      _ollamaPullFraction = 0.02;
      _ollamaPullStage = 'Pulling $model...';
    });
    try {
      await ollama.pullModel(
        model: model,
        baseUrl: library.settings.narration.ollamaBaseUrl,
        onProgress: (p) {
          if (mounted) {
            setState(() {
              _ollamaPullFraction = p.fraction;
              _ollamaPullStage = p.status;
            });
          }
        },
      );
      final updatedNarration = library.settings.narration.copyWith(
        enableAiSmartReading: true,
        ollamaModel: model,
      );
      await library.updateSettings(
        library.settings.copyWith(narration: updatedNarration),
      );
      narration.updateSettings(updatedNarration);
      await _detectOllama();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$model pulled and ready for Smart Narration.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Could not pull $model: $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _pullingOllamaModel = false);
      }
    }
  }

  Future<void> _checkAiCore({bool triggerDownload = false}) async {
    final mlKit = context.read<AndroidMlKitGenAiService>();
    final liteRt = context.read<AndroidLiteRtLmService>();
    final narration = context.read<NarrationController>();
    setState(() => _checkingAiCore = true);
    try {
      final result = triggerDownload
          ? await mlKit.downloadFeature()
          : await mlKit.checkStatus();
      final rtStatus = await liteRt.getStatus();
      if (result.isReady) {
        await mlKit.warmup();
      } else if (rtStatus.installed && !rtStatus.initialized) {
        await liteRt.initialize();
      }
      await narration.warmupPlatformAi();
      if (mounted) {
        setState(() {
          _aiCoreStatus = result;
          _liteRtStatus = rtStatus;
          _checkingAiCore = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _checkingAiCore = false);
    }
  }

  Future<void> _downloadGemma3LiteRt() async {
    final liteRt = context.read<AndroidLiteRtLmService>();
    final narration = context.read<NarrationController>();
    setState(() {
      _downloadingLiteRt = true;
      _liteRtProgress = 0.02;
      _liteRtStage = 'Downloading Gemma 3 1B (LiteRT-LM)...';
    });
    try {
      final st = await liteRt.downloadModel(
        onProgress: (p) {
          if (mounted) {
            setState(() {
              _liteRtProgress = p.fraction;
              _liteRtStage = p.stage;
            });
          }
        },
      );
      await narration.warmupPlatformAi();
      if (mounted) {
        setState(() {
          _liteRtStatus = st;
          _downloadingLiteRt = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _downloadingLiteRt = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('LiteRT-LM Gemma 3 1B download: $e')),
        );
      }
    }
  }

  Future<void> _importLocalLiteRtModel() async {
    final liteRt = context.read<AndroidLiteRtLmService>();
    final narration = context.read<NarrationController>();
    final picked = await FilePicker.platform.pickFiles(type: FileType.any);
    final path = picked?.files.single.path;
    if (path == null || path.isEmpty) return;
    setState(() {
      _downloadingLiteRt = true;
      _liteRtProgress = 0.5;
      _liteRtStage = 'Importing local .litertlm model...';
    });
    try {
      final st = await liteRt.importLocalModelFile(path);
      await narration.warmupPlatformAi();
      if (mounted) {
        setState(() {
          _liteRtStatus = st;
          _downloadingLiteRt = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _downloadingLiteRt = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Import failed: $e')));
      }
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
      setState(
        () => _updateStatusMessage =
            '${result.error} (${result.diagnosticSummary})',
      );
      return;
    }
    if (result.isUpdateAvailable) {
      await showDialog<void>(
        context: context,
        builder: (_) => UpdateAvailableDialog(result: result, updater: updater),
      );
    } else {
      setState(() {
        _updateStatusMessage = 'Up to date · ${result.diagnosticSummary}';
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
    late final BackupSummary summary;
    Directory? staging;
    try {
      if (_isAndroid) {
        // The Android picker writes the supplied bytes to a document URI.
        staging = await Directory.systemTemp.createTemp('reader_backup_');
        final file = File('${staging.path}/library.zip');
        summary = await backup.exportBackup(destinationZipPath: file.path);
        final saved = await FilePicker.platform.saveFile(
          dialogTitle: 'Export Research Library Backup',
          fileName: 'research_reader_backup.zip',
          bytes: await file.readAsBytes(),
        );
        if (saved == null || saved.isEmpty) return;
      } else {
        final path = await FilePicker.platform.saveFile(
          dialogTitle: 'Export Research Library Backup',
          fileName: 'research_reader_backup.zip',
        );
        if (path == null || path.isEmpty) return;
        summary = await backup.exportBackup(destinationZipPath: path);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Backup failed. Keep your library and try another destination.',
            ),
          ),
        );
      }
      return;
    } finally {
      if (staging != null) await staging.delete(recursive: true);
    }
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
                                value: ThemeMode.light,
                                label: Text('Pure White'),
                              ),
                              ButtonSegment(
                                value: ThemeMode.dark,
                                label: Text('AMOLED Black'),
                              ),
                              ButtonSegment(
                                value: ThemeMode.system,
                                label: Text('System'),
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
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Color Palette (siwakotiutsav.com.np)',
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Prism is the default theme. Active palette styles the shell, toolbar, PDF viewer chrome, setup wizard, and live PDF sentence highlight tint.',
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: SiteColorPalettes.all.map((palette) {
                              final selected =
                                  settings.colorPaletteId == palette.id;
                              return InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () => library.updateSettings(
                                  settings.copyWith(colorPaletteId: palette.id),
                                ),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 160),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 11,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? theme.colorScheme.primaryContainer
                                              .withValues(alpha: 0.7)
                                        : theme
                                              .colorScheme
                                              .surfaceContainerHighest
                                              .withValues(alpha: 0.45),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: selected
                                          ? theme.colorScheme.primary
                                          : theme.colorScheme.outlineVariant,
                                      width: selected ? 1.8 : 1,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      PaletteSwatchDot(
                                        palette: palette,
                                        size: 15,
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        palette.label,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              fontWeight: selected
                                                  ? FontWeight.w700
                                                  : FontWeight.w500,
                                              color: selected
                                                  ? theme.colorScheme.primary
                                                  : theme.colorScheme.onSurface,
                                            ),
                                      ),
                                      if (palette.isPrism) ...[
                                        const SizedBox(width: 5),
                                        Text(
                                          '(Default)',
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                fontSize: 10,
                                                color: theme
                                                    .colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              );
                            }).toList(),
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
                      title: const Text('Invert PDF Page'),
                      value: settings.invertPdf(
                        Theme.of(context).brightness == Brightness.dark,
                      ),
                      onChanged: (v) => library.updateSettings(
                        settings.withInversion(
                          Theme.of(context).brightness == Brightness.dark,
                          v,
                        ),
                      ),
                    ),
                    SwitchListTile(
                      title: const Text('Skip Footnotes'),
                      value: nSet.skipFootnotes,
                      onChanged: (v) =>
                          saveNarration(nSet.copyWith(skipFootnotes: v)),
                    ),
                    SwitchListTile(
                      title: const Text('Read figure captions'),
                      subtitle: const Text(
                        'Use the authors’ words without interpreting the image.',
                      ),
                      value: !nSet.skipFigureCaptions,
                      onChanged: (v) =>
                          saveNarration(nSet.copyWith(skipFigureCaptions: !v)),
                    ),
                    SwitchListTile(
                      title: const Text('Read table captions'),
                      value: !nSet.skipTables,
                      onChanged: (v) =>
                          saveNarration(nSet.copyWith(skipTables: !v)),
                    ),
                    SwitchListTile(
                      title: const Text('Brief table summaries'),
                      subtitle: const Text(
                        'Add the range of a clearly labelled numeric column when available. Never read raw cells.',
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
                        'Skip Acknowledgments, Funding, Conflict of Interest & Appendix',
                      ),
                      subtitle: const Text(
                        'Skipped by default for fluent research listening; toggle off to read trailing sections',
                      ),
                      value: nSet.skipTrailingBoilerplateSections,
                      onChanged: (v) => saveNarration(
                        nSet.copyWith(skipTrailingBoilerplateSections: v),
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
                      leading: const Icon(Icons.tune_rounded),
                      title: const Text('Granular Reading Rules'),
                      subtitle: const Text(
                        'Presets (Full Paper, Quick Brief, Podcast), per-section rules, safety & podcast tone',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const ReadingRulesScreen(),
                        ),
                      ),
                    ),
                    const Divider(),
                    ListTile(
                      title: const Text('Equations · Explain uses local rules'),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: SegmentedButton<EquationReadingMode>(
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(
                                value: EquationReadingMode.explain,
                                label: Text('Explain'),
                              ),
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
                    const Divider(),
                    SwitchListTile(
                      title: const Text('Smart preparation'),
                      subtitle: const Text(
                        'Prepare up to 15 seconds of speech as the paper opens. Play waits at most 20 seconds from preparation start for this reserve. Tap Play now to skip the wait. Turn off for instant streaming.',
                      ),
                      value: nSet.smartPreparation,
                      onChanged: nSet.downloadFullAudioForOffline
                          ? null
                          : (v) => saveNarration(
                              nSet.copyWith(smartPreparation: v),
                            ),
                    ),
                    const Divider(),
                    SwitchListTile(
                      title: const Text('Download Full Audio for Offline'),
                      subtitle: const Text(
                        'Prepare the whole paper instead of a short buffer. Useful when synthesis is slower than playback.',
                      ),
                      value: nSet.downloadFullAudioForOffline,
                      onChanged: (v) {
                        saveNarration(
                          nSet.copyWith(downloadFullAudioForOffline: v),
                        );
                        if (v && narration.hasActivePaper) {
                          narration.downloadFullPaperForOffline(
                            startIndex: narration.currentIndex,
                          );
                        }
                      },
                    ),
                    const Divider(),
                    ListTile(
                      title: Text(
                        'Parallel Offline-Download Workers (${nSet.parallelSynthesisWorkers == 0 ? 'Auto' : '${nSet.parallelSynthesisWorkers} workers'})',
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: SegmentedButton<int>(
                          showSelectedIcon: false,
                          segments: _isAndroid
                              ? const [
                                  ButtonSegment(value: 0, label: Text('Auto')),
                                  ButtonSegment(value: 1, label: Text('1')),
                                  ButtonSegment(value: 2, label: Text('2')),
                                ]
                              : const [
                                  ButtonSegment(value: 0, label: Text('Auto')),
                                  ButtonSegment(value: 2, label: Text('2')),
                                  ButtonSegment(value: 3, label: Text('3')),
                                  ButtonSegment(value: 4, label: Text('4')),
                                ],
                          selected: {
                            _isAndroid && nSet.parallelSynthesisWorkers > 2
                                ? 2
                                : nSet.parallelSynthesisWorkers,
                          },
                          onSelectionChanged: (s) {
                            saveNarration(
                              nSet.copyWith(parallelSynthesisWorkers: s.first),
                            );
                          },
                        ),
                      ),
                    ),
                    if (!_isAndroid)
                      SwitchListTile(
                        title: const Text(
                          'Advanced Desktop Layout (PyMuPDF 2.0 GNN / Marker / MinerU)',
                        ),
                        subtitle: const Text(
                          'Uses locally installed PyMuPDF 2.0 GNN layout or Marker/MinerU for heavy scanned PDFs and complex tables; falls back cleanly to built-in 2-Pass XY-Cut + Tall-Box PDFium engine',
                        ),
                        value: nSet.useAdvancedDesktopLayout,
                        onChanged: (v) => saveNarration(
                          nSet.copyWith(useAdvancedDesktopLayout: v),
                        ),
                      ),
                  ],
                ),
              ),

              const SizedBox(height: 22),
              // 3. PLATFORM-AWARE SMART NARRATION AI + EXPLICIT AI STATUS BADGE
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _isAndroid
                          ? 'Smart Narration AI (Android · AICore & LiteRT-LM)'
                          : 'Smart Narration AI (Desktop · Local Ollama Qwen3)',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  Chip(
                    avatar: Icon(
                      narration.aiDiagnostic.isAiActive
                          ? Icons.check_circle_rounded
                          : Icons.info_outline_rounded,
                      size: 16,
                      color: narration.aiDiagnostic.isAiActive
                          ? theme.colorScheme.secondary
                          : theme.colorScheme.primary,
                    ),
                    label: Text(narration.aiDiagnostic.statusLabel),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                narration.aiDiagnostic.details,
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 10),
              Card(
                child: Column(
                  children: [
                    SwitchListTile(
                      title: const Text('Enable Per-Chunk Smart Narration AI'),
                      subtitle: Text(
                        _isAndroid
                            ? 'Priority: AICore (Pixel 10 Pro) → LiteRT-LM Gemma 3 1B (Tab S10 FE) → Optional LAN Ollama → Deterministic Sanitizer'
                            : (_ollamaStatus == null
                                  ? 'Tap "Detect Ollama" to check local Qwen3 models'
                                  : (_ollamaStatus!.isAvailable
                                        ? 'Ollama connected · ${_ollamaStatus!.installedModels.length} local models found'
                                        : (_ollamaStatus!.error ??
                                              'Ollama offline — using Deterministic Sanitizer'))),
                      ),
                      value: nSet.enableAiSmartReading,
                      onChanged: (v) async {
                        saveNarration(nSet.copyWith(enableAiSmartReading: v));
                        await narration.warmupPlatformAi();
                      },
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(14, 4, 14, 12),
                      child: NarrationAiDownloadCard(),
                    ),
                    if (_isAndroid) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'AICore: ${_aiCoreStatus?.status.name ?? 'checking...'} · LiteRT-LM Gemma 3 1B: ${_liteRtStatus?.installed == true ? 'Installed (${_liteRtStatus!.backend})' : 'Not downloaded'}',
                              style: theme.textTheme.bodySmall,
                            ),
                            const SizedBox(height: 8),
                            if (_downloadingLiteRt) ...[
                              LinearProgressIndicator(value: _liteRtProgress),
                              const SizedBox(height: 4),
                              Text(
                                '${(_liteRtProgress * 100).round()}% · $_liteRtStage',
                                style: theme.textTheme.bodySmall,
                              ),
                            ] else
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  OutlinedButton.icon(
                                    onPressed: _checkingAiCore
                                        ? null
                                        : () => _checkAiCore(
                                            triggerDownload: false,
                                          ),
                                    icon: const Icon(
                                      Icons.memory_rounded,
                                      size: 17,
                                    ),
                                    label: const Text('Check AI Status'),
                                  ),
                                  if (_aiCoreStatus?.status ==
                                      AiCoreFeatureStatus.downloadable)
                                    FilledButton.tonalIcon(
                                      onPressed: _checkingAiCore
                                          ? null
                                          : () => _checkAiCore(
                                              triggerDownload: true,
                                            ),
                                      icon: const Icon(
                                        Icons.download_for_offline_outlined,
                                        size: 17,
                                      ),
                                      label: const Text(
                                        'Download AICore Adapter',
                                      ),
                                    ),
                                  if (_liteRtStatus?.installed != true) ...[
                                    FilledButton.tonalIcon(
                                      onPressed: _downloadGemma3LiteRt,
                                      icon: const Icon(
                                        Icons.download_rounded,
                                        size: 17,
                                      ),
                                      label: const Text(
                                        'Download Gemma 3 1B (~555 MB)',
                                      ),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed: _importLocalLiteRtModel,
                                      icon: const Icon(
                                        Icons.folder_open_rounded,
                                        size: 17,
                                      ),
                                      label: const Text('Import .litertlm'),
                                    ),
                                  ] else
                                    OutlinedButton.icon(
                                      onPressed: () async {
                                        await context
                                            .read<AndroidLiteRtLmService>()
                                            .deleteModel();
                                        await _checkAiCore();
                                      },
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 17,
                                      ),
                                      label: const Text('Remove Gemma 3 1B'),
                                    ),
                                ],
                              ),
                          ],
                        ),
                      ),
                      const Divider(),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                        child: TextField(
                          controller: _lanOllamaController,
                          decoration: const InputDecoration(
                            labelText: 'Optional LAN Ollama URL (Wi-Fi)',
                            hintText: 'http://192.168.1.50:11434',
                            helperText: 'Optional desktop Ollama fallback when AICore is unavailable',
                          ),
                          onSubmitted: (v) => saveNarration(
                            nSet.copyWith(androidLanOllamaUrl: v.trim()),
                          ),
                          onChanged: (v) => saveNarration(
                            nSet.copyWith(androidLanOllamaUrl: v.trim()),
                          ),
                        ),
                      ),
                    ] else ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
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
                                        saveNarration(
                                          nSet.copyWith(ollamaModel: m),
                                        );
                                      }
                                    },
                                  ),
                                ),
                                const SizedBox(width: 10),
                                OutlinedButton.icon(
                                  onPressed: _checkingOllama
                                      ? null
                                      : _detectOllama,
                                  icon: _checkingOllama
                                      ? const SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.radar_rounded,
                                          size: 18,
                                        ),
                                  label: const Text('Detect Ollama'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            if (_pullingOllamaModel) ...[
                              LinearProgressIndicator(
                                value: _ollamaPullFraction,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${(_ollamaPullFraction * 100).round()}% · $_ollamaPullStage',
                                style: theme.textTheme.bodySmall,
                              ),
                            ] else
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  FilledButton.tonalIcon(
                                    onPressed: () => _pullOllamaModel(
                                      AppConstants.recommendedQwenModel,
                                    ),
                                    icon: const Icon(
                                      Icons.download_rounded,
                                      size: 16,
                                    ),
                                    label: const Text(
                                      'Pull qwen3:8b (~5.2 GB)',
                                    ),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: () => _pullOllamaModel(
                                      AppConstants.lightweightQwenModel,
                                    ),
                                    icon: const Icon(
                                      Icons.download_rounded,
                                      size: 16,
                                    ),
                                    label: const Text(
                                      'Pull qwen3:4b (~2.5 GB)',
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ],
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
                        builder: (_) => const FirstRunSetupWizardDialog(),
                      );
                      await _refreshVoiceAndCacheState();
                    },
                    icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
                    label: const Text('Setup Wizard'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                _isAndroid
                    ? 'Kokoro-ONNX INT8 (af_heart) runs via XNNPACK Execution Provider on performance cores with instant zero-reload voice switching.'
                    : 'Kokoro-ONNX (af_heart) is the default preferred voice. All Kokoro v1.0 voices share one singleton in-memory model for instant non-blocking voice switching.',
                style: theme.textTheme.bodySmall,
              ),
              if (_isAndroid) ...[
                const SizedBox(height: 8),
                Card(
                  child: SwitchListTile(
                    title: const Text(
                      'Experimental Android NNAPI / GPU Execution Provider',
                    ),
                    subtitle: const Text(
                      'Default OFF (recommended: XNNPACK on CPU performance cores). Enable only for testing hardware delegation.',
                    ),
                    value: nSet.androidExperimentalNnapi,
                    onChanged: (v) async {
                      saveNarration(nSet.copyWith(androidExperimentalNnapi: v));
                      await narration.prewarmActiveVoice();
                    },
                  ),
                ),
              ],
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
