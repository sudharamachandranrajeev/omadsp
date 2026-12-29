import QtQuick
import QtTest
import "../omarchy/brahma.omadsp" as Plugin

TestCase {
    id: suite
    name: "QuickControls"
    width: 410
    height: 640
    visible: true
    when: windowShown
    property var sent: []
    Plugin.Controller {
        id: dsp
        onSendLine: function(line) {
            suite.sent.push(JSON.parse(line))
        }
    }
    Rectangle { anchors.fill: parent; color: "#121212" }
    Plugin.Controls {
        id: panel
        x: 15
        y: 15
        width: 380
        controller: dsp
        foreground: "#eeeeee"
        background: "#121212"
        accent: "#beef70"
        urgent: "#ff4400"
        unit: 10
    }
    function state(dirty, ab) {
        return {enabled:true, ab:ab, dirty:dirty, preset:"Flat", engine:"running",
            device:{description:"Test output"}, presets:[{name:"Flat"}],
            working:{eq:{mode:"graphic",bands:5,range:[40,10240],gains:[0,1,2,3,4]}, preamp:{db:0,auto:true},
                     tone:{bass:{db:0},treble:{db:0}}, limiter:{ceiling_dbtp:-1,release_ms:10}}}
    }
    function reply(id, payload) {
        dsp.receive(JSON.stringify({v:1,id:id,ok:true,payload:payload}))
    }
    function update(dirty, ab) {
        dsp.receive(JSON.stringify({v:1,event:"state.changed",payload:state(dirty,ab)}))
    }
    function init() {
        sent = []
        dsp.link(true)
        compare(sent[0].type,"state.get")
        compare(sent[1].payload.level,"led")
        reply(sent[0].id,state(false,false))
        reply(sent[1].id,{level:"led"})
        sent = []
    }
    function cleanup() { dsp.link(false) }
    function test_panel() {
        tryVerify(function() { return panel.implicitHeight > 300 }, 1000)
        compare(dsp.status,"Running")
        compare(dsp.device,"Test output")
        mouseClick(panel,70,80,Qt.LeftButton)
        compare(sent[0].type,"dsp.toggle")
        dsp.receive('{"v":1,"event":"overload","payload":{"on":true}}')
        verify(dsp.overload)
    }
    function test_temporaryBypass() {
        dsp.hold(true)
        dsp.hold(true)
        dsp.hold(false)
        compare(sent.length,2)
        compare(sent[0].payload.hold,true)
        compare(sent[1].payload.hold,false)
        compare(sent[0].type,"dsp.abMomentary")
        compare(sent[1].type,"dsp.abMomentary")
        update(false,true)
        dsp.hold(true)
        dsp.link(false)
        dsp.hold(false)
        compare(sent.length,3)
        dsp.link(true)
        update(false,true)
        compare(dsp.status,"Bypassed")
    }
    function test_graphic_band() {
        compare(panel.frequency,40)
        panel.selectedBand = 2
        compare(Math.round(panel.frequency),640)
        panel.selectedBand = 27
        compare(panel.index,4)
        panel.selectedBand = 0
    }
    function test_scroll_and_presets() {
        dsp.wheel(-120,"preamp")
        compare(sent[0].payload.delta,-0.5)
        dsp.step(1)
        compare(sent.length,1)
        reply(sent[0].id,{})
        update(true,false)
        dsp.step(1)
        compare(sent.length,1)
        update(false,false)
        dsp.wheel(120,"presets")
        compare(sent[1].type,"preset.step")
        compare(sent[1].payload.delta,1)
        dsp.step(-1)
        compare(sent.length,2)
        dsp.receive(JSON.stringify({v:1,id:sent[1].id,ok:false,error:{message:"Busy"}}))
        compare(dsp.problem,"Busy")
        compare(dsp.changing,0)
    }
    function test_slider_order_and_disconnect() {
        dsp.adjust("gain","preamp.set",{db:1})
        dsp.adjust("gain","preamp.set",{db:3})
        dsp.command("dsp.toggle",{})
        compare(sent.length,2)
        compare(sent[0].payload.db,3)
        compare(sent[1].type,"dsp.toggle")
        dsp.adjust("gain","preamp.set",{db:7})
        dsp.link(false)
        dsp.wheel(120,"preamp")
        dsp.link(true)
        dsp.flush()
        compare(sent.length,4)
        verify(!dsp.ready)
        dsp.receive("malformed")
        verify(dsp.problem.length>0)
        update(false,false)
        verify(dsp.ready)
    }
}
