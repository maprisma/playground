import 'package:maprisma_playground_core/maprisma_playground_core.dart'
    show readSharedHelper, resolveSharedHelper, sharedHelperAuto, tr, trf;
import 'package:flutter/material.dart';

import 'backend.dart';
import 'theme.dart';
import 'widgets.dart';

/// An agent from agents.list; one from Maprisma's helpers catalog that nobody has tried yet is
/// named "(untested)".
final class Agent {
  Agent(Map<String, dynamic> j)
    : command = '${j['command']}',
      name = '${j['name']}${j['verified'] == false ? tr(" (untested)") : ''}',
      verified = j['verified'] != false,
      installed = j['installed'] == true,
      setUp = j['set_up'] == true,
      canAsk = j['can_ask'] == true,
      playsChess = j['plays_chess'] == true,
      takesImages = j['takes_images'] == true,
      readsUntrusted = j['reads_untrusted'] == true;
  final String command, name;
  final bool installed, setUp, canAsk, playsChess, takesImages, readsUntrusted, verified;

  /// Offered on the tabs: installed, set up (signed in or on a local LLM) and askable.
  bool get ready => installed && setUp && canAsk;
}

/// What a test asks (the plugin's contestant): an agent, or a model of a local LLM server.
final class Contestant {
  Contestant.agent(Agent a)
    : id = a.command,
      name = a.name,
      server = '',
      agent = a,
      port = null,
      model = '',
      runtime = '';
  Contestant.local({required int this.port, required this.runtime, required this.server, required this.model})
    : id = 'local:$runtime:$port:$model',
      name = '$server · $model',
      agent = null;
  final String id, name, model, runtime, server;
  final Agent? agent;
  final int? port;
  bool get isAgent => agent != null;

  /// Where a question to it goes, as the page names it before it is sent ([SendNote]): the
  /// agent's name, or the model server with its address and the model.
  String get destination => isAgent ? name : trf("{0} at 127.0.0.1:{1} ({2})", [server, port, model]);

  Map<String, dynamic> get target => isAgent
      ? {'kind': 'agent', 'command': agent!.command, 'model': '', 'level': 'normal'}
      : {'kind': 'local', 'port': port, 'model': model, 'runtime': runtime};
}

/// The agents set up here and the local LLM servers running: shared by every tab, refreshed by
/// Model servers' Look again (and on start).
final class Playground extends ChangeNotifier {
  Playground(this.backend, {this.sharedAiFile});
  final Backend backend;

  /// Maprisma's shared AI settings (Maprisma Settings → AI); null: always automatic.
  final String? sharedAiFile;

  /// The helper chosen for every Maprisma app: "auto" or a helper id ([readHelperChoice]).
  String helperChoice = sharedHelperAuto;

  /// The shared choice read again (on start and whenever a page opens); listeners hear a change.
  void readHelperChoice() {
    final path = sharedAiFile;
    if (path == null) return;
    final now = readSharedHelper(path);
    if (now == helperChoice) return;
    helperChoice = now;
    notifyListeners();
  }

  /// The agent a one-agent test starts with: the shared choice when it is among [commands] (in
  /// the catalog's order); Automatic: the first local model server, else the first of them. Null
  /// when a chosen helper is not among them (never another one) or there is none.
  String? preferred(Iterable<String> commands) => resolveSharedHelper(helperChoice, commands.toList());

  /// The name of the shared choice when one is chosen (not Automatic) but is not among
  /// [commands]: the page says so instead of picking another one. Null otherwise.
  String? missingHelper(Iterable<String> commands) {
    final id = helperChoice;
    if (id == sharedHelperAuto || commands.contains(id)) return null;
    return agents.where((a) => a.command == id).firstOrNull?.name ?? id;
  }

  List<Agent> agents = const [];
  List<Contestant> locals = const [];
  List<String> notes = const [];

  /// Servers that run but have no model they can load ("llama.cpp is running — no models in
  /// ~/… yet."): shown instead of models when none is found.
  List<String> notReady = const [];
  bool scanning = false, loaded = false;

  List<Agent> get ready => agents.where((a) => a.ready).toList();

  /// The agents that are set up, then every model of the local LLM servers found.
  List<Contestant> contestants({bool withModels = true}) => [
    for (final a in ready) Contestant.agent(a),
    if (withModels) ...locals,
  ];

  Future<void> loadAgents() async {
    try {
      final r = await backend.call('agents.list');
      agents = [for (final a in (r['agents'] as List? ?? const [])) Agent((a as Map).cast<String, dynamic>())];
    } on Object {
      agents = const [];
    }
    final path = sharedAiFile;
    if (path != null) helperChoice = readSharedHelper(path);
    loaded = true;
    notifyListeners();
  }

