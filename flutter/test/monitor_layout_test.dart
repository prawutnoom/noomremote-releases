import 'dart:convert';
import 'dart:math';
import 'dart:ui';

import 'package:flutter_hbb/models/monitor_layout.dart';
import 'package:flutter_test/flutter_test.dart';

Rect _display(double x, double y, double width, double height) =>
    Rect.fromLTWH(x, y, width, height);

const _window = Size(1600, 900);

// The second one stands left of the main one and is shorter.
final _pair = [_display(0, 0, 2560, 1440), _display(-1920, 200, 1920, 1080)];
final _four = [
  for (var i = 0; i < 4; i++) _display(i * 1920, 0, 1920, 1080),
];
// Two on top of each other beside a tall one.
final _mixed = [
  _display(0, 0, 1080, 1920),
  _display(1080, 0, 1920, 1080),
  _display(1080, 1080, 1920, 1080),
];

double _area(Rect r) => r.width * r.height;

void main() {
  test('two displays get a smart fit unless something else was chosen', () {
    expect(MonitorLayoutMode.of(null, 2), MonitorLayoutMode.smartFit);
    expect(MonitorLayoutMode.of('', 2), MonitorLayoutMode.smartFit);
    expect(MonitorLayoutMode.of(null, 3), MonitorLayoutMode.physical);
    for (final mode in MonitorLayoutMode.values) {
      expect(MonitorLayoutMode.of(mode.name, 2), mode);
    }
  });

  test('smart fit shows every display whole, and hardly stretched', () {
    final fullHd = _four.sublist(0, 2);
    final wqhd = [_display(0, 0, 2560, 1440), _display(2560, 0, 2560, 1440)];
    final upright = [_display(0, 0, 1080, 1920), _display(1080, 420, 1920, 1080)];
    for (final (displays, view, covered) in [
      // MacBook, in fullscreen and in a window.
      (fullHd, const Size(1440, 900), 0.6),
      (fullHd, const Size(1440, 780), 0.56),
      (wqhd, const Size(1728, 1080), 0.6),
      (_pair, const Size(1440, 900), 0.6),
      (upright, const Size(1440, 900), 0.73),
      (_four, const Size(1440, 900), 0.97),
      (_four, const Size(1920, 1080), 1.0),
      (_four.sublist(0, 3), const Size(1920, 1080), 0.75),
      (_mixed, const Size(1440, 900), 0.97),
      (_mixed, const Size(400, 900), 0.5),
    ]) {
      final reason = '$displays in $view';
      final layout = MonitorLayout(MonitorLayoutMode.smartFit, displays, view);
      final window = (Offset.zero & view).inflate(0.01);
      expect(layout.size, view);
      for (final (i, r) in layout.local.indexed) {
        final stretched = r.size.aspectRatio / displays[i].size.aspectRatio;
        expect(max(stretched, 1 / stretched), lessThan(1.08 + 1e-6),
            reason: reason);
        expect(window.contains(r.topLeft) && window.contains(r.bottomRight),
            true,
            reason: reason);
        for (final other in layout.local.skip(i + 1)) {
          final both = r.intersect(other);
          expect(min(both.width, both.height), lessThan(0.01), reason: reason);
        }
        final remote = displays[i];
        for (final corner in [
          remote.topLeft,
          remote.topRight - const Offset(1, 0),
          remote.bottomLeft - const Offset(0, 1),
          remote.bottomRight - const Offset(1, 1),
        ]) {
          final back = layout.localToRemote(layout.remoteToLocal(corner));
          expect((back - corner).distance, lessThan(0.01), reason: reason);
        }
      }
      final all = layout.local.reduce((a, b) => a.expandToInclude(b));
      expect((all.center - view.center(Offset.zero)).distance, lessThan(0.01),
          reason: reason);
      expect(layout.local.map(_area).reduce((a, b) => a + b),
          greaterThanOrEqualTo(covered * view.width * view.height - 1),
          reason: reason);
    }
  });

  test('smart fit puts two displays where they show more, else side by side',
      () {
    List<Rect> local(double width, [List<Rect>? displays]) => MonitorLayout(
            MonitorLayoutMode.smartFit, displays ?? _pair, Size(width, 900))
        .local;
    bool sideBySide(double width) => local(width)[0].left > 100;

    expect(local(1600)[1].right, closeTo(local(1600)[0].left, 0.01));
    expect(local(1440)[1].bottom, closeTo(local(1440)[0].top, 0.01));
    // Dragging the edge of the window changes it once, not back and forth.
    final wide = [for (var w = 600.0; w < 2400; w += 7) sideBySide(w)];
    expect(wide.first, false);
    expect(wide.last, true);
    expect(wide.lastIndexOf(false) + 1, wide.indexOf(true));
  });

  test('fill leaves no black area', () {
    for (final displays in [_pair, _four, _mixed]) {
      final layout = MonitorLayout(MonitorLayoutMode.fill, displays, _window);
      expect(layout.size, _window);
      expect(layout.local.map(_area).reduce((a, b) => a + b),
          closeTo(_window.width * _window.height, 0.01));
      for (final r in layout.local) {
        expect((Offset.zero & _window).inflate(0.01).contains(r.topLeft), true);
      }
    }
    final pair = MonitorLayout(MonitorLayoutMode.fill, _pair, _window).local;
    expect(pair[1].left, 0);
    expect(pair[0].left, closeTo(pair[1].right, 0.01));
  });

  test('full height keeps the shape and is wider than the window', () {
    final layout =
        MonitorLayout(MonitorLayoutMode.fitHeight, _pair, _window);
    expect(layout.size.width, closeTo(3200, 0.01));
    expect(layout.size.height, 900);
    for (final (i, r) in layout.local.indexed) {
      expect(r.height, 900);
      expect(r.size.aspectRatio, closeTo(_pair[i].size.aspectRatio, 0.001));
    }
  });

  test('the grid puts four displays two by two', () {
    final local =
        MonitorLayout(MonitorLayoutMode.grid, _four, _window).local;
    expect(local, [
      _display(0, 0, 800, 450),
      _display(800, 0, 800, 450),
      _display(0, 450, 800, 450),
      _display(800, 450, 800, 450),
    ]);
    final three =
        MonitorLayout(MonitorLayoutMode.grid, _four.sublist(0, 3), _window);
    expect(three.local[2], _display(400, 450, 800, 450));
  });

  test('a point of the picture and of the other desktop are the same', () {
    for (final mode in MonitorLayoutMode.values) {
      if (mode == MonitorLayoutMode.physical) continue;
      for (final displays in [_pair, _four, _mixed]) {
        final layout = MonitorLayout(mode, displays, _window);
        for (final (i, r) in displays.indexed) {
          for (final part in [0.0, 0.25, 0.5, 0.99, 1.0]) {
            final remote = Offset(r.left + (r.width - 1) * part,
                r.top + (r.height - 1) * (1 - part));
            final local = layout.remoteToLocal(remote);
            expect(layout.local[i].contains(local), true);
            expect(layout.displayAt(local), r);
            final back = layout.localToRemote(local);
            expect((back - remote).distance, lessThan(0.01));
          }
          // The picture is drawn with the plain scale. The mouse may be off by one pixel of it.
          final centre = layout.localToRemote(layout.local[i].center);
          expect((centre.dx - r.center.dx).abs(),
              lessThanOrEqualTo(r.width / layout.local[i].width));
          expect((centre.dy - r.center.dy).abs(),
              lessThanOrEqualTo(r.height / layout.local[i].height));
        }
      }
    }
  });

  test('the last pixel of the window is the last one of the display', () {
    final layout = MonitorLayout(MonitorLayoutMode.fill, _pair, _window);
    final corner = layout.localToRemote(const Offset(1599, 899));
    expect((corner.dx.toInt(), corner.dy.toInt()), (2559, 1439));
    expect(layout.localToRemote(Offset.zero), const Offset(-1920, 200));
    // At any size, for what is sent are whole pixels.
    for (var width = 1000.0; width < 2400; width += 7) {
      final view = Size(width, 900);
      final mixed = MonitorLayout(MonitorLayoutMode.smartFit, _mixed, view);
      final last = mixed.localToRemote(Offset(width - 1, 899));
      if (mixed.local[2].right > width - 0.01) expect(last.dx.toInt(), 2999);
      if (mixed.local[2].bottom > 899.99) expect(last.dy.toInt(), 2159);
    }
  });

  test('beside the displays there is nothing, and the nearest point is known',
      () {
    final layout =
        MonitorLayout(MonitorLayoutMode.grid, _four.sublist(0, 3), _window);
    const beside = Offset(300, 700);
    expect(layout.hits(beside), false);
    expect(layout.hits(const Offset(397, 700)), true);
    expect(layout.localToRemote(beside).dx, _four[2].left);
  });

  test('another window gets the same layout', () {
    final layout = MonitorLayout(MonitorLayoutMode.fill, _pair, _window);
    final copy = MonitorLayout.fromJson(jsonDecode(jsonEncode(layout)))!;
    expect(copy.isFor(layout.mode, _pair, _window), true);
    expect(copy.local, layout.local);
    expect(copy.size, layout.size);
    expect(MonitorLayout.fromJson(null), null);
  });
}
