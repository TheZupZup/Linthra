package io.github.thezupzup.linthra

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class GainCacheTest {
    @get:Rule
    val folder = TemporaryFolder()

    private lateinit var file: File
    private val song = "content://media/external/audio/media/1"
    private val other = "content://media/external/audio/media/2"
    private val loud = doubleArrayOf(-7.03, 0.988553, Double.NaN, Double.NaN)
    private val untagged = DoubleArray(4) { Double.NaN }

    @Before
    fun setUp() {
        file = File(folder.root, GainCache.FILE_NAME)
    }

    private fun mustNotRead(): DoubleArray? = throw AssertionError("read again")

    private fun assertGain(expected: DoubleArray, actual: DoubleArray?) =
        assertArrayEquals(expected, actual!!, 0.0)

    @Test
    fun anUnchangedFileIsReadOnce() {
        GainCache(file).apply {
            assertGain(loud, resolve(song, 10, 20) { loud })
            assertGain(untagged, resolve(other, 10, 20) { untagged })
            save()
        }
        val next = GainCache(file)
        assertGain(loud, next.resolve(song, 10, 20, ::mustNotRead))
        assertGain(untagged, next.resolve(other, 10, 20, ::mustNotRead))
        assertEquals(listOf(file.name), folder.root.list()!!.toList())
    }

    @Test
    fun aRewrittenFileIsReadAgain() {
        GainCache(file).apply {
            resolve(song, 10, 20) { loud }
            save()
        }
        assertGain(untagged, GainCache(file).resolve(song, 10, 21) { untagged })
        assertGain(untagged, GainCache(file).resolve(song, 11, 20) { untagged })
    }

    @Test
    fun aFailedReadIsTriedAgain() {
        GainCache(file).apply {
            assertNull(resolve(song, 10, 20) { null })
            save()
        }
        assertGain(loud, GainCache(file).resolve(song, 10, 20) { loud })
    }

    @Test
    fun aFileWithNoSizeOrDateIsNeverRemembered() {
        GainCache(file).apply {
            resolve(song, null, null) { loud }
            save()
        }
        assertGain(untagged, GainCache(file).resolve(song, null, null) { untagged })
    }

    @Test
    fun aSongThatIsGoneIsDropped() {
        GainCache(file).apply {
            resolve(song, 10, 20) { loud }
            resolve(other, 10, 20) { loud }
            save()
        }
        GainCache(file).apply {
            resolve(song, 10, 20, ::mustNotRead)
            save()
        }
        assertEquals(2, file.readLines().size)
    }

    @Test
    fun aDamagedFileIsReadAsFarAsItGoes() {
        GainCache(file).apply {
            resolve(song, 10, 20) { loud }
            save()
        }
        file.appendText("cut 1.0 2.")
        assertGain(loud, GainCache(file).resolve(song, 10, 20, ::mustNotRead))

        file.writeText("something else\n" + file.readLines().last())
        assertGain(loud, GainCache(file).resolve(other, 10, 20) { loud })
    }

    @Test
    fun aFolderThatCannotBeWrittenCostsNothingElse() {
        val cache = GainCache(File(folder.root, "missing/gains"))
        assertGain(loud, cache.resolve(song, 10, 20) { loud })
        cache.save()
    }
}
