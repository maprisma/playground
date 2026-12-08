import 'package:flutter_test/flutter_test.dart';
import 'package:maprisma_playground/backend.dart';
import 'package:maprisma_playground/contestants.dart';
import 'package:maprisma_playground_core/maprisma_playground_core.dart';

void main() {
  setUp(() => setLanguage('en'));
  test('llama.cpp without a loadable model is not ready, not a model', () {
    final p = Playground(Backend.idle())
      ..applyServers([
        {
          'port': 8080,
          'runtime': 'llamacpp',
          'name': 'llama.cpp',
          'models': <String>[],
          'no_models': true,
          'folder': '~/models',
        },
      ]);
    expect(p.locals, isEmpty);
    expect(p.contestants(), isEmpty);
    expect(p.notReady, ['llama.cpp is running — no models in ~/models yet.']);
    expect(p.notes, isEmpty);
  });
  test('without a known folder it names its model folder; translated', () {
    setLanguage('de');
    final p = Playground(Backend.idle())
      ..applyServers([
        {
          'port': 8080,
          'runtime': 'llamacpp',
          'name': 'llama.cpp',
          'models': <String>[],
          'no_models': true,
          'folder': '',
        },
      ]);
    expect(p.notReady, ['llama.cpp läuft – noch keine Modelle in seinem Modellordner.']);
  });
  test('a loadable model is a contestant; the not-ready server becomes a note next to it', () {
    final p = Playground(Backend.idle())
      ..applyServers([
        {
          'port': 8080,
          'runtime': 'llamacpp',
          'name': 'llama.cpp',
          'models': <String>[],
          'no_models': true,
          'folder': '~/m',
        },
        {
          'port': 11434,
          'runtime': 'ollama',
          'name': 'Ollama',
          'models': ['tiny'],
        },
      ]);
    expect([for (final c in p.locals) c.name], hasLength(1));
    expect(p.notes, ['llama.cpp is running — no models in ~/m yet.']);
  });
}
