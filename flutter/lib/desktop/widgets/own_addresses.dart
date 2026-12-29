import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/desktop/widgets/guide.dart';
import 'package:flutter_hbb/desktop/widgets/polling.dart';
import 'package:flutter_hbb/models/pairing_model.dart';
import 'package:url_launcher/url_launcher.dart';

/// The addresses to type on another computer. A click copies one.
class OwnAddressList extends StatefulWidget {
  const OwnAddressList({Key? key}) : super(key: key);

  @override
  State<OwnAddressList> createState() => _OwnAddressListState();
}

class _OwnAddressListState extends State<OwnAddressList> with Polling {
  OwnAddresses? _addresses;

  @override
  Duration get pollInterval => const Duration(seconds: 10);

  @override
  Future<void> poll() async {
    final addresses = await OwnAddresses.find();
    if (mounted) setState(() => _addresses = addresses);
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ..._group('Tailscale', 'own-tailscale-tip', _addresses?.tailscale),
          ..._group('LAN', 'own-lan-tip', _addresses?.lan),
          if (_addresses?.tailscale.isEmpty == true)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => launchUrl(Uri.parse(tailscaleDownload)),
                icon: const Icon(Icons.download, size: 18),
                label: Text(translate('Download Tailscale')),
              ),
            ),
        ],
      );

  List<Widget> _group(String name, String tip, List<String>? addresses) => [
        if (addresses != null && addresses.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Text.rich(
              TextSpan(text: name, children: [
                TextSpan(
                    text: '  ${translate(tip)}',
                    style: const TextStyle(fontSize: 11)),
              ]),
              style: const TextStyle(fontSize: 12, color: MyTheme.muted),
            ),
          ),
          for (final address in addresses) _address(address),
          const SizedBox(height: 8),
        ],
      ];

  Widget _address(String address) => Tooltip(
        message: translate('Copy'),
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () {
            Clipboard.setData(ClipboardData(text: address));
            showToast(translate('Copied'));
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
            child: Row(children: [
              Expanded(
                  child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(address,
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w500)))),
              const Icon(Icons.copy, size: 16),
            ]),
          ),
        ),
      );
}
