import 'dart:io';

import 'package:beamdrop/transfer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory from, to;

  setUp(() {
    from = Directory.systemTemp.createTempSync('from');
    to = Directory.systemTemp.createTempSync('to');
  });
  tearDown(() {
    from.deleteSync(recursive: true);
    to.deleteSync(recursive: true);
  });

  test('accepted files arrive unchanged, including an empty one', () async {
    final big = File('${from.path}/big file.bin')..writeAsBytesSync(List.generate(5000000, (i) => i % 251));
    final empty = File('${from.path}/empty')..writeAsBytesSync([]);
    final server = TransferServer(saveDir: to, onOffer: (_) async => true);
    await server.start();
    await send(host: '127.0.0.1', port: server.port, from: 'test', files: [big, empty]);
    expect(File('${to.path}/big file.bin').readAsBytesSync(), big.readAsBytesSync());
    expect(File('${to.path}/empty').lengthSync(), 0);
    await server.stop();
  });

  test('declined offer saves nothing', () async {
    final f = File('${from.path}/a.txt')..writeAsStringSync('a');
    final server = TransferServer(saveDir: to, onOffer: (_) async => false);
    await server.start();
    await expectLater(
        send(host: '127.0.0.1', port: server.port, from: 'test', files: [f]), throwsA(isA<HttpException>()));
    expect(to.listSync(), isEmpty);
    await server.stop();
  });

  test('file names cannot leave the save folder', () {
    expect(safeName('../../etc/passwd'), isNot(contains('/')));
    expect(safeName('..'), isNot('..'));
    expect(safeName('CON.txt'), '_CON.txt');
  });
}
