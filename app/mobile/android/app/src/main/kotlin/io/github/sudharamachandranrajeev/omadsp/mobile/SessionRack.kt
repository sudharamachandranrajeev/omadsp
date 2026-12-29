package io.github.sudharamachandranrajeev.omadsp.mobile

import kotlin.math.floor
import kotlin.math.ln
import kotlin.math.roundToInt

internal data class Curve(
    val enabled: Boolean = true,
    val gains: List<Double> = List(10) { 0.0 }
) {
    init {
        require(gains.size == 10 && gains.all { it.isFinite() && it in -15.0..15.0 })
    }

    // Device center frequencies are in mHz, levels in millibels (100 per dB).
    fun level(milliHz: Int, low: Short, high: Short): Short {
        require(milliHz > 0 && low <= 0 && high >= 0 && low < high)
        val x = (9 * ln(milliHz / 31000.0) / ln(16000.0 / 31)).coerceIn(0.0, 9.0)
        val left = floor(x).toInt()
        val a = gains[left]
        val b = gains[minOf(9, left + 1)]
        val headroom = maxOf(0.0, gains.maxOrNull()!!)
        val level = (100 * (a + (b - a) * (x - left) - headroom)).roundToInt()
        return level.coerceIn(low.toInt(), 0).toShort()
    }
}

internal interface SessionEffect {
    fun apply(curve: Curve)
    fun release()
}

/** A late callback can retire only the exact request that created it. Main thread only. */
internal class ListeningCycle<T : Any>(private val release: (T) -> Unit) {
    var token: String? = null
        private set
    var owner: T? = null
        private set
    val requested get() = token != null
    val starting get() = requested && owner == null

    fun begin(): String? {
        if (requested) return null
        return java.util.UUID.randomUUID().toString().also { token = it }
    }

    fun attach(generation: String?, service: T): Boolean {
        if (!starting || token != generation) return false
        owner = service
        return true
    }

    fun retire(generation: String?): Boolean {
        if (generation == null || token != generation) return false
        val old = owner
        token = null
        owner = null
        if (old != null) release(old)
        return true
    }

    fun destroyed(generation: String?, service: T): Boolean =
        owner === service && retire(generation)
}

/** Main-thread only. Failed sessions can retry on a new open or a user edit. */
internal class SessionRack(
    private val create: (Int) -> SessionEffect,
    private val changed: () -> Unit
) {
    private class Entry(val owner: String, var effect: SessionEffect? = null)
    private val entries = mutableMapOf<Int, Entry>()
    private var curve = Curve()
    val sessions get() = entries.size
    val active get() = entries.values.count { it.effect != null }
    val error: String?
        get() = if (curve.enabled && active < sessions)
            "A player did not grant EQ control. Check other effects or restart playback."
        else null

    fun open(id: Int, owner: String) {
        if (id <= 0 || owner.isBlank() || owner.length > 255) return
        val previous = entries[id]
        if (previous != null && (previous.owner != owner || previous.effect != null)) return
        if (previous == null && entries.size >= 8) {
            val stale = entries.entries.firstOrNull { it.value.effect == null } ?: return
            entries.remove(stale.key)
        }
        val entry = previous ?: Entry(owner).also { entries[id] = it }
        configure(id, entry)
        changed()
    }

    fun close(id: Int, owner: String) {
        val entry = entries[id] ?: return
        if (entry.owner != owner) return
        entries.remove(id)
        detach(entry)
        changed()
    }

    fun lost(id: Int, effect: SessionEffect) {
        val entry = entries[id] ?: return
        if (entry.effect !== effect) return
        detach(entry)
        changed()
    }

    fun update(next: Curve) {
        curve = next
        entries.forEach { (id, entry) -> configure(id, entry) }
        changed()
    }

    fun clear() {
        val old = entries.values.toList()
        entries.clear()
        old.forEach(::detach)
        changed()
    }

    private fun configure(id: Int, entry: Entry) {
        if (!curve.enabled) {
            detach(entry)
            return
        }
        try {
            val effect = entry.effect ?: create(id).also { entry.effect = it }
            effect.apply(curve)
        } catch (_: RuntimeException) {
            detach(entry)
        }
    }

    private fun detach(entry: Entry) {
        val effect = entry.effect ?: return
        entry.effect = null
        try {
            effect.release()
        } catch (_: RuntimeException) {
            // A dead media server must not prevent release of the remaining handles.
        }
    }
}
