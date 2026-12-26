/// Runs one provider's session changes (a sign-in's save, a sign-out's clear)
/// one at a time, in the order they were asked for.
///
/// Without this, a save still waiting on the keyring could land after the
/// clear of a disconnect asked for later, and put the account back on disk.
class SessionChanges {
  Future<void> _last = Future<void>.value();

  /// Runs [change] once every change asked for before it is done.
  Future<T> run<T>(Future<T> Function() change) {
    final Future<T> result = _last.then((_) => change());
    // A change that fails must not hold up the ones queued after it.
    _last = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}
