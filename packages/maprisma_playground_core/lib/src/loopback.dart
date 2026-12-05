import 'i18n.dart';
import 'dart:io';
import 'dart:typed_data';

int currentUid({String proc = '/proc'}) {
  final text = File('$proc/self/status').readAsStringSync();
  return int.parse(RegExp(r'^Uid:\s+(\d+)', multiLine: true).firstMatch(text)![1]!);
}

List<int> loopbackListeners(int port, {String procNet = '/proc/net'}) {
  if (port < 1 || port > 65535) throw ArgumentError(tr("not a port"));
  final owners = <int>[];
  for (final name in ['tcp', 'tcp6']) {
    String text;
    try {
      text = File('$procNet/$name').readAsStringSync();
    } on FileSystemException {
      continue;
    }
    for (final line in text.split('\n').skip(1)) {
      final fields = line.trim().split(RegExp(r'\s+'));
      if (fields.length < 8 || fields[3] != '0A') continue;
      final parts = fields[1].split(':');
      if (parts.length != 2 || int.tryParse(parts[1], radix: 16) != port) {
        continue;
      }
      final address = parts[0];
      final reachable = name == 'tcp'
          ? address == '00000000' || address.endsWith('7F')
          : address == '00000000000000000000000000000000' ||
                address == '00000000000000000000000001000000' ||
                (address.startsWith('0000000000000000FFFF0000') && address.endsWith('7F'));
      final uid = int.tryParse(fields[7]);
      if (reachable && uid != null) owners.add(uid);
    }
  }
  return owners;
}

/// A first filter before connecting ("not running", another account's listener): nothing is
/// sent on this answer. The guard before the first byte is [checkLoopbackPeer] on the connected
/// socket (the listener can change between this look-up and a connection).
void requireOwnListener(int port, {String procNet = '/proc/net', int? uid}) {
  final owners = loopbackListeners(port, procNet: procNet);
  if (owners.isEmpty) throw StateError(tr("not running"));
  final me = uid ?? currentUid();
  if (owners.any((owner) => owner != me)) {
    throw StateError(trf("port {0} belongs to another user account", [port]));
  }
}

int localClients(int port, {String procNet = '/proc/net'}) {
  var count = 0;
  for (final name in ['tcp', 'tcp6']) {
    try {
      for (final line in File('$procNet/$name').readAsLinesSync().skip(1)) {
        final f = line.trim().split(RegExp(r'\s+'));
        if (f.length > 3 && f[3] == '01' && int.tryParse(f[2].split(':').last, radix: 16) == port) {
          count++;
        }
      }
    } on FileSystemException {
      /* missing table */
    }
  }
  return count;
}

// --- the socket that accepted one connection -------------------------------------------

/// States of the server side of one loopback connection in `/proc/net/tcp(6)` that carry the
/// owner of the listener that took it: `01` ESTABLISHED (the kernel copies the listener's
/// owner into the socket it accepts) and `03` SYN_RECV (printed with the listener's owner).
/// LISTEN (`0A`) and TIME_WAIT (`06`, printed with uid 0) never count.
const Set<String> _acceptedStates = {'01', '03'};

/// Polls for the kernel to list the accepted side (it is listed at once): 25 × 20 ms.
const int loopbackPeerTries = 25;

/// Raw bytes of an address as `/proc/net/tcp(6)` prints it (hex, 32-bit words in host byte
/// order); an IPv4-mapped IPv6 address (a dual-stack listener) as its IPv4 bytes. Null when it
/// is not procfs' fixed width.
List<int>? _procAddressBytes(String hex) {
  if (hex.length != 8 && hex.length != 32) return null;
  final raw = <int>[];
  for (var i = 0; i < hex.length; i += 2) {
    final b = int.tryParse(hex.substring(i, i + 2), radix: 16);
    if (b == null) return null;
    raw.add(b);
  }
  final bytes = <int>[];
  for (var i = 0; i < raw.length; i += 4) {
    final word = raw.sublist(i, i + 4);
    bytes.addAll(Endian.host == Endian.little ? word.reversed : word);
  }
  return _v4(bytes);
}

