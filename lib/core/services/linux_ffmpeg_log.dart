import 'package:media_kit/media_kit.dart';

/// Keeps ffmpeg, which libmpv plays through, from writing to stderr.
///
/// libmpv takes ffmpeg's log over with its first player and hands it back to
/// ffmpeg when that player goes, whatever other players there are. ffmpeg then
/// prints for itself, which a desktop session writes to the system journal, and
/// it names every piece of a stream it opens, with the account's credentials in
/// the address.
///
/// So the first player is this one: it plays nothing and stays until the app
/// closes. Call it before any other is created. libmpv creates them in order.
void keepFfmpegLog() => _keeper ??= Player(
      configuration: const PlayerConfiguration(title: 'Linthra'),
    );

Player? _keeper;
