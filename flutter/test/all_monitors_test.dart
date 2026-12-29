import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/remote_page.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/monitor_layout.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

class _Binding extends Fake implements RustdeskImpl {
  final options = <String, String>{};
  String viewStyle = kRemoteViewStyleAdaptive;
  bool texture = true;
  Map<String, dynamic>? sent;

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';

  @override
  Future<String?> sessionGetViewStyle(
          {required UuidValue sessionId, dynamic hint}) async =>
      viewStyle;

  @override
  bool mainGetUseTextureRender({dynamic hint}) => texture;

  @override
  Future<String?> sessionGetFlutterOption(
          {required UuidValue sessionId,
          required String k,
          dynamic hint}) async =>
      options[k];

  @override
  Future<void> sessionSetFlutterOption(
          {required UuidValue sessionId,
          required String k,
          required String v,
          dynamic hint}) async =>
      options[k] = v;

  @override
  Future<void> sessionSetSize(
      {required UuidValue sessionId,
      required int display,
      required int width,
      required int height,
      dynamic hint}) async {}

  @override
  Future<void> sessionSendMouse(
          {required UuidValue sessionId,
          required String msg,
          dynamic hint}) async =>
      sent = jsonDecode(msg);
}

Display _display(double x, double y, int width, int height) => Display()
  ..x = x
  ..y = y
  ..width = width
  ..height = height;

Widget _picture(FFI ffi) => Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: EdgeInsets.only(
              left: CanvasModel.leftToEdge, top: CanvasModel.topToEdge),
          child: MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: ffi.imageModel),
              ChangeNotifierProvider.value(value: ffi.canvasModel),
            ],
            child: ImagePaint(
              ffi: ffi,
              id: ffi.id,
              zoomCursor: false.obs,
              cursorOverImage: false.obs,
              keyboardEnabled: true.obs,
              remoteCursorMoved: false.obs,
            ),
          ),
        ),
      ),
    );

