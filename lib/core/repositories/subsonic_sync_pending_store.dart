import 'account_record_store.dart';

/// Remembers that a Subsonic/Navidrome library sync started for an account and
/// has not finished yet, so the app can pick it up again after being frozen,
/// backgrounded or killed partway.
///
/// Written before the sync's first batch and cleared once the walk has run to
/// its end. An account still on record at launch or resume therefore means "a
/// sync for this account was interrupted": it runs again, which is safe
/// because every sync step is idempotent. In-memory for tests, key/value in
/// the app.
abstract interface class SubsonicSyncPendingStore
    implements AccountRecordStore {}
