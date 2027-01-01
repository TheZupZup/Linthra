package io.github.thezupzup.linthra

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SafKnownDocumentsTest {
    private val song = "content://x/tree/m/document/song"
    private val covered = "content://x/tree/m/document/covered"
    private val known = SafKnownDocuments(
        listOf(song, covered),
        longArrayOf(10, 30),
        longArrayOf(20, 40),
        byteArrayOf(0, 1),
    )

    private fun noCover(): Boolean = throw AssertionError("it has none to look for")

    @Test
    fun theSameFileIsNotOpenedAgain() {
        assertTrue(known.isUnchanged(song, 10, 20, ::noCover))
    }

    @Test
    fun anotherSizeOrTimeOrNoneIsReadAgain() {
        assertFalse(known.isUnchanged(song, 11, 20, ::noCover))
        assertFalse(known.isUnchanged(song, 10, 21, ::noCover))
        assertFalse(known.isUnchanged(song, null, 20, ::noCover))
        assertFalse(known.isUnchanged(song, 10, null, ::noCover))
        assertFalse(known.isUnchanged("content://x/tree/m/document/new", 10, 20, ::noCover))
    }

    @Test
    fun aCoverTheCacheLostIsReadAgain() {
        assertTrue(known.isUnchanged(covered, 30, 40) { true })
        assertFalse(known.isUnchanged(covered, 30, 40) { false })
    }

    @Test
    fun listsThatDoNotMatchSayNothing() {
        val broken = SafKnownDocuments(listOf(song), longArrayOf(10), LongArray(0), byteArrayOf(0))
        assertFalse(broken.isUnchanged(song, 10, 20, ::noCover))
        assertFalse(SafKnownDocuments.NONE.isUnchanged(song, 10, 20, ::noCover))
    }
}
