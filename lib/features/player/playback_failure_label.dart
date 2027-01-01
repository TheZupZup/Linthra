import '../../core/models/playback_failure.dart';
import '../../l10n/app_localizations.dart';

/// A few words for [failure], for one-line surfaces like the mini player where
/// the full failure message would be cut off mid-sentence.
String playbackFailureLabel(AppLocalizations l10n, PlaybackFailure failure) =>
    switch (failure.kind) {
      PlaybackFailureKind.temporarySource => l10n.failureKindPlaybackProblem,
      PlaybackFailureKind.localFileUnavailable =>
        l10n.failureKindFileUnavailable,
      PlaybackFailureKind.sourceSignInRequired => l10n.failureKindSignInNeeded,
      PlaybackFailureKind.unplayableMedia => l10n.failureKindCantPlay,
      PlaybackFailureKind.playbackEngineUnavailable =>
        failure.cause == PlaybackFailureCause.audioOutputUnavailable
            ? l10n.failureKindNoAudioOutput
            : l10n.failureKindEngineUnavailable,
    };
