import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/webdav_session.dart';
import 'package:linthra/core/sources/webdav/webdav_artwork.dart';

import 'fake_webdav_client.dart';

const WebDavSession _session = WebDavSession(
  address: 'https://nas.example.com/dav',
  username: 'alice',
  password: 'hunter2',
);

void main() {
  late FakeWebDavClient client;

  setUp(() => client = FakeWebDavClient(FakeWebDavServer(), _session));

  test('a cover is asked for by its path, and keeps its version', () {
    final Uri reference =
        Uri.parse('webdav-cover:A%20B/cover%20%231%3F.jpg#12ab34cd');

    expect(
      '${WebDavArtwork.resolve(reference, client)}',
      'http://127.0.0.1:4001/token/A%20B/cover%20%231%3F.jpg#12ab34cd',
    );
  });

  test('the cover of another source is left alone', () {
    for (final String other in <String>[
      'subsonic-cover:al-1',
      'https://jf.example/Items/1/Images/Primary',
      'webdav:A/song.flac',
    ]) {
      expect(WebDavArtwork.resolve(Uri.parse(other), client), isNull);
    }
  });

  test('there is no cover once the server was left', () {
    client.close();
    expect(
      WebDavArtwork.resolve(Uri.parse('webdav-cover:a.jpg#1'), client),
      isNull,
    );
  });
}
