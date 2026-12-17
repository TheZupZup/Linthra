import 'dart:async';

import 'package:linthra/core/services/song_origins.dart';

/// A [SongOrigins] whose signed-in origins a test sets by scheme, for
/// switching servers (#795).
class FakeSongOrigins implements SongOrigins {
  FakeSongOrigins({
    Map<SongScheme, String?>? signedIn,
    Map<SongScheme, String>? legacy,
  })  : signedIn = <SongScheme, String?>{...?signedIn},
        legacyOrigins = <SongScheme, String>{...?legacy};

  /// The origin signed in now, by scheme. Absent or null: signed out.
  final Map<SongScheme, String?> signedIn;

  /// What older references of each scheme were settled to.
  final Map<SongScheme, String> legacyOrigins;

  final StreamController<void> _changes = StreamController<void>.broadcast();

  /// Signs [scheme] in to [origin] (null: out), and says so.
  void signIn(SongScheme scheme, String? origin) {
    signedIn[scheme] = origin;
    _changes.add(null);
  }

  @override
  bool binds(SongScheme scheme) => true;

  @override
  String? current(SongScheme scheme) => signedIn[scheme];

  @override
  String? legacy(SongScheme scheme) => legacyOrigins[scheme];

  @override
  Stream<void> get changes => _changes.stream;

  Future<void> close() => _changes.close();
}
