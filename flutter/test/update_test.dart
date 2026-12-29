import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/desktop/widgets/update_notice.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/update_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  bool mainIsInstalled({dynamic hint}) => true;
}

void main() {
  Map<String, String> latest(String built, [String version = '1.5.5-20261229.0900']) =>
      {'version': version, 'built': built, 'setup_sha256': 'ab'};

  test('only a version built later is an update', () {
    const here = '2026-12-28 08:25';
    expect(Update.newer(latest('2026-12-29 09:00'), here)?.version,
        '1.5.5-20261229.0900');
    expect(Update.newer(latest(here), here), isNull);
    expect(Update.newer(latest('2026-12-27 23:00'), here), isNull);
    // One published before there was an update button, and one that points elsewhere.
    expect(Update.newer({'version': '1.5.5-20261228.0831'}, here), isNull);
    expect(Update.newer(latest('2026-12-29 09:00', '../../x'), here), isNull);
  });

  testWidgets('the button is there only with a newer version', (tester) async {
    isTest = true;
    platformFFI.setBindingForTesting(_Binding());
    Future<void> show(Update? update) async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: UpdateNotice(key: UniqueKey(), find: () async => update))));
      await tester.pump();
    }

    await show(null);
    expect(find.text('Update'), findsNothing);
    await show(Update.newer(latest('2026-12-29 09:00'), '2026-12-28 08:25'));
    expect(find.text('Update'), findsOneWidget);
    expect(find.textContaining('1.5.5-20261229.0900'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
