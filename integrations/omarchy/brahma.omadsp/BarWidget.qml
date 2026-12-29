import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import qs.Ui

Panel {
    id: root
    moduleName: "brahma.omadsp"
    ipcTarget: moduleName
    implicitWidth: button.implicitWidth
    implicitHeight: button.implicitHeight

    readonly property string runtime: Quickshell.env("XDG_RUNTIME_DIR") || ""
    readonly property string endpoint: Quickshell.env("OMADSP_SOCKET") ||
        (runtime ? runtime + "/omadsp/omadsp.sock" : "")

    Controller {
        id: dsp
        onSendLine: function(line) {
            if (wire.connected) {
                wire.write(line)
                wire.flush()
            }
        }
        onReconnect: {
            wire.connected = false
            retry.restart()
        }
    }
    Timer {
        id: retry
        interval: 2500
        onTriggered: if (root.endpoint && !wire.connected) wire.connected = true
    }
    Socket {
        id: wire
        path: root.endpoint
        parser: SplitParser {
            splitMarker: "\n"
            onRead: function(data) { dsp.receive(data) }
        }
        onConnectedChanged: {
            dsp.link(connected)
            if (connected) retry.stop()
            else retry.restart()
        }
        onError: retry.restart()
    }
    Component.onCompleted: if (endpoint) wire.connected = true
    Component.onDestruction: dsp.hold(false)

    BarIconButton {
        id: button
        bar: root.bar
        tooltipText: dsp.ready ? dsp.snapshot.preset + " · " + dsp.device + " · " + dsp.status
            + (dsp.overload ? " · Overload" : "") + (dsp.problem ? " · " + dsp.problem : "")
            : "OmaDSP · Start omadspd"
        onPressed: function(mouseButton) {
            if (mouseButton === Qt.LeftButton) root.toggle()
            else if (mouseButton === Qt.RightButton) dsp.command("dsp.toggle", {})
        }
        onWheelMoved: function(delta) { dsp.wheel(delta, root.setting("scroll", "preamp")) }
        TapHandler {
            acceptedButtons: Qt.MiddleButton
            onPressedChanged: dsp.hold(pressed)
        }
        iconComponent: Item {
            opacity: dsp.ready && dsp.snapshot.enabled ? 1 : 0.45
            Row {
                anchors.centerIn: parent
                spacing: Math.max(1, Math.round(parent.width / 12))
                Repeater {
                    model: [0.32, 0.75, 1, 0.58, 0.34]
                    Rectangle {
                        required property real modelData
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(2, Math.round(button.iconSize / 8))
                        height: Math.round(button.iconSize * modelData)
                        radius: width / 2
                        border.color: dsp.overload ? Commons.Color.urgent : button.foreground
                        color: dsp.ready && dsp.snapshot.ab ? "transparent" : border.color
                    }
                }
            }
        }
    }

    KeyboardPanel {
        id: popup
        anchorItem: button
        owner: root
        bar: root.bar
        open: root.opened
        focusTarget: keys
        contentWidth: popup.fittedContentWidth(Commons.Style.space(384))
        contentHeight: popup.fittedContentHeight(body.implicitHeight)

        PanelKeyCatcher {
            id: keys
            anchors.fill: parent
            onCloseRequested: root.close()
            onTabRequested: function(direction) { root.switchPanel(direction) }
            onActivateRequested: dsp.command("dsp.toggle", {})
            onMoveRequested: function(dx, dy) {
                if (dx) dsp.step(dx)
                else dsp.wheel(-dy, "preamp")
            }
            onTextKey: function(t) {
                if (t.toLowerCase() === "b" && dsp.ready)
                    dsp.command("dsp.abHold", {hold: !dsp.snapshot.ab})
            }
            Flickable {
                anchors.fill: parent
                clip: true
                contentWidth: width
                contentHeight: body.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                Controls {
                    id: body
                    width: parent.width
                    controller: dsp
                    foreground: Commons.Color.foreground
                    background: Commons.Color.background
                    accent: Commons.Color.accent
                    urgent: Commons.Color.urgent
                    unit: Commons.Style.space(10)
                    onOpenEditor: {
                        Quickshell.execDetached(["omadsp-desktop"])
                        root.close()
                    }
                }
            }
        }
    }
}
