import 'dart:convert';
import 'dart:typed_data';

import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

class const DriveFile({
  required final String id,

  /// The path of the file relative to the notes folder, e.g. `/My note.sbn2`
  required final String path,
  required final String md5,
});

/// The remote storage used by [DriveSyncer].
abstract class DriveStore {
  Future<List<DriveFile>> list();
  Future<Uint8List> download(DriveFile file);

  /// Creates a file, or updates [existing] if it isn't null.
  Future<DriveFile> upload(
    String path,
    Uint8List bytes, {
    required DriveFile? existing,
  });

  /// Moves the file to the bin, from where it can still be recovered.
  Future<void> trash(DriveFile file);
}

class DriveException implements Exception {
  const new(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Handles the user's Google account.
///
/// This only requests access to files created by this app,
/// not to the rest of the user's Drive.
abstract class DriveAuth {
  static const _scopes = ['https://www.googleapis.com/auth/drive.file'];

  /// The "web application" OAuth client id, which Android needs too.
  /// Set with `--dart-define=GOOGLE_SERVER_CLIENT_ID=...`
  static const _serverClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
  );
  static bool get isConfigured => _serverClientId.isNotEmpty;

  static Future<void>? _initialized;
  static Future<void> _init() => _initialized ??= GoogleSignIn.instance
      .initialize(serverClientId: _serverClientId);

  /// Must be called in response to a button press.
  static Future<void> signIn() async {
    await _init();
    final account = await GoogleSignIn.instance.authenticate(
      scopeHint: _scopes,
    );
    await account.authorizationClient.authorizeScopes(_scopes);
  }

  static Future<void> signOut() async {
    await _init();
    await GoogleSignIn.instance.signOut();
  }

  /// Returns null if the user needs to sign in again.
  static Future<String?> getToken() async {
    await _init();
    final authorization = await GoogleSignIn.instance.authorizationClient
        .authorizationForScopes(_scopes);
    return authorization?.accessToken;
  }

  static Future<void> clearToken(String token) => GoogleSignIn
      .instance
      .authorizationClient
      .clearAuthorizationToken(accessToken: token);
}

/// Stores notes in a "Saber Notes" folder in the user's Google Drive.
class GoogleDriveStore implements DriveStore {
  new({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  String? _folderId;

  static const _folderName = 'Saber Notes';
  static const _folderMimeType = 'application/vnd.google-apps.folder';
  static const _fields = 'id,name,md5Checksum';

  static Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.https('www.googleapis.com', path, query);

  Future<http.Response> _send(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    List<int>? body,
  }) async {
    for (var attempt = 0; ; ++attempt) {
      final token = await DriveAuth.getToken();
      if (token == null) throw const DriveException('Please sign in again');

      final request = http.Request(method, uri)
        ..headers.addAll(headers)
        ..headers['Authorization'] = 'Bearer $token';
      if (body != null) request.bodyBytes = body;
      final response = await http.Response.fromStream(
        await _client.send(request),
      ).timeout(const Duration(minutes: 5));

      if (response.statusCode < 300) return response;
      if (response.statusCode == 401 && attempt == 0) {
        // the token expired
        await DriveAuth.clearToken(token);
        continue;
      }
      final canRetry = response.statusCode == 429 || response.statusCode >= 500;
      if (canRetry && attempt < 4) {
        await Future.delayed(Duration(seconds: 1 << attempt));
        continue;
      }
      throw DriveException(
        'Google Drive error ${response.statusCode}: ${response.body}',
      );
    }
  }

  Future<Map<String, dynamic>> _sendJson(
    String method,
    Uri uri, [
    Map<String, dynamic>? body,
  ]) async {
    final response = await _send(
      method,
      uri,
      headers: {'Content-Type': 'application/json; charset=UTF-8'},
      body: body == null ? null : utf8.encode(jsonEncode(body)),
    );
    return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
  }

  Future<List<Map<String, dynamic>>> _query(String q) async {
    final files = <Map<String, dynamic>>[];
    String? pageToken;
    do {
      final json = await _sendJson(
        'GET',
        _uri('/drive/v3/files', {
          'q': q,
          'pageSize': '1000',
          'orderBy': 'createdTime',
          'fields': 'nextPageToken,files($_fields)',
          'pageToken': ?pageToken,
        }),
      );
      files.addAll((json['files'] as List).cast());
      pageToken = json['nextPageToken'] as String?;
    } while (pageToken != null);
    return files;
  }

  Future<String> _findOrCreateFolder() async {
    final folders = await _query(
      "name = '$_folderName' and mimeType = '$_folderMimeType' "
      'and trashed = false',
    );
    if (folders.isNotEmpty) return folders.first['id'] as String;
    final folder = await _sendJson('POST', _uri('/drive/v3/files'), {
      'name': _folderName,
      'mimeType': _folderMimeType,
    });
    return folder['id'] as String;
  }

  static DriveFile _parse(Map<String, dynamic> json) => DriveFile(
    id: json['id'] as String,
    path: json['name'] as String,
    md5: json['md5Checksum'] as String? ?? '',
  );

  @override
  Future<List<DriveFile>> list() async {
    // look this up each time in case the user deleted the folder
    final folderId = _folderId = await _findOrCreateFolder();
    final files = await _query("'$folderId' in parents and trashed = false");
    return files
        .where((file) => file['md5Checksum'] != null)
        .map(_parse)
        .toList();
  }

  @override
  Future<Uint8List> download(DriveFile file) async {
    final response = await _send(
      'GET',
      _uri('/drive/v3/files/${file.id}', {'alt': 'media'}),
    );
    return response.bodyBytes;
  }

  @override
  Future<DriveFile> upload(
    String path,
    Uint8List bytes, {
    required DriveFile? existing,
  }) async {
    final folderId = _folderId ??= await _findOrCreateFolder();
    final session = await _send(
      existing == null ? 'POST' : 'PATCH',
      _uri(
        '/upload/drive/v3/files${existing == null ? '' : '/${existing.id}'}',
        {'uploadType': 'resumable', 'fields': _fields},
      ),
      headers: {'Content-Type': 'application/json; charset=UTF-8'},
      body: utf8.encode(
        jsonEncode({
          'name': path,
          if (existing == null) 'parents': [folderId],
        }),
      ),
    );
    final response = await _send(
      'PUT',
      Uri.parse(session.headers['location']!),
      headers: {'Content-Type': 'application/octet-stream'},
      body: bytes,
    );
    return _parse(
      jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
    );
  }

  @override
  Future<void> trash(DriveFile file) =>
      _sendJson('PATCH', _uri('/drive/v3/files/${file.id}'), {'trashed': true});
}
