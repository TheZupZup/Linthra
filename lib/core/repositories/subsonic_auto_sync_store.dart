import 'account_record_store.dart';

/// Remembers which Subsonic/Navidrome server/account has already had its
/// **first** (automatic) library sync, so onboarding can sync once on a fresh
/// connection without re-pulling the whole library every time the same account
/// reconnects. In-memory for tests, key/value in the app.
abstract interface class SubsonicAutoSyncStore implements AccountRecordStore {}
