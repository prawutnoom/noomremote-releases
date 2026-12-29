import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';

/// Where the owner types the ID or the address of the computer to control.
class ConnectBox extends StatefulWidget {
  final void Function(String target, {bool isFileTransfer}) onConnect;

  const ConnectBox({Key? key, this.onConnect = connect}) : super(key: key);

  @override
  State<ConnectBox> createState() => _ConnectBoxState();
}

class _ConnectBoxState extends State<ConnectBox> {
  final _target = IDTextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _target.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _connect({bool isFileTransfer = false}) {
    if (_target.id.isEmpty) {
      _focus.requestFocus();
    } else {
      widget.onConnect(_target.id, isFileTransfer: isFileTransfer);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(translate('Control another computer'),
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              TextField(
                controller: _target,
                focusNode: _focus,
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                inputFormatters: [IDTextInputFormatter()],
                style: const TextStyle(fontSize: 20),
                decoration:
                    InputDecoration(hintText: translate('ID or IP address')),
                onSubmitted: (_) => _connect(),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed: () => _connect(isFileTransfer: true),
                    child: Text(translate('Send files')),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: _connect,
                    child: Text(translate('Connect')),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
}
