import 'i18n.dart';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'agents.dart';
import 'package:maprisma_core_kit/ai.dart' hide catalogAskArgv;
import 'runner.dart';
import 'package:maprisma_core_kit/files.dart';

/// The argv of a catalog helper's Ask (never carries the prompt: prompts go on stdin only).
/// Refuses any template containing `{prompt}` or `stdin == false` (fails closed).
/// Drops `{effort}` placeholders.
List<String> catalogAskArgv(List<String> template, String prompt, {bool stdin = false}) {
  if (!stdin || template.isEmpty || template.any((a) => a.contains(helperPrompt))) {
    throw ArgumentError('helper must read the prompt from stdin, never in argv');
  }
  return [
    for (final a in template)
      if (a != '{effort}') a,
  ];
}

const thinkingSeconds = {'quick': 30, 'normal': 90, 'deep': 180, 'max': 360};
int seconds(String level) => thinkingSeconds[level] ?? 90;
const strengthPrompts = {
  'beginner':
      'like a beginner who has just learned the rules: simple moves, and now and then miss a threat or leave a piece undefended',
  'casual': 'at the level of a casual club player',
  'club': 'strongly, at the level of a good club player',
  'master': 'at master level',
  'max': 'as strongly as you can',
};
const imageTypes = {
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.gif': 'image/gif',
};

class Answer {
  Answer({this.text = '', this.seconds = 0, this.tokensIn, this.tokensOut, this.cost, this.error = ''});
  String text, error;
  double seconds;
  num? tokensIn, tokensOut, cost;
  double? get perSecond => tokensOut != null && tokensOut! > 0 && seconds > 0 ? tokensOut! / seconds : null;
  Map<String, Object?> toJson() => {
    'text': text,
    'seconds': seconds,
    if (tokensIn != null) 'tokens_in': tokensIn,
    if (tokensOut != null) 'tokens_out': tokensOut,
    if (cost != null) 'cost': cost,
    if (perSecond != null) 'per_second': perSecond,
    'error': error,
  };
}

List<String> runArgv(String command, String text, {String level = 'normal', List<String>? effort, String model = ''}) {
  final a = adapter(command);
  if (a == null) return [];
  if (a.argv.any((arg) => arg.contains(helperPrompt))) return [];
  if (model.isNotEmpty && (!modelFlags.containsKey(command) || modelName.stringMatch(model) != model)) {
    return [];
  }
  final options = [
    if (model.isNotEmpty) ...[modelFlags[command]!, model],
    ...effort ?? a.effort(level),
  ];
  final placed = a.argv.contains('{effort}');
  return [
    for (final arg in a.argv)
      if (arg == '{effort}') ...options else arg,
    if (!placed) ...options,
  ];
}

class BuiltAsk {
  BuiltAsk(this.argv, this.stdin);
  final List<String> argv;
  final List<int>? stdin;
}

BuiltAsk buildAsk(
  String command,
  String prompt, {
  List<String> images = const [],
  String level = 'normal',
  bool think = true,
  String model = '',
}) {
  final a = adapter(command);
  if (a == null) return BuiltAsk([], null);
  if (a.fromCatalog) {
    // A catalog agent reads the prompt only from stdin (plain text or agy stream-json),
    // no thinking time, model or pictures.
    if (model.isNotEmpty || images.isNotEmpty || !a.promptOnStdin) return BuiltAsk([], null);
    final List<String> argv;
    try {
      argv = catalogAskArgv(a.argv, prompt, stdin: a.promptOnStdin);
    } on ArgumentError {
      return BuiltAsk([], null);
    }
    return BuiltAsk(argv, catalogAskStdin(prompt, helper: a.catalogHelper));
  }
  final argv = runArgv(
    command,
    '',
    level: level,
    effort: !think && command == 'pi' ? ['--thinking', 'off'] : null,
    model: model,
  );
  if (argv.isEmpty) return BuiltAsk([], null);
  if (command == 'claude') {
    if (images.isNotEmpty) {
      final blocks = [
        for (final path in images)
          {
            'type': 'image',
            'source': {
              'type': 'base64',
              'media_type': imageTypes[p.extension(path).toLowerCase()],
              'data': base64Encode(File(path).readAsBytesSync()),
            },
          },
        {'type': 'text', 'text': prompt.replaceAll('\x00', '')},
      ];
      argv.addAll(['--input-format', 'stream-json', '--output-format', 'stream-json', '--verbose']);
      return BuiltAsk(
        argv,
        utf8.encode(
          '${jsonEncode({
            'type': 'user',
            'message': {'role': 'user', 'content': blocks},
          })}\n',
        ),
      );
    }
    argv.addAll(['--output-format', 'json']);
    return BuiltAsk(argv, catalogAskStdin(prompt));
  }
  if (command == 'codex') {
    final opts = [
      for (final path in images) ...['-i', path],
    ];
    final dash = argv.last == '-' ? argv.length - 1 : argv.length;
    argv.insertAll(dash, opts);
    return BuiltAsk(argv, catalogAskStdin(prompt));
  }
  if (command == 'pi') {
    argv.addAll(images.map((path) => '@$path'));
    return BuiltAsk(argv, catalogAskStdin(prompt));
  }
  if (command == 'hermes') {
    return BuiltAsk(argv, catalogAskStdin(prompt));
  }
  return BuiltAsk([], null);
}

