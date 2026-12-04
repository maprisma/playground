import 'dart:convert';
import 'dart:io';

import 'package:maprisma_playground_core/maprisma_playground_core.dart';
import 'package:test/test.dart';

import 'fake_http.dart';
import 'test_environment.dart';

String catalogText(int version, List<Object?> helpers) => jsonEncode({'version': version, 'helpers': helpers});

Map<String, Object?> entry(String id, {List<Object?>? argv, bool stdin = true, bool verified = false, bool ask = true}) => {
  'id': id,
  'name': id.toUpperCase(),
  'command': id,
  'ask': ask ? {'argv': argv ?? [id, '-p'], 'stdin': stdin} : null,
  'task': {'argv': [id, '{prompt}']},
  'verified': verified,
};

void main() {
  final root = Directory.current.path.endsWith('maprisma_playground_core') ? '.' : 'packages/maprisma_playground_core';
  late TestEnvironment e;
  late String saved;
  late String system;
  setUp(() {
    e = TestEnvironment();
    saved = systemHelpersCatalog;
    system = '${e.home}/usr/lib/maprisma/data/helpers.json';
    systemHelpersCatalog = system;
  });
  tearDown(() {
    systemHelpersCatalog = saved;
    e.dispose();
  });

  test('the shipped catalog is data/helpers.json, built in', () {
    expect(jsonDecode(shippedHelpersJson), jsonDecode(File('$root/data/helpers.json').readAsStringSync()), reason: 'run tools/gen-helpers.py');
    final ids = [for (final h in shippedHelpersCatalog.helpers) h.id];
    expect(ids.take(2), ['claude', 'codex']);
    expect(ids, containsAll(['agy', 'cursor-agent', 'copilot', 'grok', 'hermes', 'omp', 'openclaw', 'pi']));
    expect(ids, isNot(contains('gemini')), reason: 'interactive only: its tools stay on in one-shot mode');
    expect(ids, isNot(contains('opencode')), reason: 'no ask');
  });

  test('catalog parse: broken entries, prompts in argv, entries without stdin and repeated ids are left out', () {
    final c = parseHelpersCatalog(catalogText(4, [
      entry('good', verified: true),
      entry('noask', ask: false),
      entry('../evil'),
      entry('nostdin', argv: ['nostdin', '-p'], stdin: false),
      entry('inargv', argv: ['inargv', '-p', '{prompt}']),
      entry('other', argv: ['sh', '-c', '-p']),
      entry('nums', argv: ['nums', 1, '-p']),
      entry('piped', argv: ['piped'], stdin: true),
      {'id': 'good', 'command': 'again', 'ask': {'argv': ['again', '-p'], 'stdin': true}},
      42,
    ]))!;
    expect(c.version, 4);
    expect([for (final h in c.helpers) (h.id, h.verified, h.stdin)], [('good', true, true), ('piped', false, true)]);
    for (final bad in ['', '[]', '{"version": 1}', '{"version": "1", "helpers": []}']) {
      expect(parseHelpersCatalog(bad), isNull, reason: bad);
    }
  });

  test("Maprisma's installed catalog wins when it parses and is at least as new", () {
    final v = shippedHelpersCatalog.version;
    expect(helpersCatalog().helpers.first.id, 'claude');
    e.file('usr/lib/maprisma/data/helpers.json', catalogText(v, [entry('tie')]));
    expect([for (final h in helpersCatalog().helpers) h.id], ['tie']);
    e.file('usr/lib/maprisma/data/helpers.json', catalogText(v + 1, [entry('newer'), entry('gemini')]));
    expect([for (final a in adapters) a.command], ['newer', 'gemini', 'claude', 'codex', 'hermes', 'pi'],
        reason: 'the bundled four are always there');
    e.file('usr/lib/maprisma/data/helpers.json', catalogText(v - 1, [entry('older')]));
    expect(helpersCatalog().helpers.first.id, 'claude');
    e.file('usr/lib/maprisma/data/helpers.json', '{broken');
    expect(helpersCatalog().helpers.first.id, 'claude');
  });

  test('the agents: catalog order, the bundled four keep their adapters', () {
    final list = adapters;
    final commands = [for (final a in list) a.command];
    expect(commands.take(4), ['claude', 'codex', 'agy', 'cursor-agent']);
    expect(commands.indexOf('hermes'), lessThan(commands.indexOf('pi')));
    for (final own in ['claude', 'codex', 'hermes', 'pi']) {
      final a = adapter(own)!;
      expect(a.fromCatalog, isFalse, reason: own);
      expect(a.verified, isTrue, reason: own);
      expect(plays(own), isTrue);
    }
    expect(adapter('pi')!.argv, contains('--no-context-files'), reason: 'stricter than the catalog');
    final cursor = adapter('cursor-agent')!;
    expect(cursor.fromCatalog, isTrue);
    expect(cursor.verified, isFalse);
    expect(cursor.name, 'Cursor CLI');
    expect(cursor.argv, shippedHelpersCatalog.helpers.firstWhere((h) => h.id == 'cursor-agent').argv);
    expect(plays('cursor-agent'), isFalse);
    expect(takesImages('cursor-agent'), isFalse);
    expect(readsUntrusted('cursor-agent'), isFalse);
    expect(canAsk('opencode'), isFalse);
    expect(adapter('gemini'), isNull, reason: 'no one-shot ask in catalog version 2');
    expect(canAsk('gemini'), isFalse);
  });

  test('detection: PATH and the user folders, else mise which (for a command it has a shim for)', () {
    expect(agentExecutable('cursor-agent', e.env), isNull);
    e.file('.npm-global/bin/copilot', '#!/bin/sh\n');
    Process.runSync('/bin/chmod', ['700', '${e.home}/.npm-global/bin/copilot']);
    expect(agentExecutable('copilot', e.env), '${e.home}/.npm-global/bin/copilot');
    // mise in its own data folder (no shims on any searched path): asked `which`, nothing runs
    final real = '${e.home}/installs/cursor-agent';
    e.file('installs/cursor-agent', '#!/bin/sh\necho ran > "${e.home}/ran"\n');
    Process.runSync('/bin/chmod', ['700', real]);
    e.script('mise', 'echo "\$@" >> "${e.home}/mise-args"\n[ "\$1" = which ] && [ "\$2" = cursor-agent ] && echo "$real" && exit 0\nexit 1', interpreter: '/bin/sh');
    final env = {...e.env, 'PATH': '${e.home}/bin', 'MISE_DATA_DIR': '${e.home}/mise'};
    expect(agentExecutable('cursor-agent', env), isNull, reason: 'no shim: not asked');
    expect(File('${e.home}/mise-args').existsSync(), isFalse);
    e.file('mise/shims/cursor-agent', '');
    expect(agentExecutable('cursor-agent', env), real);
    expect(File('${e.home}/mise-args').readAsStringSync(), 'which cursor-agent\n');
    expect(agentExecutable('cursor-agent', env), real, reason: 'remembered');
    expect(File('${e.home}/mise-args').readAsStringSync(), 'which cursor-agent\n');
    expect(File('${e.home}/ran').existsSync(), isFalse);
    final info = agentInfo(adapter('cursor-agent')!, env);
    expect(info['installed'], isTrue);
    expect(info['set_up'], isTrue, reason: 'its sign-in is not known here');
    expect(info['verified'], isFalse);
    expect(agentInfo(adapter('claude')!, env)['verified'], isTrue);
  });

  test('argv: never carries the prompt; catalogAskArgv refuses {prompt} and non-stdin', () {
    const odd = "two words; \$(rm -rf ~) `x` \"q\" 's'\nSECRET-PLAYGROUND-42";
    final cursor = buildAsk('cursor-agent', odd);
    expect(cursor.argv, ['cursor-agent', '-p', '--mode', 'ask', '--sandbox', 'enabled', '--output-format', 'text']);
    expect(cursor.argv.join(' '), isNot(contains('SECRET-PLAYGROUND-42')));
    expect(utf8.decode(cursor.stdin!), odd);
    expect(utf8.decode(buildAsk('cursor-agent', 'a\x00b').stdin!), 'ab');
    expect(buildAsk('cursor-agent', 'x', model: 'm').argv, isEmpty, reason: 'no model flag');
    expect(buildAsk('cursor-agent', 'x', images: ['/p.png']).argv, isEmpty);
    expect(() => catalogAskArgv(['a', '--p={prompt}', '{effort}'], '-x'), throwsArgumentError);
    expect(() => catalogAskArgv(['a', '-', '{prompt}'], 'x', stdin: true), throwsArgumentError);
    expect(() => catalogAskArgv(['a', '-p'], 'x', stdin: false), throwsArgumentError);
    expect(catalogAskArgv(['a', '{effort}', '-'], 'x', stdin: true), ['a', '-']);
    e.file('usr/lib/maprisma/data/helpers.json', catalogText(shippedHelpersCatalog.version, [entry('piped', argv: ['piped', '-'], stdin: true)]));
    final piped = buildAsk('piped', 'hello');
    expect(piped.argv, ['piped', '-']);
    expect(utf8.decode(piped.stdin!), 'hello');
  });

  test('the bundled four keep their special handling and never put prompts in argv', () {
    const secret = 'SECRET-BUNDLED-99';
    final claude = buildAsk('claude', secret);
    expect(claude.argv, containsAll(['--output-format', 'json', '--strict-mcp-config']));
    expect(claude.argv.join(' '), isNot(contains(secret)));
    expect(utf8.decode(claude.stdin!), secret);
    final codex = buildAsk('codex', secret, images: ['/x.png']);
    expect(codex.argv.last, '-');
    expect(codex.argv, containsAll(['-i', '/x.png', '--sandbox', 'read-only']));
    expect(codex.argv.join(' '), isNot(contains(secret)));
    expect(utf8.decode(codex.stdin!), secret);
    final pi = buildAsk('pi', secret);
    expect(pi.argv, contains('--no-skills'));
    expect(pi.argv.join(' '), isNot(contains(secret)));
    expect(utf8.decode(pi.stdin!), secret);
    final hermes = buildAsk('hermes', secret, level: 'deep');
    expect(hermes.argv, containsAllInOrder(['hermes', 'chat', '--query-file', '-', '--oneshot', '--reasoning', 'high', '-t', 'todo', '--ignore-rules']));
    expect(hermes.argv.join(' '), isNot(contains(secret)));
    expect(utf8.decode(hermes.stdin!), secret);
    expect(parseAnswer('claude', '{"type":"result","result":"hi","usage":{"output_tokens":3}}').tokensOut, 3);
    expect(parseAnswer('cursor-agent', '  the answer \n').text, 'the answer');
  });

  test('every adapter in the catalog never places a secret prompt in argv', () {
    const secret = 'SECRET-EVERY-ADAPTER-77';
    for (final a in adapters) {
      final built = buildAsk(a.command, secret);
      expect(built.argv, isNotEmpty, reason: a.command);
      expect(built.argv.join(' '), isNot(contains(secret)), reason: a.command);
      expect(built.stdin, isNotNull, reason: a.command);
      expect(utf8.decode(built.stdin!), contains(secret), reason: a.command);
    }
  });

  test('askAgent runs a catalog agent on stdin only, and agy via stream-json', () async {
    e.script('cursor-agent', r'''
import sys, os
open(os.environ['HOME'] + '/args', 'w').write('\n'.join(sys.argv[1:]))
open(os.environ['HOME'] + '/stdin', 'w').write(sys.stdin.read())
print('the answer')
''');
    final a = await askAgent(e.runner, 'cursor-agent', '-what is SECRET-CURSOR-42?');
    expect(a.error, '');
    expect(a.text, 'the answer');
    expect(File('${e.home}/args').readAsStringSync(), '-p\n--mode\nask\n--sandbox\nenabled\n--output-format\ntext');
    expect(File('${e.home}/stdin').readAsStringSync(), '-what is SECRET-CURSOR-42?');
    expect((await askAgent(e.runner, 'cursor-agent', 'x', images: ['/x.png'])).error, contains('cannot be sent pictures'));
    expect((await askAgent(e.runner, 'cursor-agent', 'x', untrusted: true)).error, contains('untrusted'));

    // agy uses stream-json NDJSON on stdin and result event on stdout
    e.script('agy', r'''
import sys, os
open(os.environ['HOME'] + '/agy.args', 'w').write('\n'.join(sys.argv[1:]))
open(os.environ['HOME'] + '/agy.stdin', 'w').write(sys.stdin.read())
print(open(os.environ['HOME'] + '/agy.reply').read(), end='')
''');
    File('${e.home}/agy.reply').writeAsStringSync(
      '{"event":"start"}\n${jsonEncode({'event': 'result', 'result': {'status': 'SUCCESS', 'response': '42'}})}\n',
    );
    final agyOk = await askAgent(e.runner, 'agy', 'tell me SECRET-AGY-42');
    expect(agyOk.error, '');
    expect(agyOk.text, '42');
    expect(File('${e.home}/agy.args').readAsStringSync(), isNot(contains('SECRET-AGY-42')));
    final agyStdin = File('${e.home}/agy.stdin').readAsStringSync();
    expect(agyStdin.endsWith('\n'), isTrue);
    final msg = jsonDecode(agyStdin) as Map;
    expect(msg['event'], 'user');
    expect(msg['message']['content'][0]['text'], 'tell me SECRET-AGY-42');

    File('${e.home}/agy.reply').writeAsStringSync(
      '${jsonEncode({'event': 'result', 'result': {'status': 'ERROR', 'error': 'quota exceeded'}})}\n',
    );
    expect((await askAgent(e.runner, 'agy', 'hi')).error, 'quota exceeded');

    File('${e.home}/agy.reply').writeAsStringSync('plain text without result');
    expect((await askAgent(e.runner, 'agy', 'hi')).error, isNotEmpty);
  });

  test('agents.list offers an installed catalog agent as ready and untested', () async {
    final service = CoreService(e.env, runner: e.runner, http: FakeHttp());
    addTearDown(service.dispose);
    e.script('grok', 'print(1)');
    final r = jsonDecode(await service.handleAsync(jsonEncode({'protocol': 1, 'id': 1, 'method': 'agents.list', 'params': {}})));
    final grok = (r['result']['agents'] as List).firstWhere((a) => a['command'] == 'grok');
    expect(grok['installed'], isTrue);
    expect(grok['set_up'], isTrue);
    expect(grok['can_ask'], isTrue);
    expect(grok['plays_chess'], isFalse);
    expect(grok['verified'], isFalse);
  });
}
