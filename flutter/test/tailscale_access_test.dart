import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/desktop/widgets/tailscale_access.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  final options = <String, String>{};

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  String mainGetOptionSync({required String key, dynamic hint}) =>
      options[key] ?? '';

  @override
  Future<void> mainSetOption(
      {required String key, required String value, dynamic hint}) async {
    options[key] = value;
  }

  @override
  Future<String> mainPairing({required String request, dynamic hint}) async =>
      jsonEncode({
        'ok': jsonDecode(request)['do'] == 'tailscale'
            ? {'online': true, 'address': '100.101.102.103'}
            : true
      });
}

void main() {
  testWidgets('the owner key only shows while Tailscale access is off',
      (tester) async {
    isTest = true;
    final binding = _Binding();
    platformFFI.setBindingForTesting(binding);
    String? copied;
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: TailscaleAccessSettings())));
    await tester.pump();

    expect(find.text('Online'), findsOneWidget);
    await tester.tap(find.text('Copy'));
    expect(copied, '100.101.102.103');
    for (final button in ['Copy key', 'Enter key', 'Create new key']) {
      expect(find.text(button), findsNothing);
    }

    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.pump();
    expect(binding.options, {'enable-tailscale-access': 'N'});
    expect(find.text('Enter key'), findsOneWidget);
    expect(find.text('Online'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