  /// The `local.servers` answer taken in: its models become [locals]; a server that runs
  /// without a model it can load (llama.cpp's router lists models.ini presets without a model
  /// file) is [notReady] instead; errors and, next to found models, the not-ready ones are [notes].
  @visibleForTesting
  void applyServers(List<Object?> servers) {
    final found = <Contestant>[], problems = <String>[], empty = <String>[];
    for (final raw in servers) {
      final s = (raw as Map).cast<String, dynamic>();
      final name = '${s['name'] ?? s['runtime']}';
      if (s['error'] is String && (s['error'] as String).isNotEmpty) {
        problems.add(
          '$name: ${s['error'] == 'another account' ? tr('runs under another account; not asked') : s['error']}',
        );
        continue;
      }
      if (s['no_models'] == true) {
        final folder = '${s['folder'] ?? ''}';
        empty.add(
          trf("llama.cpp is running — no models in {0} yet.", [folder.isEmpty ? tr("its model folder") : folder]),
        );
      }
      for (final m in (s['models'] as List? ?? const [])) {
        found.add(Contestant.local(port: s['port'] as int, runtime: '${s['runtime']}', server: name, model: '$m'));
      }
    }
    locals = found;
    notReady = empty;
    notes = [...problems, if (found.isNotEmpty) ...empty];
  }

  Future<void> scan() async {
    scanning = true;
    notifyListeners();
    try {
      applyServers((await backend.call('local.servers'))['servers'] as List? ?? const []);
    } on Object catch (e) {
      locals = const [];
      notReady = const [];
      notes = ['$e'];
    }
    scanning = false;
    notifyListeners();
  }

  /// Before two or more local models answer together (gpu_check): null to cancel, else whether
  /// to ask one after the other. alternating: they answer in turn anyway (chess).
  Future<bool?> gpuGuard(BuildContext context, List<Contestant> chosen, {bool alternating = false}) async {
    if (chosen.length < 2) return false;
    Map<String, dynamic> check;
    try {
      check = await backend.call('gpu.check', {
        'targets': [for (final c in chosen) c.target],
      });
    } on Object {
      return false;
    }
    if (check['fits'] == true || !context.mounted) return false;
    return showDialog<bool?>(
      context: context,
      builder: (context) => _GpuDialog(check: check, alternating: alternating),
    );
  }
}

class _GpuDialog extends StatelessWidget {
  const _GpuDialog({required this.check, required this.alternating});
  final Map<String, dynamic> check;
  final bool alternating;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    String gb(Object? b) => b is num ? (b / (1 << 30)).toStringAsFixed(1) : '?';
    final lines = <String>[
      for (final raw in (check['needs'] as List? ?? const []))
        switch ((raw as Map).cast<String, dynamic>()) {
          final n when n['loaded'] == true => trf("{0}: loaded already", [n['label']]),
          final n when n['size'] == null => trf("{0}: size not found", [n['label']]),
          final n => trf("{0}: about {1} GB", [n['label'], gb(n['bytes_needed'])]),
        },
      if (check['total'] != null && check['fits'] == false)
        trf("Together about {0} GB more are needed; {1} GB of {2} GB GPU memory are free.", [
          gb(check['needed']),
          gb(check['free']),
          gb(check['total']),
        ])
      else if (check['total'] != null)
        trf("{0} GB of {1} GB GPU memory are free; not every size was found.", [gb(check['free']), gb(check['total'])])
      else if ('${check['message'] ?? ''}'.isNotEmpty)
        '${check['message']}',
      alternating
          ? tr(
              "They answer in turn, but both may stay loaded: the local LLM may have to swap them for every move (slow), or loading the second one fails.",
            )
          : tr(
              "Loading them at once can fail or make the computer stall. One after the other asks the next only when the one before has answered.",
            ),
    ];
    return AlertDialog(
      title: Text(
        tr("These local models may not fit in GPU memory together"),
        style: Theme.of(context).textTheme.titleMedium!.copyWith(fontWeight: FontWeight.w700, color: look.fg),
      ),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [for (final l in lines) Padding(padding: const EdgeInsets.only(bottom: 8), child: AnswerText(l))],
        ),
      ),
      actions: [
        SmallButton(tr("Cancel"), onPressed: () => Navigator.pop(context)),
        if (alternating)
          SmallButton(tr("Play anyway"), onPressed: () => Navigator.pop(context, false))
        else ...[
          SmallButton(tr("Both at once"), onPressed: () => Navigator.pop(context, false)),
          ActionButton(tr("One after the other"), onPressed: () => Navigator.pop(context, true)),
        ],
      ],
    );
  }
}

