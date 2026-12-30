import '../../core/repositories/kept_playlists_store.dart';

/// A non-persistent [KeptPlaylistsStore] for development and tests.
class InMemoryKeptPlaylistsStore implements KeptPlaylistsStore {
  InMemoryKeptPlaylistsStore([this.document]);

  String? document;

  @override
  Future<String?> load() async => document;

  @override
  Future<void> save(String document) async => this.document = document;
}
