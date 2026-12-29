import 'dart:convert';

import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// Asks `src/pairing/ui.rs`. Throws a [PairingException] whose text is meant for the user.
Future<dynamic> pairing(String action,
    [Map<String, dynamic> arguments = const {}]) async {
  final answer = jsonDecode(await bind.mainPairing(
      request: jsonEncode({'do': action, ...arguments})));
  if (answer['error'] != null) throw PairingException(answer['error']);
  return answer['ok'];
}

class PairingException implements Exception {
  final String message;
  PairingException(this.message);

  @override
  String toString() => message;
}

/// A computer this one may control.
class Computer {
  final String id;
  final String customName;
  final String username;
  final String hostname;
  final String platform;

  /// Null until it is known.
  final bool? online;

  /// In milliseconds. Null when the computer did not answer directly.
  final int? ping;

  /// One that was connected to before, so it has a name to change and a place in the list.
  final bool saved;

  Computer.fromJson(Map<String, dynamic> json)
      : id = json['id'],
        customName = json['name'],
        username = json['username'],
        hostname = json['hostname'],
        platform = json['platform'],
        online = json['online'],
        ping = json['ping'],
        saved = true;

  /// One that was only seen on this network.
  Computer.nearby(Map<String, dynamic> json)
      : id = json['id'],
        customName = '',
        username = '',
        hostname = json['name'],
        platform = json['platform'],
        online = true,
        ping = null,
        saved = false;

  String get name => customName.isNotEmpty ? customName : formatID(id);

  String get account => username.isEmpty ? hostname : '$username@$hostname';

  static Future<List<Computer>> list() async => [
        for (final json in await pairing('computers')) Computer.fromJson(json)
      ];

  /// Those that answered on this network just now, the new ones first.
  static Future<List<Computer>> onThisNetwork() async => [
        for (final json in await pairing('nearby')) Computer.nearby(json),
        for (final computer in await list())
          if (computer.ping != null) computer,
      ];
}

/// Where the owner's other computers can connect to this one without a server.
class OwnAddresses {
  final List<String> tailscale;
  final List<String> lan;

  OwnAddresses.fromJson(Map<String, dynamic> json)
      : tailscale = List.from(json['tailscale']),
        lan = List.from(json['lan']);

  static Future<OwnAddresses> find() async =>
      OwnAddresses.fromJson(await pairing('addresses'));
}

/// Whether computers of the same Tailscale network can reach this one.
class TailscaleState {
  final bool online;

  /// To type on another computer.
  final String? address;

  TailscaleState.fromJson(Map<String, dynamic> json)
      : online = json['online'],
        address = json['address'];

  static Future<TailscaleState> find() async =>
      TailscaleState.fromJson(await pairing('tailscale'));
}

/// The secret that lets this computer and the owner's others control each other.
class OwnerKey {
  static Future<bool> present() async => await pairing('owner-key');
  static Future<String> show() async => await pairing('show-owner-key');
  static Future<void> create() async => await pairing('new-owner-key');
  static Future<void> use(String key) async =>
      await pairing('set-owner-key', {'key': key});
}
