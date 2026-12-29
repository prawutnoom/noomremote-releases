import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/desktop/widgets/own_addresses.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  final List<String> tailscale;

  _Binding(this.tailscale);

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  Future<String> mainPairing({required String request, dynamic hint}) async {
    expect(jsonDecode(request), {'do': 'addresses'});
    return jsonEncode({
      'ok': {
        'tailscale': tailscale,
        'lan': <String>[],
      }
    });
  }
}

void main() {
  testWidgets('one click copies an address, and an empty group is not shown',
      (tester) async {
    isTest = true;
    platformFFI.setBindingForTesting(_Binding(['100.101.102.103']));
    String? copied;
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: OwnAddressList())));
    await tester.pump();

    expect(find.textContaining('Tailscale'), findsOneWidget);
    expect(find.textContaining('LAN'), findsNothing);
    await tester.tap(find.text('100.101.102.103'));
    await tester.pump();
    expect(copied, '100.101.102.103');
    expect(find.text('Download Tailscale'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('without Tailscale there is a link to get it', (tester) async {
    isTest = true;
    platformFFI.setBindingForTesting(_Binding([]));
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: OwnAddressList())));
    await tester.pump();

    expect(find.text('Download Tailscale'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
