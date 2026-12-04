import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maprisma_playground/app.dart';
import 'package:maprisma_playground/backend.dart';
import 'package:maprisma_playground/contestants.dart';
import 'package:maprisma_playground/pages/local_page.dart';
import 'package:maprisma_playground/pages/speed_page.dart';
import 'package:maprisma_playground/theme.dart';
import 'package:maprisma_playground/widgets.dart';
import 'package:maprisma_playground_core/maprisma_playground_core.dart';

const _warning =
    'may pass your question on to other services (for example a cloud model); '
    'Maprisma Playground cannot check this.';

Agent _agent(String command) =>
    Agent({'command': command, 'name': command.toUpperCase(), 'installed': true, 'set_up': true, 'can_ask': true});

Contestant _model(String runtime, String server, int port, String model) =>
    Contestant.local(port: port, runtime: runtime, server: server, model: model);

void main() {
  late Directory home;
  late Settings settings;
  late Playground playground;
  setUp(() {
    setLanguage('en');
    home = Directory.systemTemp.createTempSync('playground-send-note-');
    settings = Settings(
      Places(config: '${home.path}/config/maprisma-playground', data: '${home.path}/d', cache: '${home.path}/c'),
    );
    playground = Playground(Backend.idle())..loaded = true;
  });
  tearDown(() => home.deleteSync(recursive: true));

  Future<void> show(WidgetTester tester, Widget Function(Host host) page) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(Brightness.dark, const {}, 8),
        home: Scaffold(
          body: page(Host(settings: settings, toast: (_) {}, show: (_) {})),
        ),
      ),
    );
    await tester.pump();
  }

  test('every send names its destination, with the forwarding warning; no locality claim', () {
    expect(_model('llamacpp', 'llama.cpp', 8080, 'gemma').destination, 'llama.cpp at 127.0.0.1:8080 (gemma)');
    expect(Contestant.agent(_agent('claude')).destination, 'CLAUDE');
    expect(
      sendNoteText(['Ollama at 127.0.0.1:11434 (qwen)']),
      'Sent to Ollama at 127.0.0.1:11434 (qwen). It $_warning',
    );
    expect(sendNoteText(['CLAUDE', 'PI']), 'Sent to CLAUDE, PI. Each of them $_warning');
    expect(sendNoteText(const []), 'The agent or model you choose $_warning', reason: 'shown even before a choice');
    for (final text in [
      sendNoteText(const []),
      sendNoteText(['x']),
    ]) {
      expect(text, isNot(matches(RegExp('this PC|this computer|private|offline|local', caseSensitive: false))));
    }
  });

  testWidgets('Model servers: the models asked are named above Ask; a chosen model that is gone is not replaced', (
    tester,
  ) async {
    final llama = _model('llamacpp', 'llama.cpp', 8080, 'gemma'), ollama = _model('ollama', 'Ollama', 11434, 'qwen');
    playground.locals = [llama, ollama];
    await show(tester, (host) => LocalPage(host: host, playground: playground));
    expect(find.text('MODEL SERVERS'), findsOneWidget);
    expect(find.text('Sent to llama.cpp at 127.0.0.1:8080 (gemma). It $_warning'), findsOneWidget);
    // choose Ollama's model first
    await tester.tap(find.text('llama.cpp · gemma'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ollama · qwen').last);
    await tester.pumpAndSettle();
    expect(find.text('Sent to Ollama at 127.0.0.1:11434 (qwen). It $_warning'), findsOneWidget);
    // it goes away: nothing else is picked in its place
    playground.locals = [llama];
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    playground.notifyListeners();
    await tester.pump();
    expect(find.text('Choose a model'), findsOneWidget);
    expect(find.text('The agent or model you choose $_warning'), findsOneWidget);
    final ask = tester.widget<ActionButton>(find.widgetWithText(ActionButton, 'Ask'));
    expect(ask.onPressed, isNull);
    final field = tester.widget<PromptField>(find.byType(PromptField));
    expect(field.onSubmit, isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Model servers: scanning disables Ask and PromptField submit even with stale models', (tester) async {
    final llama = _model('llamacpp', 'llama.cpp', 8080, 'gemma');
    playground
      ..locals = [llama]
      ..scanning = true;
    await show(tester, (host) => LocalPage(host: host, playground: playground));
    expect(find.text('The agent or model you choose $_warning'), findsOneWidget);
    expect(tester.widget<ActionButton>(find.widgetWithText(ActionButton, 'Ask')).onPressed, isNull);
    expect(tester.widget<PromptField>(find.byType(PromptField)).onSubmit, isNull);

    playground.scanning = false;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    playground.notifyListeners();
    await tester.pump();
    expect(find.text('Sent to llama.cpp at 127.0.0.1:8080 (gemma). It $_warning'), findsOneWidget);
    expect(tester.widget<ActionButton>(find.widgetWithText(ActionButton, 'Ask')).onPressed, isNotNull);
    expect(tester.widget<PromptField>(find.byType(PromptField)).onSubmit, isNotNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Speed and cost: every ticked agent is named above Ask', (tester) async {
    playground.agents = [_agent('claude'), _agent('pi')];
    await show(tester, (host) => SpeedPage(host: host, playground: playground));
    expect(find.text('Sent to CLAUDE, PI. Each of them $_warning'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
