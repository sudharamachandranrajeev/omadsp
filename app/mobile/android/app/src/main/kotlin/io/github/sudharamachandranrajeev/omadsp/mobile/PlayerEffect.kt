package io.github.sudharamachandranrajeev.omadsp.mobile

import android.media.audiofx.AudioEffect
import android.media.audiofx.Equalizer

/** Never enable a shared EQ that was already enabled when we attached. */
internal class PlayerEffect(
    session: Int,
    private val lost: (PlayerEffect) -> Unit
) : SessionEffect {
    private val eq = Equalizer(0, session.also { require(it > 0) })
    private var original: ShortArray? = null
    private var lostControl = false
    private var owned = false

    override fun apply(curve: Curve) {
        check(curve.enabled && !lostControl && eq.hasControl())
        if (original == null) {
            check(!eq.enabled)
            val count = eq.numberOfBands.toInt()
            check(count in 1..64)
            val old = ShortArray(count) { eq.getBandLevel(it.toShort()) }
            eq.setControlStatusListener { _, granted ->
                if (!granted) {
                    lostControl = true
                    lost(this)
                }
            }
            original = old
        }
        val range = eq.bandLevelRange
        val target = ShortArray(original!!.size) {
            curve.level(eq.getCenterFreq(it.toShort()), range[0], range[1])
        }
        for (i in target.indices) {
            check(eq.hasControl())
            eq.setBandLevel(i.toShort(), target[i])
        }
        check(eq.hasControl())
        check(eq.setEnabled(true) == AudioEffect.SUCCESS)
        owned = true
        check(eq.enabled)
    }

    override fun release() {
        try {
            eq.setControlStatusListener(null)
            val old = original ?: return
            if (lostControl || !eq.hasControl()) return
            if (owned) eq.setEnabled(false)
            for (i in old.indices) {
                if (!eq.hasControl()) break
                eq.setBandLevel(i.toShort(), old[i])
            }
        } finally {
            eq.release()
        }
    }
}
