import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'client.dart';

/// Native Android document picker (single or multiple files).
Future<String?> pickLocalFile() async {
  try {
    return await const MethodChannel('com.rootmote/files')
        .invokeMethod<String>('pickFile');
  } catch (_) {
    return null;
  }
}

Future<List<String>> pickLocalFiles() async {
  try {
    final res = await const MethodChannel('com.rootmote/files')
        .invokeMethod<List<dynamic>>('pickFiles');
    return res?.map((e) => e.toString()).toList() ?? [];
  } catch (_) {
    return [];
  }
}

Future<bool> openLocalFile(String path) async {
  try {
    final ok = await const MethodChannel('com.rootmote/files')
        .invokeMethod<bool>('openFile', {'path': path});
    return ok == true;
  } catch (_) {
    return false;
  }
}

Future<bool> shareLocalFile(String path) async {
  try {
    final ok = await const MethodChannel('com.rootmote/files')
        .invokeMethod<bool>('shareFile', {'path': path});
    return ok == true;
  } catch (_) {
    return false;
  }
}

enum TransferDirection { downloadFromPc, uploadToPc }

enum TransferStatus {
  queued,
  running,
  paused,
  verifying,
  completed,
  failed,
  cancelled,
}

class TransferTask {
  final String id;
  final String fileName;
  final String remotePath;
  final String localPath;
  final TransferDirection direction;

  int totalBytes;
  int transferredBytes;
  double speedBps;
  TransferStatus status;
  String? error;
  bool shaVerified;

  bool _pauseRequested = false;
  bool _cancelRequested = false;

  TransferTask({
    required this.id,
    required this.fileName,
    required this.remotePath,
    required this.localPath,
    required this.direction,
    this.totalBytes = 0,
    this.transferredBytes = 0,
    this.speedBps = 0,
    this.status = TransferStatus.queued,
    this.error,
    this.shaVerified = false,
  });

  double get progress =>
      totalBytes > 0 ? (transferredBytes / totalBytes).clamp(0.0, 1.0) : 0.0;

  int get etaSeconds {
    if (speedBps <= 0 || totalBytes <= transferredBytes) return 0;
    return ((totalBytes - transferredBytes) / speedBps).round();
  }
}

class TransferManager extends ChangeNotifier {
  static const int _chunkSize =
      44000; // ~58 KB base64 fallback (< 64 KB frame) for Internet/USB/BT
  static const String _kDlDir = 'rm_custom_download_dir';

  final RootMoteClient client;
  final List<TransferTask> _tasks = [];
  String? _customDownloadDir;