void main() {
  isTest = true;

  final texture = ValueVariant({true, false});
  testWidgets('one display fills the window, and every corner can be reached',
      (tester) async {
    final binding = _Binding()
      ..viewStyle = kRemoteViewStyleFill
      ..texture = texture.currentValue!;
    platformFFI.setBindingForTesting(binding);
    final ffi = FFI(null)..id = 'test';
    final canvas = ffi.canvasModel;
    ffi.imageModel.updateUserTextureRender();
    ffi.ffiModel.pi
      ..platform = kPeerPlatformWindows
      ..displays.value = [_display(1920, 0, 1920, 1080)]
      ..currentDisplay = 0;
    await ffi.ffiModel.updateCurDisplay(ffi.sessionId);
    await tester.pumpWidget(_picture(ffi));

    final window = Offset(CanvasModel.leftToEdge, CanvasModel.topToEdge);
    expect(tester.getRect(find.byType(binding.texture ? Texture : RawImage)),
        window & canvas.size);
    for (final (at, x, y) in [
      (Offset.zero, 1920, 0),
      (canvas.size.center(Offset.zero), 2880, 540),
      (canvas.size.bottomRight(const Offset(-1, -1)), 3840, 1080),
    ]) {
      ffi.inputModel
          .handleMouse({'type': 'mousemove', 'buttons': 0}, window + at);
      await tester.pump();
      expect(double.parse(binding.sent!['x']), closeTo(x, 2), reason: '$at');
      expect(double.parse(binding.sent!['y']), closeTo(y, 2), reason: '$at');
    }
    expect(binding.sent!['x'], '3840');
    expect(binding.sent!['y'], '1080');
  }, variant: texture);

  testWidgets('the mouse points at what is drawn under it, in every layout',
      (tester) async {
    final binding = _Binding();
    platformFFI.setBindingForTesting(binding);
    final ffi = FFI(null)..id = 'test';
    final canvas = ffi.canvasModel;
    final displays = [
      _display(0, 0, 2560, 1440),
      _display(-1920, 200, 1920, 1080),
    ];
    ffi.ffiModel.pi
      ..platform = kPeerPlatformWindows
      ..displays.value = displays
      ..currentDisplay = kAllDisplayValue;
    await ffi.ffiModel.updateCurDisplay(ffi.sessionId);
    await tester.pumpWidget(_picture(ffi));

    Rect drawn(int display) => tester.getRect(find.byType(Texture).at(display));

    final window = Offset(CanvasModel.leftToEdge, CanvasModel.topToEdge);
    for (final mode in MonitorLayoutMode.values) {
      await canvas.setMonitorLayout(mode);
      expect(binding.options[kOptionMonitorLayout], mode.name);
      final pointedAt = <int>{};
      for (final part in [0.02, 0.2, 0.4, 0.6, 0.8, 0.98]) {
        final mouse = window +
            Offset(canvas.size.width * part, canvas.size.height * part);
        // A picture wider than the window follows the mouse, so look at it afterwards.
        ffi.inputModel.handleMouse({'type': 'mousemove', 'buttons': 0}, mouse);
        await tester.pump();
        final i = [0, 1].indexWhere((i) => drawn(i).contains(mouse));
        if (i < 0) continue;
        pointedAt.add(i);
        final (area, d) = (drawn(i), displays[i]);
        final at = Offset((mouse.dx - area.left) / area.width * d.width,
            (mouse.dy - area.top) / area.height * d.height);
        final sent = Offset(double.parse(binding.sent!['x']) - d.x,
            double.parse(binding.sent!['y']) - d.y);
        // One pixel of the window, and one for the rounding.
        expect((sent.dx - at.dx).abs(), lessThan(d.width / area.width + 1),
            reason: '$mode $part');
        expect((sent.dy - at.dy).abs(), lessThan(d.height / area.height + 1),
            reason: '$mode $part');
      }
      expect(pointedAt, {0, 1}, reason: '$mode');
    }

    await canvas.setMonitorLayout(MonitorLayoutMode.fill);
    await tester.pump();
    expect(drawn(1).topLeft, window);
    expect(drawn(0).bottomRight.dx, closeTo(window.dx + canvas.size.width, 0.01));
    expect(drawn(0).height, canvas.size.height);
  });

  testWidgets('smart fit reaches every corner, in fullscreen too',
      (tester) async {
    final binding = _Binding();
    platformFFI.setBindingForTesting(binding);
    addTearDown(() => stateGlobal.fullscreen.value = false);
    final ffi = FFI(null)..id = 'test';
    final canvas = ffi.canvasModel;
    ffi.ffiModel.pi
      ..platform = kPeerPlatformWindows
      ..currentDisplay = kAllDisplayValue;

    List<Element>? textures;
    for (final (displays, stacked) in [
      ([_display(0, 0, 2560, 1440), _display(2560, 0, 2560, 1440)], true),
      ([_display(0, 0, 1080, 1920), _display(1080, 420, 1920, 1080)], false),
      ([_display(0, 0, 1440, 2560), _display(-1080, 0, 1080, 1920)], false),
    ]) {
      ffi.ffiModel.pi.displays.value = displays;
      await ffi.ffiModel.updateCurDisplay(ffi.sessionId);
      for (final fullscreen in [false, true, false]) {
        stateGlobal.fullscreen.value = fullscreen;
        await canvas.updateViewStyle();
        await tester.pumpWidget(_picture(ffi));
        expect(canvas.layout!.mode, MonitorLayoutMode.smartFit);
        expect(canvas.layout!.view, canvas.size);
        // Moved, not made again: that would flash.
        final now = tester.elementList(find.byType(Texture)).toList();
        expect(now, textures ??= now);

        final drawn = [
          for (var i = 0; i < 2; i++) tester.getRect(find.byType(Texture).at(i))
        ];
        expect(drawn[1].top > drawn[0].top, stacked);
        for (final (i, area) in drawn.indexed) {
          final d = displays[i];
          for (final (right, bottom) in [(0, 0), (1, 0), (0, 1), (1, 1)]) {
            ffi.inputModel.handleMouse(
                {'type': 'mousemove', 'buttons': 0},
                area.topLeft +
                    Offset(
                        (area.width - 1) * right, (area.height - 1) * bottom));
            await tester.pump();
            // Whole pixels are sent, cut off behind the point.
            expect(double.parse(binding.sent!['x']),
                closeTo(d.x + (d.width - 1) * right, 1));
            expect(double.parse(binding.sent!['y']),
                closeTo(d.y + (d.height - 1) * bottom, 1));
          }
        }
      }
    }
  });
}