Answer parseAnswer(String command, String out) {
  if (command != 'claude') {
    final a = adapter(command);
    if (a != null && catalogAskFormat(a.catalogHelper) == 'stream-json') {
      try {
        return Answer(text: catalogAskAnswer(a.catalogHelper, out).trim());
      } on StateError catch (e) {
        return Answer(error: e.message);
      } on FormatException {
        return Answer(error: tr("The agent gave an empty answer."));
      }
    }
    return Answer(text: out.trim());
  }
  Map? last;
  for (final line in [out, ...const LineSplitter().convert(out)]) {
    try {
      final v = jsonDecode(line);
      if (v is Map && v['type'] == 'result') last = v;
    } on FormatException {
      /* not result */
    }
  }
  if (last == null) return Answer(text: out.trim());
  final usage = last['usage'] is Map ? last['usage'] as Map : {};
  num? number(Object? v) => v is num ? v : null;
  final text = last['result'] is String ? (last['result'] as String).trim() : '';
  return Answer(
    text: text,
    tokensIn: usage.isEmpty
        ? null
        : [
            'input_tokens',
            'cache_creation_input_tokens',
            'cache_read_input_tokens',
          ].fold<num>(0, (n, k) => n + (number(usage[k]) ?? 0)),
    tokensOut: number(usage['output_tokens']),
    cost: number(last['total_cost_usd']),
    error: last['is_error'] == true && text.isEmpty ? tr("The agent reported an error.") : '',
  );
}

String checkImage(String path) {
  if (!imageTypes.containsKey(p.extension(path).toLowerCase())) {
    return tr("Only PNG, JPEG, WebP or GIF pictures can be sent.");
  }
  try {
    if (!File(path).existsSync() || File(path).lengthSync() > 8 * 1024 * 1024) {
      return tr("The picture is missing or larger than 8 MB.");
    }
  } on FileSystemException {
    return tr("The picture cannot be read.");
  }
  return '';
}

Future<Answer> askAgent(
  ProcessRunner runner,
  String command,
  String prompt, {
  List<String> images = const [],
  String level = 'normal',
  Duration? timeout,
  bool think = true,
  String model = '',
  CancelToken? cancel,
  bool untrusted = false,
  int maxBytes = 512 * 1024,
}) async {
  if (untrusted && !readsUntrusted(command)) {
    return Answer(error: tr("This agent cannot read untrusted input."));
  }
  if (images.isNotEmpty && !takesImages(command)) {
    return Answer(error: tr("This agent cannot be sent pictures."));
  }
  final folder = createPrivateTempDirectory();
  final clock = Stopwatch()..start();
  try {
    final copies = <String>[];
    for (final image in images.take(8)) {
      final problem = checkImage(image);
      if (problem.isNotEmpty) return Answer(error: problem);
      final dest = p.join(folder.path, 'picture-${copies.length + 1}${p.extension(image).toLowerCase()}');
      await File(image).copy(dest);
      copies.add(dest);
    }
    final built = buildAsk(command, prompt, images: copies, level: level, think: think, model: model);
    if (built.argv.isEmpty) return Answer(error: tr("This agent cannot be asked."));
    // Resolve against the supplied PATH, not the host process's PATH (or where mise has it).
    final exe = agentExecutable(command, runner.environment);
    if (exe == null) return Answer(error: tr("This agent cannot be asked."));
    built.argv[0] = exe;
    final out = await runner.run(
      built.argv,
      env: {...runner.environment, 'PATH': '${p.dirname(exe)}:${runner.environment['PATH'] ?? ''}'},
      stdin: built.stdin,
      cwd: folder.path,
      maxBytes: maxBytes,
      timeout: timeout ?? Duration(seconds: seconds(level) + 15),
      cancel: cancel,
    );
    final result = parseAnswer(command, out.text)..seconds = clock.elapsedMicroseconds / 1e6;
    if (result.text.isEmpty && result.error.isEmpty) {
      result.error = out.ok
          ? tr("The agent gave an empty answer.")
          : tr("No answer: the agent took too long or stopped.");
    }
    return result;
  } on Cancelled {
    rethrow;
  } on Object catch (e) {
    return Answer(error: e.toString());
  } finally {
    await folder.delete(recursive: true);
  }
}
