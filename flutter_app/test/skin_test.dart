import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maprisma_playground/app.dart';
import 'package:maprisma_playground/pages/settings_page.dart';
import 'package:maprisma_playground/skin.dart';
import 'package:maprisma_playground/theme.dart';
import 'package:maprisma_playground/widgets.dart';
import 'package:maprisma_ui/window_style.dart';
import 'package:maprisma_playground_core/maprisma_playground_core.dart' show Places, Settings, setLanguage, tr;
import 'package:path/path.dart' as p;

/// ThemeData properties as text (`#hash` ids cut), for themes built twice:
/// appTheme's slider and switch themes hold fresh objects on every build.
Map<String, String> themeText(ThemeData t) => {
  for (final p in t.copyWith(extensions: const []).toDiagnosticsNode().getProperties())
    p.name!: '${p.value}'.replaceAll(RegExp(r'#[0-9a-f]{5}'), ''),
};

void main() {
  // Adapter tests: palette, ids and the compact recipe are the kit's
  // (maprisma_ui 0.7.0, tested there against this app's old skin.dart); here
  // only Playground's own choices are pinned: its tweaks, its desktop colours,
  // labels via tr and its accent swatch.
  test('applySkinToTheme is the kit applySkin with the compact recipe', () {
    final bases = {
      'light': appTheme(Brightness.light, const {'background': '#ffffff', 'foreground': '#111111'}, 10),
      'dark square': appTheme(Brightness.dark, const {}, 0),
      // No Corners: radius 12.
      'bare': ThemeData(useMaterial3: true),
    };
    for (final entry in bases.entries) {
      final base = entry.value;
      for (final radius in const <double?>[null, 6]) {
        for (final id in appSkins.skip(1)) {
          final kit = applySkin(
            base,
            id,
            radius: radius ?? base.extension<Corners>()?.radius ?? 12,
            tweaks: const SkinTweaks(recipe: SkinRecipe.compact),
          );
          final app = applySkinToTheme(base, id, radius: radius);
          final reason = '${entry.key} $id r=$radius';
          expect(app.copyWith(extensions: const []) == kit.copyWith(extensions: const []), isTrue, reason: reason);
          expect(app.extension<AppSkin>(), kit.extension<AppSkin>(), reason: reason);
          expect(app.extensions.keys.toSet(), kit.extensions.keys.toSet(), reason: reason);
        }
      }
    }
  });

  test('appTheme replaces the desktop colours with the skin colours', () {
    // A skinned theme does not depend on the desktop palette at all, not even
    // on its status colours (red/green/orange/yellow are no skin colours).
    const light = {
      'background': '#ffffff', 'foreground': '#111111', 'accent': '#3584e4', 'muted': '#777777', 'selection': '#ccddee',
      'red': '#c01c28', 'green': '#26a269', 'orange': '#e66100', 'yellow': '#c88d00',
    };
    const dark = {
      'background': '#101010', 'foreground': '#eeeeee', 'accent': '#ff0000', 'muted': '#555555', 'selection': '#334455',
      'red': '#ff7b7b', 'green': '#8ff0a4', 'orange': '#ffbe6f', 'yellow': '#f9f06b',
    };
    for (final id in appSkins.skip(1)) {
      final a = appTheme(Brightness.light, light, 10, skin: id);
      final b = appTheme(Brightness.dark, dark, 10, skin: id);
      expect(themeText(a), themeText(b), reason: id);
      final la = a.extension<Look>()!, lb = b.extension<Look>()!;
      expect([la.bg, la.fg, la.accent, la.muted, la.dim, la.selection, la.selectionFg], [lb.bg, lb.fg, lb.accent, lb.muted, lb.dim, lb.selection, lb.selectionFg], reason: id);
      // Only the three skin colours count: muted is worked out from them, not
      // read from the skin's extended (rounded) muted.
      final plain = appTheme(Brightness.light, skinStyle(id)!.desktopColors(extended: false), 10).extension<Look>()!;
      expect(la.muted, plain.muted, reason: id);
      // The status colours are the defaults, not the desktop's.
      expect(la.red, a.colorScheme.error, reason: id);
      expect([la.green, la.yellow], const [Color(0xff3a944a), Color(0xffc88800)], reason: id);
      expect([lb.red, lb.green, lb.yellow], [la.red, la.green, la.yellow], reason: id);
      final ma = a.extension<MarkColors>()!, mb = b.extension<MarkColors>()!;
      expect([ma.running, ma.update, ma.fresh], const [Color(0xff3a944a), Color(0xffed5b00), Color(0xffc88800)], reason: id);
      expect([mb.running, mb.update, mb.fresh], [ma.running, ma.update, ma.fresh], reason: id);
    }
  });

  test('skin labels come from the app catalog', () {
    addTearDown(() => setLanguage('en'));
    setLanguage('de');
    expect(skinLabel('cozy', tr), 'Gemütlich');
    expect(skinLabel('native', tr), 'Nativ');
    expect(skinLabel('zen', tr), 'Zen');
  });

  test('applySkinToTheme keeps native untouched and skins cards, Look, and borders', () {
    final lightBase = appTheme(Brightness.light, {'background': '#ffffff', 'foreground': '#111111'}, 10);
    expect(identical(applySkinToTheme(lightBase, 'native'), lightBase), isTrue);

    final skinned = appTheme(Brightness.light, {'background': '#ffffff', 'foreground': '#111111'}, 10, skin: 'terminal');
    final st = skinStyle('terminal')!;
    expect(skinned.brightness, Brightness.dark);
    expect(skinned.scaffoldBackgroundColor, st.windowBg);
    expect(skinned.colorScheme.primary, st.accent);
    expect(skinned.colorScheme.onSurface, st.foreground);
    expect(skinned.colorScheme.outlineVariant, st.borderTint.withValues(alpha: 0.42));
    expect(skinned.cardTheme.color, Color.alphaBlend(st.bgTint.withValues(alpha: 0.28), st.windowBg));
    final shape = skinned.cardTheme.shape! as RoundedRectangleBorder;
    expect(shape.side.color, st.borderTint.withValues(alpha: 0.48));
    expect(shape.side.width, st.borderWidth);
    final look = skinned.extension<Look>()!;
    expect(look.bg, st.windowBg);
    expect(look.fg, st.foreground);
    expect(look.accent, st.accent);
    expect(skinned.extension<AppSkin>()?.skin, 'terminal');
  });

  test('skinned theme composes cleanly with withWindowAlpha', () {
    final base = appTheme(Brightness.dark, const {}, 12, skin: 'zen');
    final glassy = withWindowAlpha(base, glassyAlpha);
    expect(glassy.scaffoldBackgroundColor.a, closeTo(glassyAlpha, 1e-6));
    expect(glassy.cardTheme.color!.a, closeTo((1 + glassyAlpha) / 2, 1e-6));
    expect(glassy.colorScheme.surfaceContainerLow.a, closeTo((1 + glassyAlpha) / 2, 1e-6));
    expect(glassy.popupMenuTheme.color!.a, closeTo(1.0, 1e-6));
    expect(glassy.dialogTheme.backgroundColor!.a, closeTo(1.0, 1e-6));
  });

  testWidgets('FoldCard applies active skin tint and border', (tester) async {
    final theme = appTheme(Brightness.dark, const {}, 12, skin: 'cozy');
    final st = skinStyle('cozy')!;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: const Scaffold(
          body: FoldCard(title: 'Demo', child: Text('Body')),
        ),
      ),
    );
    final container = tester.widget<Container>(find.descendant(of: find.byType(FoldCard), matching: find.byType(Container)).first);
    final deco = container.decoration! as BoxDecoration;
    expect(deco.color, Color.alphaBlend(st.bgTint.withValues(alpha: 0.28), st.windowBg));
    final border = deco.border! as Border;
    expect(border.top.color, st.borderTint.withValues(alpha: 0.48));
    expect(border.top.width, st.borderWidth);
  });

  testWidgets('SettingsPage offers App skin next to Corners and omits skin when Native is chosen', (tester) async {
    final folder = Directory.systemTemp.createTempSync('playground-skin-ui-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final settings = Settings(Places(config: p.join(folder.path, 'c'), data: folder.path, cache: folder.path));
    var lookChanges = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(Brightness.dark, const {}, 12),
        home: Scaffold(
          body: SettingsPage(
            host: Host(settings: settings, toast: (_) {}, show: (_) {}),
            onBack: () {},
            onLookChanged: () => lookChanges++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('App skin'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('app-skin')));
    await tester.pumpAndSettle();

    for (final label in ['Follow Maprisma', 'Native', 'Synthwave', 'Cozy', 'Terminal', 'Disco', 'Zen']) {
      expect(find.text(label), findsWidgets);
    }
    // Each non-native skin has its accent as the swatch dot.
    for (final id in appSkins.skip(1)) {
      expect(
        find.byWidgetPredicate((w) => w is Container && w.decoration == BoxDecoration(color: skinStyle(id)!.accent, shape: BoxShape.circle)),
        findsWidgets,
        reason: id,
      );
    }

    await tester.tap(find.text('Disco').last);
    await tester.pumpAndSettle();
    expect(settings.text('skin'), 'disco');
    expect(settings.stored('skin'), isTrue);
    expect(lookChanges, 1);

    await tester.tap(find.byKey(const ValueKey('app-skin')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Follow Maprisma').last);
    await tester.pumpAndSettle();
    expect(settings.text('skin'), 'follow');
    expect(settings.stored('skin'), isFalse);
    expect(lookChanges, 2);
  });
}
