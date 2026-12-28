import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Only the Rust agent talks to Cast devices. It checks that a device is a
/// genuine Chromecast first, and never gives it a server address or a login;
/// Cast spoken from anywhere else would have neither.
void main() {
  test('no Dart in the app speaks the Cast protocol', () {
    final List<String> speaking = <String>[
      for (final FileSystemEntity entity
          in Directory('lib').listSync(recursive: true))
        if (entity is File && entity.path.endsWith('.dart'))
          if (entity.readAsStringSync().contains('urn:x-cast')) entity.path,
    ];

    expect(speaking, isEmpty);
  });

  test('only the transport, which the containment guards, starts the agent',
      () {
    final List<String> starting = <String>[
      for (final FileSystemEntity entity
          in Directory('lib').listSync(recursive: true))
        if (entity is File &&
            entity.path.endsWith('.dart') &&
            !entity.path.startsWith('lib/core/native/'))
          if (entity.readAsStringSync().contains('CastAgent(')) entity.path,
    ];

    expect(
      starting,
      <String>['lib/core/services/cast/agent_cast_transport.dart'],
    );
  });

  test('no package brings another Cast client', () {
    final RegExp client = RegExp(r'^  (\w*(chrome)?cast\w*):', multiLine: true);
    for (final String file in <String>['pubspec.yaml', 'pubspec.lock']) {
      expect(
        client
            .allMatches(File(file).readAsStringSync())
            .map((RegExpMatch match) => match.group(1)),
        isEmpty,
        reason: file,
      );
    }
  });
}
