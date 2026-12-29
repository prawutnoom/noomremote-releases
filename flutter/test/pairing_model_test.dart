import 'package:flutter_hbb/models/pairing_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Computer computer({String name = '', String username = ''}) =>
      Computer.fromJson({
        'id': '123456789',
        'name': name,
        'username': username,
        'hostname': 'pc-1',
        'platform': 'Windows',
        'online': null,
        'ping': null,
      });

  test('a computer is shown by the name the owner gave it, else by its ID', () {
    expect(computer(name: 'Home').name, 'Home');
    expect(computer().name, '123 456 789');
  });

  test('the account is left out when it is not known', () {
    expect(computer(username: 'Noom').account, 'Noom@pc-1');
    expect(computer().account, 'pc-1');
  });

  test('a computer only seen on the network is online and not in the list', () {
    final nearby = Computer.nearby({
      'id': '123456789',
      'name': 'pc-2',
      'platform': 'Windows',
      'address': '192.168.1.5',
    });
    expect((nearby.name, nearby.account, nearby.online, nearby.saved),
        ('123 456 789', 'pc-2', true, false));
  });
}
