import 'dart:math';
import 'dart:ui';

import 'package:flutter/foundation.dart';

/// How much wider than high, or higher than wide, [MonitorLayoutMode.smartFit] may make a display.
const kSmartFitDistortion = 1.08;

/// How the displays of the other computer are arranged while all of them are shown.
/// The names are what is saved for the computer.
enum MonitorLayoutMode {
  /// In the lines that show most of them, stretched by [kSmartFitDistortion] at the most.
  smartFit,

  /// Every display stretched, so that together they cover the whole window.
  fill,

  /// Side by side, each as tall as the window. Wider than the window: panned.
  fitHeight,

  /// In rows and columns, as large as they get without distortion.
  grid,

  /// Where they really are, scaled by the view style.
  physical;

  static MonitorLayoutMode of(String? saved, int displays) =>
      values.asNameMap()[saved] ?? (displays == 2 ? smartFit : physical);
}

/// Where every display is drawn, and which point of it is where. `remote` is in the coordinates of
/// the other desktop, `local` in those of the picture, whose top left corner is zero.
class MonitorLayout {
  final MonitorLayoutMode mode;
  final Size view;
  final Size size;
  final List<Rect> remote;
  final List<Rect> local;

  const MonitorLayout._(
      this.mode, this.view, this.size, this.remote, this.local);

  factory MonitorLayout(MonitorLayoutMode mode, List<Rect> remote, Size view) {
    final local = List.filled(remote.length, Rect.zero);
    final all = [for (var i = 0; i < remote.length; i++) i];
    var size = view;
    switch (mode) {
      case MonitorLayoutMode.smartFit:
        _smartFit(remote, view, local);
      case MonitorLayoutMode.fill:
        _fill(remote, all, Offset.zero & view, local);
      case MonitorLayoutMode.fitHeight:
        size = _fitHeight(remote, view, local);
      case MonitorLayoutMode.grid:
        _grid(remote, view, local);
      case MonitorLayoutMode.physical:
        throw ArgumentError.value(mode, 'mode', 'the canvas draws it itself');
    }
    return MonitorLayout._(mode, view, size, remote, local);
  }

  bool isFor(MonitorLayoutMode mode, List<Rect> remote, Size view) =>
      mode == this.mode && view == this.view && listEquals(remote, this.remote);

  /// The smallest scale any display is drawn with.
  double get scale => [
        for (var i = 0; i < remote.length; i++)
          min(local[i].width / remote[i].width,
              local[i].height / remote[i].height)
      ].reduce(min);

  /// Whether a display is at [point], or no more than [slop] away.
  bool hits(Offset point, {double slop = 5}) =>
      local.any((r) => r.inflate(slop).contains(point));

  /// The display at [point] of the picture, else the nearest one.
  Rect displayAt(Offset point) => remote[_nearest(local, point)];

  /// Beside every display it is the nearest point of the nearest one.
  Offset localToRemote(Offset point) {
    final i = _nearest(local, point);
    return _map(point, local[i], remote[i]);
  }

  Offset remoteToLocal(Offset point) {
    final i = _nearest(remote, point);
    return _map(point, remote[i], local[i]);
  }

  Map<String, dynamic> toJson() => {
        'mode': mode.name,
        'view': [view.width, view.height],
        'size': [size.width, size.height],
        'remote': [for (final r in remote) _toList(r)],
        'local': [for (final r in local) _toList(r)],
      };

  static MonitorLayout? fromJson(Map<String, dynamic>? json) => json == null
      ? null
      : MonitorLayout._(
          MonitorLayoutMode.values.byName(json['mode']),
          Size(json['view'][0], json['view'][1]),
          Size(json['size'][0], json['size'][1]),
          [for (final r in json['remote']) _fromList(r)],
          [for (final r in json['local']) _fromList(r)],
        );

  static List<double> _toList(Rect r) => [r.left, r.top, r.width, r.height];
  static Rect _fromList(List<dynamic> v) =>
      Rect.fromLTWH(v[0], v[1], v[2], v[3]);
}

int _nearest(List<Rect> rects, Offset point) {
  final inside = rects.indexWhere((r) => r.contains(point));
  if (inside >= 0) return inside;
  double distance(Rect r) => Offset(
        max(0, max(r.left - point.dx, point.dx - r.right)),
        max(0, max(r.top - point.dy, point.dy - r.bottom)),
      ).distanceSquared;
  var best = 0;
  for (var i = 1; i < rects.length; i++) {
    if (distance(rects[i]) < distance(rects[best])) best = i;
  }
  return best;
}

