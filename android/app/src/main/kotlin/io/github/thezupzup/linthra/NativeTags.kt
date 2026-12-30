package io.github.thezupzup.linthra

import android.content.Context
import android.net.Uri
import java.io.File

/**
 * The tags MediaMetadataRetriever has no key for, read by the Rust core
 * (native/linthra_core/src/tags/android.rs).
 */
internal object NativeTags {
    /** What [gain] answers with, in order: track gain, track peak, album gain, album peak. */
    const val GAIN_FIELDS = 4

    @JvmStatic
    private external fun gain(fd: Int): DoubleArray?

    /**
     * How loud the song at [uri] says it is (its ReplayGain tags), NaN for
     * each number it doesn't say. Null when the file couldn't be read, so
     * nothing is known about it. Never throws: a song without its loudness
     * still belongs in the library.
     */
    fun readGain(context: Context, uri: Uri): DoubleArray? =
        try {
            // Loaded at startup already (NativeTls); again is a no-op.
            System.loadLibrary("linthra_core")
            context.contentResolver.openFileDescriptor(uri, "r")?.use { gain(it.fd) }
        } catch (e: Exception) {
            null
        } catch (e: LinkageError) {
            null
        }
}

/**
 * The gains the last scan of the device's music library read, in [file], so
 * the next one only opens the songs that changed since. Named like the covers
 * ([SafArtworkCacheKey]): by hashes of the song's URI and of its size and
 * last-modified time, so a rewritten file is read again.
 *
 * One instance per scan, on one thread. Plain Kotlin with no Android types, so
 * it is tested on the JVM.
 */
internal class GainCache(private val file: File) {
    private val known: Map<String, DoubleArray> = load()
    private val seen = LinkedHashMap<String, DoubleArray>()

    /** The song's gain, from [read] when it isn't known for the file as it is now. */
    fun resolve(
        uri: String,
        sizeBytes: Long?,
        lastModifiedMs: Long?,
        read: () -> DoubleArray?,
    ): DoubleArray? {
        // Nothing to tell a changed file by.
        if (sizeBytes == null && lastModifiedMs == null) return read()
        val key = SafArtworkCacheKey.fileName(uri, sizeBytes, lastModifiedMs)
        val gain = known[key] ?: read() ?: return null
        seen[key] = gain
        return gain
    }

    /**
     * Keeps what this scan saw, and drops the songs that are gone. Written
     * aside and renamed, so a scan cut short leaves the old one. Failing only
     * costs the next scan its time.
     */
    fun save() {
        try {
            val part = File.createTempFile(file.name, ".part", file.parentFile)
            try {
                part.bufferedWriter().use { out ->
                    out.appendLine(HEADER)
                    for ((key, gain) in seen) {
                        out.appendLine("$key ${gain.joinToString(" ")}")
                    }
                }
                part.renameTo(file)
            } finally {
                part.delete()
            }
        } catch (e: Exception) {
            // No room or no access: the next scan reads the files again.
        }
    }

    private fun load(): Map<String, DoubleArray> =
        try {
            file.useLines { lines ->
                val all = lines.iterator()
                if (!all.hasNext() || all.next() != HEADER) return@useLines emptyMap()
                all.asSequence().mapNotNull(::entry).toMap()
            }
        } catch (e: Exception) {
            emptyMap()
        }

    private fun entry(line: String): Pair<String, DoubleArray>? {
        val parts = line.split(' ')
        val numbers = parts.drop(1).mapNotNull { it.toDoubleOrNull() }
        if (parts.size != 1 + NativeTags.GAIN_FIELDS || numbers.size != NativeTags.GAIN_FIELDS) {
            return null
        }
        return parts[0] to numbers.toDoubleArray()
    }

    companion object {
        const val FILE_NAME = "linthra_gains"

        /** Raise the number when the Rust reader learns to find more gains. */
        private const val HEADER = "gains 1"
    }
}
