import '../models/album.dart';
import '../models/artist.dart';
import '../models/playback_failure.dart';
import '../models/track.dart';

/// What the media session needs from the rest of the app when Linthra runs in
/// the car itself (Android Automotive OS).
///
/// On a phone, Android Auto shows the library while the phone's own screens
/// sign in, report errors and refresh what the servers hold. In a car those
/// screens are mostly out of reach, so the session says those things itself.
/// Without one, the session behaves as it always has for Android Auto.
abstract interface class CarSession {
  CarLabels get labels;

  /// Whether there is nothing to browse until the listener signs in to a
  /// server. Waits for the saved accounts to be read.
  Future<bool> needsSignIn();

  /// Fires when what the car lists may have changed: the library, playlists,
  /// favorites, downloads or accounts. Several changes at once come as one.
  Stream<void> get changes;

  /// The car asked for the top of the library, which it does each time
  /// Linthra is opened.
  void onOpened();

  /// What [query] finds in [tracks], for the car's search box.
  CarSearchResults search(List<Track> tracks, String query);
}

/// The words only the car needs, in the app's language.
class CarLabels {
  const CarLabels({
    required this.library,
    required this.signIn,
    required this.nothingFound,
    required this.playbackFailure,
  });

  /// The tab that holds songs, albums and artists.
  final String library;

  /// What the car shows in place of the library when no server is set up.
  final String signIn;

  /// Said when a spoken request matches nothing.
  final String Function(String query) nothingFound;

  final String Function(PlaybackFailure failure) playbackFailure;
}

typedef CarSearchResults = ({
  List<Artist> artists,
  List<Album> albums,
  List<Track> songs,
});

/// The parts of a spoken request an assistant sends along with the words.
class SpokenRequest {
  const SpokenRequest({
    required this.query,
    this.title = '',
    this.artist = '',
    this.album = '',
    this.playlist = '',
  });

  /// From the `playFromSearch` extras (Android's `MediaStore` keys).
  factory SpokenRequest.from(String query, Map<String, dynamic>? extras) {
    String read(String key) {
      final Object? value = extras?['android.intent.extra.$key'];
      return value is String ? value : '';
    }

    return SpokenRequest(
      query: query,
      title: read('title'),
      artist: read('artist'),
      album: read('album'),
      playlist: read('playlist'),
    );
  }

  final String query;
  final String title;
  final String artist;
  final String album;
  final String playlist;

  /// "Play some music": no words at all.
  bool get isAnything => <String>[query, title, artist, album, playlist]
      .every((String part) => part.trim().isEmpty);
}
