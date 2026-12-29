import '../../models/track.dart';
import '../playable_uri_resolver.dart';
import '../stream_preloader.dart';
import 'remote_cache_entry.dart';
import 'remote_cache_index.dart';
import 'remote_cache_key.dart';
import 'remote_cache_policy.dart';
import 'remote_cache_resolver.dart';
import 'remote_playback_cache.dart';

/// The **write side** of the remote playback cache: it pre-resolves upcoming
/// remote stream URLs and stores them in a shared [RemotePlaybackCache] so the
/// paired [RemoteCacheResolver] can serve them instantly at the next play.
///
/// "Aggressive but safe" prebuffering:
///  - [prepare] warms the **current** remote track (so a resume/retry is ready)
///    and the **next** queue item(s) before a transition - more eager than
///    warming only the immediate next, which is what reduces the cut when a user
///    skips quickly or a track rolls over on a flaky connection.
///  - [preload] (the [StreamPreloader] seam) warms a single track, so existing
///    next-track drivers keep working unchanged.
///
/// Non-negotiable safety, mirroring the previous preloader:
///  - **Best-effort, never fatal.** Every warm is wrapped; a failure is
///    swallowed and never rethrown, so prebuffering can never fail or stall the
///    current track.
///  - **No secrets on disk.** It only ever holds a short-lived remote URL *in
///    memory* via the cache; it never writes the offline cache, never marks a
///    track downloaded, and never logs the resolved URL (so a token can't leak
///    through this path). When an optional [RemoteCacheIndex] is wired it
///    persists only the warmed track's *credential-free* key (never the URL),
///    so the durable manifest cannot carry a secret either.
///  - **Remote-only.** Local files and `content://` documents have no cache key
///    (see [RemoteCacheKey]) and are skipped outright.
///  - **Freshness-aware & idempotent.** It sweeps stale entries and skips a
///    track that is already warm, so rapid duplicate requests spend one resolve.
///  - **Account-bound.** Each warm records the account it was minted for
///    ([accountScopeOf]), and one whose account signed out or changed while it
///    resolved is not stored at all, so its credentials can't be served later.
class RemoteStreamPrebufferer implements StreamPreloader {
  RemoteStreamPrebufferer({
    required PlayableUriResolver resolver,
    required RemotePlaybackCache cache,
    RemoteCachePolicy policy = const RemoteCachePolicy(),
    RemoteCacheIndex? index,
    DateTime Function()? clock,
    String? Function(Track track)? accountScopeOf,
    String? Function(Track track)? accountOf,
  })  : _resolver = resolver,
        _cache = cache,
        _policy = policy,
        _index = index,
        _now = clock ?? DateTime.now,
        _accountScopeOf = accountScopeOf,
        _accountOf = accountOf;

  final PlayableUriResolver _resolver;
  final RemotePlaybackCache _cache;
  final RemoteCachePolicy _policy;

  /// The optional durable, credential-free index. When wired, a successful warm
  /// records the track's key (never its URL) so the cache's knowledge survives a
  /// restart. Best-effort: [RemoteCacheIndex.record] never throws.
  final RemoteCacheIndex? _index;

  final DateTime Function() _now;

  /// The non-secret identity of the account [Track]'s provider is signed in
  /// with right now, or null when signed out. Null when not wired (tests).
  final String? Function(Track track)? _accountScopeOf;

  /// The account alone, for an entry that is [RemoteCacheEntry.held].
  final String? Function(Track track)? _accountOf;

  @override
  Future<void> preload(Track track) => _prebuffer(track);

  /// Aggressively prepares playback: warms [current] and the first [ahead]
  /// entries of [upNext] into the cache, dropping any stale entries first.
  /// Best-effort and sequential (one warm at a time keeps it off the playback
  /// path and lets a newer queue win); never throws.
  ///
  /// [keepFreshFor] is how long the [upNext] warms are needed for (until the
  /// current track ends): one that would expire before then is warmed again
  /// rather than kept.
  Future<void> prepare({
    Track? current,
    List<Track> upNext = const <Track>[],
    int ahead = 1,
    Duration? keepFreshFor,
  }) async {
    final DateTime now = _now();
    _cache.sweep(now);
    if (current != null) await _prebuffer(current);
    final DateTime? neededUntil =
        keepFreshFor == null ? null : now.add(keepFreshFor);
    final int count = ahead < upNext.length ? ahead : upNext.length;
    for (int i = 0; i < count; i++) {
      await _prebuffer(upNext[i], neededUntil: neededUntil);
    }
  }

  /// Has the player start reading [track], which plays in [startsIn], through
  /// [open]. Answers the stream it was given, or null when there is none for
  /// it. Never throws.
  Future<int?> openAhead(
    Track track, {
    required Duration startsIn,
    required Future<void> Function(Uri uri) open,
  }) async {
    final RemoteCacheKey? key = RemoteCacheKey.forTrack(track);
    if (key == null) return null;
    await _prebuffer(track);
    final RemoteCacheEntry? entry = _cache.peek(key, _now());
    if (entry == null || entry.held) return null;
    final String? account = accountScopeFor(_accountOf, track);
    try {
      await open(entry.streamUri);
    } catch (_) {
      // It is opened as usual once it is its turn.
      return null;
    }
    // Taken meanwhile: the song has started.
    final DateTime now = _now();
    if (!identical(_cache.peek(key, now), entry)) return null;
    _cache.store(entry.hold(
      until: now.add(startsIn + _policy.ttl),
      account: account,
    ));
    return entry.stream;
  }

  Future<void> _prebuffer(Track track, {DateTime? neededUntil}) async {
    final RemoteCacheKey? key = RemoteCacheKey.forTrack(track);
    // Not a remote stream (local / content:// / tokenized): nothing to warm.
    if (key == null) return;
    if (!_resolver.handles(track)) return;
    // The account the URL is about to be minted for. Read before the resolve,
    // which reads the signed-in session at its start.
    final String? scope = accountScopeFor(_accountScopeOf, track);
    // Already warm and fresh for this account, for as long as it is needed:
    // don't re-resolve (and don't spend a request). One warmed for another
    // account, or about to expire, is replaced below.
    final RemoteCacheEntry? warm = _cache.peek(key, _now());
    if (warm != null &&
        warm.accountScope ==
            (warm.held ? accountScopeFor(_accountOf, track) : scope) &&
        (neededUntil == null || warm.isFresh(neededUntil))) {
      return;
    }
    try {
      final ResolvedPlayable resolved = await _resolver.resolve(track);
      // Signed out, or another account signed in, while it resolved: the URL
      // carries credentials that are no longer the listener's to use.
      if (accountScopeFor(_accountScopeOf, track) != scope) return;
      // Only retain a fresh direct-stream URL; a local path or offline-cache hit
      // carries no benefit and must not be held here. Nor may an answer that
      // is only good for right now.
      if (!resolved.provisional && _policy.isStorable(resolved.source)) {
        final RemoteCacheEntry entry = _policy.buildEntry(
          key: key,
          resolved: resolved,
          now: _now(),
          accountScope: scope,
        );
        _cache.store(entry);
        // Remember the warm in the durable, credential-free index so the cache's
        // knowledge survives a restart. Best-effort and never throws; only the
        // opaque key is persisted, never the token-bearing stream URL.
        await _index?.record(entry);
      }
    } catch (_) {
      // Best-effort: a failed warm just means the track resolves normally when
      // it is reached. Never rethrow, never log (no URL/token must leak).
    }
  }
}
