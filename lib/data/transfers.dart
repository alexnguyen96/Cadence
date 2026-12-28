import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';

import 'downloads.dart' show fileName;
import 'files_base.dart';

class _Waiting {
  _Waiting(this.onProgress);
  final void Function(int got, int total)? onProgress;
  final done = Completer<void>();
}

/// Downloads done by the phone itself, so that they go on while the app sleeps
/// and even when the system has closed it.
class Transfers {
  Transfers._();
  static final instance = Transfers._();

  /// The app's first name, which downloads from before an update still carry.
  static const _group = 'canto';
  final _downloader = FileDownloader();
  final _waiting = <String, _Waiting>{};
  late final Future<void> _ready = _setUp();

  Future<void> _setUp() async {
    await _downloader.configure(
      // Android gives a task nine minutes, unless it shows a notification.
      androidConfig: (Config.runInForegroundIfFileLargerThan, 80),
      iOSConfig: [
        (Config.resourceTimeout, const Duration(hours: 24)),
        (Config.excludeFromCloudBackup, Config.always),
      ],
    );
    _downloader.registerCallbacks(
      group: _group,
      taskStatusCallback: _status,
      taskProgressCallback: _progress,
    );
    await _downloader.start(doTrackTasks: false);
  }

  void _progress(TaskProgressUpdate u) {
    if (u.progress < 0) return;
    final total = u.hasExpectedFileSize ? u.expectedFileSize : 0;
    _waiting[u.task.taskId]?.onProgress?.call(
      (u.progress * total).round(),
      total,
    );
  }

  void _status(TaskStatusUpdate u) {
    if (!u.status.isFinalState) return;
    _finish(u.task.taskId, switch (u.status) {
      TaskStatus.complete => null,
      TaskStatus.canceled => const Cancelled(),
      _ => HttpException(
        u.exception?.description ??
            'The server answered ${u.responseStatusCode}',
      ),
    });
  }

  void _finish(String id, Object? problem) {
    final w = _waiting.remove(id);
    if (w == null || w.done.isCompleted) return;
    problem == null ? w.done.complete() : w.done.completeError(problem);
  }

  /// Fetches a file, or goes on with a transfer that began before the app was
  /// closed.
  Future<int> fetch(
    String name,
    File file,
    Uri url,
    Map<String, String> headers, {
    void Function(int got, int total)? onProgress,
    Cancel? cancel,
  }) async {
    await _ready;
    final id = fileName(name), cut = name.lastIndexOf('/');
    final task = DownloadTask(
      taskId: id,
      url: '$url',
      headers: headers,
      baseDirectory: BaseDirectory.applicationSupport,
      directory: cut < 0 ? 'files' : 'files/${name.substring(0, cut)}',
      filename: name.substring(cut + 1),
      group: _group,
      updates: Updates.statusAndProgress,
      retries: 3,
      allowPause: true,
      notificationConfig: Platform.isAndroid
          ? TaskNotificationConfig(
              running: const TaskNotification('Downloading', '{progress}'),
              progressBar: true,
            )
          : null,
    );
    final waiting = _waiting[id] = _Waiting(onProgress);
    // It may fail before anyone listens.
    waiting.done.future.ignore();
    // An answer that came while the app was closed may never be told.
    Future<bool> isUnderWay() async => await _downloader.taskForId(id) != null;
    Timer? watch;
    try {
      if (await isUnderWay()) {
        watch = Timer.periodic(const Duration(seconds: 15), (_) async {
          if (await isUnderWay()) return;
          _finish(
            id,
            await file.exists() ? null : const HttpException('It was lost'),
          );
        });
      } else if (await file.exists()) {
        return await file.length();
      } else if (!await _downloader.enqueue(task)) {
        throw const HttpException('The system did not take the download');
      }
      unawaited(
        cancel?.asked.then((_) async {
          if (waiting.done.isCompleted) return;
          await _downloader.cancelTaskWithId(id);
          _finish(id, const Cancelled());
        }),
      );
      await waiting.done.future;
    } finally {
      watch?.cancel();
      _waiting.remove(id);
    }
    return file.length();
  }
}
