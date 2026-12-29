package io.github.sudharamachandranrajeev.omadsp.mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class SessionRackTest {
    private class Fake : SessionEffect {
        var applies = 0
        var releases = 0
        var broken = false
        var releaseFailure = false
        override fun apply(curve: Curve) {
            check(curve.enabled)
            applies++
            check(!broken)
        }
        override fun release() {
            releases++
            check(!releaseFailure)
        }
    }

    @Test fun curveRejectsInvalidGains() {
        for (gains in listOf(
            listOf(1.0), List(10) { Double.NaN }, List(10) { -15.01 },
            List(10) { 15.01 }, List(10) { Double.POSITIVE_INFINITY }
        )) assertThrows(IllegalArgumentException::class.java) { Curve(gains = gains) }
    }

    @Test fun deviceRangeAndMillibelConversion() {
        val flat = Curve()
        assertEquals(0, flat.level(1000000, -1500, 1500).toInt())
        val cut = Curve(gains = List(10) { -2.75 })
        assertEquals(-275, cut.level(1000000, -1500, 1500).toInt())
        assertEquals(-200, cut.level(1000000, -200, 200).toInt())
        assertThrows(IllegalArgumentException::class.java) { cut.level(0, -200, 200) }
        assertThrows(IllegalArgumentException::class.java) { cut.level(1, 20, 200) }
        assertThrows(IllegalArgumentException::class.java) { cut.level(1, 0, 0) }
    }

    @Test fun interpolationAndHeadroomNeverBoost() {
        val c = Curve(gains = List(10) { it - 4.0 })
        assertEquals(-900, c.level(10_000, -1500, 1500).toInt())
        assertEquals(-450, c.level(704_273, -1500, 1500).toInt())
        assertEquals(0, c.level(20_000_000, -1500, 1500).toInt())
        val peaked = Curve(gains = listOf(15.0) + List(9) { -15.0 })
        for (hz in listOf(20, 31, 65, 1000, 4000, 16000, 20000)) {
            assertTrue(peaked.level(hz * 1000, -900, 900).toInt() in -900..0)
        }
    }

    @Test fun onlyPositiveMatchingSessions() {
        val fake = Fake()
        var created = 0
        val rack = SessionRack({ created++; fake }, {})
        rack.open(0, "player")
        rack.open(-1, "player")
        rack.open(1, " ")
        rack.open(1, "x".repeat(256))
        assertEquals(0, created)
        rack.open(1, "player")
        rack.open(1, "player")
        rack.open(1, "wrong")
        rack.close(1, "wrong")
        assertEquals(1, created)
        assertEquals(1, rack.sessions)
        assertEquals(1, rack.active)
        rack.close(1, "player")
        rack.close(1, "player")
        assertEquals(1, fake.releases)
        assertEquals(0, rack.sessions)
    }

    @Test fun bypassAndStaleLossCannotDropNewHandle() {
        val handles = mutableListOf<Fake>()
        val rack = SessionRack({ Fake().also { handles.add(it) } }, {})
        rack.update(Curve(enabled = false))
        rack.open(3, "p")
        assertEquals(0, handles.size)
        assertEquals(1, rack.sessions)
        assertNull(rack.error)
        rack.update(Curve())
        rack.update(Curve(gains = List(10) { -2.0 }))
        assertEquals(2, handles.first().applies)
        rack.update(Curve(enabled = false))
        assertEquals(1, handles.first().releases)
        rack.update(Curve())
        rack.lost(3, handles.first())
        assertEquals(1, rack.active)
        rack.lost(3, handles.last())
        assertEquals(0, rack.active)
        assertEquals(1, handles.last().releases)
        assertNotNull(rack.error)
    }

    @Test fun creationFailureAndUpdateFailureRecover() {
        var first = true
        val fake = Fake()
        val rack = SessionRack({
            if (first) {
                first = false
                throw UnsupportedOperationException()
            }
            fake
        }, {})
        rack.open(42, "p")
        assertNotNull(rack.error)
        rack.open(42, "p")
        assertNull(rack.error)
        fake.broken = true
        rack.update(Curve())
        assertEquals(1, fake.releases)
        assertNotNull(rack.error)
        rack.close(42, "p")
        assertNull(rack.error)
    }

    @Test fun boundedHandlesAndBestEffortShutdown() {
        val handles = mutableListOf<Fake>()
        val rack = SessionRack({ Fake().also { handles.add(it) } }, {})
        for (id in 1..9) rack.open(id, "player")
        assertEquals(8, handles.size)
        handles.first().releaseFailure = true
        rack.clear()
        rack.clear()
        assertEquals(0, rack.active)
        assertEquals(0, rack.sessions)
        assertTrue(handles.all { it.releases == 1 })
    }

    @Test fun failedSlotIsEvictedBeforeAnActiveSession() {
        val handles = mutableMapOf<Int, Fake>()
        val rack = SessionRack({ id ->
            if (id == 5) throw UnsupportedOperationException()
            Fake().also { handles[id] = it }
        }, {})
        for (id in 1..8) rack.open(id, "p")
        assertEquals(7, rack.active)
        rack.open(9, "new")
        assertEquals(8, rack.active)
        assertEquals(8, rack.sessions)
        assertNull(rack.error)
        assertTrue(handles.values.all { it.releases == 0 })
        rack.close(9, "new")
        assertEquals(1, handles.getValue(9).releases)
    }

    @Test fun stopThenStartSurvivesOldDestroyAndNotificationStop() {
        val a = Fake()
        val b = Fake()
        val life = ListeningCycle<Fake> { it.release() }
        val first = requireNotNull(life.begin())
        assertTrue(life.starting)
        assertTrue(life.attach(first, a))
        assertTrue(life.retire(first))
        assertEquals(1, a.releases)
        val second = requireNotNull(life.begin())
        assertTrue(!life.destroyed(first, a))
        assertTrue(!life.attach(first, a))
        assertTrue(life.starting)
        assertTrue(life.attach(second, b))
        assertTrue(!life.retire(first))
        assertTrue(!life.destroyed(first, a))
        assertTrue(life.owner === b && life.requested && !life.starting)
        assertEquals(0, b.releases)
        assertTrue(life.destroyed(second, b))
        assertTrue(!life.requested && !life.starting && life.owner == null)
        assertEquals(1, b.releases)
        assertNotNull(life.begin())
    }

    @Test fun stopBeforeAttachAndStopWhileBypassed() {
        val effect = Fake()
        val rack = SessionRack({ effect }, {})
        val life = ListeningCycle<SessionRack> { it.clear() }
        val first = requireNotNull(life.begin())
        assertTrue(life.retire(first))
        val second = requireNotNull(life.begin())
        assertTrue(!life.attach(first, rack))
        assertTrue(life.attach(second, rack))
        rack.open(7, "p")
        rack.update(Curve(enabled = false))
        assertEquals(1, effect.releases)
        assertTrue(life.retire(second))
        assertEquals(0, rack.sessions)
        assertEquals(1, effect.releases)
    }
}
