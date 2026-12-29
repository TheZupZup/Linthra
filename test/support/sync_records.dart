import 'package:linthra/core/native/api/library_sync.dart';
import 'package:linthra/core/native/linthra_bridge.dart';
import 'package:linthra/core/repositories/sync_record_store.dart';

/// Whether [store] holds a sync of [account] that was cut off.
Future<bool> cutOff(SyncRecordStore store, String account) async {
  await LinthraBridgeLoader.ensureReady();
  final String? record = await store.read();
  return record != null && syncWasCutOff(record: record, account: account);
}
