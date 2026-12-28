import 'dart:async';

import 'package:http/http.dart' as http;

/// What the two servers' HTTP clients share when they look at a stream before
/// the player opens it.

/// How much a timed read asks for, and for how long it reads once it has begun.
const int _timedBytes = 256 * 1024;
const Duration _timedFor = Duration(seconds: 2);

/// The range a timed read asks for.
const String timedReadRange = 'bytes=0-${_timedBytes - 1}';

/// Reads on in a timed [response], then lets go of it. [onProgress] hears how
/// many bytes had come in how long after [watch] was started, which is when
/// the request went out.
Future<void> timeStreamRead(
  http.StreamedResponse response,
  Stopwatch watch,
  void Function(int atMs, int bytes) onProgress,
) async {
  int bytes = 0;
  final Completer<void> done = Completer<void>();
  void finish() {
    if (!done.isCompleted) done.complete();
  }

  final StreamSubscription<List<int>> body = response.stream.listen(
    (List<int> chunk) {
      if (done.isCompleted) return;
      bytes += chunk.length;
      onProgress(watch.elapsedMilliseconds, bytes);
      if (bytes >= _timedBytes) finish();
    },
    // What came in before a drop was timed all the same.
    onError: (Object _) => finish(),
    onDone: finish,
  );
  final Timer enough = Timer(_timedFor, finish);
  await done.future;
  enough.cancel();
  try {
    await body.cancel();
  } on Exception {
    // Already closed or failed.
  }
}

/// How large the whole stream behind [response] is, when the server can send
/// any part of it. Null for one it is still converting.
int? wholeStreamBytes(http.BaseResponse response) {
  if (response.statusCode == 206) {
    // `bytes 0-1/26239747`
    final String? range = response.headers['content-range'];
    return range == null ? null : int.tryParse(range.split('/').last);
  }
  // `none` is what a server says of a stream it is still converting, some with
  // a guess for its length.
  final bool any = response.headers['accept-ranges']?.trim() == 'bytes';
  return any ? int.tryParse(response.headers['content-length'] ?? '') : null;
}
