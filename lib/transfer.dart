// Transfer protocol, plain dart:io so it can be tested without a device.
//
//   POST /offer            {from, files:[{name,size}], text?}  -> {token} once accepted
//   PUT  /file?token=&i=   raw bytes of file i
import 'dart:convert';
import 'dart:io';
import 'dart:math';

class FileInfo {
  FileInfo(this.name, this.size);
  final String name;
  final int size;
}

class Offer {
  Offer(this.from, this.files, this.text);
  final String from;
  final List<FileInfo> files;
  final String? text;
}

class _Session {
  _Session(this.address, this.files);
  final String address;
  final List<FileInfo> files;
  final Set<int> claimed = {};
}

String randomId([int length = 24]) {
  const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
  final r = Random.secure();
  return List.generate(length, (_) => chars[r.nextInt(chars.length)]).join();
}

/// Strips anything that could escape the save folder or upset a file system.
String safeName(String name) {
  var n = name.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_').trim();
  n = n.replaceAll(RegExp(r'[. ]+$'), '');
  if (n.length > 120) n = n.substring(n.length - 120);
  if (RegExp(r'^(con|prn|aux|nul|com\d|lpt\d)(\.|$)', caseSensitive: false).hasMatch(n)) {
    n = '_$n';
  }
  return n.isEmpty || n.startsWith('.') ? 'file$n' : n;
}

File uniqueFile(Directory dir, String name) {
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final ext = dot > 0 ? name.substring(dot) : '';
  var file = File('${dir.path}/$name');
  for (var i = 1; file.existsSync(); i++) {
    file = File('${dir.path}/$stem ($i)$ext');
  }
  return file;
}

class TransferServer {
  TransferServer({required this.saveDir, required this.onOffer, this.onProgress, this.onSaved, this.onError});

  final Directory saveDir;
  final Future<bool> Function(Offer) onOffer;
  final void Function(String name, double fraction)? onProgress;
  final void Function(File file)? onSaved;
  final void Function(String message)? onError;

  HttpServer? _server;
  final Map<String, _Session> _sessions = {};
  bool _asking = false;

  int get port => _server!.port;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    _server!.listen(_handle);
  }

  Future<void> stop() async => _server?.close(force: true);

  Future<void> _handle(HttpRequest req) async {
    try {
      if (req.method == 'POST' && req.uri.path == '/offer') {
        await _offer(req);
      } else if (req.method == 'PUT' && req.uri.path == '/file') {
        await _receive(req);
      } else {
        await _reply(req, HttpStatus.notFound);
      }
    } catch (e) {
      onError?.call('Transfer failed: $e');
      try {
        await _reply(req, HttpStatus.badRequest);
      } catch (_) {}
    }
  }

  Future<void> _reply(HttpRequest req, int status, [Object? body]) async {
    req.response.statusCode = status;
    if (body != null) req.response.write(jsonEncode(body));
    await req.response.close();
  }

  Future<void> _offer(HttpRequest req) async {
    if (req.contentLength < 0 || req.contentLength > 1000000) {
      return _reply(req, HttpStatus.requestEntityTooLarge);
    }
    final data = jsonDecode(await utf8.decodeStream(req)) as Map<String, dynamic>;
    final files = [
      for (final f in data['files'] as List) FileInfo(safeName(f['name'] as String), f['size'] as int)
    ];
    if (_asking) return _reply(req, HttpStatus.conflict);
    _asking = true;
    bool accepted;
    try {
      accepted = await onOffer(Offer(data['from'] as String, files, data['text'] as String?));
    } finally {
      _asking = false;
    }
    if (!accepted) return _reply(req, HttpStatus.forbidden);
    final token = randomId();
    if (files.isNotEmpty) {
      _sessions[token] = _Session(req.connectionInfo!.remoteAddress.address, files);
    }
    await _reply(req, HttpStatus.ok, {'token': token});
  }

  Future<void> _receive(HttpRequest req) async {
    final token = req.uri.queryParameters['token'];
    final session = _sessions[token];
    final i = int.tryParse(req.uri.queryParameters['i'] ?? '') ?? -1;
    if (session == null ||
        session.address != req.connectionInfo!.remoteAddress.address ||
        i < 0 ||
        i >= session.files.length ||
        req.contentLength != session.files[i].size ||
        !session.claimed.add(i)) {
      return _reply(req, HttpStatus.forbidden);
    }
    final info = session.files[i];
    final part = File('${saveDir.path}/.${randomId(8)}.part');
    var received = 0;
    try {
      final sink = part.openWrite();
      try {
        await sink.addStream(req.map((chunk) {
          received += chunk.length;
          onProgress?.call(info.name, info.size == 0 ? 1 : received / info.size);
          return chunk;
        }));
      } finally {
        await sink.close();
      }
      if (received != info.size) throw const HttpException('connection closed early');
      final saved = await part.rename(uniqueFile(saveDir, info.name).path);
      onSaved?.call(saved);
    } finally {
      if (await part.exists()) await part.delete();
      if (session.claimed.length == session.files.length) _sessions.remove(token);
    }
    await _reply(req, HttpStatus.ok);
  }
}

/// Offers [files] (and/or [text]) to a receiver and uploads them if accepted.
Future<void> send({
  required String host,
  required int port,
  required String from,
  List<File> files = const [],
  String? text,
  void Function(String name, double fraction)? onProgress,
}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..findProxy = (_) => 'DIRECT';
  try {
    final names = [for (final f in files) f.uri.pathSegments.last];
    final sizes = [for (final f in files) await f.length()];
    final offer = await client.post(host, port, '/offer');
    final body = utf8.encode(jsonEncode({
      'from': from,
      'files': [
        for (var i = 0; i < files.length; i++) {'name': names[i], 'size': sizes[i]}
      ],
      if (text != null) 'text': text,
    }));
    offer.contentLength = body.length;
    offer.add(body);
    final answer = await offer.close();
    final reply = await utf8.decodeStream(answer);
    if (answer.statusCode == HttpStatus.forbidden) throw const HttpException('Declined');
    if (answer.statusCode == HttpStatus.conflict) throw const HttpException('Receiver is busy');
    if (answer.statusCode != HttpStatus.ok) throw HttpException('Error ${answer.statusCode}');
    final token = (jsonDecode(reply) as Map)['token'] as String;

    for (var i = 0; i < files.length; i++) {
      final req = await client.open('PUT', host, port, '/file?token=$token&i=$i');
      req.contentLength = sizes[i];
      var sent = 0;
      await req.addStream(files[i].openRead().map((chunk) {
        sent += chunk.length;
        onProgress?.call(names[i], sent / sizes[i]);
        return chunk;
      }));
      final res = await req.close();
      await res.drain<void>();
      if (res.statusCode != HttpStatus.ok) throw HttpException('Failed to send ${names[i]}');
    }
  } finally {
    client.close(force: true);
  }
}
