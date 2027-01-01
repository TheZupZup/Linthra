import 'package:flutter/foundation.dart';

/// What broadly stopped a track from playing, in the terms a listener can act
/// on, not in the terms the backend failed in.
///
/// The cases exist because each one has a *different* useful recovery:
/// waiting/retrying, reconnecting a drive, signing in again, moving on, or
/// fixing the machine's audio runtime. A failure Linthra cannot place lands on
/// [temporarySource], the kind whose recovery (try again) is the least likely
/// to waste the listener's time.
enum PlaybackFailureKind {
  /// A network or provider problem that may well clear on its own: the server
  /// is unreachable, the connection dropped, the stream came back as something
  /// other than audio.
  temporarySource,

  /// An on-device file that isn't where the catalog has it: moved, deleted, or
  /// on a drive that isn't mounted right now. Nothing here is a server.
  localFileUnavailable,

  /// The source rejected the session, or no account backs this track's source.
  /// The fix is a sign-in, not another attempt with the same credentials.
  sourceSignInRequired,

  /// The audio backend cannot play these bytes: an unsupported container or
  /// codec, a corrupt file, a decoder the platform doesn't have, or, on a host
  /// with no audio engine at all, nothing to play them with.
  unplayableMedia,

  /// The audio engine itself is not usable on this machine: the native runtime
  /// it plays through is missing, cannot be loaded, or would not start.
  ///
  /// The odd one out, and deliberately so. Every other kind is about *this
  /// track*, so the queue still means something and another copy of the song
  /// or the next track is worth a try. This one is about the engine every
  /// track shares, so nothing else in the queue would play either and the fix
  /// is outside the app. Raised on Linux, where the runtime is a system
  /// package (see `LinuxPlaybackRuntime`); Android ships its engine inside the
  /// app and never produces it.
  playbackEngineUnavailable,
}

/// What Linthra found out about a failure, one step finer than its
/// [PlaybackFailureKind], for the details a listener can open and the report
/// they can copy from there.
///
/// A closed set of constants, like the kind, and for the same reason: the
/// error it is worked out from is classified, never quoted, so neither can
/// carry the error's own text (where a URL, a token or a path would be).
enum PlaybackFailureCause {
  /// No account is signed in for this track's source.
  notSignedIn,

  /// The source turned the saved sign-in down.
  sessionExpired,

  /// The server didn't answer, or stopped answering mid-stream.
  serverUnreachable,

  /// The connection dropped while the track was playing.
  connectionDropped,

  /// The server answered with a web page instead of audio.
  serverReturnedWebPage,

  /// The server's answer wasn't a stream Linthra could use.
  invalidStream,

  /// The server had no stream for this track when asked.
  streamUnavailable,

  /// The file isn't where the library has it, or can't be read there.
  fileUnavailable,

  /// The audio engine couldn't open or decode the audio.
  audioNotDecoded,

  /// The audio engine itself isn't working on this machine.
  engineUnavailable,

  /// Playback stopped with an engine error Linthra couldn't place.
  unrecognized,

  /// The audio engine works, but found no output to play through.
  audioOutputUnavailable,
}

/// Which fixed sentence a failure carries, so the UI can say it in the app's
/// language instead of showing [PlaybackFailure.message] as written.
///
/// Finer than [PlaybackFailureKind] and [PlaybackFailureCause] because the
/// sentence names the provider ("Your Plex session was rejected") and says
/// what to do ("Sign in again"), which neither of those can. A failure without
/// one (a test fake, a message the core has not classified) is shown by its
/// [PlaybackFailure.message], which stays English and secret-free.
enum PlaybackFailureReason {
  /// "Couldn't play this track."
  cantPlay,

  /// "Couldn't stream this track."
  cantStream,

  /// Every copy of the song failed.
  cantPlayAnySource,

  /// Nothing could resolve the track at all.
  notPlayableNow,

  /// This device has no decoder for the track.
  formatUnsupported,

  /// The device has no network.
  offline,

  /// The music server stopped answering.
  serverNotResponding,

  /// The music server is probably offline.
  serverMaybeOffline,

  /// The music server could not be reached.
  couldntReachServer,

  /// The music server could not be reached, with a nudge to check the
  /// connection.
  serverUnreachableCheckConnection,

  /// No secure connection could be made to the music server.
  secureConnectionFailed,

  /// The connection dropped while streaming.
  connectionDropped,

  /// Playback was interrupted and is being retried.
  interrupted,

  /// The session expired, whichever provider it was.
  sessionExpired,

  /// Android's local network permission is off for good.
  localNetworkOff,

