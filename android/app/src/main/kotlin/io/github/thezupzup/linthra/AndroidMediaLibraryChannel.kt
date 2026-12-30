package io.github.thezupzup.linthra

import android.Manifest
import android.app.Activity
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

/**
 * Android's device-wide local-music integration.
 *
 * This is intentionally separate from SAF folder access. Android 13+ exposes
 * the normal "Music and audio" permission for MediaStore; older supported
 * releases use the legacy shared-storage read permission for this device-wide
 * mode. The existing folder picker remains the narrower targeted option. This
 * class never requests MANAGE_EXTERNAL_STORAGE, photo, or video access.
 */
class AndroidMediaLibraryChannel(private val activity: Activity) {
    private val context: Context = activity.applicationContext

    fun configure(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            handle(call, result)
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "permissionStatus" -> result.success(permissionStatus())
            "requestPermission" -> requestPermission(result)
            "openAppSettings" -> openAppSettings(result)
            "listDeviceAudio" -> listDeviceAudio(result)
            else -> result.notImplemented()
        }
    }

    private fun permissionStatus(): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return STATUS_ALLOWED
        if (activity.checkSelfPermission(readPermission()) == PackageManager.PERMISSION_GRANTED) {
            return STATUS_ALLOWED
        }
        val requested = context
            .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getBoolean(KEY_REQUESTED, false)
        return if (requested) STATUS_DENIED else STATUS_NOT_REQUESTED
    }

    private fun requestPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
            permissionStatus() == STATUS_ALLOWED
        ) {
            result.success(STATUS_ALLOWED)
            return
        }
        if (pendingPermissionResult != null) {
            result.error(
                "permission_in_progress",
                "A music permission request is already in progress.",
                null,
            )
            return
        }

        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_REQUESTED, true)
            .apply()
        pendingPermissionResult = result
        activity.requestPermissions(arrayOf(readPermission()), REQUEST_CODE_PERMISSION)
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQUEST_CODE_PERMISSION) return false
        val result = pendingPermissionResult
        pendingPermissionResult = null
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        result?.success(if (granted) STATUS_ALLOWED else STATUS_DENIED)
        return true
    }

    private fun openAppSettings(result: MethodChannel.Result) {
        try {
            val intent = Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", context.packageName, null),
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            result.success(null)
        } catch (e: Exception) {
            result.error("settings_unavailable", "Android app settings are unavailable.", null)
        }
    }

    private fun listDeviceAudio(result: MethodChannel.Result) {
        if (permissionStatus() != STATUS_ALLOWED) {
            result.error(
                "permission_denied",
                "Device music access is not granted.",
                null,
            )
            return
        }

        // A new scan supersedes the one still running: it stops at its next
        // file instead of extracting covers for a result nobody will read.
        val cancelled = AtomicBoolean(false)
        currentScan.getAndSet(cancelled)?.set(true)

        Thread({
            try {
                val documents = queryDeviceAudio(cancelled)
                activity.runOnUiThread {
                    result.success(
                        mapOf(
                            "documents" to documents,
                            "filesVisited" to documents.size,
                            "foldersVisited" to 0,
                            "readFailures" to 0,
                        ),
                    )
                }
            } catch (e: ScanSuperseded) {
                // The Dart side drops a superseded result on every path
                // (LibraryController's generation guard).
                activity.runOnUiThread {
                    result.error(
                        "media_store_superseded",
                        "A newer scan replaced this one.",
                        null,
                    )
                }
            } catch (e: SecurityException) {
                activity.runOnUiThread {
                    result.error(
                        "permission_denied",
                        "Device music access is not granted.",
                        null,
                    )
                }
            } catch (e: Exception) {
                activity.runOnUiThread {
                    result.error(
                        "media_store_failed",
                        "Android MediaStore could not be read.",
                        null,
                    )
                }
            } finally {
                currentScan.compareAndSet(cancelled, null)
            }
        }, "linthra-media-store-scan").start()
    }

    private fun queryDeviceAudio(cancelled: AtomicBoolean): List<Map<String, Any?>> {
        val projection = ArrayList(
            listOf(
                MediaStore.Audio.Media._ID,
                MediaStore.Audio.Media.DISPLAY_NAME,
                MediaStore.Audio.Media.MIME_TYPE,
                MediaStore.Audio.Media.TITLE,
                MediaStore.Audio.Media.ARTIST,
                MediaStore.Audio.Media.ALBUM,
                MediaStore.Audio.Media.ALBUM_ID,
                MediaStore.Audio.Media.TRACK,
                MediaStore.Audio.Media.DURATION,
                // What tells a rewritten file from the one whose cover is
                // cached, as in the folder scan (#742).
                MediaStore.Audio.Media.SIZE,
                MediaStore.Audio.Media.DATE_MODIFIED,
            ),
        )
        // Android 10 is where EXTERNAL_CONTENT_URI became an aggregate over
        // every external volume, and where VOLUME_NAME appeared to tell them
        // apart. ALBUM_ID is only unique inside one volume's database, so on
        // those releases the volume has to be part of the album key. Below 10
        // there is a single external volume and no such column.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            projection.add(MediaStore.Audio.Media.VOLUME_NAME)
        }
        val rows = ArrayList<DeviceAudioRow>()
        val cursor = context.contentResolver.query(
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
            projection.toTypedArray(),
            "${MediaStore.Audio.Media.IS_MUSIC} != 0",
            null,
            "${MediaStore.Audio.Media.TITLE} COLLATE NOCASE ASC",
        ) ?: throw IllegalStateException("MediaStore query returned no cursor")
        cursor.use {
            val idIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
            val nameIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DISPLAY_NAME)
            val mimeIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.MIME_TYPE)
            val titleIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)
            val artistIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
            val albumIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)
            val albumIdIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM_ID)
            val trackIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TRACK)
            val durationIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION)
            val sizeIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.SIZE)
            val modifiedIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATE_MODIFIED)
            val volumeIndex = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                cursor.getColumnIndex(MediaStore.Audio.Media.VOLUME_NAME)
            } else {
                -1
            }

            while (cursor.moveToNext()) {
                if (cancelled.get()) throw ScanSuperseded()
                val id = cursor.getLong(idIndex)
                val title = cleanMediaValue(cursor.getString(titleIndex))
                val name = cleanMediaValue(cursor.getString(nameIndex))
                    ?: title
                    ?: "Audio $id"
                val rawTrack = cursor.getInt(trackIndex)
                val track = MediaStoreTrack.track(rawTrack)
                // #85: dropping the thousands left multi-disc albums with
                // every disc's track 1 side by side.
                val disc = MediaStoreTrack.disc(rawTrack)
                val volume = if (volumeIndex >= 0) {
                    cleanMediaValue(cursor.getString(volumeIndex))
                } else {
                    null
                }
                val rawAlbumId = cursor.getLong(albumIdIndex)
                val albumId = rawAlbumId.takeIf { it > 0L }
                    ?.let { albumKey(volume, it) }
                val durationMs = cursor.getLong(durationIndex).takeIf { it > 0L }
                val uri = ContentUris.withAppendedId(
                    MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                    id,
                )
                val sizeBytes = if (cursor.isNull(sizeIndex)) null else cursor.getLong(sizeIndex)
                // MediaStore keeps seconds; the cache key only needs it to move
                // when the file does.
                val modifiedMs = if (cursor.isNull(modifiedIndex)) {
                    null
                } else {
                    cursor.getLong(modifiedIndex) * 1000L
                }
                val fields = mapOf(
                    "uri" to uri.toString(),
                    "name" to name,
                    "mime" to cleanMediaValue(cursor.getString(mimeIndex)),
                    "title" to title,
                    "artist" to cleanMediaValue(cursor.getString(artistIndex)),
                    "albumArtist" to null,
                    "album" to cleanMediaValue(cursor.getString(albumIndex)),
                    "albumId" to albumId,
                    "track" to track,
                    "disc" to disc,
                    "durationMs" to durationMs,
                )
                rows.add(DeviceAudioRow(uri, sizeBytes, modifiedMs, fields))
            }
        }
        // Covers and gains are read after the cursor is closed rather than
        // holding it open across every file.
        val artwork = SafArtworkCache(File(context.cacheDir, SafArtworkCache.DIR_NAME))
        val gains = GainCache(File(context.cacheDir, GainCache.FILE_NAME))
        val documents = rows.map { row ->
            if (cancelled.get()) throw ScanSuperseded()
            val gain = gains.resolve(row.uri.toString(), row.sizeBytes, row.modifiedMs) {
                NativeTags.readGain(context, row.uri)
            }
            row.fields + mapOf(
                "artworkUri" to embeddedArtwork(row, artwork),
                "gain" to gain,
            )
        }
        gains.save()
        return documents
    }

    /**
     * The file:// URI of [row]'s embedded cover, cached like the folder scan's
     * (#902: the device-wide library used to send none, so every track showed
     * the placeholder). MediaStore's own album art is not used: it is a
     * deprecated path on Android 10+, and covers are per file, not per album.
     */
    private fun embeddedArtwork(row: DeviceAudioRow, artwork: SafArtworkCache): String? =
        artwork.resolve(row.uri.toString(), row.sizeBytes, row.modifiedMs) {
            readEmbeddedPicture(row.uri)
        }?.let { Uri.fromFile(it).toString() }

    private fun readEmbeddedPicture(uri: Uri): ByteArray? {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(context, uri)
            retriever.embeddedPicture
        } finally {
            try {
                retriever.release()
            } catch (e: Exception) {
                // Releasing a retriever that never opened can throw; ignore.
            }
        }
    }

    private class DeviceAudioRow(
        val uri: Uri,
        val sizeBytes: Long?,
        val modifiedMs: Long?,
        val fields: Map<String, Any?>,
    )

    /** Raised inside [queryDeviceAudio] when a newer scan superseded this one. */
    private class ScanSuperseded : Exception()

    /**
     * A stable, source-namespaced album key.
     *
     * The volume is part of the key wherever Android exposes it, because two
     * external volumes (internal shared storage and an SD card, say) keep
     * separate MediaStore databases and can hand out the same numeric ALBUM_ID
     * for unrelated albums. Without it the catalog would merge them into one.
     */
    private fun albumKey(volume: String?, albumId: Long): String {
        if (volume.isNullOrEmpty()) {
            return "android-mediastore:$albumId"
        }
        return "android-mediastore:$volume:$albumId"
    }

    private fun cleanMediaValue(value: String?): String? {
        if (value == null) return null
        val trimmed = value.trim()
        if (trimmed.isEmpty() || trimmed == MediaStore.UNKNOWN_STRING) return null
        return trimmed
    }

    private fun readPermission(): String =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }

    companion object {
        const val CHANNEL = "io.github.thezupzup.linthra/media_library"

        private const val PREFS = "linthra_media_permissions"
        private const val KEY_REQUESTED = "music_audio_permission_requested"
        private const val STATUS_ALLOWED = "allowed"
        private const val STATUS_DENIED = "denied"
        private const val STATUS_NOT_REQUESTED = "notRequested"
        private const val REQUEST_CODE_PERMISSION = 0xA0D1

        // Process-scoped for the same reason as MainActivity's SAF picker reply:
        // a permission dialog may recreate the activity before the callback.
        private var pendingPermissionResult: MethodChannel.Result? = null

        // The cancellation flag of the device-library scan running now, if any.
        // Process-scoped like SafDocumentScanner's, so a scan started by a
        // recreated activity still supersedes the old one.
        private val currentScan = AtomicReference<AtomicBoolean?>(null)
    }
}
