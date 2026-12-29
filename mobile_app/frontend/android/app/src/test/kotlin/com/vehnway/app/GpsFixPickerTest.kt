package com.vehnway.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class GpsFixPickerTest {
    private fun ns(ms: Int) = ms * 1_000_000L

    /** Driving north at 10 m/s. */
    private fun fix(
        ms: Int,
        chip: Boolean = true,
        speed: Float? = 10f,
        accuracy: Float = 5f
    ) = GpsFix(ns(ms), ms / 1000.0 * 10 / 111195.0, 0.0, speed, 0f, accuracy, chip)

    /** Plays readings that arrive 150 ms after they were measured. */
    private fun play(fixes: List<GpsFix>, untilMs: Int): List<PickedFix> {
        val picker = GpsFixPicker()
        val out = mutableListOf<PickedFix>()
        val waiting = fixes.sortedBy { it.timeNs }.toMutableList()
        for (now in 0..untilMs step 50) {
            while (waiting.isNotEmpty() && waiting[0].timeNs + ns(150) <= ns(now)) {
                picker.offer(waiting.removeAt(0))?.let { out += it }
            }
            if (now % 200 == 0) picker.tick(ns(now))?.let { out += it }
        }
        return out
    }

    private fun gapsMs(fixes: List<PickedFix>) =
        fixes.zipWithNext { a, b -> (b.timeNs - a.timeNs) / 1_000_000 }

    @Test
    fun `both sources running gives exactly the chip's fixes`() {
        val chip = (0..60).map { fix(it * 1000) }
        val fused = (0..60).map { fix(it * 1000 + 400, chip = false, speed = 7f) }
        val out = play(chip + fused, 61_000)
        assertEquals(61, out.size)
        assertTrue(out.all { it.speed == 10f })
        assertTrue(gapsMs(out).all { it == 1000L })
    }

    @Test
    fun `a jittery chip loses no fixes`() {
        val jitter = listOf(0, 90, -80, 60, -90, 30)
        val chip = (0..60).map { fix(it * 1000 + jitter[it % 6] + 100) }
        assertEquals(61, play(chip, 62_000).size)
    }

    @Test
    fun `fused takes over when the chip goes quiet, without a long gap`() {
        val chip = ((0..10) + (30..40)).map { fix(it * 1000) }
        val fused = (0..40).map { fix(it * 1000 + 300, chip = false) }
        val gaps = gapsMs(play(chip + fused, 41_000))
        assertTrue("gaps were $gaps", gaps.all { it in 800..1800 })
    }

    @Test
    fun `readings twice a second are thinned to one`() {
        val fused = (0..60).map { fix(it * 500, chip = false) }
        assertTrue(gapsMs(play(fused, 31_000)).all { it == 1000L })
    }

    @Test
    fun `rough fixes only, as between tall buildings, still come every second`() {
        val rough = (0..30).map { fix(it * 1000, accuracy = 60f) }
        assertEquals(31, play(rough, 31_000).size)
    }

    @Test
    fun `a cell tower guess does not push in between good fixes`() {
        val chip = (0..10).map { fix(it * 1000) }
        val coarse = (0..10).map {
            GpsFix(ns(it * 1000 + 850), 0.01, 0.01, null, null, 900f, false)
        }
        val out = play(chip + coarse, 11_000)
        assertTrue(out.all { it.longitude == 0.0 })
    }

    @Test
    fun `missing speed is worked out, and a jump keeps the last speed`() {
        val picker = GpsFixPicker()
        picker.offer(fix(0, chip = false))
        assertEquals(10f, picker.offer(fix(1000, chip = false, speed = null))!!.speed, 0.2f)
        val jump = GpsFix(ns(2000), 0.05, 0.0, null, null, 5f, false)
        assertEquals(10f, picker.offer(jump)!!.speed, 0.2f)
    }

    @Test
    fun `the same or an older fix is never sent twice`() {
        val picker = GpsFixPicker()
        picker.offer(fix(5000))
        assertNull(picker.offer(fix(5000)))
        assertNull(picker.offer(fix(4000)))
        assertNull(picker.tick(ns(20_000)))
    }

    @Test
    fun `says whether the speed was measured and how exact the fix is`() {
        val picker = GpsFixPicker()
        val measured = picker.offer(GpsFix(1_000_000_000L, 13.0, 80.0, 4f, 0f, 6f, true))!!
        assertEquals(true, measured.speedMeasured)
        assertEquals(6f, measured.accuracyM)
        val other = GpsFixPicker()
        other.offer(GpsFix(1_000_000_000L, 13.0, 80.0, null, null, 18f, false))
        val worked = other.offer(GpsFix(2_000_000_000L, 13.0001, 80.0, null, null, 18f, false))!!
        assertEquals(false, worked.speedMeasured)
        assertEquals(18f, worked.accuracyM)
    }
}
