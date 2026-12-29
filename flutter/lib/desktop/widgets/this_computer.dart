import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/desktop/widgets/guide.dart';
import 'package:flutter_hbb/desktop/widgets/language_switch.dart';
import 'package:flutter_hbb/desktop/widgets/own_addresses.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:provider/provider.dart';

/// The left side of the main window: the ID that the owner's other computers connect to.
class ThisComputer extends StatelessWidget {
  final VoidCallback onSettings;

  const ThisComputer({Key? key, required this.onSettings}) : super(key: key);

  @override
  Widget build(BuildContext context) => Container(
        width: 200,
        color: MyTheme.surface,
        padding: const EdgeInsets.fromLTRB(16, 16, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(translate('This computer'),
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(translate('this-computer-tip'),
                style: const TextStyle(fontSize: 12, color: MyTheme.muted)),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.only(left: 10),
              decoration: const BoxDecoration(
                  border:
                      Border(left: BorderSide(color: MyTheme.accent, width: 2))),
              child: ChangeNotifierProvider.value(
                value: gFFI.serverModel,
                child: Consumer<ServerModel>(
                    builder: (context, model, _) => _id(model.serverId.text)),
              ),
            ),
            const SizedBox(height: 16),
            const Expanded(
                child: SingleChildScrollView(child: OwnAddressList())),
            TextButton.icon(
              onPressed: openGuide,
              icon: const Icon(Icons.menu_book_outlined, size: 18),
              label: Text(translate('User guide')),
            ),
            Row(children: [
              TextButton.icon(
                onPressed: onSettings,
                icon: const Icon(Icons.settings_outlined, size: 18),
                label: Text(translate('Settings')),
              ),
              const Spacer(),
              const LanguageSwitch(),
            ]),
          ],
        ),
      );

  Widget _id(String id) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Expanded(
                child: Text('ID', style: TextStyle(color: MyTheme.muted))),
            IconButton(
              tooltip: translate('Copy'),
              icon: const Icon(Icons.copy, size: 16),
              splashRadius: 16,
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              padding: EdgeInsets.zero,
              onPressed: () {
                Clipboard.setData(ClipboardData(text: trimID(id)));
                showToast(translate('Copied'));
              },
            ),
          ]),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: SelectableText(id,
                style:
                    const TextStyle(fontSize: 22, fontWeight: FontWeight.w500)),
          ),
        ],
      );
}