  /// Android's local network permission is not granted yet.
  localNetworkNeeded,

  /// An on-device file is not where the library has it.
  fileMissing,

  /// An on-device file is there but could not be read.
  fileUnreadable,

  /// An on-device document could not be read and nothing says why.
  documentUnreadable,

  /// The song's CD isn't in any drive.
  discMissing,

  /// The drive couldn't read the CD the song is on.
  discUnreadable,

  /// The audio engine found no output to play through.
  noAudioOutput,

  /// This host has no audio backend.
  platformUnsupported,

  subsonicSignIn,
  subsonicSessionRejected,
  subsonicWebPage,
  subsonicUnavailable,
  subsonicUnsupported,

  jellyfinSignIn,
  jellyfinSessionExpired,
  jellyfinWebPage,
  jellyfinNoStream,
  jellyfinUnsupported,
  jellyfinUnavailable,
  jellyfinUnreachable,

  plexSignIn,
  plexNoFile,
  plexSessionRejected,
  plexWebPage,
  plexUnavailable,
  plexUnsupported,
  plexUnreachable,

  webDavSignIn,
  webDavLoginRefused,
  webDavCertificateChanged,
  webDavForbidden,
  webDavMissing,
  webDavWebPage,
}

/// A recovery the listener can take from a failed track.
///
/// Deliberately small: everything else (open Settings, rescan, sign in) is a
/// trip out of the player, and the player's job here is to get the music going
/// again or get out of the way.
enum PlaybackRecoveryAction {
  /// Try the same copy of the same track again.
  retry,

  /// Play the same song from another provider that has it.
  tryAnotherSource,

  /// Give up on this track and advance to the next queued one.
  skip,
}

extension PlaybackFailureKindRecovery on PlaybackFailureKind {
  /// Whether trying the *same* copy again can plausibly work.
  ///
  /// A server that was unreachable a second ago may answer now, and a drive
  /// that wasn't mounted may be mounted, so those two get a Retry. A rejected
  /// session re-presented unchanged is rejected again, and bytes that would not
  /// decode do not decode on the second read: offering Retry there would only
  /// spend the listener's taps on a fixed answer.
  bool get isWorthRetrying => switch (this) {
        PlaybackFailureKind.temporarySource => true,
        PlaybackFailureKind.localFileUnavailable => true,
        PlaybackFailureKind.sourceSignInRequired => false,
        PlaybackFailureKind.unplayableMedia => false,
        // The retry here is the listener saying "I fixed it": installing the
        // runtime package and trying again is the whole recovery, and it is
        // the only one on offer.
        PlaybackFailureKind.playbackEngineUnavailable => true,
      };

  /// Whether this failure is the *engine's* rather than this track's.
  ///
  /// It changes what the error panel may offer. One audio engine plays every
  /// track, so when the engine is what failed, another copy of the song and
  /// the next track in the queue fail identically: offering either would be
  /// offering a button that cannot work. It also lifts the bounded attempt
  /// budget, because that budget exists to stop a listener tapping Retry at a
  /// source with a fixed answer, and here the answer changes the moment they
  /// fix their machine. Taking the only button away after three taps would
  /// leave a dead player and nothing to press.
  bool get isEngineFailure =>
      this == PlaybackFailureKind.playbackEngineUnavailable;
}

/// Why the current track isn't playing, and what the listener can do about it.
///
/// This is the single error model the player surfaces: the mini-player, the
/// now-playing screen and (later) any other playback surface read this rather
/// than each deciding for itself what a failure means. The controller builds it
/// at the moment playback gives up, because that is the only place that knows
/// all three inputs: what failed, whether another copy of the song exists, and
/// whether the retry budget is spent.
///
/// Security invariant, inherited from every failure that feeds it: [message] is
/// fixed, friendly text. It NEVER carries an access token, an authenticated
/// stream URL, a server address, a local file path, or a raw backend exception.
/// Constructing one from an engine or HTTP error means *classifying* that error
/// and picking safe wording, never interpolating it.
@immutable
class PlaybackFailure {
  const PlaybackFailure({
    required this.kind,
    required this.message,
    this.reason,
    this.cause,
    this.acrossSources = false,
    this.canRetry = false,
    this.canTryAnotherSource = false,
    this.canSkip = false,
    this.canAutoSkip = false,
  });

  /// What broadly went wrong, for the UI to branch on instead of matching text.
  final PlaybackFailureKind kind;

  /// A friendly, secret-free explanation safe to show as-is.
  final String message;

