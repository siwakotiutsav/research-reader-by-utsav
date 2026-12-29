import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import 'app.dart';
import 'storage/database_helper.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  DatabaseHelper.ensureFfiInitialized();
  pdfrxFlutterInitialize();

  runApp(ResearchReaderApp(initialFilePaths: args));
}
