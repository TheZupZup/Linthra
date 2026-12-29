import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/repositories/account_record_store.dart';
import 'account_record_stores.dart';

/// The WebDAV account whose library was synced last.
final webDavAutoSyncStoreProvider =
    Provider<AccountRecordStore>((ref) => InMemoryAccountRecordStore());

/// The WebDAV account whose sync began and hasn't finished. On record at a
/// launch, it was cut off, and goes on.
final webDavSyncPendingStoreProvider =
    Provider<AccountRecordStore>((ref) => InMemoryAccountRecordStore());

/// Where a scan of a WebDAV server keeps its place. In the app's private
/// folder: it names every folder and song on the server.
final webDavIndexFileProvider = Provider<Future<String> Function()>((ref) {
  return () async {
    final Directory support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    return p.join(support.path, 'webdav_index.sqlite');
  };
});

final List<Override> webDavScanRecordOverrides = <Override>[
  webDavAutoSyncStoreProvider.overrideWithValue(
    const SharedPreferencesAccountRecordStore('webdav_auto_sync_account_v1'),
  ),
  webDavSyncPendingStoreProvider.overrideWithValue(
    const SharedPreferencesAccountRecordStore('webdav_sync_pending_account_v1'),
  ),
];
