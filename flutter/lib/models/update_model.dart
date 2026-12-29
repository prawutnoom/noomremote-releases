import 'dart:convert';
import 'dart:io';

import 'package:flutter_hbb/models/pairing_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// Where `tools/publish.ps1` puts the packages.
const _releases = 'https://github.com/prawutnoom/noomremote-releases/releases';
const downloadPage = 'https://noomremote.prawutnoom.workers.dev';

/// A published version that is newer than this one.
class Update {
  final String version;
  final String _sha256;

  Update._(this.version, this._sha256);

  /// From `latest.json`. [builtHere] is when this program was built, as in `BUILD_DATE`.
  static Update? newer(dynamic latest, String builtHere) {
    if (latest is! Map) return null;
    final version = latest['version'];
    final built = latest['built'];
    final sha256 = latest['setup_sha256'];
    if (version is! String || built is! String || sha256 is! String) {
      return null;
    }
    // It becomes a part of the address to download from.
    if (!RegExp(r'^[0-9.]+-[0-9.]+$').hasMatch(version)) return null;
    return built.compareTo(builtHere) > 0 ? Update._(version, sha256) : null;
  }

  static Future<Update?> find() =>
      _get('latest/download/latest.json', (response) async {
        final latest = jsonDecode(await utf8.decodeStream(response));
        return newer(latest, await bind.mainGetBuildDate());
      });

  /// Returns once the setup program runs. It asks for permission, and closes this program.
  Future<void> install(void Function(int percent) onProgress) async {
    final setup = File('${Directory.systemTemp.path}\\NoomRemote-update-Setup.exe');
    await _get('download/v$version/NoomRemote-Setup.exe', (response) async {
      final file = setup.openWrite();
      try {
        var received = 0;
        await file.addStream(response.map((part) {
          received += part.length;
          if (response.contentLength > 0) {
            onProgress(received * 100 ~/ response.contentLength);
          }
          return part;
        }));
      } finally {
        await file.close();
      }
    });
    await pairing('update', {'setup': setup.path, 'sha256': _sha256});
  }

  static Future<T> _get<T>(
      String path, Future<T> Function(HttpClientResponse) read) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(Uri.parse('$_releases/$path'));
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('Status ${response.statusCode}', uri: request.uri);
      }
      return await read(response);
    } finally {
      client.close(force: true);
    }
  }
}
