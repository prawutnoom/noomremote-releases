import 'dart:async';

import 'package:flutter/material.dart';

/// Repeats [poll] while the page is on screen, and not at all behind a hidden window.
mixin Polling<T extends StatefulWidget> on State<T> {
  Duration get pollInterval;
  Future<void> poll();

  Timer? _pollTimer;
  bool _polling = false;

  @override
  void initState() {
    super.initState();
    pollNow();
    _pollTimer = Timer.periodic(pollInterval, (_) => pollNow());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> pollNow() async {
    final state = WidgetsBinding.instance.lifecycleState;
    if (_polling ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      return;
    }
    _polling = true;
    try {
      await poll();
    } finally {
      _polling = false;
    }
  }
}
