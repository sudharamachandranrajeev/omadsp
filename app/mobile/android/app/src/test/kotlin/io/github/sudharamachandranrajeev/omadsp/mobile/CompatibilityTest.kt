package io.github.sudharamachandranrajeev.omadsp.mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Exercises session bookkeeping with fake effect handles. Device effects are not invoked. */
class CompatibilityTest {
    private class Handle : SessionEffect {
        val curves = mutableListOf<Curve>()
        var releases = 0
        var rejectApply = false
        var rejectRelease = false

        override fun apply(curve: Curve) {
            check(curve.enabled)
            check(releases == 0)
            check(!rejectApply)
            curves.add(curve)
        }

        override fun release() {
            releases++
            check(!rejectRelease)
        }
    }

    private class Fixture {
        val handles = mutableMapOf<Int, MutableList<Handle>>()
        val rejectedIds = mutableSetOf<Int>()
        val rack = SessionRack({ id ->
            check(id !in rejectedIds)
            Handle().also { handles.getOrPut(id) { mutableListOf() }.add(it) }
        }, {})

        fun latest(id: Int): Handle = handles.getValue(id).last()
    }

    private val adjusted = Curve(gains = List(10) { -3.0 + it * 0.5 })

    @Test fun interruptedPlayerRecoversWithoutRecreatingOtherPlayers() {
        val f = Fixture()
        f.rack.open(17, "fixture.player.alpha")
        f.rack.open(18, "fixture.player.beta")
        val interrupted = f.latest(17)
        val unaffected = f.latest(18)

        f.rack.lost(17, interrupted)
        assertEquals(2, f.rack.sessions)
        assertEquals(1, f.rack.active)
        assertNotNull(f.rack.error)
        assertEquals(1, interrupted.releases)
        assertEquals(0, unaffected.releases)

        f.rack.update(adjusted)
        assertEquals(2, f.rack.active)
        assertNull(f.rack.error)
        assertEquals(2, f.handles.getValue(17).size)
        assertEquals(1, f.handles.getValue(18).size)
        assertEquals(listOf(adjusted), f.latest(17).curves)
        assertEquals(listOf(Curve(), adjusted), unaffected.curves)
        assertEquals(0, unaffected.releases)
    }

    @Test fun recycledSessionIdKeepsNewOwnerAfterLateLossAndOldOwnerClose() {
        val f = Fixture()
        f.rack.open(31, "fixture.player.alpha")
        val old = f.latest(31)
        f.rack.close(31, "fixture.player.alpha")
        f.rack.open(31, "fixture.player.beta")
        val replacement = f.latest(31)

        f.rack.lost(31, old)
        f.rack.close(31, "fixture.player.alpha")
        f.rack.open(31, "fixture.player.alpha")
        assertEquals(1, f.rack.sessions)
        assertEquals(1, f.rack.active)
        assertEquals(2, f.handles.getValue(31).size)
        assertEquals(1, old.releases)
        assertEquals(0, replacement.releases)

        f.rack.close(31, "fixture.player.beta")
        f.rack.open(31, "fixture.player.beta")
        f.rack.lost(31, replacement)
        assertEquals(1, f.rack.active)
        assertEquals(1, replacement.releases)
        assertEquals(0, f.latest(31).releases)
        assertNull(f.rack.error)
    }

    @Test fun onePlayerCreationAndAnotherPlayerUpdateFailureRemainIndependent() {
        val f = Fixture()
        f.rejectedIds.add(42)
        f.rack.open(41, "fixture.player.alpha")
        f.rack.open(42, "fixture.player.beta")
        f.rack.open(43, "fixture.player.gamma")
        val stable = f.latest(41)
        val failedUpdate = f.latest(43)
        failedUpdate.rejectApply = true

        f.rack.update(adjusted)
        assertEquals(3, f.rack.sessions)
        assertEquals(1, f.rack.active)
        assertNotNull(f.rack.error)
        assertEquals(listOf(Curve(), adjusted), stable.curves)
        assertEquals(1, failedUpdate.releases)
        assertFalse(f.handles.containsKey(42))

        f.rejectedIds.remove(42)
        f.rack.open(42, "fixture.player.beta")
        assertEquals(2, f.rack.active)
        assertNotNull(f.rack.error)
        f.rack.open(43, "fixture.player.gamma")
        assertEquals(3, f.rack.active)
        assertNull(f.rack.error)
        assertEquals(listOf(adjusted), f.latest(42).curves)
        assertEquals(listOf(adjusted), f.latest(43).curves)
        assertEquals(0, stable.releases)
    }

    @Test fun bypassAcrossPlayerExitAndReconnectAppliesLatestCurveOnlyToCurrentSessions() {
        val f = Fixture()
        f.rack.open(51, "fixture.player.alpha")
        val exited = f.latest(51)
        val bypass = adjusted.copy(enabled = false)
        f.rack.update(bypass)
        f.rack.close(51, "fixture.player.alpha")
        f.rack.open(52, "fixture.player.beta")
        f.rack.open(53, "fixture.player.gamma")
        f.rack.close(53, "fixture.player.gamma")

        assertEquals(1, exited.releases)
        assertEquals(1, f.rack.sessions)
        assertEquals(0, f.rack.active)
        assertNull(f.rack.error)
        assertFalse(f.handles.containsKey(52))
        assertFalse(f.handles.containsKey(53))

        f.rack.update(bypass.copy(enabled = true))
        assertEquals(1, f.rack.active)
        assertEquals(listOf(adjusted), f.latest(52).curves)
        assertEquals(1, f.handles.getValue(51).size)
        assertFalse(f.handles.containsKey(53))
        assertNull(f.rack.error)
    }

    @Test fun interruptedServiceShutdownReleasesHealthyHandlesAndRejectsStaleLifecycleCallbacks() {
        val first = Fixture()
        val cycle = ListeningCycle<SessionRack> { it.clear() }
        val oldGeneration = requireNotNull(cycle.begin())
        assertTrue(cycle.attach(oldGeneration, first.rack))
        first.rack.open(61, "fixture.player.alpha")
        first.rack.open(62, "fixture.player.beta")
        first.rejectedIds.add(63)
        first.rack.open(63, "fixture.player.gamma")
        first.latest(61).rejectRelease = true

        assertTrue(cycle.destroyed(oldGeneration, first.rack))
        assertFalse(cycle.requested)
        assertNull(cycle.owner)
        assertEquals(0, first.rack.sessions)
        assertEquals(0, first.rack.active)
        assertNull(first.rack.error)
        assertEquals(1, first.latest(61).releases)
        assertEquals(1, first.latest(62).releases)

        val second = Fixture()
        val newGeneration = requireNotNull(cycle.begin())
        assertTrue(cycle.attach(newGeneration, second.rack))
        second.rack.open(61, "fixture.player.alpha")
        assertFalse(cycle.retire(oldGeneration))
        assertFalse(cycle.destroyed(oldGeneration, first.rack))
        second.rack.lost(61, first.latest(61))
        assertTrue(cycle.owner === second.rack)
        assertEquals(1, second.rack.active)
        assertEquals(0, second.latest(61).releases)

        assertTrue(cycle.retire(newGeneration))
        assertEquals(0, second.rack.sessions)
        assertEquals(1, second.latest(61).releases)
        assertFalse(cycle.destroyed(newGeneration, second.rack))
        assertEquals(1, second.latest(61).releases)
    }
}
