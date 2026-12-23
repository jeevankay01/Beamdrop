import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'discovery.dart';
import 'transfer.dart';

void main() => runApp(MaterialApp(
      title: 'BeamDrop',
      theme: ThemeData(colorSchemeSeed: Colors.blue),
      darkTheme: ThemeData(colorSchemeSeed: Colors.blue, brightness: Brightness.dark),
      home: const Home(),
    ));

Future<Directory> saveDirectory() async {
  if (Platform.isAndroid) {
    try {
      final dir = Directory('/storage/emulated/0/Download/BeamDrop');
      await dir.create(recursive: true);
      final probe = File('${dir.path}/.probe-${randomId(6)}');
      await probe.writeAsString('');
      await probe.delete();
      return dir;
    } catch (_) {
      return (await getExternalStorageDirectory())!;
    }
  }
  final base = Platform.isIOS
      ? await getApplicationDocumentsDirectory()
      : (await getDownloadsDirectory())!;
  return Directory('${base.path}/BeamDrop').create(recursive: true);
}

String deviceName() {
  // Phones report "localhost", so fall back to the platform name and a short tag.
  final host = Platform.localHostname;
  if (host.isNotEmpty && host != 'localhost') return host.replaceAll('.local', '');
  final os = Platform.isAndroid ? 'Android' : 'iPhone';
  return '$os ${randomId(3).toUpperCase()}';
}

class Home extends StatefulWidget {
  const Home({super.key});

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  final name = deviceName();
  final discovery = Discovery(randomId(10));
  TransferServer? server;
  AppLifecycleListener? lifecycle;
  Directory? folder;
  String status = 'Starting…';
  double? progress;
  bool restarting = false;

  @override
  void initState() {
    super.initState();
    start();
    // iOS drops discovery while the app is in the background.
    if (Platform.isIOS) lifecycle = AppLifecycleListener(onResume: refresh);
  }

  @override
  void dispose() {
    lifecycle?.dispose();
    discovery.stop();
    server?.stop();
    super.dispose();
  }

  Future<void> start() async {
    try {
      folder = await saveDirectory();
      server = TransferServer(
        saveDir: folder!,
        onOffer: ask,
        onProgress: (file, p) => show('Receiving $file', p),
        onSaved: (file) => show('Saved ${file.path}'),
        onError: show,
      );
      await server!.start();
      await discovery.start(name, server!.port);
      show('Ready');
    } catch (e) {
      show('Could not start: $e');
    }
  }

  Future<void> refresh() async {
    if (restarting || server == null) return;
    restarting = true;
    try {
      await discovery.stop();
      await discovery.start(name, server!.port);
    } catch (e) {
      show('Discovery failed: $e');
    } finally {
      restarting = false;
    }
  }

  void show(String text, [double? p]) {
    if (mounted) {
      setState(() {
        status = text;
        progress = p;
      });
    }
  }

  Future<bool> ask(Offer offer) async {
    if (!mounted) return false;
    Timer? timer;
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        timer ??= Timer(const Duration(seconds: 60), () => Navigator.pop(context, false));
        return AlertDialog(
          title: Text('${offer.from} wants to send'),
          content: SingleChildScrollView(
            child: Text([
              for (final f in offer.files) '${f.name} (${(f.size / 1e6).toStringAsFixed(1)} MB)',
              if (offer.text != null) offer.text!,
            ].join('\n')),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Decline')),
            FilledButton(
              onPressed: () {
                if (offer.text != null) Clipboard.setData(ClipboardData(text: offer.text!));
                Navigator.pop(context, true);
              },
              child: Text(offer.text != null ? 'Accept and copy' : 'Accept'),
            ),
          ],
        );
      },
    );
    timer?.cancel();
    return accepted ?? false;
  }

  Future<void> deliver(Peer peer, {List<File> files = const [], String? text}) async {
    show('Waiting for ${peer.name} to accept…');
    try {
      await send(
        host: await peer.reachableHost(),
        port: peer.port,
        from: name,
        files: files,
        text: text,
        onProgress: (file, p) => show('Sending $file', p),
      );
      show('Sent to ${peer.name}');
    } catch (e) {
      show('Not sent: ${e is HttpException ? e.message : e}');
    }
  }

  Future<void> sendFiles(Peer peer) async {
    final picked = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (picked == null) return;
    await deliver(peer, files: [for (final path in picked.paths.nonNulls) File(path)]);
  }

  Future<void> sendText(Peer peer) async {
    var value = '';
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Text to ${peer.name}'),
        content: TextField(autofocus: true, maxLines: 4, onChanged: (v) => value = v),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, value), child: const Text('Send')),
        ],
      ),
    );
    if (text != null && text.isNotEmpty) await deliver(peer, text: text);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('BeamDrop'),
        actions: [IconButton(onPressed: refresh, icon: const Icon(Icons.refresh), tooltip: 'Search again')],
      ),
      body: SafeArea(
        child: Column(children: [
          ListTile(title: Text('You are $name'), subtitle: Text(status)),
          if (progress != null) LinearProgressIndicator(value: progress),
          const Divider(),
          Expanded(
            child: ListenableBuilder(
              listenable: discovery,
              builder: (context, _) => discovery.peers.isEmpty
                  ? const Center(child: Text('Open BeamDrop on another device\non the same network.', textAlign: TextAlign.center))
                  : ListView(children: [
                      for (final peer in discovery.peers)
                        ListTile(
                          leading: const Icon(Icons.devices),
                          title: Text(peer.name),
                          onTap: () => sendFiles(peer),
                          trailing: IconButton(
                            icon: const Icon(Icons.notes),
                            tooltip: 'Send text',
                            onPressed: () => sendText(peer),
                          ),
                        ),
                    ]),
            ),
          ),
        ]),
      ),
    );
  }
}
