import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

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

class ResearchReaderApp extends StatefulWidget {
  const ResearchReaderApp({
    super.key,
    this.initialFilePaths = const [],
    this.databaseHelper,
    this.enablePlatformAudio = true,
  });

  final List<String> initialFilePaths;
  final DatabaseHelper? databaseHelper;
  final bool enablePlatformAudio;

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
    _libraryController = LibraryController(
      repository: _repository,
      importService: _importService,
    );
    _narrationController = NarrationController(
      repository: _repository,
      audioCache: _audioCacheManager,
      voiceModelManager: _voiceModelManager,
      enablePlatformAudio: widget.enablePlatformAudio,
    );

    _bootstrap();
  }

  Future<void> _bootstrap() async {
    await _libraryController.initialize();
    _narrationController.updateSettings(_libraryController.settings.narration);

    // Handle PDFs opened from OS file manager arguments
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
    _libraryController.dispose();
    _dbHelper.close();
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
            theme: AppTheme.light(highContrast: settings.highContrast),
            darkTheme: AppTheme.dark(highContrast: settings.highContrast),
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
            home: const LibraryShell(),
          );
        },
      ),
    );
  }
}