  /// Which fixed sentence [message] is, when the core knows. The UI says that
  /// sentence in the app's language and falls back to [message] without it.
  final PlaybackFailureReason? reason;

  /// What went wrong, more precisely than [kind], when the controller knows.
  /// Null when it doesn't, which the details say rather than guess at.
  final PlaybackFailureCause? cause;

  /// Whether every copy of the song failed, on more than one provider, so the
  /// failure isn't one source's to explain.
  final bool acrossSources;

  /// Whether trying this same copy again is worth offering: the kind can
  /// plausibly recover ([PlaybackFailureKindRecovery.isWorthRetrying]) *and*
  /// this track's bounded attempt budget still has room.
  final bool canRetry;

  /// Whether this song has another provider copy to try, and the attempt budget
  /// still has room for it. False for a single-source track (the everyday
  /// case), so the action never appears where it cannot do anything.
  final bool canTryAnotherSource;

  /// Whether there is a next track in the queue to move on to.
  final bool canSkip;

  /// Whether an automatic skip would have somewhere to go: the next track
  /// that hasn't failed, wrapping to the start under repeat-all, and never
  /// under repeat-one. Wider than [canSkip], which is the listener's own Skip
  /// and follows the queue as it reads. Not an action of its own: it is what
  /// decides whether asking about automatic skip can help with this failure.
  final bool canAutoSkip;

  /// The offered recoveries, in the order the UI should show them: the cheapest
  /// and most likely to work first, giving up last. Empty when nothing can be
  /// done here, which is an honest answer the UI renders as a plain message.
  List<PlaybackRecoveryAction> get actions => <PlaybackRecoveryAction>[
        if (canRetry) PlaybackRecoveryAction.retry,
        if (canTryAnotherSource) PlaybackRecoveryAction.tryAnotherSource,
        if (canSkip) PlaybackRecoveryAction.skip,
      ];

  /// Whether any recovery is on offer.
  bool get hasActions => actions.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PlaybackFailure &&
          other.kind == kind &&
          other.message == message &&
          other.cause == cause &&
          other.acrossSources == acrossSources &&
          other.canRetry == canRetry &&
          other.canTryAnotherSource == canTryAnotherSource &&
          other.canSkip == canSkip &&
          other.canAutoSkip == canAutoSkip);

  @override
  int get hashCode => Object.hash(kind, message, cause, acrossSources, canRetry,
      canTryAnotherSource, canSkip, canAutoSkip);

  /// Safe to log: the kind, the cause and the flags, never the message (which
  /// is fixed text anyway) and never anything quoted from the underlying error.
  @override
  String toString() => 'PlaybackFailure(${kind.name}, '
      '${cause == null ? '' : 'cause: ${cause!.name}, '}'
      '${acrossSources ? 'across sources, ' : ''}'
      'retry: $canRetry, anotherSource: $canTryAnotherSource, skip: $canSkip, '
      'autoSkip: $canAutoSkip)';
}

/// An automatic move past a track that could not be recovered, counting down.
///
/// Published on [PlaybackState] by the controller for exactly as long as its
/// own timer is pending, and never by anything else, so a surface showing the
/// countdown shows the skip that is actually going to happen: it disappears
/// the moment a skip, a pause, a new queue or a Retry calls the move off, and
/// the move itself can only ever come from the controller. A surface that
/// renders the seconds left reads them from [skipsAt]; it never decides when
/// to skip.
@immutable
class PendingAutoSkip {
  const PendingAutoSkip({
    required this.failure,
    required this.skipsAt,
    required this.countdown,
  });

  /// Why the track is being skipped, in the same safe terms the error panel
  /// uses.
  final PlaybackFailure failure;

  /// When the controller moves on, unless something calls it off first.
  final DateTime skipsAt;

  /// How long the whole countdown is, for a surface that shows its progress.
  final Duration countdown;

  /// Whole seconds left before the move at [now], never below zero and never
  /// above the [countdown] rounded up. For display only.
  int secondsLeft(DateTime now) {
    final int left = skipsAt.difference(now).inMilliseconds;
    if (left <= 0) return 0;
    final int total = (countdown.inMilliseconds / 1000).ceil();
    final int seconds = (left / 1000).ceil();
    return seconds > total ? total : seconds;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PendingAutoSkip &&
          other.failure == failure &&
          other.skipsAt == skipsAt &&
          other.countdown == countdown);

  @override
  int get hashCode => Object.hash(failure, skipsAt, countdown);

  @override
  String toString() =>
      'PendingAutoSkip($failure, in ${countdown.inMilliseconds}ms)';
}