/// An IPv4-mapped IPv6 address as its 4 IPv4 bytes; anything else unchanged.
List<int> _v4(List<int> bytes) =>
    bytes.length == 16 && bytes.take(10).every((b) => b == 0) && bytes[10] == 0xff && bytes[11] == 0xff
    ? bytes.sublist(12)
    : bytes;

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

final List<int> _host = InternetAddress.loopbackIPv4.rawAddress;

/// The owners (uids) of the sockets that accepted the loopback connection from
/// [peerAddress]:[peerPort] (our socket's own address and port) to `127.0.0.1:`[port]: the
/// server side of exactly that connection (its local end `127.0.0.1:`[port], its remote end our
/// address and port), so the owner of whichever listener took it, not of a listener seen
/// earlier. `[]`: not listed (yet); `null`: cannot be told (`/proc/net/tcp` unreadable or not in
/// procfs' format).
List<int>? acceptingOwners(int port, InternetAddress peerAddress, int peerPort, {String procNet = '/proc/net'}) {
  final want = _v4(peerAddress.rawAddress.toList());
  final owners = <int>[];
  for (final name in const ['tcp', 'tcp6']) {
    final String text;
    try {
      text = File('$procNet/$name').readAsStringSync();
    } on FileSystemException {
      if (name == 'tcp') return null; // tcp6 is missing without IPv6
      continue;
    }
    for (final line in text.split('\n').skip(1)) {
      final f = line.trim().split(RegExp(r'\s+'));
      if (f.length < 8 || !_acceptedStates.contains(f[3])) continue;
      final local = f[1].lastIndexOf(':'), remote = f[2].lastIndexOf(':');
      if (local < 0 || remote < 0) return null;
      if (int.tryParse(f[1].substring(local + 1), radix: 16) != port ||
          int.tryParse(f[2].substring(remote + 1), radix: 16) != peerPort) {
        continue;
      }
      final localIp = _procAddressBytes(f[1].substring(0, local));
      final remoteIp = _procAddressBytes(f[2].substring(0, remote));
      if (localIp == null || remoteIp == null) return null;
      if (!_same(localIp, _host) || !_same(remoteIp, want)) continue;
      final uid = int.tryParse(f[7]);
      if (uid == null || uid < 0) return null;
      owners.add(uid);
    }
  }
  return owners;
}

/// On a connected [socket] to `127.0.0.1:`[port], before any byte is sent: the socket that
/// accepted this very connection ([acceptingOwners]) is found and every one found belongs to
/// this user (Playground's rule: own uid only). Throws [StateError] otherwise, also when it
/// cannot be told (fails closed: tables unreadable, not listed after [tries] looks [pause]
/// apart, uid unknown, a socket not connected to `127.0.0.1:`[port], or one connected to
/// itself). Binds the check to the listener that answers, not to one that listened on the port
/// before (a replacement listener is checked itself).
Future<void> checkLoopbackPeer(
  Socket socket,
  int port, {
  String procNet = '/proc/net',
  int? uid,
  int tries = loopbackPeerTries,
  Duration pause = const Duration(milliseconds: 20),
}) async {
  final cannotTell = StateError(tr("cannot verify local connection owner"));
  final InternetAddress ours;
  final int ourPort;
  try {
    if (socket.remotePort != port || !_same(_v4(socket.remoteAddress.rawAddress), _host)) throw cannotTell;
    ours = socket.address;
    ourPort = socket.port;
  } on SocketException {
    throw cannotTell;
  }
  // A socket connected to itself (nothing listens, its ephemeral port == [port]) has no peer.
  if (ourPort == port && _same(_v4(ours.rawAddress), _host)) throw cannotTell;
  final int me;
  try {
    me = uid ?? currentUid();
  } on Object {
    throw cannotTell;
  }
  List<int>? owners = const [];
  for (var i = 0; i < tries; i++) {
    owners = acceptingOwners(port, ours, ourPort, procNet: procNet);
    if (owners == null || owners.isNotEmpty) break;
    if (i + 1 < tries) await Future<void>.delayed(pause);
  }
  if (owners == null || owners.isEmpty) throw cannotTell;
  if (owners.any((owner) => owner != me)) throw StateError(tr("connection belongs to another user account"));
}
