import 'package:sqflite/sqflite.dart';

class DatabaseMigrations {
  DatabaseMigrations._();

  static const int currentVersion = 3;

  static Future<void> onCreate(Database db, int version) async {
    await db.transaction((txn) async {
      await _applyV1(txn);
      if (version >= 2) {
        await _applyV2(txn);
      }
      if (version >= 3) await _watch(txn);
    });
  }

  static Future<void> onUpgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    await db.transaction((txn) async {
      if (oldVersion < 3 && newVersion >= 3) await _watch(txn);
      if (oldVersion < 2 && newVersion >= 2) {
        await _applyV2(txn);
      }
    });
  }

  static Future<void> _watch(Transaction txn) async {
    await txn.execute(
      'CREATE TABLE watch_roots(root TEXT PRIMARY KEY, enabled INTEGER NOT NULL DEFAULT 1)',
    );
    await txn.execute(
      'CREATE TABLE watch_files(source TEXT PRIMARY KEY, root TEXT NOT NULL, size INTEGER, modified INTEGER, sha256 TEXT NOT NULL, paper_id TEXT NOT NULL REFERENCES papers(id) ON DELETE CASCADE)',
    );
    await txn.execute(
      'CREATE TABLE workflow(paper_id TEXT PRIMARY KEY REFERENCES papers(id) ON DELETE CASCADE, status TEXT NOT NULL)',
    );
  }

  static Future<void> _applyV1(Transaction txn) async {
    await txn.execute('''
      CREATE TABLE papers (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        authors_json TEXT NOT NULL DEFAULT '',
        publication_year INTEGER,
        journal TEXT NOT NULL DEFAULT '',
        doi TEXT NOT NULL DEFAULT '',
        abstract_text TEXT NOT NULL DEFAULT '',
        keywords_json TEXT NOT NULL DEFAULT '',
        file_name TEXT NOT NULL,
        file_path TEXT NOT NULL,
        file_hash TEXT NOT NULL,
        file_size_bytes INTEGER NOT NULL DEFAULT 0,
        page_count INTEGER NOT NULL DEFAULT 0,
        imported_at TEXT NOT NULL,
        last_opened_at TEXT,
        reading_status TEXT NOT NULL DEFAULT 'unread',
        is_favorite INTEGER NOT NULL DEFAULT 0,
        is_trashed INTEGER NOT NULL DEFAULT 0,
        is_parsed INTEGER NOT NULL DEFAULT 0,
        is_scanned INTEGER NOT NULL DEFAULT 0,
        progress_fraction REAL NOT NULL DEFAULT 0.0
      );
    ''');

    await txn.execute('CREATE INDEX idx_papers_hash ON papers(file_hash);');
    await txn.execute('CREATE INDEX idx_papers_doi ON papers(doi);');
    await txn.execute(
      'CREATE INDEX idx_papers_status ON papers(reading_status, is_trashed);',
    );

    await txn.execute('''
      CREATE TABLE collections (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        parent_id TEXT,
        is_group INTEGER NOT NULL DEFAULT 0,
        icon_name TEXT NOT NULL DEFAULT 'folder',
        color_hex TEXT NOT NULL DEFAULT '#475569',
        sort_order INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        FOREIGN KEY (parent_id) REFERENCES collections(id) ON DELETE CASCADE
      );
    ''');

    await txn.execute('''
      CREATE TABLE paper_collections (
        paper_id TEXT NOT NULL,
        collection_id TEXT NOT NULL,
        added_at TEXT NOT NULL,
        PRIMARY KEY (paper_id, collection_id),
        FOREIGN KEY (paper_id) REFERENCES papers(id) ON DELETE CASCADE,
        FOREIGN KEY (collection_id) REFERENCES collections(id) ON DELETE CASCADE
      );
    ''');

    await txn.execute('''
      CREATE TABLE tags (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL UNIQUE,
        color_hex TEXT NOT NULL DEFAULT '#2563EB',
        created_at TEXT NOT NULL
      );
    ''');

    await txn.execute('''
      CREATE TABLE paper_tags (
        paper_id TEXT NOT NULL,
        tag_id TEXT NOT NULL,
        PRIMARY KEY (paper_id, tag_id),
        FOREIGN KEY (paper_id) REFERENCES papers(id) ON DELETE CASCADE,
        FOREIGN KEY (tag_id) REFERENCES tags(id) ON DELETE CASCADE
      );
    ''');

    await txn.execute('''
      CREATE TABLE smart_collections (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        rules_json TEXT NOT NULL,
        match_all INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL
      );
    ''');

    await txn.execute('''
      CREATE TABLE parsed_documents (
        paper_id TEXT PRIMARY KEY,
        structure_json TEXT NOT NULL,
        full_text TEXT NOT NULL DEFAULT '',
        parsed_at TEXT NOT NULL,
        FOREIGN KEY (paper_id) REFERENCES papers(id) ON DELETE CASCADE
      );
    ''');

    await txn.execute('''
      CREATE TABLE annotations (
        id TEXT PRIMARY KEY,
        paper_id TEXT NOT NULL,
        page_number INTEGER NOT NULL,
        block_id TEXT,
        type TEXT NOT NULL DEFAULT 'highlight',
        selected_text TEXT NOT NULL,
        comment TEXT NOT NULL DEFAULT '',
        color_hex TEXT NOT NULL DEFAULT '#F59E0B',
        created_at TEXT NOT NULL,
        FOREIGN KEY (paper_id) REFERENCES papers(id) ON DELETE CASCADE
      );
    ''');

    await txn.execute('''
      CREATE TABLE notes (
        id TEXT PRIMARY KEY,
        paper_id TEXT NOT NULL,
        block_id TEXT,
        page_number INTEGER,
        title TEXT NOT NULL,
        content TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY (paper_id) REFERENCES papers(id) ON DELETE CASCADE
      );
    ''');

    await txn.execute('''
      CREATE TABLE bookmarks (
        id TEXT PRIMARY KEY,
        paper_id TEXT NOT NULL,
        page_number INTEGER NOT NULL,
        block_id TEXT,
        label TEXT NOT NULL,
        created_at TEXT NOT NULL,
        FOREIGN KEY (paper_id) REFERENCES papers(id) ON DELETE CASCADE
      );
    ''');

    await txn.execute('''
      CREATE TABLE reading_progress (
        paper_id TEXT PRIMARY KEY,
        current_page INTEGER NOT NULL DEFAULT 1,
        current_section_id TEXT,
        current_block_index INTEGER NOT NULL DEFAULT 0,
        playback_offset_ms INTEGER NOT NULL DEFAULT 0,
        scroll_offset REAL NOT NULL DEFAULT 0.0,
        voice_id TEXT NOT NULL DEFAULT 'system-default',
        playback_speed REAL NOT NULL DEFAULT 1.0,
        progress_fraction REAL NOT NULL DEFAULT 0.0,
        updated_at TEXT NOT NULL,
        FOREIGN KEY (paper_id) REFERENCES papers(id) ON DELETE CASCADE
      );
    ''');

    await txn.execute('''
      CREATE TABLE audio_cache (
        cache_key TEXT PRIMARY KEY,
        paper_id TEXT NOT NULL,
        block_id TEXT NOT NULL,
        voice_id TEXT NOT NULL,
        speed REAL NOT NULL,
        file_path TEXT NOT NULL,
        duration_ms INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        FOREIGN KEY (paper_id) REFERENCES papers(id) ON DELETE CASCADE
      );
    ''');

    await txn.execute('''
      CREATE TABLE app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');
  }

  static Future<void> _applyV2(Transaction txn) async {
    // Full-Text Search (FTS5) virtual table for instant academic search across
    // title, authors, abstract, keywords, notes, and extracted body text.
    try {
      await txn.execute('''
        CREATE VIRTUAL TABLE IF NOT EXISTS papers_fts USING fts5(
          paper_id UNINDEXED,
          title,
          authors,
          abstract_text,
          keywords,
          notes_text,
          full_text
        );
      ''');
    } catch (_) {
      // Fallback if FTS5 module is unavailable on a constrained SQLite build
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS papers_search_index (
          paper_id TEXT PRIMARY KEY,
          searchable_text TEXT NOT NULL
        );
      ''');
    }
  }
}
