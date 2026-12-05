import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "PrivacyModel.js" as PrivacyModel

// A row in the panel: [icons] title / detail, and on the right a value or a
// few icon + duration parts.
Item {
  id: root

  property var glyphs: []           // [{glyph, color}]
  property string title: ""
  property string detail: ""
  property string value: ""
  property var parts: []
  property color fg: Commons.Color.foreground
  property color titleColor: fg
  // An icon button at the far right (mute this app), shown when actionGlyph is set.
  property string actionGlyph: ""
  property string actionTip: ""
  property bool actionActive: false
  signal action()
  property string fontFamily: Style.font.family

  implicitHeight: Math.max(texts.implicitHeight, right.implicitHeight) + Style.space(4)

  Row {
    id: icon
    visible: root.glyphs.length > 0
    anchors.left: parent.left
    anchors.verticalCenter: parent.verticalCenter
    spacing: Style.space(4)
    Repeater {
      model: root.glyphs
      Label {
        required property var modelData
        text: modelData.glyph
        color: modelData.color
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
      }
    }
  }

  Column {
    id: texts
    anchors.left: icon.right
    anchors.leftMargin: root.glyphs.length ? Style.space(8) : 0
    anchors.right: right.left
    anchors.rightMargin: Style.space(10)
    anchors.verticalCenter: parent.verticalCenter
    spacing: Style.space(1)

    Label {
      width: parent.width
      text: root.title
      color: root.titleColor
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      font.bold: true
      elide: Text.ElideRight
    }
    Label {
      width: parent.width
      visible: root.detail !== ""
      text: root.detail
      color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.55)
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      elide: Text.ElideRight
    }
  }

  Row {
    id: right
    anchors.right: parent.right
    anchors.verticalCenter: parent.verticalCenter
    spacing: Style.space(10)

    Label {
      visible: root.value !== ""
      text: root.value
      color: root.fg
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      font.bold: true
    }

    PanelActionButton {
      visible: root.actionGlyph !== ""
      focusable: true
      Accessible.name: root.actionTip
      anchors.verticalCenter: parent.verticalCenter
      iconText: root.actionGlyph
      tooltipText: PrivacyModel.plainTooltip(root.actionTip)
      fontSize: Style.font.body
      foreground: root.actionActive ? root.titleColor : root.fg
      fontFamily: root.fontFamily
      onClicked: root.action()
    }

    Repeater {
      model: root.parts
      Row {
        required property var modelData
        spacing: Style.space(4)
        Label {
          anchors.verticalCenter: parent.verticalCenter
          text: modelData.glyph
          color: modelData.color
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
        }
        Label {
          anchors.verticalCenter: parent.verticalCenter
          text: modelData.text
          color: root.fg
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
        }
      }
    }
  }
}
