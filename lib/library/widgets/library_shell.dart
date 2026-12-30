import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../audio_player/narration_controller.dart';
import '../../audio_player/widgets/mini_audio_player.dart';
import '../../core/models/app_settings.dart';
import '../../core/models/paper.dart';
import '../../design_system/responsive_breakpoints.dart';
import '../../design_system/widgets/brand_logo.dart';
import '../../design_system/widgets/palette_switcher_button.dart';
import '../../pdf_viewer/reader_screen.dart';
import '../../settings/settings_screen.dart';
import '../../speech_engine/model_download_manager.dart';
import '../../speech_engine/widgets/kokoro_setup_dialog.dart';
import '../../updater/github_updater.dart';
import '../../updater/update_dialog.dart';
import '../library_controller.dart';
import 'left_navigation_panel.dart';
import 'paper_details_panel.dart';
import 'paper_list_panel.dart';

/// Adaptive multi-platform shell:
/// - Desktop (>= 1120px): Resizable & collapsible Zotero 3-panel layout
/// - Tablet (700–1119px): Adaptive 2-panel layout + slide-over detail sheet
/// - Phone (< 700px): Single-panel layout with bottom navigation
///   (Library, Collections, Reader, Settings) + persistent mini audio player
class LibraryShell extends StatefulWidget {
  const LibraryShell({super.key, this.enableStartupChecks = true});

  final bool enableStartupChecks;

  @override
  State<LibraryShell> createState() => _LibraryShellState();
}

class _LibraryShellState extends State<LibraryShell> {
  double _leftPanelWidth = 264;
  double _rightPanelWidth = 340;
  bool _showLeftPanel = true;
  bool _showRightPanel = true;
  int _phoneTabIndex = 0;
  bool _startupChecksTriggered = false;