/// First pixel to first pixel and last to last: every edge can be reached at any scale.
Offset _map(Offset point, Rect from, Rect to) {
  double axis(double v, double from, double length, double to, double toLength) {
    final part = length <= 1 ? 0.0 : ((v - from) / (length - 1)).clamp(0.0, 1.0);
    return to + part * max(0.0, toLength - 1);
  }

  return Offset(
    axis(point.dx, from.left, from.width, to.left, to.width),
    axis(point.dy, from.top, from.height, to.top, to.height),
  );
}

double _start(Rect r, bool columns) => columns ? r.left : r.top;
double _end(Rect r, bool columns) => columns ? r.right : r.bottom;

/// Splits [group] where a straight line crosses no display: into columns, or else into rows.
List<List<int>> _split(List<Rect> remote, List<int> group, bool columns) {
  final sorted = [...group]..sort((a, b) {
      final by = _start(remote[a], columns).compareTo(_start(remote[b], columns));
      return by != 0
          ? by
          : _start(remote[a], !columns).compareTo(_start(remote[b], !columns));
    });
  final parts = <List<int>>[];
  var end = double.negativeInfinity;
  for (final i in sorted) {
    if (_start(remote[i], columns) >= end) parts.add([]);
    parts.last.add(i);
    end = max(end, _end(remote[i], columns));
  }
  return parts;
}

void _fill(List<Rect> remote, List<int> group, Rect area, List<Rect> local) {
  if (group.length == 1) {
    local[group.single] = area;
    return;
  }
  for (final columns in [true, false]) {
    final parts = _split(remote, group, columns);
    if (parts.length == 1) continue;
    final lengths = [
      for (final part in parts)
        part.map((i) => _end(remote[i], columns)).reduce(max) -
            part.map((i) => _start(remote[i], columns)).reduce(min)
    ];
    final total = lengths.reduce((a, b) => a + b);
    var done = 0.0;
    for (var p = 0; p < parts.length; p++) {
      final from = done / total;
      done += lengths[p];
      final to = done / total;
      _fill(
          remote,
          parts[p],
          columns
              ? Rect.fromLTRB(area.left + area.width * from, area.top,
                  area.left + area.width * to, area.bottom)
              : Rect.fromLTRB(area.left, area.top + area.height * from,
                  area.right, area.top + area.height * to),
          local);
    }
    return;
  }
  // No line separates them: overlapping displays, or a pinwheel.
  _scaled(remote, group, area, local);
}

void _scaled(List<Rect> remote, List<int> group, Rect area, List<Rect> local) {
  final all =
      group.map((i) => remote[i]).reduce((a, b) => a.expandToInclude(b));
  final sx = area.width / all.width, sy = area.height / all.height;
  for (final i in group) {
    final r = remote[i].shift(-all.topLeft);
    local[i] = Rect.fromLTWH(area.left + r.left * sx, area.top + r.top * sy,
        r.width * sx, r.height * sy);
  }
}

/// Row by row, each from left to right.
List<int> _readingOrder(List<Rect> remote) => [
      for (final row in _split(
          remote, [for (var i = 0; i < remote.length; i++) i], false))
        ...row..sort((a, b) => remote[a].left.compareTo(remote[b].left))
    ];

Size _fitHeight(List<Rect> remote, Size view, List<Rect> local) {
  var x = 0.0;
  for (final i in _readingOrder(remote)) {
    final width = remote[i].width * view.height / remote[i].height;
    local[i] = Rect.fromLTWH(x, 0, width, view.height);
    x += width;
  }
  if (x < view.width) {
    for (var i = 0; i < local.length; i++) {
      local[i] = local[i].shift(Offset((view.width - x) / 2, 0));
    }
  }
  return Size(max(x, view.width), view.height);
}

