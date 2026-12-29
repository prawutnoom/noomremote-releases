import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/guide.dart';
import 'package:flutter_hbb/desktop/widgets/owner_key.dart';
import 'package:flutter_hbb/desktop/widgets/polling.dart';
import 'package:flutter_hbb/models/pairing_model.dart';
import 'package:url_launcher/url_launcher.dart';

/// Lets the computers of the same Tailscale network in. The owner key takes over when it is
/// switched off, and only then is there anything to see of it.
class TailscaleAccessSettings extends StatefulWidget {
  const TailscaleAccessSettings({Key? key}) : super(key: key);

  @override
  State<TailscaleAccessSettings> createState() =>
      _TailscaleAccessSettingsState();
}

class _TailscaleAccessSettingsState extends State<TailscaleAccessSettings>
    with Polling {
  var _enabled = mainGetBoolOptionSync(kOptionTailscaleAccess);
  TailscaleState? _state;

  @override
  Duration get pollInterval => const Duration(seconds: 5);

  @override
  Future<void> poll() async {
    final state = await TailscaleState.find();
    if (mounted) setState(() => _state = state);
  }

  Future<void> _enable(bool enable) async {
    setState(() => _enabled = enable);
    await mainSetBoolOption(kOptionTailscaleAccess, enable);
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(child: Text(translate('Allow access over Tailscale'))),
            Switch(value: _enabled, onChanged: _enable),
          ]),
          const SizedBox(height: 4),
          Text(translate(
              _enabled ? 'tailscale-access-tip' : 'tailscale-access-off-tip')),
          const SizedBox(height: 12),
          if (_enabled)
            ..._status()
          else ...[
            Text(translate('Owner key'),
                style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            const OwnerKeySettings(),
          ],
        ],
      );

  List<Widget> _status() {
    final state = _state;
    if (state == null) return const [];
    final address = state.address;
    return [
      Row(children: [
        Icon(Icons.circle,
            size: 9, color: state.online ? MyTheme.accent : MyTheme.danger),
        const SizedBox(width: 8),
        Text(translate(state.online ? 'Online' : 'Offline')),
      ]),
      const SizedBox(height: 8),
      if (address != null)
        Row(children: [
          Text('Tailscale IP: $address',
              style: const TextStyle(fontWeight: FontWeight.w500)),
          const SizedBox(width: 12),
          OutlinedButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: address));
              showToast(translate('Copied'));
            },
            icon: const Icon(Icons.copy, size: 16),
            label: Text(translate('Copy')),
          ),
        ]),
      if (!state.online) ...[
        Text(translate('tailscale-offline-tip')),
        TextButton.icon(
          onPressed: () => launchUrl(Uri.parse(tailscaleDownload)),
          icon: const Icon(Icons.download, size: 18),
          label: Text(translate('Download Tailscale')),
        ),
      ],
    ];
  }
}
