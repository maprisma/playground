// The owner check is bound to the connection itself: after connecting and before the first
// byte, the socket that accepted this very connection (its server side in /proc/net/tcp(6))
// must be this user's. A listener seen before connecting does not count.
import 'dart:async';
import 'dart:io';

import 'package:maprisma_playground_core/maprisma_playground_core.dart' as c;
import 'package:test/test.dart';

import 'fake_http.dart';

/// A connected socket as [c.checkLoopbackPeer] sees it (no real connection).
class PeerSocket implements Socket {
  PeerSocket({required this.port, required this.remotePort, String local = '127.0.0.1', String remote = '127.0.0.1'})
    : address = InternetAddress(local),
      remoteAddress = InternetAddress(remote);
  @override
  final int port;
  @override
  final int remotePort;
  @override
  final InternetAddress address;
  @override
  final InternetAddress remoteAddress;
  bool destroyed = false;
  @override
  void destroy() => destroyed = true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const me = 1000;
const server = '0100007F:1F90'; // 127.0.0.1:8080 as /proc/net/tcp writes it (little-endian host)
const client = '0100007F:CAFE'; // 127.0.0.1:51966
const v6Server = '0000000000000000FFFF00000100007F:1F90';
const v6Client = '0000000000000000FFFF00000100007F:CAFE';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('playground-peer-'));
  tearDown(() => dir.deleteSync(recursive: true));

  void tables({List<String> tcp = const [], List<String>? tcp6}) {
    String rows(List<String> r) => 'header\n${[for (var i = 0; i < r.length; i++) '$i: ${r[i]}'].join('\n')}\n';
    File('${dir.path}/tcp').writeAsStringSync(rows(tcp));
    if (tcp6 != null) File('${dir.path}/tcp6').writeAsStringSync(rows(tcp6));
  }

  final ours = InternetAddress('127.0.0.1');

  group('acceptingOwners', () {
    test('the server side of exactly our connection, ESTABLISHED or SYN_RECV', () {
      tables(
        tcp: [
          '$server 00000000:0000 0A 0 0 0 $me', // the listener: never counts
          '$server $client 01 0 0 0 1234', // the accepted side of our connection
          '$server 0100007F:CAFF 01 0 0 0 $me', // another client's connection
          '$client $server 01 0 0 0 $me', // our own client side
          '$server $client 06 0 0 0 0', // TIME_WAIT prints uid 0
        ],
      );
      expect(c.acceptingOwners(8080, ours, 0xcafe, procNet: dir.path), [1234]);
      tables(tcp: ['$server $client 03 0 0 0 $me']);
      expect(c.acceptingOwners(8080, ours, 0xcafe, procNet: dir.path), [me]);
    });

    test('a dual-stack listener lists our IPv4 connection in tcp6', () {
      tables(tcp: [], tcp6: ['$v6Server $v6Client 01 0 0 0 4321']);
      expect(c.acceptingOwners(8080, ours, 0xcafe, procNet: dir.path), [4321]);
    });

    test('not listed yet is empty; an unreadable table cannot be told', () {
      tables(tcp: ['$server 00000000:0000 0A 0 0 0 $me']);
      expect(c.acceptingOwners(8080, ours, 0xcafe, procNet: dir.path), isEmpty);
      expect(c.acceptingOwners(8080, ours, 0xcafe, procNet: '${dir.path}/missing'), isNull);
      tables(tcp: ['$server $client 01 0 0 0 nobody']);
      expect(c.acceptingOwners(8080, ours, 0xcafe, procNet: dir.path), isNull);
    });
  });

  group('checkLoopbackPeer', () {
    Future<void> check(Socket socket, {int uid = me, int tries = 2}) =>
        c.checkLoopbackPeer(socket, 8080, procNet: dir.path, uid: uid, tries: tries, pause: Duration.zero);

    test('passes only when every socket that accepted our connection is this user\'s', () async {
      final socket = PeerSocket(port: 0xcafe, remotePort: 8080);
      tables(tcp: ['$server $client 01 0 0 0 $me']);
      await check(socket);
      tables(tcp: ['$server $client 01 0 0 0 0']); // a system service: not Playground's rule
      await expectLater(check(socket), throwsStateError);
      tables(tcp: ['$server $client 01 0 0 0 $me', '$server $client 03 0 0 0 1234']);
      await expectLater(check(socket), throwsStateError);
    });

    test('a replacement listener is caught although the old listener was this user\'s', () async {
      // The listener seen before connecting was ours; another account's listener took the connection.
      tables(tcp: ['$server 00000000:0000 0A 0 0 0 $me', '$server $client 01 0 0 0 1234']);
      await expectLater(check(PeerSocket(port: 0xcafe, remotePort: 8080)), throwsStateError);
    });

    test('fails closed: not listed, unreadable tables, wrong peer', () async {
      tables(tcp: ['$server 00000000:0000 0A 0 0 0 $me']);
      await expectLater(check(PeerSocket(port: 0xcafe, remotePort: 8080)), throwsStateError);
      await expectLater(
        c.checkLoopbackPeer(PeerSocket(port: 0xcafe, remotePort: 8080), 8080, procNet: '${dir.path}/x', uid: me),
        throwsStateError,
      );
      tables(tcp: ['$server $client 01 0 0 0 $me']);
      await expectLater(check(PeerSocket(port: 0xcafe, remotePort: 8081)), throwsStateError);
      await expectLater(check(PeerSocket(port: 0xcafe, remotePort: 8080, remote: '127.0.0.2')), throwsStateError);
    });

    test('a socket connected to itself (nothing listens) is refused', () async {
      // Our own row: local 127.0.0.1:8080, remote 127.0.0.1:8080, ESTABLISHED, our uid.
      tables(tcp: ['$server $server 01 0 0 0 $me']);
      await expectLater(check(PeerSocket(port: 8080, remotePort: 8080)), throwsStateError);
    });

    test('waits briefly for the accepted side to be listed', () async {
      tables(tcp: []);
      final socket = PeerSocket(port: 0xcafe, remotePort: 8080);
      final job = c.checkLoopbackPeer(socket, 8080, procNet: dir.path, uid: me, pause: const Duration(milliseconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      tables(tcp: ['$server $client 01 0 0 0 $me']);
      await job;
    });

    test('a real connection to this process\'s own listener passes; another uid is refused', () async {
      if (!File('/proc/net/tcp').existsSync()) return;
      final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(listener.close);
      final accepted = <Socket>[];
      listener.listen(accepted.add);
      final socket = await Socket.connect(InternetAddress.loopbackIPv4, listener.port);
      addTearDown(socket.destroy);
      final uid = c.currentUid();
      await c.checkLoopbackPeer(socket, listener.port, uid: uid);
      await expectLater(c.checkLoopbackPeer(socket, listener.port, uid: uid + 1, tries: 1), throwsStateError);
      for (final s in accepted) {
        s.destroy();
      }
    });
  });

  group('LocalHttp', () {
    test('dials the fixed 127.0.0.1 port and checks the connected socket before the first byte', () async {
      final socket = PeerSocket(port: 0xcafe, remotePort: 8080);
      final dialled = <int>[], checked = <int>[];
      final fake = FakeClient()..simulateConnection = true;
      final http = c.LocalHttp(
        guard: (_) {},
        clientFactory: () => fake,
        connector: (port) async {
          dialled.add(port);
          return ConnectionTask.fromSocket(Future.value(socket), () {});
        },
        connectionGuard: (s, port) async {
          expect(fake.requests, isEmpty);
          checked.add(port);
        },
      );
      await http.fetch(8080, '/v1/models');
      expect(dialled, [8080]);
      expect(checked, [8080]);
      expect(socket.destroyed, isFalse);
      // A URI naming another port never makes the factory dial it.
      await expectLater(fake.connect!(Uri.parse('http://127.0.0.1:9999/'), null, null), throwsStateError);
      expect(dialled, [8080]);
    });

    test('a refused connection is destroyed unused and nothing of the prompt is sent', () async {
      final socket = PeerSocket(port: 0xcafe, remotePort: 8080);
      final fake = FakeClient()..simulateConnection = true;
      final http = c.LocalHttp(
        guard: (_) {}, // the listener looked fine before connecting
        clientFactory: () => fake,
        connector: (_) async => ConnectionTask.fromSocket(Future.value(socket), () {}),
        connectionGuard: (s, port) =>
            c.checkLoopbackPeer(s, port, procNet: dir.path, uid: me, tries: 1, pause: Duration.zero),
      );
      tables(tcp: ['$server 00000000:0000 0A 0 0 0 $me', '$server $client 01 0 0 0 1234']);
      await expectLater(http.fetch(8080, '/v1/chat/completions', data: {'secret': 'prompt'}), throwsStateError);
      expect(fake.requests, isEmpty);
      expect(socket.destroyed, isTrue);
    });

    test('end to end: a real local server of this user answers; another uid gets no bytes', () async {
      if (!File('/proc/net/tcp').existsSync()) return;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final seen = <String>[];
      server.listen((request) async {
        seen.add(request.uri.path);
        request.response.write('{"ok":true}');
        await request.response.close();
      });
      final uid = c.currentUid();
      final good = c.LocalHttp(guard: (_) {}, connectionGuard: (s, port) => c.checkLoopbackPeer(s, port, uid: uid));
      expect(await good.json(server.port, '/ok'), {'ok': true});
      final foreign = c.LocalHttp(
        guard: (_) {},
        connectionGuard: (s, port) => c.checkLoopbackPeer(s, port, uid: uid + 1, tries: 1),
      );
      await expectLater(foreign.json(server.port, '/secret', data: {'q': 'prompt'}), throwsStateError);
      expect(seen, ['/ok']);
    });

    test('LocalHold keeps its connection on the fixed port through the same check', () async {
      final holdClient = FakeClient()..simulateConnection = true;
      final dialled = <int>[], checked = <int>[];
      final http = c.LocalHttp(
        guard: (_) {},
        clientFactory: () => FakeClient(),
        connector: (port) async {
          dialled.add(port);
          return ConnectionTask.fromSocket(Future.value(PeerSocket(port: 0xcafe, remotePort: port)), () {});
        },
        connectionGuard: (s, port) async => checked.add(port),
      );
      final hold = c.LocalHold('ollama', http, c.ProcessRunner(), clientFactory: () => holdClient);
      await hold.open();
      expect(hold.error, isEmpty);
      expect(dialled, [c.portOf('ollama')]);
      expect(checked, [c.portOf('ollama')]);
      await expectLater(holdClient.connect!(Uri.parse('http://127.0.0.1:1/'), null, null), throwsStateError);
      await hold.release();
    });
  });
}
