pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as Basic

Column {
    id: view
    required property Controller controller
    required property color foreground
    required property color background
    required property color accent
    required property color urgent
    required property int unit
    signal openEditor()
    readonly property var snap: controller.snapshot
    readonly property var work: snap ? snap.working : null
    property int selectedBand: 0
    readonly property bool graphic: !!work && work.eq.mode === "graphic" && !!work.eq.gains && !!work.eq.range
    readonly property int index: graphic ? Math.min(selectedBand, work.eq.bands - 1) : 0
    readonly property real frequency: graphic ? work.eq.range[0] * Math.pow(
        work.eq.range[1] / work.eq.range[0], index / (work.eq.bands - 1)) : 0
    readonly property color track: Qt.tint(background, Qt.alpha(foreground, 0.16))
    spacing: unit

    component Caption: Text {
        color: view.foreground
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.pixelSize: Math.round(view.unit * 1.35)
    }

    component Action: Basic.Button {
        id: actionButton
        property bool highlightedState: false
        height: view.unit * 3.4
        background: Rectangle {
            radius: view.unit * 0.7
            color: actionButton.down || actionButton.highlightedState ? view.accent : view.track
            border.width: actionButton.hovered || actionButton.visualFocus ? 1 : 0
            border.color: view.accent
        }
        contentItem: Caption {
            text: actionButton.text
            color: actionButton.down || actionButton.highlightedState ? view.background : view.foreground
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
    }

    component Fader: Basic.Slider {
        id: slider
        required property string title
        property string suffix: " dB"
        width: view.width
        height: view.unit * 4.4
        stepSize: 0.1
        padding: view.unit * 0.6
        Accessible.name: title
        background: Item {
            width: slider.width
            height: slider.height
            Caption { text: slider.title }
            Caption {
                anchors.right: parent.right
                text: slider.value.toFixed(slider.stepSize < 0.1 ? 2 : 1) + slider.suffix
                color: view.accent
            }
            Rectangle {
                x: slider.leftPadding
                y: slider.height * 0.73
                width: slider.availableWidth
                height: Math.max(3, view.unit * 0.36)
                radius: height / 2
                color: view.track
                Rectangle {
                    width: parent.width * slider.visualPosition
                    height: parent.height
                    radius: parent.radius
                    color: view.accent
                }
            }
        }
        handle: Rectangle {
            width: view.unit * 1.2
            height: width
            radius: width / 2
            color: view.foreground
            x: slider.leftPadding + slider.visualPosition * (slider.availableWidth - width)
            y: slider.height * 0.73 - height / 2 + 2
        }
        onPressedChanged: if (!pressed) view.controller.flush()
    }

    Row {
        width: parent.width
        Caption { width: parent.width / 2; text: "OmaDSP"; font.bold: true; font.pixelSize: view.unit * 1.8 }
        Caption {
            width: parent.width / 2
            horizontalAlignment: Text.AlignRight
            text: view.controller.overload ? "Overload" : view.controller.status
            color: view.controller.overload ? view.urgent : view.accent
        }
    }
    Caption {
        width: parent.width
        text: view.snap ? view.controller.device : "Start omadspd to connect"
    }
    Caption {
        width: parent.width
        visible: text.length > 0
        wrapMode: Text.Wrap
        color: view.urgent
        text: view.controller.problem || (view.snap && view.snap.error) || ""
    }
    Column {
        width: parent.width
        visible: !!view.work
        enabled: view.controller.ready && !view.controller.changing
        spacing: view.unit
        Row {
            spacing: view.unit
            Action {
                width: (view.width - view.unit) / 2
                text: highlightedState ? "DSP on" : "DSP off"
                highlightedState: !!view.snap && view.snap.enabled
                onClicked: view.controller.command("dsp.toggle", {})
            }
            Action {
                width: (view.width - view.unit) / 2
                text: "A/B bypass"
                highlightedState: !!view.snap && view.snap.ab
                onClicked: view.controller.command("dsp.abHold", {hold: !view.snap.ab})
            }
        }
        Row {
            spacing: view.unit
            Action { text: "‹"; width: view.unit * 4; Accessible.name: "Previous preset"; onClicked: view.controller.step(-1) }
            Caption {
                width: view.width - 10 * view.unit
                anchors.verticalCenter: parent.verticalCenter
                horizontalAlignment: Text.AlignHCenter
                text: view.snap ? view.snap.preset + (view.snap.dirty ? " •" : "") : ""
            }
            Action { text: "›"; width: view.unit * 4; Accessible.name: "Next preset"; onClicked: view.controller.step(1) }
        }
        Row {
            visible: view.graphic
            spacing: view.unit
            Action {
                width: view.unit * 4
                text: "−"
                Accessible.name: "Previous EQ band"
                enabled: view.index > 0
                onClicked: view.selectedBand = view.index - 1
            }
            Fader {
                width: view.width - view.unit * 10
                title: "EQ · " + Math.round(view.frequency) + " Hz"
                from: -15; to: 15
                value: view.graphic ? view.work.eq.gains[view.index] : 0
                onMoved: view.controller.adjust("band" + view.index, "band.set", {index: view.index, g: value})
            }
            Action {
                width: view.unit * 4
                text: "+"
                Accessible.name: "Next EQ band"
                enabled: view.graphic && view.index < view.work.eq.bands - 1
                onClicked: view.selectedBand = view.index + 1
            }
        }
        Fader {
            title: "Preamp"
            from: -24; to: 12
            value: view.work ? view.work.preamp.db : 0
            onMoved: view.controller.adjust("gain", "preamp.set", {db: value})
        }
        Action {
            width: view.width
            highlightedState: !!view.work && view.work.preamp.auto
            text: "Auto headroom  ·  " + (highlightedState ? "On" : "Off")
            onClicked: view.controller.command("preamp.set", {auto: !highlightedState})
        }
        Repeater {
            model: ["bass", "treble"]
            Fader {
                required property string modelData
                title: modelData === "bass" ? "Bass" : "Treble"
                from: -12; to: 12
                value: view.work ? view.work.tone[modelData].db : 0
                onMoved: {
                    let change = {}
                    change[modelData] = {db: value}
                    view.controller.adjust(modelData, "tone.set", change)
                }
            }
        }
        Fader {
            title: "Limiter ceiling"
            suffix: " dBTP"
            from: -12; to: 0
            value: view.work ? view.work.limiter.ceiling_dbtp : -1
            onMoved: view.controller.adjust("ceiling", "limiter.set", {ceiling_dbtp: value})
        }
        Fader {
            title: "Release"
            suffix: " ms"
            from: 0.25; to: 20; stepSize: 0.05
            value: view.work ? view.work.limiter.release_ms : 10
            onMoved: view.controller.adjust("release", "limiter.set", {release_ms: value})
        }
    }
    Action { width: view.width; text: "Open full equalizer"; onClicked: view.openEditor() }
}
