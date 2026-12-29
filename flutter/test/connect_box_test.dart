import 'package:flutter/material.dart';
import 'package:flutter_hbb/desktop/widgets/connect_box.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;
}

void main() {
  testWidgets('Enter connects to what was typed, without the spaces',
      (tester) async {
    platformFFI.setBindingForTesting(_Binding());
    final calls = <(String, bool)>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ConnectBox(
          onConnect: (target, {isFileTransfer = false}) =>
              calls.add((target, isFileTransfer)),
        ),
      ),
    ));

    Future<void> enter(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
    }

    await enter('');
    await enter('123456789');
    await enter('123 456 789 ');
    await enter('192.168.1.5');
    await tester.tap(find.byType(OutlinedButton));
    expect(calls, [
      ('123456789', false),
      ('123456789', false),
      ('192.168.1.5', false),
      ('192.168.1.5', true),
    ]);
  });
}
