import 'i18n.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'loopback.dart';
import 'runner.dart';

typedef ListenerGuard = void Function(int port);

/// Checks a connected socket to `127.0.0.1:port` before the first byte; throws to refuse it.
typedef ConnectionGuard = Future<void> Function(Socket socket, int port);

/// Only literal IPv4 loopback HTTP. No proxies, redirects or unbounded reads.
///
/// [guard] ([requireOwnListener]) is a first filter before connecting (a clear "not running" or
/// "another account" answer); the guard of every send is [connectionGuard]
/// ([checkLoopbackPeer]): it runs on the connected socket and looks up the socket that accepted
/// this very connection, so a listener that replaced the one seen before is checked itself.
class LocalHttp {
  LocalHttp({
    ListenerGuard? guard,
    HttpClient Function()? clientFactory,
    ConnectionGuard? connectionGuard,
    Future<ConnectionTask<Socket>> Function(int)? connector,
  }) : guard = guard ?? requireOwnListener,
       clientFactory = clientFactory ?? HttpClient.new,
       connectionGuard = connectionGuard ?? ((socket, port) => checkLoopbackPeer(socket, port)),
       connector = connector ?? ((port) => Socket.startConnect(InternetAddress.loopbackIPv4, port));
  final ConnectionGuard connectionGuard;
  final Future<ConnectionTask<Socket>> Function(int) connector;

  /// Every connection of [client] goes to the fixed `127.0.0.1:`[port] (no proxy; a URI naming
  /// another host or port is refused, never dialled) and is handed to HttpClient only after
  /// [connectionGuard] passed on the connected socket: nothing (request line, headers, prompt)
  /// is written before that check, and a refused socket is destroyed unused. This runs on every
  /// new connection, including keep-alive replacements.
  void secureClient(HttpClient client, int port) {
    client.connectionFactory = (uri, proxyHost, proxyPort) async {
      if (uri.host != '127.0.0.1' || uri.scheme != 'http' || uri.port != port || proxyHost != null) {
        throw StateError(tr("not a direct local HTTP connection"));
      }
      final task = await connector(port);
      return ConnectionTask.fromSocket(
        task.socket.then((socket) async {
          try {
            await connectionGuard(socket, port);
            return socket;
          } on Object {
            socket.destroy();
            rethrow;
          }
        }),
        task.cancel,
      );
    };
  }

  final ListenerGuard guard;
  final HttpClient Function() clientFactory;
  final Map<HttpClient, void Function(Object)> _live = {};
  bool _closed = false;
  Future<List<int>> fetch(
    int port,
    String path, {
    Object? data,
    String? method,
    int maxBytes = 1024 * 1024,
    Duration timeout = const Duration(seconds: 5),
    CancelToken? cancel,
  }) async {
    if (_closed) throw StateError(tr("the app is closing"));
    if (!path.startsWith('/') || path.startsWith('//') || path.contains('#')) {
      throw ArgumentError(tr("not a local path"));
    }
    if (maxBytes < 0) throw ArgumentError(tr("not a byte limit"));
    cancel?.check();
    guard(port); // a first filter; the guard is the check on the connection (secureClient)
    final client = clientFactory()
      ..findProxy = ((_) => 'DIRECT')
      ..connectionTimeout = timeout;
    secureClient(client, port);
    final stopped = Completer<List<int>>();
    void stop(Object error) {
      if (!stopped.isCompleted) stopped.completeError(error);
      client.close(force: true);
    }

    _live[client] = stop;
    final timer = Timer(timeout, () => stop(TimeoutException(tr("127.0.0.1 did not answer"))));
    if (cancel != null) {
      unawaited(
        cancel.whenCancelled.then((_) {
          if (_live.containsKey(client)) stop(Cancelled());
        }),
      );
    }
    try {
      final work = () async {
        final request = await client.openUrl(
          method ?? (data == null ? 'GET' : 'POST'),
          Uri(
            scheme: 'http',
            host: '127.0.0.1',
            port: port,
            path: Uri.parse(path).path,
            query: Uri.parse(path).hasQuery ? Uri.parse(path).query : null,
          ),
        );
        request.followRedirects = false;
        if (data != null) {
          request.headers.contentType = ContentType.json;
          request.add(utf8.encode(jsonEncode(data)));
        }
        final response = await request.close();
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw HttpException(trf("HTTP {0}", [response.statusCode]));
        }
        if (response.contentLength > maxBytes) {
          throw HttpException(tr("answer too large"));
        }
        final bytes = BytesBuilder(copy: false);
        var size = 0;
        await for (final chunk in response) {
          size += chunk.length;
          if (size > maxBytes) throw HttpException(tr("answer too large"));
          bytes.add(chunk);
        }
        return bytes.takeBytes();
      }();
      return await Future.any([work, stopped.future]);
    } finally {
      timer.cancel();
      _live.remove(client);
      client.close(force: true);
    }
  }

  Future<dynamic> json(
    int port,
    String path, {
    Object? data,
    String? method,
    int maxBytes = 1024 * 1024,
    Duration timeout = const Duration(seconds: 5),
    CancelToken? cancel,
  }) async => jsonDecode(
    utf8.decode(
      await fetch(port, path, data: data, method: method, maxBytes: maxBytes, timeout: timeout, cancel: cancel),
      allowMalformed: true,
    ),
  );
  void dispose() {
    _closed = true;
    for (final stop in _live.values.toList()) {
      stop(StateError(tr("the app is closing")));
    }
  }
}
