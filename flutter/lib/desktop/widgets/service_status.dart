import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/polling.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';

/// Whether the owner's other computers can reach this one right now.
class ServiceStatus extends StatefulWidget {
  const ServiceStatus({Key? key}) : super(key: key);

  @override
  State<ServiceStatus> createState() => _ServiceStatusState();
}

class _ServiceStatusState extends State<ServiceStatus> with Polling {
  final _stopped = Get.find<RxBool>(tag: 'stop-service');
  final _noServer = false.obs;

  @override
  Duration get pollInterval => const Duration(seconds: 1);

  @override
  Future<void> poll() async {
    final status =
        jsonDecode(await bind.mainGetConnectStatus()) as Map<String, dynamic>;
    switch (status['status_num']) {
      case 0:
        stateGlobal.svcStatus.value = SvcStatus.connecting;
        break;
      case 1:
        stateGlobal.svcStatus.value = SvcStatus.ready;
        break;
      default:
        stateGlobal.svcStatus.value = SvcStatus.notReady;
    }
    stateGlobal.videoConnCount.value = status['video_conn_count'] ?? 0;
    // Without one of the owner's own there is none: RustDesk's public server is not used.
    _noServer.value = await bind.mainIsUsingPublicServer();
  }

  @override
  Widget build(BuildContext context) => Obx(() {
        final status = stateGlobal.svcStatus.value;
        final stopped = _stopped.value;
        final watched = stateGlobal.videoConnCount.value > 0;
        final directOnly = status == SvcStatus.connecting && _noServer.value;
        final text = stopped
            ? 'Service is not running'
            : watched
                ? 'This computer is being controlled'
                : directOnly
                    ? 'direct-only-status'
                    : status == SvcStatus.connecting
                        ? 'connecting_status'
                        : status == SvcStatus.ready
                            ? 'Ready'
                            : 'not_ready_status';
        return Row(
          children: [
            Icon(Icons.circle,
                size: 9,
                color: stopped ||
                        watched ||
                        status == SvcStatus.connecting && !directOnly
                    ? kColorWarn
                    : status == SvcStatus.ready || directOnly
                        ? MyTheme.accent
                        : MyTheme.danger),
            const SizedBox(width: 8),
            Expanded(
                child: Text(translate(text),
                    style: const TextStyle(fontSize: 12))),
            if (stopped)
              TextButton(
                  onPressed: () => start_service(true),
                  child: Text(translate('Start'))),
          ],
        ).paddingSymmetric(horizontal: 20, vertical: 8);
      });
}
