import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maprisma_playground/app.dart';
import 'package:maprisma_playground/backend.dart';
import 'package:maprisma_playground/contestants.dart';
import 'package:maprisma_playground/pages/analyze_page.dart';
import 'package:maprisma_playground/pages/chess_page.dart';
import 'package:maprisma_playground/theme.dart';
import 'package:maprisma_playground/widgets.dart';
import 'package:maprisma_playground_core/maprisma_playground_core.dart';

Agent _agent(String command) => Agent({
  'command': command,
  'name': command.toUpperCase(),
  'installed': true,
  'set_up': true,
  'can_ask': true,
  'plays_chess': true,
  'takes_images': true,
  'reads_untrusted': true,
});

void main() {
  late Directory home;
  late String shared;
  late Playground playground;
  setUp(() {
    setLanguage('en');
    home = Directory.systemTemp.createTempSync('playground-shared-helper-');
    shared = '${home.path}/config/maprisma-ai/settings.json';
    playground = Playground(Backend.idle(), sharedAiFile: shared)..agents = [_agent('claude'), _agent('codex')];
  });
  tearDown(() => home.deleteSync(recursive: true));

  void choose(String helper) => File(shared)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync('{"helper": "$helper", "kept": 1}');

  test('the shared choice is read again on demand; listeners hear a change only', () {
    var heard = 0;
    playground.addListener(() => heard++);
    playground.readHelperChoice();
    expect((playground.helperChoice, heard), ('auto', 0));
    expect(playground.preferred(['claude', 'codex']), 'claude');
    choose('codex');
    playground.readHelperChoice();
    playground.readHelperChoice();
    expect((playground.helperChoice, heard), ('codex', 1));
    expect(playground.preferred(['claude', 'codex']), 'codex');
    expect(playground.preferred(['claude']), isNull, reason: 'not offered here: none, never another one');
    choose('bad id!');
    playground.readHelperChoice();
    expect(playground.helperChoice, 'auto');
    expect(File(shared).readAsStringSync(), contains('"kept": 1'), reason: 'only read, never written');
  });

  test('chess: the opponent is the shared choice until one is picked on the tab', () {
    choose('codex');
    playground.readHelperChoice();
    final settings = Settings(Places(config: '${home.path}/config/maprisma-playground', data: '${home.path}/d', cache: '${home.path}/c'));
    final session = ChessSession(
      core: (m, p, [e]) => CoreCall(Future.value(<String, dynamic>{}), () {}),
      settings: settings,
      agentsOf: () => playground.agents,
      playground: playground,
    );
    addTearDown(session.dispose);
    expect(session.opponent?.command, 'codex');
    choose('auto');
    playground.readHelperChoice();
    expect(session.opponent?.command, 'claude', reason: 'no game yet: it follows');
    session.pickOpponent(playground.agents.last);
    choose('claude');
    playground.readHelperChoice();
    expect(session.opponent?.command, 'codex', reason: 'picked on the tab: it stays');
  });

  test('chess: a chosen helper that cannot play here is never replaced by another opponent', () {
    choose('pi:ollama/qwen');
    playground.readHelperChoice();
    final settings = Settings(Places(config: '${home.path}/config/maprisma-playground', data: '${home.path}/d', cache: '${home.path}/c'));
    final session = ChessSession(
      core: (m, p, [e]) => CoreCall(Future.value(<String, dynamic>{}), () {}),
      settings: settings,
      agentsOf: () => playground.agents,
      playground: playground,
    );
    addTearDown(session.dispose);
    expect(session.opponent, isNull);
    expect(session.status, 'Choose an opponent first.');
    choose('auto');
    playground.readHelperChoice();
    expect(session.opponent?.command, 'claude', reason: 'Automatic: the first one');
  });

  test('chess: a shared choice that becomes unavailable before a game clears the opponent', () {
    final settings = Settings(Places(config: '${home.path}/config/maprisma-playground', data: '${home.path}/d', cache: '${home.path}/c'));
    final session = ChessSession(
      core: (m, p, [e]) => CoreCall(Future.value(<String, dynamic>{}), () {}),
      settings: settings,
      agentsOf: () => playground.agents,
      playground: playground,
    );
    addTearDown(session.dispose);
    expect(session.opponent?.command, 'claude', reason: 'Automatic: the first one');
    choose('grok');
    playground.readHelperChoice();
    expect(session.opponent, isNull, reason: 'the earlier automatic pick is not kept');
    expect(playground.missingHelper(['claude', 'codex']), 'grok');
    expect(playground.missingHelper(['grok']), isNull);
    choose('codex');
    playground.readHelperChoice();
    expect(playground.missingHelper(['claude', 'codex']), isNull);
    expect(session.opponent?.command, 'codex');
  });

  testWidgets('analyze: a shared choice that becomes unavailable drops the agent picked for the old one', (
    tester,
  ) async {
    final settings = Settings(Places(config: '${home.path}/config/maprisma-playground', data: '${home.path}/d', cache: '${home.path}/c'));
    playground.loaded = true;
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(Brightness.dark, const {}, 8),
        home: Scaffold(
          body: AnalyzePage(
            host: Host(settings: settings, toast: (_) {}, show: (_) {}),
            playground: playground,
            onBack: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('CLAUDE'), findsOneWidget);
    choose('grok');
    playground.readHelperChoice();
    await tester.pump();
    expect(find.text('CLAUDE'), findsNothing);
    expect(find.textContaining('grok, the AI helper chosen for every Maprisma app, is not available here'), findsOneWidget);
    final analyze = tester.widget<ActionButton>(find.widgetWithText(ActionButton, 'Analyze'));
    expect(analyze.onPressed, isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
