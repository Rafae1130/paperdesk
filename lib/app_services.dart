import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import 'ai/chats.dart';
import 'ai/claude.dart';
import 'ai/gpt.dart';
import 'ai/gpt_access.dart';
import 'ai/voice/voice.dart';
import 'core/drive_pdf.dart';
import 'core/pdf_shelf.dart';
import 'core/problem_log.dart';
import 'core/remote.dart';
import 'core/store.dart';
import 'core/sync_engine.dart';
import 'drive/drive_remote.dart';
import 'drive/google_auth.dart';
import 'drive/web_auth.dart';
import 'platform/platform.dart';
import 'live/live_papers.dart';
import 'live/wire.dart';
import 'pdf_schedule.dart';
import 'sync_schedule.dart';

/// Command-line options, for testing and for opening a PDF from a file manager.
class Options {
  Options(List<String> args) {
    for (final a in args) {
      if (a.startsWith('--data-dir=')) {
        dataDir = a.substring('--data-dir='.length);
      } else if (a.startsWith('--drive-server=')) {
        driveServer = Uri.parse(a.substring('--drive-server='.length));
      } else if (a.startsWith('--openai-server=')) {
        openaiServer = Uri.parse(a.substring('--openai-server='.length));
      } else if (a.startsWith('--claude=')) {
        claude = a.substring('--claude='.length).split('|');
      } else if (a.startsWith('--sound=')) {
        sound = a.substring('--sound='.length);
      } else if (a.startsWith('--pdf-idle=')) {
        pdfIdle = Duration(seconds: int.parse(a.substring('--pdf-idle='.length)));
      } else if (!a.startsWith('--')) {
        files.add(a);
      }
    }
  }

  String? dataDir;

  /// A stand-in for Google Drive (tool/fake_drive.dart); needs no sign-in.
  Uri? driveServer;

  /// A stand-in for OpenAI (tool/fake_openai.mjs), and what to start in place of the Claude Code program, its parts divided by "|".
  Uri? openaiServer;
  List<String>? claude;

  /// A recorded question (WAV, 16000 values a second) in place of the microphone; what is read aloud then makes no sound.
  String? sound;

  /// How long a paper is left alone before its PDF in Drive gets the new marks.
  Duration pdfIdle = const Duration(minutes: 1);
  final files = <String>[];
}

class AppServices {
  AppServices._(this.store, this._root, this.pdfDir, this._driveServer, this._pdfIdle);

  final Duration _pdfIdle;

  final Uri? _driveServer;

  /// The chats with an AI about the papers.
  late final AiChats chats;

  AiChats _makeChats(Options o) {
    final net = http.Client(), test = o.openaiServer;
    return AiChats(store, [
      Gpt(
        kIsWeb
            ? GptWebAccess(store, net, Uri.base, auth: test)
            : GptDeskAccess(store, net, File(path.join(_root, 'chatgpt_signin.json')), auth: test, api: test),
      ),
      kIsWeb ? const NoClaude() : ClaudeCode(path.join(_root, 'claude_empty'), program: o.claude),
    ], device: () => makeVoice(_root, sound: o.sound));
  }

  late TokenSource _token;

  /// Starts syncing; after signing in again, carries on with the new [token].
  void _syncWith(TokenSource token) {
    _token = token;
    final remote = DriveRemote(
      http.Client(),
      ({renew = false}) => _token(renew: renew),
      base: _driveServer,
      inChunks: !kIsWeb,
    );
    final engine = _engine ??= SyncEngine(store, remote, onProblem: (m) => sync.problem = m)..onLive = live.heard;
    pdfs.begin(DrivePdfs(store, remote, engine, pdfDir, isOpen: pdfs.isOpen, opens: _opens));
    sync.begin(engine);
    live.begin(remote);
  }

  static Future<AppServices> start(Options o) async {
    final (:db, :root) = await openLibrary(o.dataDir);
    final app = AppServices._(Store(db), root, path.join(root, 'pdfs'), o.driveServer, o.pdfIdle);
    app._tidy().ignore();
    app.chats = app._makeChats(o);
    app.sync.awaited = () => app.live.awaited;
    if (kIsWeb) {
      if (app.store.kv(_webSignedIn) != null) app._syncWith(app._web.accessToken);
    } else if (o.driveServer != null) {
      app._syncWith(({renew = false}) async => 'test');
    } else if (app._clientFile.existsSync()) {
      final auth = app._auth(GoogleClient.fromJson(await app._clientFile.readAsString()));
      if (auth.signedIn) app._syncWith(auth.accessToken);
    }
    if (!app.connected) app.store.clearTrash(connected: false);
    return app;
  }

  // Google Drive