  @override
  void initState() {
    super.initState();
    if (widget.enableStartupChecks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _runStartupChecks();
      });
    }
  }

  Future<void> _runStartupChecks() async {
    if (_startupChecksTriggered || !mounted) return;
    _startupChecksTriggered = true;

    final library = context.read<LibraryController>();
    final voiceManager = context.read<VoiceModelManager>();
    final updater = context.read<GitHubUpdater>();

    // Wait briefly until settings finish initial load
    for (var i = 0; i < 20 && library.isLoading && mounted; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!mounted) return;

    // 1. Platform-aware first-run setup wizard (Kokoro af_heart + Desktop Ollama / Android AICore)
    if (!library.settings.kokoroSetupDismissed) {
      try {
        final hasKokoro = await voiceManager.isDefaultKokoroInstalled();
        if (!hasKokoro && mounted) {
          await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (_) => const FirstRunSetupWizardDialog(),
          );
        }
      } catch (_) {}
    }

    // 2. Non-intrusive background startup update check
    if (mounted && library.settings.autoCheckUpdates) {
      try {
        final update = await updater.checkForUpdates();
        if (update.isUpdateAvailable && mounted) {
          await showDialog<void>(
            context: context,
            builder: (_) =>
                UpdateAvailableDialog(result: update, updater: updater),
          );
        }
      } catch (_) {}
    }
  }

  Future<void> _openReader(Paper paper, {bool autoPlay = false}) async {
    final library = context.read<LibraryController>();
    final narration = context.read<NarrationController>();
    library.selectPaper(paper.id);
    await library.updateSettings(
      library.settings.copyWith(lastOpenedPaperId: paper.id),
    );

    final parsed = await library.loadParsedDocument(paper.id);
    if (parsed != null) {
      await narration.loadPaper(
        paper: paper,
        document: parsed,
        mode: ReadingMode.continueReading,
        autoPlay: false,
      );
      if (autoPlay) unawaited(narration.resume());
    }

    if (!mounted) return;
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(paper: paper)));
    await library.reloadAll();
  }

  Future<void> _openReaderForStreamingImport(Paper paper) async {
    if (!mounted) return;
    final library = context.read<LibraryController>();
    library.selectPaper(paper.id);
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(paper: paper)));
    await library.reloadAll();
  }

  Future<void> _listenDirectly(Paper paper) async {
    final library = context.read<LibraryController>();
    final narration = context.read<NarrationController>();
    library.selectPaper(paper.id);
    final parsed = await library.loadParsedDocument(paper.id);
    if (parsed == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Opening reader to parse this PDF before starting narration...',
            ),
          ),
        );
      }
      await _openReader(paper, autoPlay: true);
      return;
    }
    await narration.loadPaper(
      paper: paper,
      document: parsed,
      mode: ReadingMode.continueReading,
      autoPlay: true,
    );
  }

  void _openSettings() {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
  }

  void _showTabletOrPhoneDetails(Paper paper) {
    context.read<LibraryController>().selectPaper(paper.id);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.82,
        child: PaperDetailsPanel(
          onOpenPaper: (p) {
            Navigator.of(context).pop();
            _openReader(p);
          },
          onListenPaper: (p) {
            Navigator.of(context).pop();
            _listenDirectly(p);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = ResponsiveBreakpoints.of(context);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.comma, control: true):
            _openSettings,
      },
      child: Focus(
        autofocus: true,
        child: switch (layout) {
          ScreenLayoutClass.desktop => _buildDesktopLayout(context),
          ScreenLayoutClass.tablet => _buildTabletLayout(context),
          ScreenLayoutClass.phone => _buildPhoneLayout(context),
        },
      ),
    );
  }

  Widget _buildDesktopLayout(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Column(
        children: [
          const PaletteAccentStripe(height: 3),
          // Top compact panel control bar
          Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              border: Border(
                bottom: BorderSide(color: theme.colorScheme.outlineVariant),
              ),
            ),
            child: Row(
              children: [
                IconButton(
                  tooltip: _showLeftPanel
                      ? 'Collapse navigation panel'
                      : 'Expand navigation panel',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    _showLeftPanel
                        ? Icons.view_sidebar_rounded
                        : Icons.view_sidebar_outlined,
                    size: 19,
                  ),
                  onPressed: () =>
                      setState(() => _showLeftPanel = !_showLeftPanel),
                ),
                if (!_showLeftPanel) ...[
                  const SizedBox(width: 8),
                  const BrandLogo(iconSize: 24),
                ],
                const Spacer(),
                const _EngineStatusPill(),
                const SizedBox(width: 8),
                const PaletteSwitcherButton(),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: _openSettings,
                  icon: const Icon(Icons.record_voice_over_outlined, size: 17),
                  label: const Text('Voices & Settings'),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: _showRightPanel
                      ? 'Collapse paper details'
                      : 'Expand paper details',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    _showRightPanel
                        ? Icons.info_rounded
                        : Icons.info_outline_rounded,
                    size: 19,
                  ),
                  onPressed: () =>
                      setState(() => _showRightPanel = !_showRightPanel),
                ),
              ],
            ),
          ),
          // Resizable 3-panel body
          Expanded(
            child: Row(
              children: [
                if (_showLeftPanel) ...[
                  SizedBox(
                    width: _leftPanelWidth,
                    child: LeftNavigationPanel(onOpenSettings: _openSettings),
                  ),
                  _ResizeDivider(
                    onDrag: (dx) => setState(() {
                      _leftPanelWidth = (_leftPanelWidth + dx).clamp(
                        210.0,
                        380.0,
                      );
                    }),
                  ),
                ],
                Expanded(
                  child: PaperListPanel(
                    onSelectPaper: (p) =>
                        context.read<LibraryController>().selectPaper(p.id),
                    onOpenPaper: _openReader,
                    onListenPaper: _listenDirectly,
                    onStreamOpenImportedPaper: _openReaderForStreamingImport,
                  ),
                ),
                if (_showRightPanel) ...[
                  _ResizeDivider(
                    onDrag: (dx) => setState(() {
                      _rightPanelWidth = (_rightPanelWidth - dx).clamp(
                        260.0,
                        460.0,
                      );
                    }),
                  ),
                  SizedBox(
                    width: _rightPanelWidth,
                    child: PaperDetailsPanel(
                      onOpenPaper: _openReader,
                      onListenPaper: _listenDirectly,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const MiniAudioPlayer(),
        ],
      ),
    );
  }

  Widget _buildTabletLayout(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const BrandLogo(iconSize: 28),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(3),
          child: PaletteAccentStripe(height: 3),
        ),
        actions: [
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: _EngineStatusPill(compact: true),
          ),
          const SizedBox(width: 6),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: PaletteSwitcherButton(),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'Settings & Voices',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openSettings,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Row(
              children: [
                SizedBox(
                  width: 248,
                  child: LeftNavigationPanel(onOpenSettings: _openSettings),
                ),
                const VerticalDivider(width: 1),
                Expanded(
                  child: PaperListPanel(
                    onSelectPaper: _showTabletOrPhoneDetails,
                    onOpenPaper: _openReader,
                    onListenPaper: _listenDirectly,
                    onStreamOpenImportedPaper: _openReaderForStreamingImport,
                  ),
                ),
              ],
            ),
          ),
          const MiniAudioPlayer(),
        ],
      ),
    );
  }

  Widget _buildPhoneLayout(BuildContext context) {
    final library = context.watch<LibraryController>();
    final activePaper =
        library.selectedPaper ??
        library.allPapers.where((p) => !p.isTrashed).firstOrNull;

    final body = switch (_phoneTabIndex) {
      0 => PaperListPanel(
        isCompact: true,
        onSelectPaper: _showTabletOrPhoneDetails,
        onOpenPaper: _openReader,
        onListenPaper: _listenDirectly,
        onStreamOpenImportedPaper: _openReaderForStreamingImport,
      ),
      1 => LeftNavigationPanel(
        onNavItemSelected: () => setState(() => _phoneTabIndex = 0),
      ),
      2 =>
        activePaper != null
            ? ReaderScreen(paper: activePaper, embeddedInTab: true)
            : const EmptyStateView(
                icon: Icons.chrome_reader_mode_outlined,
                title: 'No paper open yet',
                subtitle: 'Select or import a research PDF from your Library to read and listen.',
              ),
      _ => const SettingsScreen(embeddedInTab: true),
    };

    return Scaffold(
      appBar: _phoneTabIndex <= 1
          ? AppBar(
              title: const BrandLogo(iconSize: 26),
              bottom: const PreferredSize(
                preferredSize: Size.fromHeight(3),
                child: PaletteAccentStripe(height: 3),
              ),
              actions: const [
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: _EngineStatusPill(compact: true),
                ),
                SizedBox(width: 6),
                Padding(
                  padding: EdgeInsets.only(right: 10),
                  child: PaletteSwitcherButton(compact: true),
                ),
              ],
            )
          : null,
      body: Column(
        children: [
          Expanded(child: body),
          const MiniAudioPlayer(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _phoneTabIndex,
        onDestinationSelected: (idx) => setState(() => _phoneTabIndex = idx),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.library_books_outlined),
            selectedIcon: Icon(Icons.library_books_rounded),
            label: 'Library',
          ),
          NavigationDestination(
            icon: Icon(Icons.folder_outlined),
            selectedIcon: Icon(Icons.folder_rounded),
            label: 'Collections',
          ),
          NavigationDestination(
            icon: Icon(Icons.auto_stories_outlined),
            selectedIcon: Icon(Icons.auto_stories_rounded),
            label: 'Reader',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}

class _EngineStatusPill extends StatelessWidget {
  const _EngineStatusPill({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Selector<NarrationController, (EngineWarmupState, String)>(
      selector: (_, n) => (n.engineWarmupState, n.engineWarmupLabel),
      builder: (context, data, _) {
        final (state, label) = data;
        final isReady = state == EngineWarmupState.ready;
        final accent = isReady
            ? theme.colorScheme.secondary
            : theme.colorScheme.primary;
        return Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 8 : 10,
            vertical: 4,
          ),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: accent.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isReady)
                Icon(Icons.bolt_rounded, size: 13, color: accent)
              else
                SizedBox(
                  width: 11,
                  height: 11,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: accent,
                  ),
                ),
              const SizedBox(width: 5),
              Text(
                compact ? (isReady ? 'Engine Ready' : 'Warming...') : label,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: accent,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ResizeDivider extends StatelessWidget {
  const _ResizeDivider({required this.onDrag});

  final ValueChanged<double> onDrag;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragUpdate: (details) => onDrag(details.delta.dx),
        child: Container(
          width: 6,
          alignment: Alignment.center,
          child: VerticalDivider(
            width: 1,
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
    );
  }
}
