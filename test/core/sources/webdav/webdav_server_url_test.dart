import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/native/api/webdav.dart';
import 'package:linthra/core/sources/server_url_normalizer.dart';
import 'package:linthra/core/sources/webdav/webdav_exception.dart';
import 'package:linthra/core/sources/webdav/webdav_server_url.dart';

WebDavException _refusal(String typed) {
  try {
    final String address = WebDavServerUrl.normalize(typed);
    fail('$typed was read as $address');
  } on WebDavException catch (error) {
    return error;
  }
}

void main() {
  test('the path is kept: it says whose files are meant', () {
    const Map<String, String> addresses = <String, String>{
      ' https://cloud.example.com/remote.php/dav/files/alice/ ':
          'https://cloud.example.com/remote.php/dav/files/alice',
      'nas.example.com:5006/music': 'https://nas.example.com:5006/music',
      'http://nas.example.com/': 'http://nas.example.com',
    };
    addresses.forEach((String typed, String address) {
      expect(WebDavServerUrl.normalize(typed), address);
    });
  });

  test('a password in the address is refused, not dropped in silence', () {
    for (final String typed in <String>[
      'https://alice:hunter2@nas.example.com/music',
      'alice:hunter2@nas.example.com',
      'https://alice:p@ss@nas.example.com',
    ]) {
      final WebDavException refusal = _refusal(typed);
      expect(refusal.passwordInAddress, isTrue, reason: typed);
      expect('$refusal', isNot(contains('alice')));
      expect('$refusal', isNot(contains('nas.example.com')));
    }
  });

  test('an @ in a folder name is only a folder name', () {
    expect(
      WebDavServerUrl.normalize('https://nas.example.com/@music'),
      'https://nas.example.com/@music',
    );
  });

  test('what is not an address says what is wrong with it', () {
    expect(_refusal('  ').urlProblem, ServerUrlErrorKind.empty);
    expect(
      _refusal('ftp://nas.example.com').urlProblem,
      ServerUrlErrorKind.unsupportedScheme,
    );
    expect(
      _refusal('https://nas.example.com:80966').urlProblem,
      ServerUrlErrorKind.invalidPort,
    );
    expect(_refusal('').problem, WebdavProblem.badAddress);
  });
}