  File get _clientFile => File(path.join(_root, 'google_client.json'));
  bool get hasClient => _clientFile.existsSync();
  GoogleAuth _auth(GoogleClient client) =>
      GoogleAuth(client, http.Client(), File(path.join(_root, 'google_signin.json')));

  /// Signs in through the browser and starts syncing. [clientJson] is only needed the first time.
  Future<void> connect(Future<void> Function(Uri uri) openBrowser, {String? clientJson}) async {
    final json = clientJson ?? await _clientFile.readAsString();
    final auth = _auth(GoogleClient.fromJson(json));
    await auth.signIn(openBrowser);
    await _clientFile.writeAsString(json, flush: true);
    _syncWith(auth.accessToken);
  }

  // The same in a browser

  static const _webSignedIn = 'web_signed_in';
  late final _web = WebAuth(http.Client(), Uri.base);

  /// The code for the user to enter at Google; then call [webConnect].
  Future<SignInCode> webCode() => _web.begin();

  /// Waits until the code has been entered, then starts syncing. False if [cancelled].
  Future<bool> webConnect(SignInCode code, bool Function() cancelled) async {
    if (!await _web.finish(code, cancelled)) return false;
    store.setKv(_webSignedIn, '1');
    _syncWith(_web.accessToken);
    return true;
  }

  final Store store;
  final String _root, pdfDir;
  SyncEngine? _engine;

  /// With Google Drive, also while there is no connection.
  bool get connected => _engine != null;
  late final sync = SyncSchedule(store);

  /// Puts the marks into the PDFs in Drive.
  late final pdfs = PdfSchedule(store, sync, idle: _pdfIdle);

  /// Takes marks straight to the user's other devices on the same network.
  late final live = LivePapers(store, wire: RtcWire.new, name: deviceName(), hurry: sync.hurry);

  late final _shelf = PdfShelf(store, pdfDir);

  /// Copies a PDF into the library and returns the paper's ID. A PDF already there is not added twice.
  Future<String> import(XFile source) async {
    final head = await source.openRead(0, 1024).expand((b) => b).toList();
    if (!String.fromCharCodes(head).contains('%PDF-')) {
      throw FormatException('"${source.name}" is not a PDF');
    }
    return _shelf.add(source, look: sync.look);
  }

  /// How long a paper that is here waits for a newer PDF from Drive before a single byte of it has come. Not long if the last try to
  /// reach Drive failed, but the connection may be back.
  Duration get _patience => Duration(seconds: sync.state.value == SyncState.offline ? 1 : 4);

  /// The path of a paper's PDF on this device, downloading it first if needed; also if Drive has another one by now. If that one cannot
  /// be had, the one from before is still there, and [why] says so.
  Future<({String file, String? why})> open(String docId, {Progress? onProgress}) async {
    final here = await _shelf.find(docId), d = store.doc(docId)!;
    if (here != null && !d.outdated) return (file: here, why: null);
    ({String file, String? why}) old(String reason) => (
      file: here!,
      why: 'The PDF of this paper was changed in Drive, but the new one $reason. This is the one from before.',
    );
    if (_engine == null || !d.uploaded) {
      if (here != null) return old('needs you to sign in');
      throw const RemoteUnavailable('This PDF is not on this device');
    }
    if (here != null && d.refusedMd5 == d.driveMd5) return old('cannot be opened');
    final stuck = Completer<String>();
    // The download itself goes on, for the next time.
    final patience = here == null
        ? null
        : Timer(_patience, () => stuck.completeError(const RemoteUnavailable('Too slow')));
    final fetched = _engine!.fetchPdf(
      docId,
      pdfDir,
      opens: _opens,
      onProgress: (done, total) {
        patience?.cancel();
        onProgress?.call(done, total > 0 ? total : d.size ?? 0);
      },
    );
    try {
      return (file: await Future.any([fetched, stuck.future]), why: null);
    } catch (e) {
      if (here == null) rethrow;
      return old(
        store.doc(docId)!.refusedMd5 == store.doc(docId)!.driveMd5 ? 'cannot be opened' : 'could not be fetched',
      );
    } finally {
      patience?.cancel();
    }
  }

  static Future<void> _opens(String file) async {
    // A browser cannot open a file by name.
    final pdf = kIsWeb
        ? await PdfDocument.openData(await readFile(file), sourceName: file)
        : await PdfDocument.openFile(file);
    final pages = pdf.pages.length;
    await pdf.dispose();
    if (pages == 0) throw const FormatException('No pages');
  }

  Future<void> _tidy() async {
    store.folders.settle();
    for (final f in store.oldFiles) {
      if (await fileExists(f)) await deleteFile(f);
    }
    store.forgetOldFiles();
  }

  void dispose() {
    problems.end();
    chats.dispose();
    live.dispose();
    pdfs.close();
    sync.close();
    store.close();
  }
}
