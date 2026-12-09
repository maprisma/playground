import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maprisma_core_kit/net.dart';
import 'package:maprisma_core_kit/testing.dart';
import 'package:maprisma_playground/app.dart';
import 'package:maprisma_playground/backend.dart';
import 'package:maprisma_playground/contestants.dart';
import 'package:maprisma_playground/pages/chess_page.dart';
import 'package:maprisma_playground/theme.dart';
import 'package:maprisma_playground_core/maprisma_playground_core.dart';
import 'package:maprisma_ui/update.dart';

void main() {
  testWidgets('UpdateHeaderButton opens Settings showing UpdateSettingsSection', (tester) async {
    setLanguage('en');
    Dictation.instance = Dictation(which: (_) => null);
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final tmp = Directory.systemTemp.createTempSync('playground-updater-test-');
    addTearDown(() {
      ChessSession.disposeAll();
      tmp.deleteSync(recursive: true);
    });

    final settings = Settings(
      Places(config: '${tmp.path}/config', data: '${tmp.path}/data', cache: '${tmp.path}/cache'),
    );
    final updater = Updater(
      UpdateApp(
        id: 'playground',
        repo: 'maprisma/playground',
        assetPrefix: 'Maprisma-Playground',
        version: '0.4.9',
      ),
      fetcher: FakeFetcher({
        defaultReleasesUrl: Reply(
          200,
          jsonEncode({
            'ok': true,
            'repos': {
              'maprisma/playground': {
                'version': 'v0.5.0',
                'releaseUrl': 'https://github.com/maprisma/playground/releases/tag/v0.5.0',
              },
            },
          }),
        ),
        defaultCompatFeedUrl: Reply(200, jsonEncode({'schema': 1, 'advisories': []})),
      }, Reply(404, '')),
      paths: UpdatePaths(configFile: '${tmp.path}/updates.json', cacheDir: '${tmp.path}/updater-cache'),
      environment: const {'XDG_CURRENT_DESKTOP': 'COSMIC'},
      processRunner: FakeProcessRunner(), // every program is missing: no compat probe answers
    );
    addTearDown(updater.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(Brightness.dark, const {}, 8),
        builder: windowFrame,
        home: Shell(
          settings: settings,
          playground: Playground(Backend.idle()),
          args: const [],
          onLookChanged: () {},
          screenshots: '${tmp.path}/shots',
          updater: updater,
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('maprisma-update-header-button')), findsNothing);

    await tester.runAsync(() => updater.checkNow(force: true));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('maprisma-update-header-button')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('maprisma-update-header-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('maprisma-update-menu-settings')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('maprisma-update-settings-section')), findsOneWidget);
    expect(find.textContaining('0.4.9'), findsOneWidget);
  });
}
