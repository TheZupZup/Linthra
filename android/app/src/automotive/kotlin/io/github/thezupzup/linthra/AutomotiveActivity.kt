package io.github.thezupzup.linthra

import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine

/**
 * Linthra's settings and sign-in in a car, the only screen it draws there. The
 * car's own media app shows the library and the player.
 */
class AutomotiveActivity : AudioServiceActivity() {
    private val localNetworkPermissionChannel by lazy {
        LocalNetworkPermissionChannel(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        localNetworkPermissionChannel.configure(flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (localNetworkPermissionChannel.onRequestPermissionsResult(requestCode)) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }
}
