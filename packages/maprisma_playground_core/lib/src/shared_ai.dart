/// The AI helper chosen for every Maprisma app (Maprisma Settings → AI):
/// `${XDG_CONFIG_HOME:-$HOME/.config}/maprisma-ai/settings.json`, a JSON object whose `helper` is
/// `"auto"` or a helper id. A missing or broken file or value is "auto" (Maprisma Playground had
/// no own choice of one helper, so there is nothing to carry over).
///
/// "auto" is the first ready local model server, else the first ready agent in the catalog's
/// order. A chosen helper is used only while it is ready, never replaced by another one (that
/// could send the questions to an agent the user didn't choose): the tab then waits for a pick.
/// Maprisma Playground compares agents and only reads the choice: a tab that tests one agent
/// (Analyze, the chess opponent, the video reader) starts with it. Same rule as maprisma-kit
/// 0.3.2's `resolveSharedHelper`.
library;

import 'dart:convert';

import 'package:maprisma_core_kit/files.dart';

const sharedHelperAuto = 'auto';
final _helperId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:/@+-]{0,160}$');

/// A helper id the shared file may hold (not "auto").
bool validSharedHelperId(Object? v) => v is String && v != sharedHelperAuto && _helperId.hasMatch(v);

/// The shared choice in [path]: "auto" or a helper id (read bounded, never through a link, only
/// the account's own file).
String readSharedHelper(String path) {
  try {
    final data = jsonDecode(readRegularNoFollow(path, maxBytes: 64 * 1024, requireOwner: true));
    final v = data is Map ? data['helper'] : null;
    return validSharedHelperId(v) ? v as String : sharedHelperAuto;
  } on Object {
    return sharedHelperAuto;
  }
}

/// A local model server the app talks to itself over loopback (`llama:` / `ollama:` /
/// `lmstudio:`). An agent (pi, Hermes, a CLI) is never local, whatever model it is set up with: it
/// can switch to an online model under the same id.
bool _isLocalServer(String id) => id.startsWith('llama:') || id.startsWith('ollama:') || id.startsWith('lmstudio:');

/// The helper to start with: [choice] when it is among [ready] (ids in the catalog's order), and
/// null when it is not (never another one; a model of an agent, `pi:<provider>/<model>`, is not
/// that agent with its own default model). "auto" (or empty): the first ready local model server,
/// else the first ready one; null when none is ready.
String? resolveSharedHelper(String choice, List<String> ready) {
  if (choice.isNotEmpty && choice != sharedHelperAuto) return ready.contains(choice) ? choice : null;
  return ready.where(_isLocalServer).firstOrNull ?? ready.firstOrNull;
}
