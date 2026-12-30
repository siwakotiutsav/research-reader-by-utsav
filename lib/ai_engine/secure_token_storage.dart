import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Secure local-only secret storage for the user's optional Hugging Face
/// access token (`hf_...`).
///
/// - **Android:** Uses native Android KeyStore AES-256-GCM encrypted storage
///   (`com.utsav.research_reader/secure_storage`).
/// - **Desktop (Windows / macOS / Linux):** Persists privately in the OS
///   user-local application support directory (restricted to current user,
///   never inside the repo or backup archives).
/// - **Never** hardcodes, logs, or commits any Hugging Face token to GitHub.
class SecureTokenStorage {
  SecureTokenStorage({MethodChannel? androidChannel, this.customStorageDir})
    : _androidChannel =
          androidChannel ??
          const MethodChannel('com.utsav.research_reader/secure_storage');

  static const String huggingFaceTokenKey = 'huggingface_access_token';
  static const String hfTokensHelpUrl =
      'https://huggingface.co/settings/tokens';
  static const String gemma3RepoUrl =
      'https://huggingface.co/litert-community/Gemma3-1B-IT';

  final MethodChannel _androidChannel;
  final String? customStorageDir;

  bool get _useAndroidKeystore =>
      customStorageDir == null && !kIsWeb && Platform.isAndroid;

  Future<File> _desktopSecretsFile() async {
    final baseDir =
        customStorageDir ??
        p.join((await getApplicationSupportDirectory()).path, '.secrets');
    final dir = Directory(baseDir);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File(p.join(dir.path, 'local_tokens.json'));
  }

  Future<String?> readHuggingFaceToken() async {
    try {
      if (_useAndroidKeystore) {
        final token = await _androidChannel.invokeMethod<String>('read', {
          'key': huggingFaceTokenKey,
        });
        final trimmed = token?.trim() ?? '';
        return trimmed.isEmpty ? null : trimmed;
      }
      final file = await _desktopSecretsFile();
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) {
        final raw = decoded[huggingFaceTokenKey] as String?;
        final trimmed = raw?.trim() ?? '';
        return trimmed.isEmpty ? null : trimmed;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> hasHuggingFaceToken() async {
    final t = await readHuggingFaceToken();
    return t != null && t.isNotEmpty;
  }

  Future<void> saveHuggingFaceToken(String token) async {
    final trimmed = token.trim();
    if (trimmed.isEmpty) {
      await deleteHuggingFaceToken();
      return;
    }
    if (_useAndroidKeystore) {
      await _androidChannel.invokeMethod<bool>('write', {
        'key': huggingFaceTokenKey,
        'value': trimmed,
      });
      return;
    }
    final file = await _desktopSecretsFile();
    Map<String, dynamic> map = {};
    if (await file.exists()) {
      try {
        final existing = jsonDecode(await file.readAsString());
        if (existing is Map<String, dynamic>) {
          map = Map<String, dynamic>.from(existing);
        }
      } catch (_) {}
    }
    map[huggingFaceTokenKey] = trimmed;
    await file.writeAsString(jsonEncode(map), flush: true);
    if (!kIsWeb && (Platform.isLinux || Platform.isMacOS)) {
      try {
        await Process.run('chmod', ['600', file.path]);
      } catch (_) {}
    }
  }

  Future<void> deleteHuggingFaceToken() async {
    try {
      if (_useAndroidKeystore) {
        await _androidChannel.invokeMethod<bool>('delete', {
          'key': huggingFaceTokenKey,
        });
        return;
      }
      final file = await _desktopSecretsFile();
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  /// Returns a safe masked preview (e.g. `hf_••••9a3f`) without exposing the token.
  static String maskToken(String token) {
    final t = token.trim();
    if (t.length <= 8) return '••••••••';
    final prefix = t.substring(0, 4);
    final suffix = t.substring(t.length - 4);
    return '$prefix••••••$suffix';
  }
}
