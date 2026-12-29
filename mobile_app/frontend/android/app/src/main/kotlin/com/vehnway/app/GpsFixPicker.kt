package com.vehnway.app

import kotlin.math.PI
import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * One position reading. [timeNs] is when it was measured, on the phone's
 * steady clock (elapsedRealtimeNanos), not when it reached the app.
 */
data class GpsFix(
    val timeNs: Long,
    val latitude: Double,
    val longitude: Double,
    /** m/s, or null if the reading came without one. */
    val speed: Float?,
    val bearing: Float?,
    val accuracyM: Float?,
    /** Straight from the GPS chip, rather than Google's fused location. */
    val fromChip: Boolean
)

/** A fix to record, with speed and bearing always filled in. */
data class PickedFix(
    val timeNs: Long,
    val latitude: Double,
    val longitude: Double,
    val speed: Float,
    val bearing: Float,
    val accuracyM: Float? = null,
    /** False when [speed] was worked out here instead of measured. */
    val speedMeasured: Boolean = true
)

/**
 * Turns the readings of two location sources into one steady stream of about
 * one fix a second.
 *
 * The best source is passed on the moment it arrives. A lesser one is only
 * held back while a better one is still delivering, and steps in as soon as
 * the better one misses its turn. Has no Android code, so it can be tested.
 */
class GpsFixPicker {
    private var last: PickedFix? = null
    private var held: GpsFix? = null

    // When each rank last delivered, or null.
    private val seenNs = arrayOfNulls<Long>(4)

    /** A reading came in. Returns the fix to record now, if any. */
    fun offer(fix: GpsFix): PickedFix? {
        val rank = rank(fix)
        val seen = seenNs[rank]
        if (seen == null || fix.timeNs > seen) seenNs[rank] = fix.timeNs

        val previous = last
        if (previous != null && fix.timeNs - previous.timeNs < MIN_SPACING_NS) return null

        val betterIsAlive = (rank + 1..3).any { r ->
            seenNs[r]?.let { fix.timeNs - it < SOURCE_ALIVE_NS } ?: false
        }
        if (!betterIsAlive) return pick(fix)

        val h = held
        if (h == null || rank >= rank(h)) held = fix
        return null
    }

    /** Called a few times a second: sends the held fix if one is overdue. */
    fun tick(nowNs: Long): PickedFix? {
        val previous = last ?: return null
        val fix = held ?: return null
        val wait = if (rank(fix) == RANK_COARSE) COARSE_WAIT_NS else OVERDUE_NS
        return if (nowNs - previous.timeNs >= wait) pick(fix) else null
    }

    fun reset() {
        last = null
        held = null
        seenNs.fill(null)
    }

    private fun rank(fix: GpsFix): Int {
        val good = fix.accuracyM == null || fix.accuracyM <= MAX_FIX_ERROR_M
        return when {
            good && fix.fromChip && fix.speed != null -> RANK_CHIP
            good -> RANK_FUSED
            fix.speed != null -> RANK_ROUGH
            else -> RANK_COARSE
        }
    }

    private fun pick(fix: GpsFix): PickedFix {
        val previous = last
        var speed = fix.speed
        var bearing = fix.bearing
        if (previous != null && (speed == null || bearing == null)) {
            val metres = metres(previous, fix)
            val seconds = (fix.timeNs - previous.timeNs) / 1e9
            if (speed == null) {
                // Faster than ~200 km/h is a rough fix jumping, not driving.
                // Then the last known speed is a better guess than zero.
                val worked = (metres / seconds).toFloat()
                speed = if (worked < MAX_SPEED_MPS) worked else previous.speed
            }
            if (bearing == null) {
                bearing = if (metres > 5) bearing(previous, fix) else previous.bearing
            }
        }
        val picked = PickedFix(
            fix.timeNs, fix.latitude, fix.longitude, speed ?: 0f, bearing ?: 0f,
            fix.accuracyM, fix.speed != null
        )
        last = picked
        held = null
        return picked
    }

    private fun rad(d: Double) = d * PI / 180

    private fun metres(a: PickedFix, b: GpsFix): Double {
        val dLat = rad(b.latitude - a.latitude)
        val dLon = rad(b.longitude - a.longitude)
        val h = sin(dLat / 2) * sin(dLat / 2) +
            cos(rad(a.latitude)) * cos(rad(b.latitude)) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * 6371000.0 * asin(sqrt(h.coerceAtMost(1.0)))
    }

    private fun bearing(a: PickedFix, b: GpsFix): Float {
        val dLon = rad(b.longitude - a.longitude)
        val y = sin(dLon) * cos(rad(b.latitude))
        val x = cos(rad(a.latitude)) * sin(rad(b.latitude)) -
            sin(rad(a.latitude)) * cos(rad(b.latitude)) * cos(dLon)
        return ((atan2(y, x) * 180 / PI + 360) % 360).toFloat()
    }

    private companion object {
        const val RANK_COARSE = 0 // cell tower / Wi-Fi guess: no speed, far off
        const val RANK_ROUGH = 1 // more than MAX_FIX_ERROR_M off
        const val RANK_FUSED = 2
        const val RANK_CHIP = 3 // its speed is measured directly, without lag

        const val MAX_FIX_ERROR_M = 30f
        const val MAX_SPEED_MPS = 55f

        /** Fixes closer than this are extra; allows for a jittery 1 Hz. */
        const val MIN_SPACING_NS = 800_000_000L

        /** A source silent for this long no longer holds others back. */
        const val SOURCE_ALIVE_NS = 2_500_000_000L

        /** The better source missed its turn: use the held fix. */
        const val OVERDUE_NS = 1_600_000_000L

        /** Coarse guesses can be 100s of metres off: a last resort. */
        const val COARSE_WAIT_NS = 3_000_000_000L
    }
}
