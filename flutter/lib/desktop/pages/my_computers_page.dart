import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/desktop/widgets/polling.dart';
import 'package:flutter_hbb/models/pairing_model.dart';

/// The computers this one was connected to before, or those on this network.
class MyComputersPage extends StatefulWidget {
  const MyComputersPage({Key? key}) : super(key: key);

  @override
  State<MyComputersPage> createState() => _MyComputersPageState();
}

class _MyComputersPageState extends State<MyComputersPage> with Polling {
  bool _nearby = false;
  List<Computer>? _computers;
  String _error = '';

  @override
  Duration get pollInterval => const Duration(seconds: 2);

  @override
  Future<void> poll() async {
    final nearby = _nearby;
    List<Computer>? computers;
    var error = '';
    try {
      computers =
          nearby ? await Computer.onThisNetwork() : await Computer.list();
    } on PairingException catch (e) {
      error = e.message;
    }
    if (!mounted || nearby != _nearby) return;
    setState(() {
      _computers = computers ?? _computers;
      _error = error;
    });
  }

  void _show(bool nearby) {
    setState(() {
      _nearby = nearby;
      _computers = null;
    });
    pollNow();
  }

  @override
  Widget build(BuildContext context) {
    final computers = _computers;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          _tab('My computers', false),
          const SizedBox(width: 8),
          _tab('On this network', true),
        ]),
        if (_error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(translate(_error),
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        const SizedBox(height: 12),
        if (computers != null)
          Expanded(
            child: computers.isEmpty
                ? _empty(context)
                : GridView.builder(
                    padding: const EdgeInsets.only(bottom: 12),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 240,
                      mainAxisExtent: 136,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                    ),
                    itemCount: computers.length,
                    itemBuilder: (_, index) => ComputerCard(
                        key: ValueKey(computers[index].id),
                        computer: computers[index],
                        onChanged: pollNow),
                  ),
          ),
      ],
    );
  }

  Widget _tab(String label, bool nearby) => TextButton(
        onPressed: () => _show(nearby),
        style: TextButton.styleFrom(
          foregroundColor: nearby == _nearby ? MyTheme.accent : MyTheme.muted,
          backgroundColor: nearby == _nearby ? MyTheme.surface : null,
        ),
        child: Text(translate(label)),
      );

  Widget _empty(BuildContext context) => Center(
        child: Text(
          translate(_nearby ? 'no-nearby-computers-tip' : 'no-computers-tip'),
          textAlign: TextAlign.center,
          style: TextStyle(color: Theme.of(context).hintColor),
        ),
      );
}

class ComputerCard extends StatelessWidget {
  final Computer computer;
  final VoidCallback onChanged;

  const ComputerCard(
      {Key? key, required this.computer, required this.onChanged})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {},
        onDoubleTap: () => connect(computer.id),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Ink(
                color: MyTheme.raised,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    getPlatformImage(computer.platform, size: 38),
                    const SizedBox(height: 8),
                    Text(computer.account,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12, color: MyTheme.muted)),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Row(
                children: [
                  _status(),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(computer.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  if (computer.ping != null)
                    Text('${computer.ping} ms',
                        style: const TextStyle(
                            fontSize: 12, color: MyTheme.muted)),
                  _menu(context),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _status() {
    final online = computer.online;
    final text = translate(online == null
        ? 'Checking'
        : online
            ? 'Online'
            : 'Offline');
    return Tooltip(
      message: text,
      child: Icon(
          online == true ? Icons.circle : Icons.circle_outlined,
          size: 10,
          color: online == true ? MyTheme.accent : MyTheme.offline),
    );
  }

  Widget _menu(BuildContext context) => PopupMenuButton<VoidCallback>(
        tooltip: '',
        icon: const Icon(Icons.more_vert, size: 20),
        padding: EdgeInsets.zero,
        onSelected: (action) => action(),
        itemBuilder: (_) => [
          PopupMenuItem(
              value: () => connect(computer.id),
              child: Text(translate('Connect'))),
          PopupMenuItem(
              value: () => connect(computer.id, isFileTransfer: true),
              child: Text(translate('Send files'))),
          if (computer.saved) ...[
            PopupMenuItem(
                value: _rename, child: Text(translate('Rename computer'))),
            PopupMenuItem(
                value: _remove, child: Text(translate('Remove from the list'))),
          ],
        ],
      );

  void _rename() {
    final controller = TextEditingController(text: computer.name);
    gFFI.dialogManager.show((setState, close, context) {
      submit() async {
        close();
        await _change('rename', {'name': controller.text});
      }

      return CustomAlertDialog(
        title: Text(translate('Rename computer')),
        content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 64,
            decoration: InputDecoration(hintText: computer.hostname)),
        actions: [
          dialogButton('Cancel', onPressed: close, isOutline: true),
          dialogButton('OK', onPressed: submit),
        ],
        onSubmit: submit,
        onCancel: close,
      );
    });
  }

  void _remove() {
    gFFI.dialogManager.show((setState, close, context) {
      submit() async {
        close();
        await _change('remove');
      }

      return CustomAlertDialog(
        title: Text(computer.name),
        content: Text(translate('remove-computer-tip')),
        actions: [
          dialogButton('Cancel', onPressed: close, isOutline: true),
          dialogButton('Remove from the list', onPressed: submit),
        ],
        onSubmit: submit,
        onCancel: close,
      );
    });
  }

  Future<void> _change(String action,
      [Map<String, dynamic> arguments = const {}]) async {
    try {
      await pairing(action, {'id': computer.id, ...arguments});
    } on PairingException catch (e) {
      showToast(translate(e.message));
    }
    onChanged();
  }
}
