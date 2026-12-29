import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/pairing_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/update_model.dart';
import 'package:url_launcher/url_launcher.dart';

/// Offers a newer version, and is not there without one.
class UpdateNotice extends StatefulWidget {
  final Future<Update?> Function() find;

  const UpdateNotice({Key? key, this.find = Update.find}) : super(key: key);

  @override
  State<UpdateNotice> createState() => _UpdateNoticeState();
}

class _UpdateNoticeState extends State<UpdateNotice> {
  Timer? _timer;
  Update? _update;
  int? _percent;
  String _result = '';

  @override
  void initState() {
    super.initState();
    _find();
    _timer = Timer.periodic(const Duration(hours: 6), (_) => _find());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _find() async {
    if (_percent != null) return;
    try {
      final update = await widget.find();
      if (mounted) setState(() => _update = update);
    } catch (e) {
      // Without the internet there is nothing to offer, and nothing the user has to do.
      debugPrint('Could not look for an update: $e');
    }
  }

  Future<void> _install(Update update) async {
    setState(() {
      _percent = 0;
      _result = '';
    });
    var result = 'update-started-tip';
    try {
      await update.install((percent) {
        if (mounted && percent != _percent) setState(() => _percent = percent);
      });
    } on PairingException catch (e) {
      result = e.message;
    } catch (e) {
      debugPrint('Could not download the update: $e');
      result = 'The update could not be downloaded';
    }
    if (mounted) {
      setState(() {
        _percent = null;
        _result = result;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final update = _update;
    if (update == null) return const SizedBox();
    final percent = _percent;
    final installed = bind.mainIsInstalled();
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            const Icon(Icons.system_update_alt, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(_result.isEmpty
                  ? '${translate('A newer version is available')} (${update.version})'
                  : translate(_result)),
            ),
            const SizedBox(width: 10),
            FilledButton(
              // Only an installation can be replaced while it runs.
              onPressed: percent != null
                  ? null
                  : installed
                      ? () => _install(update)
                      : () => launchUrl(Uri.parse(downloadPage)),
              child: Text(percent != null
                  ? '$percent%'
                  : translate(installed ? 'Update' : 'Download')),
            ),
          ],
        ),
      ),
    );
  }
}
