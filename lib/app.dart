import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'ai_engine/android_litert_lm_service.dart';
import 'ai_engine/android_mlkit_genai_service.dart';
import 'ai_engine/local_gguf_llm_service.dart';
import 'ai_engine/ollama_service.dart';
import 'ai_engine/secure_token_storage.dart';
import 'audio_player/audio_cache_manager.dart';
import 'audio_player/narration_controller.dart';
import 'backup/backup_service.dart';
import 'core/constants/app_constants.dart';
import 'design_system/app_theme.dart';
import 'documents/import_service.dart';
import 'library/library_controller.dart';
import 'library/widgets/library_shell.dart';
import 'speech_engine/model_download_manager.dart';
import 'storage/database_helper.dart';
import 'storage/repositories/research_repository.dart';
import 'updater/github_updater.dart';

class ResearchReaderApp extends StatefulWidget {
  const ResearchReaderApp({
    super.key,
    this.initialFilePaths = const [],
    this.databaseHelper,
    this.enablePlatformAudio = true,
    this.enableStartupChecks = true,
  });

  final List<String> initialFilePaths;
  final DatabaseHelper? databaseHelper;
  final bool enablePlatformAudio;
  final bool enableStartupChecks;

  @override
  State<ResearchReaderApp> createState() => _ResearchReaderAppState();
}

class _ResearchReaderAppState extends State<ResearchReaderApp> {
  late final DatabaseHelper _dbHelper;
  late final ResearchRepository _repository;
  late final DocumentImportService _importService;
  late final VoiceModelManager _voiceModelManager;
  late final AudioCacheManager _audioCacheManager;
  late final BackupService _backupService;
  late final OllamaAiService _ollamaService;
  late final SecureTokenStorage _secureTokenStorage;
  late final AndroidMlKitGenAiService _mlKitGenAiService;
  late final AndroidLiteRtLmService _liteRtLmService;
  late final LocalGgufLlmService _localGgufService;
  late final GitHubUpdater _updater;
  late final LibraryController _libraryController;
  late final NarrationController _narrationController;

  @override
  void initState() {
    super.initState();
    _dbHelper = widget.databaseHelper ?? DatabaseHelper();
    _repository = ResearchRepository(_dbHelper);
    _importService = DocumentImportService(repository: _repository);
    _voiceModelManager = VoiceModelManager();
    _audioCacheManager = AudioCacheManager(_repository);
    _backupService = BackupService(_repository);
    _ollamaService = OllamaAiService();
    _secureTokenStorage = SecureTokenStorage();
    _mlKitGenAiService = AndroidMlKitGenAiService();
    _liteRtLmService = AndroidLiteRtLmService(
      tokenStorage: _secureTokenStorage,
    );
    _localGgufService = LocalGgufLlmService();
    _updater = GitHubUpdater();
    _libraryController = LibraryController(
      repository: _repository,
      importService: _importService,
    );
    _narrationController = NarrationController(
      repository: _repository,
      audioCache: _audioCacheManager,
      voiceModelManager: _voiceModelManager,
      ollamaService: _ollamaService,
      mlKitGenAiService: _mlKitGenAiService,
      liteRtLmService: _liteRtLmService,
      localGgufService: _localGgufService,
      enablePlatformAudio: widget.enablePlatformAudio,
    );

    _bootstrap();
  }

  Future<void> _bootstrap() async {
    try {
      await _libraryController.initialize(
        startWatching: widget.enableStartupChecks,
      );
    } catch (_) {
      if (!mounted) return;
      rethrow;
    }
    if (!mounted) return;
    _narrationController.updateSettings(_libraryController.settings.narration);

    // Pre-warm EVERYTHING at app launch (zero import lag):
    // 1. Academic PDF parser & sanitizer regexes
    // 2. Singleton Kokoro-ONNX (af_heart) + silent 1-word warmup synthesis
    // 3. Platform-native AI (Android AICore / LiteRT-LM / Desktop Ollama)
    if (widget.enableStartupChecks) {
      unawaited(_narrationController.prewarmAllAtLaunch());
      unawaited(_narrationController.warmupPlatformAi());
    }

    final pdfArgs = widget.initialFilePaths
        .where((p) => p.toLowerCase().endsWith('.pdf'))
        .toList();
    if (pdfArgs.isNotEmpty) {
      await _libraryController.importPdfPaths(pdfArgs);
    }
  }

  @override
  void dispose() {
    _narrationController.dispose();
    _localGgufService.dispose();
    _libraryController.dispose();
    if (widget.databaseHelper == null) {
      unawaited(_dbHelper.close());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<ResearchRepository>.value(value: _repository),
        Provider<VoiceModelManager>.value(value: _voiceModelManager),
        Provider<AudioCacheManager>.value(value: _audioCacheManager),
        Provider<BackupService>.value(value: _backupService),
        Provider<OllamaAiService>.value(value: _ollamaService),
        Provider<SecureTokenStorage>.value(value: _secureTokenStorage),
        Provider<AndroidMlKitGenAiService>.value(value: _mlKitGenAiService),
        Provider<AndroidLiteRtLmService>.value(value: _liteRtLmService),
        Provider<LocalGgufLlmService>.value(value: _localGgufService),
        Provider<GitHubUpdater>.value(value: _updater),
        ChangeNotifierProvider<LibraryController>.value(
          value: _libraryController,
        ),
        ChangeNotifierProvider<NarrationController>.value(
          value: _narrationController,
        ),
      ],
      child: Consumer<LibraryController>(
        builder: (context, library, _) {
          final settings = library.settings;
          return MaterialApp(
            title: AppConstants.appName,
            debugShowCheckedModeBanner: false,
            themeMode: settings.themeMode,
            theme: AppTheme.light(
              paletteId: settings.colorPaletteId,
              highContrast: settings.highContrast,
            ),
            darkTheme: AppTheme.dark(
              paletteId: settings.colorPaletteId,
              highContrast: settings.highContrast,
            ),
            builder: (context, child) {
              final mq = MediaQuery.of(context);
              return MediaQuery(
                data: mq.copyWith(
                  disableAnimations:
                      settings.reduceMotion || mq.disableAnimations,
                  textScaler: TextScaler.linear(
                    settings.fontScale.clamp(0.85, 1.4),
                  ),
                ),
                child: child ?? const SizedBox.shrink(),
              );
            },
            home: LibraryShell(enableStartupChecks: widget.enableStartupChecks),
          );
        },
      ),
    );
  }
}
