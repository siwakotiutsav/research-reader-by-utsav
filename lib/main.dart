import 'dart:ffi' show Abi;
import 'platform/media.dart';
import 'platform/local_voice.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'data/library.dart';
import 'platform/speech.dart';
import 'presentation/workspace.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await pdfrxFlutterInitialize();
    final root = await getApplicationSupportDirectory();
    final db = Library(Directory('${root.path}/Reader'));
    final Speech speech = Platform.isLinux
        ? LinuxSpeech(Synthesis(Directory('${root.path}/audio')))
        : SystemSpeech();
    if (Abi.current() == Abi.windowsArm64) db.settings.remove('voice');
    runApp(
      Research(
        db,
        Abi.current() == Abi.windowsArm64
            ? speech
            : LocalVoice(speech, root, db.touchAudio),
        media: Platform.isAndroid ? await ReaderMedia.connect() : null,
        files: args.where((s) => s.toLowerCase().endsWith('.pdf')).toList(),
      ),
    );
  } catch (e) {
    runApp(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SelectableText('Could not open the local library.\n$e'),
          ),
        ),
      ),
    );
  }
}
