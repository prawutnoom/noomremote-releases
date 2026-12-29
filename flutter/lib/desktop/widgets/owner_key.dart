import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/pairing_model.dart';

/// The secret all computers of one owner share. The owner's private package brings it along;
/// without that it is made on one computer and pasted on the others.
class OwnerKeySettings extends StatefulWidget {
  const OwnerKeySettings({Key? key}) : super(key: key);

  @override
  State<OwnerKeySettings> createState() => _OwnerKeySettingsState();
}

class _OwnerKeySettingsState extends State<OwnerKeySettings> {
  bool? _present;

  @override
  void initState() {
    super.initState();
    _try(() async {});
  }

  Future<void> _try(Future<void> Function() action) async {
    try {
      await action();
      final present = await OwnerKey.present();
      if (mounted) setState(() => _present = present);
    } on PairingException catch (e) {
      showToast(translate(e.message));
    }
  }

  void _copy() => _try(() async {
        await Clipboard.setData(ClipboardData(text: await OwnerKey.show()));
        showToast(translate('Copied'));
      });

  void _create() {
    // Nothing is lost when there was none.
    if (_present == false) {
      _try(OwnerKey.create);
      return;
    }
    gFFI.dialogManager.show((setState, close, context) {
      submit() {
        close();
        _try(OwnerKey.create);
      }

      return CustomAlertDialog(
        title: Text(translate('Create new key')),
        content: Text(translate('new-owner-key-tip')),
        actions: [
          dialogButton('Cancel', onPressed: close, isOutline: true),
          dialogButton('Create new key', onPressed: submit),
        ],
        onSubmit: submit,
        onCancel: close,
      );
    });
  }

  void _paste() {
    final controller = TextEditingController();
    gFFI.dialogManager.show((setState, close, context) {
      submit() {
        close();
        _try(() => OwnerKey.use(controller.text));
      }

      return CustomAlertDialog(
        title: Text(translate('Enter key')),
        content: TextField(
            controller: controller, autofocus: true, obscureText: true),
        actions: [
          dialogButton('Cancel', onPressed: close, isOutline: true),
          dialogButton('OK', onPressed: submit),
        ],
        onSubmit: submit,
        onCancel: close,
      );
    });
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(translate(
              _present == false ? 'no-owner-key-tip' : 'owner-key-tip')),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (_present == true)
                OutlinedButton(
                    onPressed: _copy, child: Text(translate('Copy key'))),
              OutlinedButton(
                  onPressed: _paste, child: Text(translate('Enter key'))),
              OutlinedButton(
                  onPressed: _create, child: Text(translate('Create new key'))),
            ],
          ),
        ],
      );
}