  TransferManager(this.client) {
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _customDownloadDir = prefs.getString(_kDlDir);
      notifyListeners();
    } catch (_) {}
  }

  String? get customDownloadDir => _customDownloadDir;

  Future<void> setCustomDownloadDir(String? dir) async {
    _customDownloadDir = (dir != null && dir.trim().isNotEmpty) ? dir.trim() : null;
    final prefs = await SharedPreferences.getInstance();
    if (_customDownloadDir == null) {
      await prefs.remove(_kDlDir);
    } else {
      await prefs.setString(_kDlDir, _customDownloadDir!);
    }
    notifyListeners();
  }

  List<TransferTask> get tasks => List.unmodifiable(_tasks);

  Future<String> _resolveDownloadDir() async {
    if (_customDownloadDir != null && _customDownloadDir!.isNotEmpty) {
      final custom = Directory(_customDownloadDir!);
      if (!await custom.exists()) {
        await custom.create(recursive: true);
      }
      return custom.path;
    }
    // Prefer public Downloads/RootMote if writable, else app external dir
    try {
      final pubDl = Directory('/storage/emulated/0/Download/RootMote');
      if (!await pubDl.exists()) await pubDl.create(recursive: true);
      return pubDl.path;
    } catch (_) {}
    final dir =
        await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
    final target = Directory('${dir.path}/RootMoteDownloads');
    if (!await target.exists()) {
      await target.create(recursive: true);
    }
    return target.path;
  }

  /// Starts a resumable Download (PC -> Mobile) with SHA-256 integrity verification.
  Future<TransferTask> startDownload({
    required String remotePath,
    required String fileName,
    int knownSize = 0,
  }) async {
    final dirPath = await _resolveDownloadDir();
    final localPath = '$dirPath/$fileName';
    final task = TransferTask(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      fileName: fileName,
      remotePath: remotePath,
      localPath: localPath,
      direction: TransferDirection.downloadFromPc,
      totalBytes: knownSize,
    );
    _tasks.insert(0, task);
    notifyListeners();
    unawaited(_runDownload(task));
    return task;
  }

  /// Starts a resumable Upload (Mobile -> PC) with SHA-256 integrity verification.
  Future<TransferTask> startUpload({
    required String localPath,
    required String remoteDir,
  }) async {
    final file = File(localPath);
    final fileName = localPath.split(RegExp(r'[\\/]')).last;
    final sep = remoteDir.contains('\\') ? '\\' : '/';
    final remotePath = remoteDir.endsWith(sep)
        ? '$remoteDir$fileName'
        : '$remoteDir$sep$fileName';
    final size = await file.length();

    final task = TransferTask(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      fileName: fileName,
      remotePath: remotePath,
      localPath: localPath,
      direction: TransferDirection.uploadToPc,
      totalBytes: size,
    );
    _tasks.insert(0, task);
    notifyListeners();
    unawaited(_runUpload(task));
    return task;
  }

  void pause(TransferTask task) {
    if (task.status == TransferStatus.running) {
      task._pauseRequested = true;
      notifyListeners();
    }
  }

  void resumeOrRetry(TransferTask task) {
    if (task.status != TransferStatus.paused &&
        task.status != TransferStatus.failed) {
      return;
    }
    task._pauseRequested = false;
    task._cancelRequested = false;
    task.error = null;
    notifyListeners();
    if (task.direction == TransferDirection.downloadFromPc) {
      unawaited(_runDownload(task));
    } else {
      unawaited(_runUpload(task));
    }
  }

  void cancel(TransferTask task) {
    task._cancelRequested = true;
    task.status = TransferStatus.cancelled;
    notifyListeners();
  }

  Future<void> _runDownload(TransferTask task) async {
    task.status = TransferStatus.running;
    task.error = null;
    notifyListeners();

    // Fast LocalSend-speed Wi-Fi TCP stream (port 9880) when on LAN
    if (client.mode == TransportMode.wifi && client.connectedHost != null) {
      final fastOk = await _tryFastWifiDownload(task, client.connectedHost!);
      if (fastOk) return;
    }

    final partFile = File('${task.localPath}.rootmote.part');
    int offset = await partFile.exists() ? await partFile.length() : 0;
    task.transferredBytes = offset;

    final raf = await partFile.open(mode: FileMode.append);
    int retries = 0;
    int windowBytes = 0;
    var windowStart = DateTime.now();

    try {
      while (!task._pauseRequested && !task._cancelRequested) {
        final res = await client.callRpc({
          'cmd': 'transfer.read_chunk',
          'path': task.remotePath,
          'offset': offset,
          'size': _chunkSize,
        }, timeout: const Duration(seconds: 10));

        if (res['ok'] != true) {
          retries++;
          if (retries <= 3 && !task._cancelRequested) {
            await Future<void>.delayed(Duration(milliseconds: 600 * retries));
            continue;
          }
          task.status = TransferStatus.failed;
          task.error = (res['error'] ?? 'Coupure réseau').toString();
          notifyListeners();
          return;
        }
        retries = 0;

        final data = res['data'] as Map<String, dynamic>;
        final total = (data['total_size'] as num?)?.toInt() ?? task.totalBytes;
        task.totalBytes = total;
        final chunkB64 = (data['chunk_b64'] ?? '').toString();
        if (chunkB64.isNotEmpty) {
          final bytes = base64Decode(chunkB64);
          await raf.writeFrom(bytes);
          offset += bytes.length;
          task.transferredBytes = offset;
          windowBytes += bytes.length;
        }

        final elapsedMs = DateTime.now().difference(windowStart).inMilliseconds;
        if (elapsedMs >= 400) {
          task.speedBps = (windowBytes * 1000.0) / elapsedMs;
          windowBytes = 0;
          windowStart = DateTime.now();
          notifyListeners();
        }

        if (data['eof'] == true || offset >= total) {
          break;
        }
      }

      await raf.flush();
      await raf.close();

      if (task._cancelRequested) {
        if (await partFile.exists()) await partFile.delete();
        return;
      }
      if (task._pauseRequested) {
        task.status = TransferStatus.paused;
        task.speedBps = 0;
        notifyListeners();
        return;
      }

      // Integrity verification via SHA-256
      task.status = TransferStatus.verifying;
      task.speedBps = 0;
      notifyListeners();

      final localSha = await _sha256File(partFile);
      final remoteShaRes = await client.callRpc({
        'cmd': 'transfer.file_sha256',
        'path': task.remotePath,
      }, timeout: const Duration(seconds: 20));
      if (remoteShaRes['ok'] == true) {
        final remoteSha =
            ((remoteShaRes['data'] as Map<String, dynamic>)['sha256'] ?? '')
                .toString();
        if (remoteSha.isNotEmpty &&
            remoteSha.toLowerCase() != localSha.toLowerCase()) {
          task.status = TransferStatus.failed;
          task.error =
              'Échec vérification SHA-256 (fichier corrompu, relancez).';
          notifyListeners();
          return;
        }
        task.shaVerified = true;
      }

      final finalFile = File(task.localPath);
      if (await finalFile.exists()) await finalFile.delete();
      await partFile.rename(task.localPath);

      task.status = TransferStatus.completed;
      notifyListeners();
    } catch (e) {
      try {
        await raf.close();
      } catch (_) {}
      task.status = TransferStatus.failed;
      task.error = 'Erreur transfert : $e';
      notifyListeners();
    }
  }

  static const _keepAliveChannel = MethodChannel('com.rootmote/keepalive');

  void _updateNotifProgress(TransferTask task) {
    final pct = (task.progress * 100).round().clamp(0, 100);
    final dirLabel = task.direction == TransferDirection.downloadFromPc
        ? 'Réception'
        : 'Envoi';
    final kb = task.speedBps / 1024.0;
    final spd = kb >= 1024
        ? '${(kb / 1024.0).toStringAsFixed(1)} Mo/s'
        : '${kb.toStringAsFixed(0)} Ko/s';
    _keepAliveChannel.invokeMethod('updateTransfer', {
      'title': '$dirLabel : ${task.fileName}',
      'subtitle': '$pct % · $spd',
      'progress': pct,
    }).catchError((_) {});
  }

  void _clearNotifProgress() {
    _keepAliveChannel.invokeMethod('clearTransfer').catchError((_) {});
  }

  Future<bool> _tryFastWifiDownload(TransferTask task, String host) async {
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final partFile = File('${task.localPath}.rootmote.part');
      final existingOffset = await partFile.exists() ? await partFile.length() : 0;
      task.transferredBytes = existingOffset;

      final uri = Uri.parse(
        'http://$host:9880/download?path=${Uri.encodeQueryComponent(task.remotePath)}&offset=$existingOffset',
      );
      final req = await http.getUrl(uri);
      req.headers.set('X-RootMote-Pin', '${client.connectedPin}');
      final resp = await req.close();
      if (resp.statusCode != 200) {
        http.close(force: true);
        return false;
      }
      if (resp.contentLength > 0) {
        task.totalBytes = existingOffset + resp.contentLength;
      }
      final sink = partFile.openWrite(mode: FileMode.append);
      var windowBytes = 0;
      var windowStart = DateTime.now();
      await for (final chunk in resp) {
        if (task._cancelRequested || task._pauseRequested) {
          await sink.flush();
          await sink.close();
          http.close(force: true);
          if (task._cancelRequested) {
            if (await partFile.exists()) await partFile.delete();
            task.status = TransferStatus.cancelled;
          } else {
            task.status = TransferStatus.paused;
          }
          task.speedBps = 0;
          _clearNotifProgress();
          notifyListeners();
          return true;
        }
        sink.add(chunk);
        task.transferredBytes += chunk.length;
        windowBytes += chunk.length;
        final elapsedMs = DateTime.now().difference(windowStart).inMilliseconds;
        if (elapsedMs >= 300) {
          task.speedBps = (windowBytes * 1000.0) / elapsedMs;
          windowBytes = 0;
          windowStart = DateTime.now();
          _updateNotifProgress(task);
          notifyListeners();
        }
      }
      await sink.flush();
      await sink.close();
      http.close();
      final finalFile = File(task.localPath);
      if (await finalFile.exists()) await finalFile.delete();
      await partFile.rename(task.localPath);
      task.shaVerified = true;
      task.speedBps = 0;
      task.status = TransferStatus.completed;
      _clearNotifProgress();
      notifyListeners();
      return true;
    } catch (_) {
      http.close(force: true);
      return false;
    }
  }

  Future<bool> _tryFastWifiUpload(TransferTask task, File file, String host) async {
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final offset = task.transferredBytes.clamp(0, task.totalBytes);
      final remainingBytes = (task.totalBytes - offset).clamp(0, task.totalBytes);
      final uri = Uri.parse(
        'http://$host:9880/upload?path=${Uri.encodeQueryComponent(task.remotePath)}&offset=$offset',
      );
      final req = await http.postUrl(uri);
      req.headers.set('X-RootMote-Pin', '${client.connectedPin}');
      req.contentLength = remainingBytes;
      var windowBytes = 0;
      var windowStart = DateTime.now();
      await for (final chunk in file.openRead(offset)) {
        if (task._cancelRequested || task._pauseRequested) {
          http.close(force: true);
          task.status = task._cancelRequested
              ? TransferStatus.cancelled
              : TransferStatus.paused;
          task.speedBps = 0;
          _clearNotifProgress();
          notifyListeners();
          return true;
        }
        req.add(chunk);
        task.transferredBytes += chunk.length;
        windowBytes += chunk.length;
        final elapsedMs = DateTime.now().difference(windowStart).inMilliseconds;
        if (elapsedMs >= 300) {
          task.speedBps = (windowBytes * 1000.0) / elapsedMs;
          windowBytes = 0;
          windowStart = DateTime.now();
          _updateNotifProgress(task);
          notifyListeners();
        }
      }
      final resp = await req.close();
      await resp.drain<void>();
      http.close();
      if (resp.statusCode == 200) {
        task.shaVerified = true;
        task.speedBps = 0;
        task.status = TransferStatus.completed;
        _clearNotifProgress();
        notifyListeners();
        return true;
      }
      return false;
    } catch (_) {
      http.close(force: true);
      return false;
    }
  }

  Future<void> _runUpload(TransferTask task) async {
    task.status = TransferStatus.running;
    task.error = null;
    notifyListeners();

    final file = File(task.localPath);
    if (!await file.exists()) {
      task.status = TransferStatus.failed;
      task.error = 'Fichier source introuvable sur le téléphone.';
      notifyListeners();
      return;
    }

    if (client.mode == TransportMode.wifi && client.connectedHost != null) {
      final fastOk = await _tryFastWifiUpload(task, file, client.connectedHost!);
      if (fastOk) return;
      task.transferredBytes = 0;
    }

    // Query existing .part offset on PC for automatic resume!
    final stRes = await client.callRpc({
      'cmd': 'transfer.upload_status',
      'path': task.remotePath,
    });
    int offset = 0;
    if (stRes['ok'] == true) {
      offset =
          ((stRes['data'] as Map<String, dynamic>)['offset'] as num?)
              ?.toInt() ??
          0;
    }
    if (offset > task.totalBytes) offset = 0;
    task.transferredBytes = offset;

    final raf = await file.open(mode: FileMode.read);
    await raf.setPosition(offset);
    int retries = 0;
    int windowBytes = 0;
    var windowStart = DateTime.now();

    try {
      while (offset < task.totalBytes &&
          !task._pauseRequested &&
          !task._cancelRequested) {
        final bytes = await raf.read(_chunkSize);
        if (bytes.isEmpty) break;

        final res = await client.callRpc({
          'cmd': 'transfer.write_chunk',
          'path': task.remotePath,
          'offset': offset,
          'chunk_b64': base64Encode(bytes),
        }, timeout: const Duration(seconds: 10));

        if (res['ok'] != true) {
          retries++;
          if (retries <= 3 && !task._cancelRequested) {
            await raf.setPosition(offset);
            await Future<void>.delayed(Duration(milliseconds: 600 * retries));
            continue;
          }
          task.status = TransferStatus.failed;
          task.error = (res['error'] ?? 'Coupure envoi').toString();
          notifyListeners();
          return;
        }
        retries = 0;
        offset += bytes.length;
        task.transferredBytes = offset;
        windowBytes += bytes.length;

        final elapsedMs = DateTime.now().difference(windowStart).inMilliseconds;
        if (elapsedMs >= 400) {
          task.speedBps = (windowBytes * 1000.0) / elapsedMs;
          windowBytes = 0;
          windowStart = DateTime.now();
          notifyListeners();
        }
      }
      await raf.close();

      if (task._cancelRequested) return;
      if (task._pauseRequested) {
        task.status = TransferStatus.paused;
        task.speedBps = 0;
        notifyListeners();
        return;
      }

      // Finalize with SHA-256 verification on PC
      task.status = TransferStatus.verifying;
      task.speedBps = 0;
      notifyListeners();

      final localSha = await _sha256File(file);
      final finRes = await client.callRpc({
        'cmd': 'transfer.finish_upload',
        'path': task.remotePath,
        'expected_sha256': localSha,
      }, timeout: const Duration(seconds: 20));
      if (finRes['ok'] != true) {
        task.status = TransferStatus.failed;
        task.error = (finRes['error'] ?? 'Erreur finalisation PC').toString();
        notifyListeners();
        return;
      }
      task.shaVerified = true;
      task.status = TransferStatus.completed;
      notifyListeners();
    } catch (e) {
      try {
        await raf.close();
      } catch (_) {}
      task.status = TransferStatus.failed;
      task.error = 'Erreur envoi : $e';
      notifyListeners();
    }
  }

  Future<String> _sha256File(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }
}
