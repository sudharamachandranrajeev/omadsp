"""Compile the real widget with minimal shell doubles in a private Qt import path."""
from pathlib import Path
import json
import os
import shutil
import subprocess
import tempfile

src = Path(__file__).resolve().parents[1] / 'omarchy' / 'brahma.omadsp'
manifest = json.loads((src / 'manifest.json').read_text())
assert manifest['id'] == src.name and not src.name.startswith('omarchy.')
assert manifest['schemaVersion'] == 1 and manifest['kinds'] == ['bar-widget']
assert manifest['entryPoints'] == {'barWidget': 'BarWidget.qml'}
assert manifest['barWidget']['allowMultiple'] is False
assert not any(p.is_symlink() for p in src.rglob('*'))

modules = {
    'Quickshell': {
        'Quickshell': '''QtObject {
            function env(name) { return name === "XDG_RUNTIME_DIR" ? "/fake" : "" }
            function execDetached(args) { }
        }''',
    },
    'Quickshell.Io': {
        'Socket': '''QtObject {
            objectName: "socket"
            property string path
            property bool connected
            property QtObject parser
            property var sent: []
            signal error(int code)
            function write(line) { sent.push(JSON.parse(line)) }
            function flush() {}
        }''',
        'SplitParser': 'QtObject { property string splitMarker; signal read(string data) }',
    },
    'qs.Commons': {
        'Style': 'QtObject { function space(n) { return n } }',
        'Color': '''QtObject {
            property color foreground: "#eeeeee"
            property color background: "#121212"
            property color accent: "#beef70"
            property color urgent: "#ff4400"
        }''',
    },
    'qs.Ui': {
        'Panel': '''Item {
            property var bar: QtObject { property string position: "top" }
            property string moduleName
            property string ipcTarget
            property bool opened
            function toggle() { opened = !opened }
            function close() { opened = false }
            function setting(name, fallback) { return fallback }
            function switchPanel(direction) {}
        }''',
        'BarIconButton': '''Item {
            objectName: "button"
            property var bar
            property string tooltipText
            property color foreground: "white"
            property int iconSize: 18
            property Component iconComponent
            signal pressed(int mouseButton)
            signal wheelMoved(int delta)
            implicitWidth: 28
            implicitHeight: 28
            Loader { anchors.fill: parent; sourceComponent: parent.iconComponent }
        }''',
        'KeyboardPanel': '''Item {
            property Item anchorItem
            property Item owner
            property var bar
            property bool open
            property Item focusTarget
            property int contentWidth
            property int contentHeight
            width: contentWidth
            height: contentHeight
            visible: open
            function fittedContentWidth(n) { return n }
            function fittedContentHeight(n) { return n }
        }''',
        'PanelKeyCatcher': '''Item {
            signal closeRequested()
            signal tabRequested(int direction)
            signal activateRequested(int modifiers)
            signal moveRequested(int dx, int dy)
            signal textKey(string text, int modifiers)
        }''',
    },
}

test = '''import QtQuick
import QtTest
import "plugin" as Widget
TestCase {
    name: "ShellDouble"
    visible: true
    when: windowShown
    Widget.BarWidget { id: widget }
    function test_button() {
        const button = findChild(widget, "button")
        const wire = findChild(widget, "socket")
        compare(wire.path, "/fake/omadsp/omadsp.sock")
        compare(wire.sent.length, 2)
        compare(wire.sent[0].type, "state.get")
        wire.parser.read(JSON.stringify({v:1,event:"state.changed",payload:SNAPSHOT}))
        verify(button.tooltipText.indexOf("Warm V") >= 0)
        for (const edge of ["top","bottom","left","right"]) {
            widget.bar.position = edge
            button.pressed(Qt.LeftButton)
            verify(widget.opened)
            widget.close()
        }
        button.pressed(Qt.RightButton)
        compare(wire.sent[2].type, "dsp.toggle")
        button.wheelMoved(120)
        compare(wire.sent[3].payload.delta, 0.5)
        wire.connected = false
        button.pressed(Qt.RightButton)
        compare(wire.sent.length,4)
        wire.connected = true
        compare(wire.sent.length,6)
        compare(wire.sent[5].payload.level,"led")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='omadsp-shell-') as folder:
    base = Path(folder)
    shutil.copytree(src, base / 'plugin')
    for name, types in modules.items():
        directory = base.joinpath(*name.split('.'))
        directory.mkdir(parents=True)
        lines = ['module ' + name]
        for kind, body in types.items():
            single = kind in ('Style', 'Color', 'Quickshell')
            lines.append(('singleton ' if single else '') + f'{kind} 1.0 {kind}.qml')
            prefix = 'pragma Singleton\n' if single else ''
            (directory / (kind + '.qml')).write_text(prefix + 'import QtQuick\n' + body + '\n')
        (directory / 'qmldir').write_text('\n'.join(lines) + '\n')
    snapshot = (src.parents[2] / 'app/flutter/test/snapshot.json').read_text()
    path = base / 'tst_shell.qml'
    path.write_text(test.replace('SNAPSHOT', snapshot))
    subprocess.run(['qmltestrunner', '-platform', 'offscreen', '-import', folder,
                    '-input', str(path)], env={**os.environ,'QT_QUICK_BACKEND':'software'},
                   check=True, timeout=15)
