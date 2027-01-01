package io.github.thezupzup.linthra

/**
 * The songs the library already holds from an earlier scan, each with the size
 * and last-modified time its file had when its tags were read. A song that
 * still has both isn't opened again.
 *
 * Plain Kotlin with no Android types, so it is tested on the JVM.
 */
class SafKnownDocuments(
    uris: List<String>,
    sizes: LongArray,
    modified: LongArray,
    /** 1 for a song whose cover is in the cache, which may be gone by now. */
    covers: ByteArray,
) {
    private class Known(val size: Long, val modified: Long, val hasCover: Boolean)

    private val byUri = HashMap<String, Known>()

    init {
        // Lists that don't match say nothing reliable about any song.
        if (uris.size == sizes.size && uris.size == modified.size && uris.size == covers.size) {
            uris.forEachIndexed { i, uri ->
                byUri[uri] = Known(sizes[i], modified[i], covers[i] != 0.toByte())
            }
        }
    }

    fun isUnchanged(
        uri: String,
        sizeBytes: Long?,
        lastModifiedMs: Long?,
        coverIsCached: () -> Boolean,
    ): Boolean {
        val known = byUri[uri] ?: return false
        return sizeBytes == known.size &&
            lastModifiedMs == known.modified &&
            (!known.hasCover || coverIsCached())
    }

    companion object {
        val NONE = SafKnownDocuments(emptyList(), LongArray(0), LongArray(0), ByteArray(0))
    }
}
