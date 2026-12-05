import QtQuick
import qs.Commons
import qs.Commons as Commons

// One indicator: its icon when it turns on, then a dot (a ring when hollow).
Item {
  id: root

  property bool on: false
  property bool hollow: false
  property string glyph: ""
  property color color: Commons.Color.accent
  property real revealSeconds: 3

  property bool revealed: false
  readonly property real dotSize: Math.max(5, Math.round(Style.font.body * 0.5))

  visible: on || shrink.running
  width: on ? (revealed ? icon.implicitWidth : dotSize) : 0
  height: Math.max(dotSize, revealed ? icon.implicitHeight : dotSize)
  Behavior on width { NumberAnimation { id: shrink; duration: Style.duration(250); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }

  onOnChanged: {
    if (on && revealSeconds > 0) { revealed = true; revealTimer.restart() }
    else if (!on) revealed = false
  }
  Component.onCompleted: if (on && revealSeconds > 0) { revealed = true; revealTimer.restart() }

  Timer { id: revealTimer; interval: root.revealSeconds * 1000; onTriggered: root.revealed = false }

  Rectangle {
    anchors.centerIn: parent
    width: root.dotSize
    height: root.dotSize
    radius: width / 2
    color: root.hollow ? "transparent" : root.color
    border.width: root.hollow ? Math.max(1, Math.round(root.dotSize / 4)) : 0
    border.color: root.color
    opacity: root.revealed ? 0 : 1
    Behavior on opacity { NumberAnimation { duration: Style.duration(200) } }
  }

  Text {
    id: icon
    anchors.centerIn: parent
    textFormat: Text.PlainText
    text: root.glyph
    color: root.color
    font.family: Style.font.family
    font.pixelSize: Style.font.icon
    opacity: root.revealed ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: Style.duration(200) } }
  }
}
