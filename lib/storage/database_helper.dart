import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../core/constants/app_constants.dart';
import 'migrations.dart';

class DatabaseHelper {
  DatabaseHelper({this.customPath, this.inMemory = false});

  final String? customPath;
  final bool inMemory;

  Database? _database;
  bool _fts5Available = true;

  bool get fts5Available => _fts5Available;

  static bool _ffiInitialized = false;

  static void ensureFfiInitialized() {
    if (_ffiInitialized) return;
    if (!kIsWeb &&
        (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      sqfliteFfiInit();
      sqflite.databaseFactory = databaseFactoryFfi;
    }
    _ffiInitialized = true;
  }

  Future<Database> get database async {
    if (_database != null && _database!.isOpen) {
      return _database!;
    }
    _database = await _open();
    return _database!;
  }

  Future<Database> _open() async {
    ensureFfiInitialized();

    final String dbPath;
    if (inMemory) {
      dbPath = inMemoryDatabasePath;
    } else if (customPath != null) {
      dbPath = customPath!;
    } else {
      final appDir = await getApplicationSupportDirectory();
      final dbDir = Directory(p.join(appDir.path, 'database'));
      if (!await dbDir.exists()) {
        await dbDir.create(recursive: true);
      }
      dbPath = p.join(dbDir.path, AppConstants.databaseName);
    }

    final factory =
        (!kIsWeb &&
            (Platform.isWindows || Platform.isLinux || Platform.isMacOS))
        ? databaseFactoryFfi
        : sqflite.databaseFactory;

    final db = await factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: DatabaseMigrations.currentVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON;');
        },
        onCreate: DatabaseMigrations.onCreate,
        onUpgrade: DatabaseMigrations.onUpgrade,
      ),
    );

    // Detect if FTS5 table was created cleanly
    final ftsCheck = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name='papers_fts'",
    );
    _fts5Available = ftsCheck.isNotEmpty;

    return db;
  }

  Future<void> close() async {
    if (_database != null && _database!.isOpen) {
      await _database!.close();
      _database = null;
    }
  }
}
