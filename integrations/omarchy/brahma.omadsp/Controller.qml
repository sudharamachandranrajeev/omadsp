import QtQuick

// The button and panel share this single connection's state.
QtObject {
    id: root
    property var snapshot: null
    property bool online: false
    property bool overload: false
    property string problem: ""
    property int serial: 0
    property bool holding: false
    property int changing: 0
    property var pending: ({})
    property var queued: ({})
    readonly property bool ready: online && snapshot !== null
    readonly property string device: snapshot && snapshot.device
        ? (snapshot.device.description || snapshot.device.node) : "No output reported"
    readonly property string status: !ready ? "Disconnected" : !snapshot.enabled ? "Off"
        : snapshot.engine !== "running" ? (snapshot.engine === "no_server" ? "No PipeWire" : snapshot.engine)
        : snapshot.ab ? "Bypassed" : "Running"
    signal sendLine(string line)
    signal reconnect()

    function request(type, payload) {
        if (!online) return 0
        const id = ++serial
        pending[id] = type
        if (!watchdog.running) watchdog.start()
        sendLine(JSON.stringify({v: 1, id: id, type: type, payload: payload}) + "\n")
        return id
    }
    function link(up) {
        online = up
        pending = ({})
        queued = ({})
        changing = 0
        snapshot = null
        holding = false
        overload = false
        problem = ""
        batch.stop()
        watchdog.stop()
        if (up) {
            request("state.get", {})
            request("meter.subscribe", {level: "led"})
        }
    }
    function receive(line) {
        if (!online || !line.trim()) return
        try {
            const msg = JSON.parse(line)
            if (msg.v !== 1) throw new Error()
            const op = pending[msg.id]
            if (op) {
                delete pending[msg.id]
                if (msg.id === changing) changing = 0
                if (!Object.keys(pending).length) watchdog.stop()
                if (!msg.ok) {
                    problem = msg.error.message
                    return
                }
            }
            if (msg.event === "state.changed" || op === "state.get") {
                const s = msg.payload
                if (!s.working || !s.working.eq || !Array.isArray(s.presets)) throw new Error()
                if (snapshot && (s.preset !== snapshot.preset ||
                    s.working.eq.mode !== snapshot.working.eq.mode ||
                    s.working.eq.bands !== snapshot.working.eq.bands)) queued = ({})
                snapshot = s
                overload = !!s.overload
            } else if (msg.event === "overload") {
                overload = !!msg.payload.on
            }
        } catch (e) {
            problem = "Invalid response from omadspd"
        }
    }
    function command(type, payload) {
        if (!ready || changing) return
        flush()
        problem = ""
        request(type, payload)
    }
    function adjust(key, type, payload) {
        if (!ready || changing) return
        queued[key] = [type, payload]
        if (!batch.running) batch.start()
    }
    function flush() {
        batch.stop()
        const work = queued
        queued = ({})
        if (ready) for (const key of Object.keys(work)) request(work[key][0], work[key][1])
    }
    function step(direction) {
        if (!ready || changing || !direction) return
        if (snapshot.dirty || batch.running || Object.keys(pending).length) {
            problem = "Save edits or wait for changes before switching presets."
            return
        }
        problem = ""
        changing = request("preset.step", {delta: direction > 0 ? 1 : -1})
    }
    function wheel(delta, mode) {
        if (!delta) return
        if (mode === "presets") step(delta)
        else command("preamp.set", {delta: delta > 0 ? 0.5 : -0.5})
    }
    function hold(down) {
        if (down && ready && !holding && !changing) {
            holding = true
            request("dsp.abMomentary", {hold: true})
        } else if (!down && holding) {
            holding = false
            request("dsp.abMomentary", {hold: false})
        }
    }
    property Timer batch: Timer { interval: 50; onTriggered: root.flush() }
    property Timer watchdog: Timer {
        interval: 5000
        onTriggered: {
            if (Object.keys(root.pending).length) {
                root.link(false)
                root.reconnect()
            }
        }
    }
}
