import 'package:flutter/material.dart';
import 'package:maprisma_playground_core/maprisma_playground_core.dart';
import 'package:maprisma_ui/update.dart';

import '../app.dart';
import '../skin.dart';
import '../theme.dart';
import '../widgets.dart';
import 'page_head.dart';

/// build_settings_page: General (Language, Corners, Text in choice boxes, F12 saves a screenshot),
/// then how it works, in cards that fold. No Look: Maprisma Playground follows the desktop's colours.
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.host,
    required this.onBack,
    required this.onLookChanged,
    this.rounding,
    this.updater,
  });
  final Host host;
  final VoidCallback onBack, onLookChanged;
  final int? rounding;
  final Updater? updater;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  void _save(String key, Object? value) {
    try {
      widget.host.settings.update({key: value});
    } on Object catch (e) {
      widget.host.toast(trf("The setting could not be saved: {0}", [e]));
    }
    setState(() {});
    widget.onLookChanged();
  }

  Widget _row(String title, String hint, Widget choice) {
    final look = Look.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // The rows as the cards' text: title 13 semi-bold, explanation 12 dimmed.
                Text(
                  title,
                  style: Theme.of(context).textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w600, color: look.fg),
                ),
                const SizedBox(height: 4),
                Text(hint, style: Theme.of(context).textTheme.bodySmall!.copyWith(color: look.dim)),
              ],
            ),
          ),
          const SizedBox(width: 16),
          choice,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final s = widget.host.settings;
    final like = widget.rounding == null ? tr("Like windows") : trf("Like windows ({0} px)", [widget.rounding]);
    const cornerValues = ['windows', 'slight', 'rounded', 'square'];
    final cornerLabels = [
      like,
      trf("Slightly rounded ({0} px)", [slightRadius]),
      trf("Rounded ({0} px)", [roundedRadius]),
      tr("Square"),
    ];
    final theme = Theme.of(context);
    final skin = theme.extension<AppSkin>()?.style;
    final dividerColor = skin != null ? skin.borderTint.withValues(alpha: 0.24) : look.fg.withValues(alpha: .08);
    final group = Container(
      decoration: BoxDecoration(
        color: skin != null
            ? (theme.cardTheme.color ?? Color.alphaBlend(skin.bgTint.withValues(alpha: 0.28), skin.windowBg))
            : look.fg.withValues(alpha: .03),
        border: Border.all(
          color: skin != null ? skin.borderTint.withValues(alpha: 0.48) : look.fg.withValues(alpha: .10),
          width: skin?.borderWidth ?? 1.0,
        ),
        borderRadius: BorderRadius.circular(corners(context)),
      ),
      child: Column(
        children: [
          _row(
            tr(tr("Language")),
            tr(tr("Maprisma Playground switches to the new language at once.")),
            Choice<String>(
              value: s.text('language'),
              items: ['auto', for (final l in languages) l.$1],
              label: (v) => v == 'auto' ? trf(tr("System ({0})"), [languageName(systemLanguage())]) : languageName(v),
              onChanged: (v) {
                setLanguage(resolveLanguage(v));
                widget.host.onLanguage?.call(v); // the core and every page follow
                _save('language', v);
              },
            ),
          ),
          Divider(color: dividerColor),
          _row(
            tr("Corners"),
            tr(
              "Corners of the window, its cards and every control (buttons, choice boxes, fields). “Like windows” follows the desktop's window rounding.",
            ),
            Choice<String>(
              value: s.text('corners'),
              items: cornerValues,
              label: (v) => cornerLabels[cornerValues.indexOf(v)],
              onChanged: (v) => _save('corners', v),
            ),
          ),
          Divider(color: dividerColor),
          _row(
            tr("App skin"),
            tr("Visual accent for cards and borders; Native keeps your desktop theme untouched."),
            Choice<String>(
              key: const ValueKey('app-skin'),
              value: normalizeAppSkin(s.text(skinKey)),
              items: perAppSkins,
              label: (v) => skinLabel(v, tr),
              swatch: (v) => skinStyle(v)?.accent,
              onChanged: (v) => _save(skinKey, v == followSkin ? null : v),
            ),
          ),
          Divider(color: dividerColor),
          _row(
            tr("Text in choice boxes"),
            tr("The chosen value in drop-down boxes: bright (the theme's text colour) or dimmed."),
            Choice<String>(
              value: s.text('choice_text'),
              items: const ['bright', 'dim'],
              label: (v) => v == 'dim' ? tr("Dimmed") : tr("Bright"),
              onChanged: (v) => _save('choice_text', v),
            ),
          ),
          Divider(color: dividerColor),
          _row(
            tr("F12 saves a screenshot"),
            tr(
              "A picture of this window goes to ~/Pictures/Maprisma Playground; then you can add a note about what is wrong, saved next to it.",
            ),
            Switch(
              key: const ValueKey('screenshot-key'),
              value: s.flag('screenshot_key'),
              onChanged: (v) => _save('screenshot_key', v),
            ),
          ),
        ],
      ),
    );
    List<Widget> lines(List<String> texts) => [
      for (final t in texts) Padding(padding: const EdgeInsets.only(bottom: 8), child: AnswerText(t)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHead(title: tr("Settings"), onBack: widget.onBack),
        Expanded(
          child: PageScroll(
            children: [
              // The group heading: 11 px capitals, dimmed (Settings' own, below the page's name).
              Text(
                tr("General").toUpperCase(),
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1, color: look.dim),
              ),
              vgap,
              group,
              vgap,
              if (widget.updater case final updater?) ...[
                UpdateSettingsSection(
                  updater: updater,
                  language: currentLanguage,
                ),
                vgap,
              ],
              FoldCard(
                title: tr("One agent or none"),
                initiallyOpen: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: lines([
                    tr("Most tests compare, but one agent is enough:"),
                    tr(
                      "Chess: play against it, or let it play itself (Agent against agent), each side with its own strength, for example Master against Beginner.",
                    ),
                    tr(
                      "Speed and cost, Head to head: the models of the LLM servers at 127.0.0.1 (see Model servers) take part next to the agents, so your agent can meet such a model, or two of them each other. The same one twice in Head to head keeps no score.",
                    ),
                    tr(
                      "Vision: only agents that take pictures and run without tools (Claude Code, Pi). Model servers and the Automaton: no agent needed.",
                    ),
                    tr(
                      "No agent offered: install one and sign in, or connect it to a local LLM (Maprisma does both). An agent that is installed but not signed in is not offered, since it could not answer.",
                    ),
                  ]),
                ),
              ),
              vgap,
              FoldCard(
                title: tr("Several local models at once"),
                initiallyOpen: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: lines([
                    tr(
                      "When a test would use two or more different local models at the same time (two models on the Model servers tab, local models or agents that use a local LLM in Speed and cost or Head to head, such agents in Vision or agent against agent chess), Maprisma Playground first checks whether they fit in the GPU memory.",
                    ),
                    tr(
                      "Free GPU memory: what the graphics card reports (AMD through the kernel, NVIDIA through nvidia-smi). A model that is loaded already needs nothing more. Any other model needs about its file size plus a tenth, and half a GB for its context. The size comes from Ollama, or from the .gguf file in the usual model folders.",
                    ),
                    tr(
                      "Which local model an agent uses comes from its own settings, as Maprisma Playground reads them.",
                    ),
                    tr(
                      "When they fit, the test simply starts. When they do not, or when a size could not be found, you choose: One after the other (the next model is asked only when the one before has answered; Ollama is asked to unload it first), Both at once, or Cancel. In chess the agents answer in turn anyway: there you choose Play anyway or Cancel.",
                    ),
                    tr("Without GPU figures (no AMD or NVIDIA card found) nothing is checked."),
                  ]),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