/// 12.3 s · 450 tokens · $0.0210 · 35.2 tokens per second, as far as the answer reports them.
/// Tokens per second only for local models: an agent's time includes its own start-up.
String resultLine(Map<String, dynamic> a, {bool rate = true}) {
  final parts = <String>[
    trf("{0} s", [((a['seconds'] as num?) ?? 0).toStringAsFixed(1)]),
  ];
  if (a['tokens_out'] is num) parts.add(trf("{0} tokens", [a['tokens_out']]));
  if (a['cost'] is num) parts.add('\$${(a['cost'] as num).toStringAsFixed(4)}');
  if (rate && a['per_second'] is num) {
    parts.add(trf("{0} tokens per second", [(a['per_second'] as num).toStringAsFixed(1)]));
  }
  return parts.join(' · ');
}

/// One answer as the plugin's result card: the name, "asking… 3.5 s" while it runs, then the
/// time line and the text.
final class Run {
  Run(this.contestant);
  final Contestant contestant;
  final started = DateTime.now();
  Map<String, dynamic>? answer;
  String? error;
  Job? job;
  bool get done => answer != null || error != null;
  String get text =>
      error ??
      (answer?['error'] is String && '${answer!['error']}'.isNotEmpty && '${answer!['text'] ?? ''}'.isEmpty
          ? '${answer!['error']}'
          : '${answer?['text'] ?? ''}');
  bool get failed => error != null || ('${answer?['text'] ?? ''}'.isEmpty && '${answer?['error'] ?? ''}'.isNotEmpty);
  String summary() {
    if (!done) {
      final s = DateTime.now().difference(started).inMilliseconds / 1000;
      return trf("asking… {0} s", [s.toStringAsFixed(1)]);
    }
    if (failed) return text;
    return resultLine(answer!, rate: !contestant.isAgent);
  }
}

class RunCard extends StatelessWidget {
  const RunCard(this.run, {super.key, this.waiting});
  final Run run;
  final String? waiting;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: gap),
    child: FoldCard(
      title: run.contestant.name,
      initiallyOpen: true, // the time line stays in view, open or folded (as the plugin's)
      action: Text(run.summary(), style: Theme.of(context).textTheme.bodySmall!.copyWith(color: Look.of(context).dim)),
      child: AnswerText(run.done ? run.text : (waiting ?? tr('asking…')), error: run.failed),
    ),
  );
}

/// Asks every contestant (at once, or one after the other with room made in between); `update`
/// is called whenever something changed. Returns when all have answered.
Future<void> askAll(
  Backend backend,
  List<Run> runs,
  String prompt, {
  required bool oneByOne,
  required VoidCallback update,
  required bool Function() current,
  List<String> images = const [],
  bool untrusted = false,
}) async {
  Future<void> one(Run run) async {
    if (!current()) return;
    run.job = backend.start('ask.run', {
      'target': run.contestant.target,
      'prompt': prompt,
      if (images.isNotEmpty) 'images': images,
      // Pictures may carry planted words: only agents without tools take them (the core checks).
      if (untrusted) 'untrusted': true,
    });
    try {
      run.answer = await run.job!.result;
    } on CoreFailure catch (e) {
      run.error = e.cancelled ? tr("Stopped.") : e.message;
    } on Object catch (e) {
      run.error = '$e';
    }
    if (current()) update();
    if (oneByOne && current()) {
      try {
        await backend.call('local.make_room', {'target': run.contestant.target}); // room for the next one
      } on Object {
        // nothing to unload
      }
    }
  }

  if (oneByOne) {
    for (final r in runs) {
      await one(r);
    }
  } else {
    await Future.wait(runs.map(one));
  }
}

/// Who gets the question, named before it is sent, and the warning that every one of them may
/// pass it on: always shown next to a page's Ask (never folded away or switched off). Maprisma
/// Playground makes no promise about where a question ends up, not even for a model server at
/// 127.0.0.1 (a local proxy could forward it).
String sendNoteText(List<String> destinations) {
  if (destinations.isEmpty) {
    return tr(
      "The agent or model you choose may pass your question on to other services (for example a cloud model); Maprisma Playground cannot check this.",
    );
  }
  if (destinations.length == 1) {
    return trf(
      "Sent to {0}. It may pass your question on to other services (for example a cloud model); Maprisma Playground cannot check this.",
      [destinations.single],
    );
  }
  return trf(
    "Sent to {0}. Each of them may pass your question on to other services (for example a cloud model); Maprisma Playground cannot check this.",
    [destinations.join(', ')],
  );
}

/// [sendNoteText] as a page shows it, right above its Ask.
class SendNote extends StatelessWidget {
  const SendNote(this.destinations, {super.key});
  final List<String> destinations;
  @override
  Widget build(BuildContext context) => Hint(sendNoteText(destinations));
}

/// What a page says when the helper chosen for every Maprisma app (Maprisma Settings › AI) is
/// not available on it: nothing else is picked in its place.
String missingHelperText(String name) =>
    trf("{0}, the AI helper chosen for every Maprisma app, is not available here. Choose an agent.", [name]);
