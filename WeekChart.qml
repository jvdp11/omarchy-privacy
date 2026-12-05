import QtQuick
import qs.Commons
import qs.Commons as Commons

// The labels give weekly totals without relying on colour or hover.
// Screen time uses the same scale; screenshots are counts, not durations.
Item {
  id: root

  property var days: []             // [{date, label, mic, camera, screen, shots}] oldest first
  property color fg: Commons.Color.foreground
  property string fontFamily: Style.font.family
  property color micColor: Commons.Color.urgent
  property color cameraColor: Commons.Color.accent
  property color screenColor: Commons.Color.accent
  property var formatDuration: function(s) { return s + "s" }

  property int hoverDay: -1
  property string hoverKind: ""

  readonly property var kinds: total("screen") > 0 || total("shots") > 0 ? ["camera", "mic", "screen"] : ["camera", "mic"]
  readonly property real labelWidth: Math.ceil(labelMetrics.advanceWidth("Microphone")) + Style.space(12)
  readonly property real rowHeight: Style.space(34)
  readonly property real slot: Math.max(0, width - labelWidth) / Math.max(1, days.length)
  readonly property real barWidth: Math.min(Style.space(16), slot * 0.5)
  readonly property real maxValue: {
    var m = 0
    for (var i = 0; i < days.length; i++) m = Math.max(m, days[i].mic || 0, days[i].camera || 0, days[i].screen || 0)
    return m
  }
  readonly property color dim: Qt.rgba(fg.r, fg.g, fg.b, 0.55)

  function total(kind) {
    var t = 0
    for (var i = 0; i < days.length; i++) t += days[i][kind] || 0
    return t
  }
  function kindName(kind) { return kind === "camera" ? "Camera" : kind === "screen" ? "Screen" : "Microphone" }
  function shotsLabel(n) { return I18n.formatNumber(n) + (n === 1 ? " screenshot" : " screenshots") }
  function slotX(i) { return LayoutMirroring.enabled ? width - labelWidth - (i + 1) * slot : labelWidth + i * slot }
  function dayName(i) {
    var d = new Date(days[i].date + "T12:00:00")
    return d.toLocaleDateString(Qt.locale(I18n.formatLocale), "ddd d MMM")
  }
  function dayUsage(i, kind) {
    var day = days[i]
    return day ? dayName(i) + " · " + kindName(kind) + " " + formatDuration(day[kind] || 0)
      + (kind === "screen" && day.shots ? " · " + shotsLabel(day.shots) : "") : ""
  }

  implicitHeight: chart.implicitHeight + readout.implicitHeight + Style.space(6)
  FontMetrics { id: labelMetrics; font.family: root.fontFamily; font.pixelSize: Style.font.caption }

  Column {
    id: chart
    width: parent.width
    spacing: Style.space(6)

    Repeater {
      model: root.kinds
      Item {
        id: row
        required property string modelData
        readonly property string kind: modelData
        readonly property color barColor: kind === "camera" ? root.cameraColor : kind === "screen" ? root.screenColor : root.micColor
        width: chart.width
        height: Math.max(root.rowHeight, legend.implicitHeight)

        Column {
          id: legend
          anchors.left: parent.left
          anchors.bottom: parent.bottom
          Label {
            text: root.kindName(row.kind)
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }
          Label {
            text: root.formatDuration(root.total(row.kind))
            color: root.fg
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            font.bold: true
          }
        }

        // Baseline
        Rectangle {
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          width: root.slot * root.days.length
          height: 1
          color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.15)
        }

        Repeater {
          model: root.days.length
          Item {
            id: cell
            required property int index
            readonly property real value: root.days[index] ? (root.days[index][row.kind] || 0) : 0
            readonly property bool hovered: root.hoverDay === index && root.hoverKind === row.kind
            Accessible.role: Accessible.StaticText
            Accessible.name: root.dayUsage(index, row.kind)
            x: root.slotX(index)
            width: root.slot
            height: parent.height

            Rectangle {
              id: bar
              visible: cell.value > 0
              anchors.horizontalCenter: parent.horizontalCenter
              anchors.bottom: parent.bottom
              anchors.bottomMargin: 2
              width: root.barWidth
              height: root.maxValue > 0 ? Math.max(4, (parent.height - 2) * cell.value / root.maxValue) : 0
              radius: Math.min(4, width / 2)
              color: row.barColor
              opacity: root.hoverDay < 0 || cell.hovered ? 1 : 0.45
              Behavior on height { NumberAnimation { duration: Style.duration(250); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }
              // Square off the bottom: the bar stands on the baseline.
              Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: Math.min(parent.height, parent.radius)
                color: parent.color
              }
            }

            MouseArea {
              anchors.fill: parent
              hoverEnabled: true
              acceptedButtons: Qt.NoButton
              onEntered: { root.hoverDay = cell.index; root.hoverKind = row.kind }
              onExited: if (root.hoverDay === cell.index && root.hoverKind === row.kind) root.hoverDay = -1
            }
          }
        }
      }
    }

    // Day labels
    Item {
      width: chart.width
      height: dayMetrics.implicitHeight
      Label { id: dayMetrics; visible: false; text: "Mon"; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
      Repeater {
        model: root.days.length
        Label {
          required property int index
          x: root.slotX(index)
          width: root.slot
          horizontalAlignment: Text.AlignHCenter
          text: root.days[index] ? root.days[index].label : ""
          color: index === root.days.length - 1 || root.hoverDay === index ? root.fg : root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          font.bold: index === root.days.length - 1
        }
      }
    }
  }

  Label {
    id: readout
    anchors.top: chart.bottom
    anchors.topMargin: Style.space(6)
    width: parent.width
    wrapMode: Text.Wrap
    color: root.dim
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
    text: root.hoverDay >= 0 && root.days[root.hoverDay]
      ? root.dayUsage(root.hoverDay, root.hoverKind)
      : root.total("shots") > 0 ? root.shotsLabel(root.total("shots")) + " in the last 7 days"
      : "Hover over a day for its duration."
  }
}
