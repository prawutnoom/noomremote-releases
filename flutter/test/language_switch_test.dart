import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/language_switch.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  String saved = 'th';
  final told = <String>[];

  @override
  String mainGetLocalOption({required String key, dynamic hint}) =>
      key == kCommConfKeyLang ? saved : '';

  @override
  Future<void> mainSetLocalOption(
          {required String key, required String value, dynamic hint}) async =>
      saved = value;

  @override
  Future<void> mainChangeLanguage({required String lang, dynamic hint}) async =>
      told.add(lang);
}

void main() {
  testWidgets('the other language is saved and told to every window',
      (tester) async {
    final binding = _Binding();
    platformFFI.setBindingForTesting(binding);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('mixin.one/flutter_multi_window'),
        (call) async => <int>[]);
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: Center(child: LanguageSwitch()))));

    await tester.tap(find.text('TH'));
    await tester.pump();
    expect(binding.told, isEmpty);

    await tester.tap(find.text('EN'));
    await tester.pump();
    expect(binding.saved, 'en');
    expect(binding.told, ['en']);
  });
}
