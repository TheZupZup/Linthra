import 'dart:ffi';

/// Keeps ffmpeg, which libmpv plays through, from writing to stderr.
///
/// libmpv takes ffmpeg's log over with its first player and hands it back to
/// ffmpeg when that player goes, whatever other players there are. ffmpeg then
/// prints for itself, which a desktop session writes to the system journal, and
/// it names every piece of a stream it opens, with the account's credentials in
/// the address. What libmpv passes on isn't affected by this.
///
/// [libraries] are the names libmpv is looked for under. False when ffmpeg
/// can't be reached through it (one linked in without its symbols).
bool silenceFfmpegLog({
  List<String> libraries = const <String>[
    'libmpv.so',
    'libmpv.so.2',
    'libmpv.so.1',
  ],
}) {
  for (final String name in libraries) {
    try {
      // libmpv's own dependencies are searched too.
      DynamicLibrary.open(name)
          .lookupFunction<Void Function(Int), void Function(int)>(
              'av_log_set_level')(_quiet);
      return true;
    } on ArgumentError {
      continue;
    }
  }
  return false;
}

/// ffmpeg's AV_LOG_QUIET.
const int _quiet = -8;
