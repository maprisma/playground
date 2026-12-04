import 'dart:io';

import 'package:maprisma_playground_core/maprisma_playground_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late String file;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('playground-shared-ai-');
    file = p.join(dir.path, 'config/maprisma-ai/settings.json');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  void put(String text) => File(file)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(text);

  test('the file sits next to the app folder: XDG_CONFIG_HOME (else ~/.config)/maprisma-ai', () {
    final home = p.join(dir.path, 'home');
    expect(Places.fromEnv({'HOME': home}).sharedAiFile, '$home/.config/maprisma-ai/settings.json');
    expect(
      Places.fromEnv({'HOME': home, 'XDG_CONFIG_HOME': '/x/cfg'}).sharedAiFile,
      '/x/cfg/maprisma-ai/settings.json',
    );
    expect(
      Places.fromEnv({'HOME': home, 'XDG_CONFIG_HOME': 'rel'}).sharedAiFile,
      '$home/.config/maprisma-ai/settings.json',
    );
  });

  test('read: missing or broken file and invalid values are auto; valid ids pass; unknown keys ignored', () {
    expect(readSharedHelper(file), 'auto');
    for (final (text, want) in [
      ('not json', 'auto'),
      ('[1]', 'auto'),
      ('{}', 'auto'),
      ('{"helper": null}', 'auto'),
      ('{"helper": 3}', 'auto'),
      ('{"helper": ""}', 'auto'),
      ('{"helper": "-x"}', 'auto'),
      ('{"helper": "a b"}', 'auto'),
      ('{"helper": "${'a' * 261}"}', 'auto'),
      ('{"helper": "auto"}', 'auto'),
      ('{"helper": "codex", "other": {"k": 1}}', 'codex'),
      ('{"helper": "pi:ollama/qwen3:8b"}', 'pi:ollama/qwen3:8b'),
      ('{"helper": "${'a' * 260}"}', 'a' * 260),
    ]) {
      put(text);
      expect(readSharedHelper(file), want, reason: text);
    }
  });

  test('read: a link is not followed (auto)', () {
    final real = p.join(dir.path, 'real.json');
    File(real).writeAsStringSync('{"helper": "codex"}');
    Directory(p.dirname(file)).createSync(recursive: true);
    Link(file).createSync(real);
    expect(readSharedHelper(file), 'auto');
  });

  test('read: a file others may write to or with a second hard link is refused (auto)', () {
    put('{"helper": "codex"}');
    Process.runSync('chmod', ['0620', file]);
    expect(readSharedHelper(file), 'auto');
    Process.runSync('chmod', ['0600', file]);
    expect(readSharedHelper(file), 'codex');
    Process.runSync('ln', [file, p.join(dir.path, 'second')]);
    expect(readSharedHelper(file), 'auto');
  });

  test('resolve: the chosen helper only when ready (never another one); auto: local first, Ollama, agents', () {
    expect(resolveSharedHelper('auto', ['claude', 'codex']), 'claude');
    expect(resolveSharedHelper('', ['claude', 'codex']), 'claude');
    expect(resolveSharedHelper('auto', ['claude', 'pi', 'ollama:qwen3:8b', 'llama:gemma']), 'llama:gemma');
    expect(resolveSharedHelper('auto', ['claude', 'ollama:qwen3:8b', 'lmstudio:x']), 'lmstudio:x');
    expect(
      resolveSharedHelper('auto', ['claude', 'pi', 'ollama:qwen3:8b']),
      'ollama:qwen3:8b',
      reason: 'Ollama before agents',
    );
    expect(isLocalServerHelperId('ollama:qwen3:8b'), isFalse, reason: 'Ollama can forward to a cloud model');
    expect(isLocalServerHelperId('llama:gemma') && isLocalServerHelperId('lmstudio:x'), isTrue);
    expect(
      resolveSharedHelper('ollama:qwen', ['llama:gemma', 'claude']),
      isNull,
      reason: 'a chosen Ollama model that is down',
    );
    expect(resolveSharedHelper('auto', ['pi', 'hermes', 'claude']), 'pi', reason: 'an agent is never local');
    expect(resolveSharedHelper('codex', ['claude', 'codex']), 'codex');
    expect(
      resolveSharedHelper('pi:ollama/x', ['claude', 'pi']),
      isNull,
      reason: 'a model of pi is not pi with its own model',
    );
    expect(
      resolveSharedHelper('grok', ['claude', 'codex']),
      isNull,
      reason: 'not installed: not available, no fallback',
    );
    expect(resolveSharedHelper('llama:gemma', ['claude', 'ollama:qwen']), isNull);
    expect(resolveSharedHelper('codex', []), isNull);
    expect(resolveSharedHelper('auto', []), isNull);
  });
}
