import 'dart:io';

import 'package:flutter_hbb/common.dart';
import 'package:path/path.dart' as path;
import 'package:url_launcher/url_launcher.dart';

final tailscaleDownload =
    'https://tailscale.com/download/${isMacOS ? 'mac' : 'windows'}';

/// `assets/guide.html` in the browser. It comes with the program, so it opens without a network.
Future<void> openGuide() => launchUrl(Uri.file(path.join(
    path.dirname(Platform.resolvedExecutable),
    isMacOS ? '../Frameworks/App.framework/Resources' : 'data',
    'flutter_assets',
    'assets',
    'guide.html')));
