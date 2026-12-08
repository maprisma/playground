import 'i18n.dart';
import 'dart:convert';
import 'dart:io';
import 'agent_run.dart';
import 'netfetch.dart';
import 'runner.dart';
import 'loopback.dart';
import 'package:maprisma_core_kit/ai.dart' show loadableLocalServerModels, llamaModelsDir;
import 'package:maprisma_core_kit/screenshot.dart' show homeShort;

/// The LLM servers looked for at 127.0.0.1, in the family's order (llama.cpp, LM Studio, then
/// Ollama, then the others): the first one found is the Model servers tab's first choice.
const localServers = [
  ('llamacpp', 'llama.cpp', 8080),
  ('lmstudio', 'LM Studio', 1234),
  ('ollama', 'Ollama', 11434),
  ('vllm', 'vLLM', 8000),
  ('jan', 'Jan', 1337),
  ('koboldcpp', 'KoboldCpp', 5001),
];
String serverKey(String runtime) {
  for (final s in localServers) {
    if (runtime == s.$1 || runtime == s.$2) return s.$1;
  }
  return runtime;
}

/// The server's name for the user ("llama.cpp", "Ollama", …), or [runtime] itself.
String serverName(String runtime) {
  for (final s in localServers) {
    if (runtime == s.$1 || runtime == s.$2) return s.$2;
  }
  return runtime;
}

int portOf(String runtime) {
  for (final s in localServers) {
    if (s.$1 == runtime || s.$2 == runtime) return s.$3;
  }
  return 0;
}

String runtimeOf(int port) {
  for (final s in localServers) {
    if (s.$3 == port) return s.$1;
  }
  return '';
}

/// The ids of the models a server can load: llama.cpp's router also lists models.ini presets
/// without a model file, which are left out ([loadableLocalServerModels]).
List<String> modelIds(Object? data) {
  if (data is! Map || data['data'] is! List) return [];
  return [
    for (final row in loadableLocalServerModels(data['data'] as List))
      if (row['id'] is String) row['id'] as String,
  ].where((s) => s.isNotEmpty && s.length <= 300 && !RegExp(r'[\x00-\x1f\x7f]').hasMatch(s)).take(200).toList();
}

Answer chatAnswer(Object? data) {
  if (data is! Map) return Answer(error: tr("no answer"));
  final choices = data['choices'];
  final message = choices is List && choices.isNotEmpty && choices.first is Map ? choices.first['message'] : null;
  final usage = data['usage'] is Map ? data['usage'] as Map : {};
  int? count(String key) => usage[key] is int && usage[key] >= 0 ? usage[key] as int : null;
  return Answer(
    text: message is Map && message['content'] is String ? (message['content'] as String).trim() : '',
    tokensIn: count('prompt_tokens'),
    tokensOut: count('completion_tokens'),
  );
}

class LocalLlm {
  LocalLlm(this.http, {List<int> Function(int)? listeners, int? uid, String? Function()? modelsDir})
    : listeners = listeners ?? loopbackListeners,
      uid = uid ?? currentUid(),
      modelsDir = modelsDir ?? llamaModelsDir;
  final LocalHttp http;
  final List<int> Function(int) listeners;
  final int uid;

  /// llama.cpp's models folder (only shown to the user, never used to load anything).
  final String? Function() modelsDir;
  Future<List<Map<String, Object?>>> servers({CancelToken? cancel}) async {
    final found = <Map<String, Object?>>[];
    for (final (key, name, port) in localServers) {
      final owners = listeners(port);
      if (owners.isEmpty) continue;
      if (owners.any((v) => v != uid)) {
        found.add({'port': port, 'runtime': key, 'name': name, 'models': <String>[], 'error': 'another account'});
        continue;
      }
      try {
        final reply = await http.json(port, '/v1/models', cancel: cancel);
        final models = modelIds(reply);
        // only an OpenAI model list (`data`) tells that llama.cpp has no model; another service
        // answering on the port is never named so
        final listed = reply is Map && reply['data'] is List;
        found.add({
          'port': port,
          'runtime': key,
          'name': name,
          'models': models,
          // llama.cpp runs but has no model it can load (a fresh install, or models.ini presets
          // without a GGUF file): the page says so instead of listing models.
          if (key == 'llamacpp' && listed && models.isEmpty) ...{'no_models': true, 'folder': homeShort(modelsDir() ?? '')},
        });
      } on Cancelled {
        rethrow;
      } on Object catch (e) {
        found.add({'port': port, 'runtime': key, 'name': name, 'models': <String>[], 'error': e.toString()});
      }
    }
    return found;
  }

  Future<Answer> ask(
    int port,
    String model,
    String prompt, {
    Duration timeout = const Duration(seconds: 180),
    CancelToken? cancel,
    List<String> images = const [],
  }) async {
    final clock = Stopwatch()..start();
    try {
      // Vision must be positively identified by LocalHold.seesPictures before this call.
      Object content = prompt;
      if (images.isNotEmpty) {
        if (images.length > 8) return Answer(error: tr("Too many pictures."));
        final blocks = <Map<String, Object?>>[
          {'type': 'text', 'text': prompt},
        ];
        for (final path in images) {
          final error = checkImage(path);
          if (error.isNotEmpty) return Answer(error: error);
          final type = imageTypes.entries.firstWhere((e) => path.toLowerCase().endsWith(e.key)).value;
          blocks.add({
            'type': 'image_url',
            'image_url': {'url': 'data:$type;base64,${base64Encode(await File(path).readAsBytes())}'},
          });
        }
        content = blocks;
      }
      final data = await http.json(
        port,
        '/v1/chat/completions',
        data: {
          'model': model,
          'messages': [
            {'role': 'user', 'content': content},
          ],
          'stream': false,
        },
        timeout: timeout,
        cancel: cancel,
      );
      return chatAnswer(data)..seconds = clock.elapsedMicroseconds / 1e6;
    } on Cancelled {
      rethrow;
    } on Object catch (e) {
      return Answer(error: e.toString(), seconds: clock.elapsedMicroseconds / 1e6);
    }
  }
}
