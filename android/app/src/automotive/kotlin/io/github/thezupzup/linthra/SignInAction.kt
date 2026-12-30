package io.github.thezupzup.linthra

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.support.v4.media.session.MediaControllerCompat
import android.support.v4.media.session.MediaSessionCompat
import android.support.v4.media.session.PlaybackStateCompat
import android.util.Log
import androidx.media.utils.MediaConstants
import com.ryanheise.audioservice.AudioService

/**
 * Adds a "Sign in" button to the message the car shows when no server is set up.
 *
 * Dart reports that through audio_service as an authentication error. The
 * button is a PendingIntent in the extras of that same playback state, and
 * audio_service has no way to pass one, so it is added here once the state is
 * out. That needs the plugin's own session, which it keeps private. Should a
 * later version rename it, the message stays and only the button goes: the
 * settings button of the car's media app still opens the sign-in.
 */
object SignInAction {
    private const val TAG = "Linthra.Car"

    private const val LABEL =
        MediaConstants.PLAYBACK_STATE_EXTRAS_KEY_ERROR_RESOLUTION_ACTION_LABEL
    private const val INTENT =
        MediaConstants.PLAYBACK_STATE_EXTRAS_KEY_ERROR_RESOLUTION_ACTION_INTENT

    // Controllers only hold their callback weakly through the session.
    private var controller: MediaControllerCompat? = null

    fun attach(context: Context) {
        val session = mediaSession() ?: return
        val watched = MediaControllerCompat(context, session.sessionToken)
        watched.registerCallback(
            object : MediaControllerCompat.Callback() {
                override fun onPlaybackStateChanged(state: PlaybackStateCompat?) =
                    decorate(context, session, watched)
            },
            Handler(Looper.getMainLooper()),
        )
        controller = watched
        decorate(context, session, watched)
    }

    private fun mediaSession(): MediaSessionCompat? = try {
        val service = AudioService::class.java
        val instance = service.getDeclaredField("instance")
            .apply { isAccessible = true }
            .get(null)
        service.getDeclaredField("mediaSession")
            .apply { isAccessible = true }
            .get(instance) as? MediaSessionCompat
    } catch (error: ReflectiveOperationException) {
        Log.w(TAG, "no media session to add the sign-in button to", error)
        null
    }

    /** Works on the state as it is now: the one a callback carries may be old. */
    private fun decorate(
        context: Context,
        session: MediaSessionCompat,
        controller: MediaControllerCompat,
    ) {
        val state = controller.playbackState ?: return
        if (state.state != PlaybackStateCompat.STATE_ERROR) return
        if (state.errorCode != PlaybackStateCompat.ERROR_CODE_AUTHENTICATION_EXPIRED) return
        if (state.extras?.containsKey(INTENT) == true) return
        val extras = Bundle(state.extras ?: Bundle.EMPTY).apply {
            putString(LABEL, context.getString(R.string.car_sign_in))
            putParcelable(INTENT, signIn(context))
        }
        session.setPlaybackState(PlaybackStateCompat.Builder(state).setExtras(extras).build())
    }

    private fun signIn(context: Context): PendingIntent = PendingIntent.getActivity(
        context,
        0,
        Intent(context, AutomotiveActivity::class.java),
        PendingIntent.FLAG_IMMUTABLE,
    )
}