void _grid(List<Rect> remote, Size view, List<Rect> local) {
  final order = _readingOrder(remote);
  var best = 0.0;
  for (var columns = order.length; columns > 0; columns--) {
    final rows = [
      for (var i = 0; i < order.length; i += columns)
        order.sublist(i, min(i + columns, order.length))
    ];
    final cell = Size(view.width / columns, view.height / rows.length);
    Size fitted(int i) =>
        remote[i].size *
        min(cell.width / remote[i].width, cell.height / remote[i].height);
    final area = order
        .map((i) => fitted(i).width * fitted(i).height)
        .reduce((a, b) => a + b);
    // Equal but for rounding: the one with more columns, found first, stays.
    if (area <= best * 1.001) continue;
    best = area;
    final heights = [
      for (final row in rows) row.map((i) => fitted(i).height).reduce(max)
    ];
    var y = (view.height - heights.reduce((a, b) => a + b)) / 2;
    for (var r = 0; r < rows.length; r++) {
      final width =
          rows[r].map((i) => fitted(i).width).reduce((a, b) => a + b);
      var x = (view.width - width) / 2;
      for (final i in rows[r]) {
        final size = fitted(i);
        local[i] =
            Offset(x, y + (heights[r] - size.height) / 2) & size;
        x += size.width;
      }
      y += heights[r];
    }
  }
}

/// The displays fill lines without gaps and keep their shape. The whole picture is then stretched
/// towards the window, along the side that has room left.
void _smartFit(List<Rect> remote, Size view, List<Rect> local) {
  var best = 0.0;
  for (final (i, displays) in _arrangements(remote).indexed) {
    final all = displays.reduce((a, b) => a.expandToInclude(b)).size;
    final toWidth = view.width / all.width, toHeight = view.height / all.height;
    final most = min(toWidth, toHeight) * kSmartFitDistortion;
    final sx = min(toWidth, most), sy = min(toHeight, most);
    final area = displays
            .map((r) => r.width * r.height)
            .reduce((a, b) => a + b) *
        sx *
        sy;
    // Side by side comes first, and stays unless another one shows clearly more.
    final worth = i == 0 ? area * 1.05 : area;
    if (worth <= best * 1.001) continue;
    best = worth;
    final x = (view.width - all.width * sx) / 2;
    final y = (view.height - all.height * sy) / 2;
    for (final (d, r) in displays.indexed) {
      // By its edges: a width of its own would round differently, and keep the mouse from the last
      // pixel at the edge of the window.
      local[d] = Rect.fromLTRB(x + r.left * sx, y + r.top * sy,
          x + r.right * sx, y + r.bottom * sy);
    }
  }
}

/// Every way to break the displays into lines, in any scale but each in its own shape, with the
/// top left corner at zero. The first one is all of them side by side.
Iterable<List<Rect>> _arrangements(List<Rect> remote) sync* {
  final all = [for (var i = 0; i < remote.length; i++) i];
  final across = [
    for (final column in _split(remote, all, true))
      ...column..sort((a, b) => remote[a].top.compareTo(remote[b].top))
  ];
  yield _lines(remote, [across], true, false);
  final rows = _readingOrder(remote);
  for (final (order, inRows) in [(rows, true), (across, false)]) {
    for (final lines in _breaks(order)) {
      yield _lines(remote, lines, inRows, false);
      yield _lines(remote, lines, inRows, true);
    }
  }
}

/// All the ways, or with many displays only lines of the same number.
Iterable<List<List<int>>> _breaks(List<int> order) sync* {
  final n = order.length;
  final ways = n <= 6
      ? [for (var way = 0; way < 1 << (n - 1); way++) way]
      : [
          for (var length = n; length > 0; length--)
            [for (var i = length; i < n; i += length) 1 << (i - 1)]
                .fold(0, (a, b) => a | b)
        ];
  for (final way in ways) {
    final lines = [
      [order.first]
    ];
    for (var i = 1; i < n; i++) {
      if (way >> (i - 1) & 1 == 1) lines.add([]);
      lines.last.add(order[i]);
    }
    yield lines;
  }
}

/// Rows, or columns, that are either as thick as each other or, if [even], as long.
List<Rect> _lines(
    List<Rect> remote, List<List<int>> lines, bool inRows, bool even) {
  // Along the line, of a display that is 1 thick.
  double length(int i) => inRows
      ? remote[i].width / remote[i].height
      : remote[i].height / remote[i].width;
  final lengths = [
    for (final line in lines) line.map(length).reduce((a, b) => a + b)
  ];
  final longest = even ? 1.0 : lengths.reduce(max);
  final placed = List.filled(remote.length, Rect.zero);
  var across = 0.0;
  for (final (l, line) in lines.indexed) {
    final thick = even ? 1 / lengths[l] : 1.0;
    var along = (longest - lengths[l] * thick) / 2;
    for (final i in line) {
      final size = length(i) * thick;
      placed[i] = inRows
          ? Rect.fromLTWH(along, across, size, thick)
          : Rect.fromLTWH(across, along, thick, size);
      along += size;
    }
    across += thick;
  }
  return placed;
}
