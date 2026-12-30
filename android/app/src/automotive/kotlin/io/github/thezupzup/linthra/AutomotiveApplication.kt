package io.github.thezupzup.linthra

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.IBinder
import com.ryanheise.audioservice.AudioService
import com.ryanheise.audioservice.AudioServicePlugin

/**
 * The process in a car. The car starts it by binding to the media service, and
 * most of the time no activity ever follows, so what [MainActivity] does for
 * the phone is done here: the engine starts with the process and gets the
 * channels Dart asks for before it can play from a server.
 */
class AutomotiveApplication : LinthraApplication() {
    override fun onCreate() {
        super.onCreate()
        val messenger = AudioServicePlugin.getFlutterEngine(this).dartExecutor.binaryMessenger
        NetworkStatusChannel(this).configure(messenger)
        AndroidUserCaChannel().configure(messenger)
        holdMediaService()
    }

    /**
     * Keeps the media service for as long as the process lives.
     *
     * audio_service tears the engine down with its service, which happens when
     * the settings are closed while nothing plays and the car isn't bound. The
     * car binding again would then find a service nobody answers for. This
     * takes no priority: Android still ends the process when it needs to.
     */
    private fun holdMediaService() {
        val service = Intent(MEDIA_BROWSER_SERVICE)
            .setComponent(ComponentName(this, AudioService::class.java))
        bindService(service, connection, Context.BIND_AUTO_CREATE)
    }

    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            SignInAction.attach(this@AutomotiveApplication)
        }

        override fun onServiceDisconnected(name: ComponentName) = Unit
    }

    private companion object {
        const val MEDIA_BROWSER_SERVICE = "android.media.browse.MediaBrowserService"
    }
}
