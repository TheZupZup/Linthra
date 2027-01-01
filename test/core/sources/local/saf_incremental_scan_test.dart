import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/local_file_stamp.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/sources/local/local_audio_metadata.dart';
import 'package:linthra/core/sources/local/local_music_source.dart';
import 'package:linthra/core/sources/local/method_channel_saf_document_lister.dart';
import 'package:linthra/core/sources/local/saf_document_lister.dart';

import 'fake_saf_document_lister.dart';

// A rescan of a folder picked on Android, whose songs are only opened again
// when their file changed.

void main() {
  const String tree = 'content://x/tree/music';
  const LocalFileStamp old = LocalFileStamp(sizeBytes: 10, modifiedAtMs: 100);
  const LocalFileStamp edited =
      LocalFileStamp(sizeBytes: 10, modifiedAtMs: 200);

  SafAudioDocument song(
    String name, {
    String? title,
    LocalFileStamp? stamp = old,
    bool failed = false,
    String? cover,
  }) =>
      SafAudioDocument(
        uri: '$tree/document/$name',
        name: '$name.mp3',
        relativePath: '$name.mp3',
        mimeType: 'audio/mpeg',
        stamp: stamp,
        readFailed: failed,
        metadata: title == null
            ? null
            : LocalAudioMetadata(
                title: title,
                artist: 'Someone',
                album: 'An album',
                artworkUri: cover == null ? null : Uri.parse(cover),
              ),
      );

  Future<LocalScan> scan(
    FakeSafDocumentLister lister, {
    LocalScan? after,
    bool readUnchanged = false,
  }) =>
      LocalMusicSource(
        folderPath: tree,
        safDocumentLister: lister,
        readUnchanged: readUnchanged,
        alreadyIndexed: <String, StampedTrack>{
          for (final Track track in after?.tracks ?? const <Track>[])
            track.uri:
                StampedTrack(track: track, stamp: after!.stamps[track.uri]),
        },
      ).scanTracks();

  List<String> titles(LocalScan scan) =>
      <String>[for (final Track track in scan.tracks) track.title];

  test('only new and changed songs are read by the next scan', () async {
    final FakeSafDocumentLister lister = FakeSafDocumentLister(
      documents: <SafAudioDocument>[
        song('a', title: 'A', cover: 'file:///cache/a'),
        song('b', title: 'B'),
      ],
    );
    final LocalScan first = await scan(lister);
    expect(lister.known, isEmpty);
    expect(first.report.reusedTracks, 0);

    // What the files say now, which only shows for the ones that are read.
    lister.documents = <SafAudioDocument>[
      song('a', title: 'never seen'),
      song('b', title: 'B edited', stamp: edited),
      song('c', title: 'C'),
    ];
    final LocalScan second = await scan(lister, after: first);
    expect(lister.known, <String, SafKnownDocument>{
      '$tree/document/a': (stamp: old, hasCover: true),
      '$tree/document/b': (stamp: old, hasCover: false),
    });
    expect(titles(second), <String>['A', 'B edited', 'C']);
    expect(second.tracks.first, first.tracks.first);
    expect(second.report.reusedTracks, 1);

    lister.documents = <SafAudioDocument>[
      for (final SafAudioDocument d in lister.documents)
        song(d.uri.split('/').last, title: 'never seen', stamp: d.stamp),
    ];
    final LocalScan third = await scan(lister, after: second);
    expect(titles(third), <String>['A', 'B edited', 'C']);
    expect(third.report.reusedTracks, 3);
  });

  test('a song that could not be read keeps its row and is tried again',
      () async {
    final FakeSafDocumentLister lister = FakeSafDocumentLister(
      documents: <SafAudioDocument>[song('a', title: 'A')],
    );
    final LocalScan first = await scan(lister);

    lister.documents = <SafAudioDocument>[song('a', failed: true)];
    final LocalScan reread =
        await scan(lister, after: first, readUnchanged: true);
    expect(lister.known, isEmpty, reason: 'all of them are due');
    expect(titles(reread), <String>['A']);
    expect(reread.stamps, isEmpty);

    lister.documents = <SafAudioDocument>[song('a', title: 'A, new reader')];
    final LocalScan next = await scan(lister, after: reread);
    expect(titles(next), <String>['A, new reader']);
  });

  test('a new song that could not be read is tried again', () async {
    final LocalScan scanned = await scan(
      FakeSafDocumentLister(
        documents: <SafAudioDocument>[song('a', failed: true)],
      ),
    );
    expect(titles(scanned), <String>['a']);
    expect(scanned.stamps, isEmpty);
  });

  test('a provider that says no time or size is read each time', () async {
    final FakeSafDocumentLister lister = FakeSafDocumentLister(
      documents: <SafAudioDocument>[song('a', title: 'A', stamp: null)],
    );
    final LocalScan first = await scan(lister);
    lister.documents = <SafAudioDocument>[
      song('a', title: 'A edited', stamp: null),
    ];
    final LocalScan second = await scan(lister, after: first);
    expect(lister.known, isEmpty);
    expect(titles(second), <String>['A edited']);
  });

  test('a sheet put next to a song already there takes what its row knows',
      () async {
    final FakeSafDocumentLister lister = FakeSafDocumentLister(
      documents: <SafAudioDocument>[
        song('a', title: 'A', cover: 'file:///cache/a'),
      ],
    );
    final LocalScan first = await scan(lister);
    lister.cueSheets = const <SafCueSheet>[
      SafCueSheet(
        uri: '$tree/document/a.cue',
        relativePath: 'a.cue',
        contents: 'FILE "a.mp3" MP3\n'
            '  TRACK 01 AUDIO\n    TITLE "One"\n    INDEX 01 00:00:00\n'
            '  TRACK 02 AUDIO\n    TITLE "Two"\n    INDEX 01 01:00:00\n',
      ),
    ];
    final LocalScan split = await scan(lister, after: first);
    expect(titles(split), <String>['One', 'Two']);
    for (final Track track in split.tracks) {
      expect(track.albumName, 'An album');
      expect(track.artworkUri, Uri.parse('file:///cache/a'));
    }

    // And back to the song itself, which is read for it.
    lister.cueSheets = const <SafCueSheet>[];
    final LocalScan whole = await scan(lister, after: split);
    expect(titles(whole), <String>['A']);
    expect(whole.report.reusedTracks, 0);
  });

  group('over the channel', () {
    Map<Object?, Object?> reply(Map<String, Object?> document) =>
        <Object?, Object?>{
          'documents': <Object?>[
            <Object?, Object?>{'uri': 'u', 'name': 'n.mp3', ...document},
          ],
        };

    SafAudioDocument parsed(Map<String, Object?> document) =>
        MethodChannelSafDocumentLister.parseScanResult(reply(document))
            .documents
            .single;

    test('the stamp needs both numbers', () {
      expect(
        parsed(<String, Object?>{'sizeBytes': 10, 'modifiedAtMs': 100}).stamp,
        old,
      );
      expect(parsed(<String, Object?>{'sizeBytes': 10}).stamp, isNull);
      expect(
        parsed(<String, Object?>{'sizeBytes': 10, 'modifiedAtMs': 0}).stamp,
        isNull,
      );
      expect(parsed(<String, Object?>{}).unchanged, isFalse);
      expect(parsed(<String, Object?>{'unchanged': true}).unchanged, isTrue);
      expect(parsed(<String, Object?>{'readFailed': true}).readFailed, isTrue);
    });

    test('what is known goes as lists of the same length', () {
      expect(
        MethodChannelSafDocumentLister.knownArguments(
          const <String, SafKnownDocument>{
            'a': (stamp: old, hasCover: true),
            'b': (stamp: edited, hasCover: false),
          },
        ),
        <String, Object?>{
          'knownUris': <String>['a', 'b'],
          'knownSizes': <int>[10, 10],
          'knownModified': <int>[100, 200],
          'knownCovers': <int>[1, 0],
        },
      );
    });
  });
}
