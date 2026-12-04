import 'dart:io';

import 'package:test/test.dart';
import 'package:maprisma_playground_core/maprisma_playground_core.dart';
import 'test_environment.dart';
import 'fake_http.dart';

void main() {
  late TestEnvironment e;
  setUp(() {
    setLanguage('en');
    e = TestEnvironment();
  });
  tearDown(() async {
    await LocalHold.stopAll();
    await e.dispose();
  });

  test('hold probes readiness, keeps connection, and closes it on stopAll without running systemctl', () async {
    final marker = File('${e.home}/systemctl-ran');
    e.script('systemctl', "import os\nopen(os.environ['HOME']+'/systemctl-ran','w').write('1')\n");
    final client = FakeClient();
    var probes = 0;
    final http = LocalHttp(
      guard: (_) {},
      clientFactory: () {
        probes++;
        return FakeClient();
      },
    );
    final hold = LocalHold(
      'llamacpp',
      http,
      e.runner,
      listeners: (_) => [],
      clientFactory: () => client,
      pollInterval: Duration.zero,
    );
    await hold.open();
    expect(hold.error, isEmpty);
    expect(probes, 1);
    expect(client.requests.single.redirects, isFalse);
    await LocalHold.stopAll();
    await LocalHold.stopAll();
    expect(client.closed, isTrue);
    expect(marker.existsSync(), isFalse);
  });

  test('foreign listener is neither asked nor reported as not running', () async {
    var called = false;
    final http = LocalHttp(
      guard: (_) => throw StateError('other account'),
      clientFactory: () {
        called = true;
        return FakeClient();
      },
    );
    final hold = LocalHold('llamacpp', http, e.runner, listeners: (_) => [123]);
    await hold.open();
    expect(hold.error, contains('other account'));
    expect(hold.failure, contains('llama.cpp: '));
    expect(called, isFalse);
  });

  test('no model server is ever auto-started when not running', () async {
    final marker = File('${e.home}/systemctl-ran');
    e.script('systemctl', "import os\nopen(os.environ['HOME']+'/systemctl-ran','w').write('1')\n");
    final http = LocalHttp(guard: (_) => throw StateError('not running'));
    for (final (runtime, name, _) in localServers) {
      final hold = LocalHold(runtime, http, e.runner, listeners: (_) => []);
      await hold.open();
      expect(hold.error, '$name is not running', reason: runtime);
      expect(hold.failure, '$name is not running', reason: runtime);
    }
    expect(marker.existsSync(), isFalse);
  });

  test('unknown model server reports an error cleanly', () async {
    final http = LocalHttp(guard: (_) {});
    final hold = LocalHold('mystery', http, e.runner);
    await hold.open();
    expect(hold.error, 'unknown model server');
    expect(hold.failure, 'mystery: unknown model server');
  });

  test('readiness deadline, shutdown, and precancel name the server and release hold', () async {
    final http = LocalHttp(guard: (_) {}, clientFactory: () => FakeClient()..status = 503);
    for (final (runtime, name) in [('ollama', 'Ollama'), ('llamacpp', 'llama.cpp'), ('vllm', 'vLLM')]) {
      final timedOut = LocalHold(runtime, http, e.runner);
      await timedOut.open(wait: Duration.zero);
      expect(timedOut.error, 'it did not answer');
      expect(timedOut.failure, '$name: it did not answer');
      final closing = LocalHold(runtime, http, e.runner);
      await closing.release();
      await closing.open();
      expect(closing.error, 'the app is closing');
      expect(closing.failure, '$name: the app is closing');
    }
    final token = CancelToken()..cancel();
    final cancelled = LocalHold('llamacpp', http, e.runner);
    await expectLater(cancelled.open(cancel: token), throwsA(isA<Cancelled>()));
  });
}
