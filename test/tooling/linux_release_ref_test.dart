import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Runs the step of `linux-desktop-build.yml` that turns `release_tag` into the
/// commit to build, with a fake `gh`.
///
/// The step comes before the checkout, so it runs here in an empty directory:
/// resolving the tag with git worked on a developer's machine and failed every
/// Linux release build.
void main() {
  const String sha = 'ba7c69c25a857a63325196529f9ead16402ad16e';

  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('linux_release_ref_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<(int, String)> resolve(String tag, {required String gh}) async {
    final File fakeGh = File(p.join(tmp.path, 'bin', 'gh'))
      ..createSync(recursive: true)
      ..writeAsStringSync('#!/bin/sh\n$gh\n');
    Process.runSync('chmod', <String>['+x', fakeGh.path]);
    final Directory workspace = Directory(p.join(tmp.path, 'workspace'))
      ..createSync();
    final File output = File(p.join(tmp.path, 'output'))..createSync();
    final ProcessResult result = await Process.run(
      'bash',
      <String>['-c', _resolveScript()],
      workingDirectory: workspace.path,
      environment: <String, String>{
        'PATH': '${fakeGh.parent.path}:${Platform.environment['PATH']}',
        'GITHUB_OUTPUT': output.path,
        'GITHUB_REPOSITORY': 'owner/repo',
        'RELEASE_TAG_INPUT': tag,
      },
    );
    return (result.exitCode, output.readAsStringSync());
  }

  test('a release tag becomes its commit, before anything is checked out',
      () async {
    final (int code, String output) = await resolve(
      'v0.2.14',
      gh: '[ "\$1" = release ] && exit 0\n'
          '[ "\$2" = repos/owner/repo/commits/refs/tags/v0.2.14 ] && echo $sha',
    );
    expect(code, 0);
    expect(
      output,
      'is_release_build=true\nrelease_tag=v0.2.14\nref=$sha\n',
    );
  });

  test('a tag that cannot be resolved builds nothing', () async {
    for (final String api in <String>['exit 1', 'exit 0', 'echo null']) {
      final (int code, String output) = await resolve(
        'v0.2.14',
        gh: '[ "\$1" = release ] && exit 0\n$api',
      );
      expect(code, 1, reason: api);
      expect(output, isEmpty, reason: api);
    }
  });

  test('a normal build keeps the default checkout', () async {
    final (int code, String output) = await resolve('', gh: 'exit 1');
    expect(code, 0);
    expect(output, 'is_release_build=false\nref=\n');
  });
}

/// The `run:` block of the "Validate release_tag input" step, unindented.
String _resolveScript() {
  final List<String> lines =
      File('.github/workflows/linux-desktop-build.yml').readAsLinesSync();
  final int step = lines.indexOf('      - name: Validate release_tag input');
  final int run = lines.indexOf('        run: |', step);
  expect(step, isNonNegative);
  expect(run, greaterThan(step));
  return lines
      .skip(run + 1)
      .takeWhile((String l) => l.isEmpty || l.startsWith('          '))
      .map((String l) => l.isEmpty ? l : l.substring(10))
      .join('\n');
}
