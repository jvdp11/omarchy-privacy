import QtQuick
import QtQuick.Controls as Controls
import Quickshell
import Quickshell.Services.Pipewire
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "PrivacyModel.js" as PrivacyModel

// iPhone-style privacy dots: orange while an app uses the microphone, green
// while one uses the camera, blue while a remote desktop (gliff) streams the
// screen to another machine. Each starts as its icon for a few seconds, then
// shrinks to a dot; a muted microphone is a ring. With nothing in use there is
// a faint dot (setting idle: "dim") or nothing (idle: "hide").
//   hover = which apps · left = panel with usage per app
//   right = mute / unmute the mic · middle = audio panel
Panel {
  id: root
  moduleName: "jvdp.privacy"
  ipcTarget: "jvdp.privacy.panel"

  readonly property var svc: bar && bar.shell && bar.shell.serviceFor ? bar.shell.serviceFor("jvdp.privacy") : null
  readonly property bool monitoring: !!(svc && svc.monitoring)
  readonly property bool micOn: monitoring && svc.micInUse
  readonly property bool cameraOn: monitoring && svc.cameraInUse
  readonly property bool screenOn: monitoring && svc.screenInUse
  readonly property var incompleteKinds: ["camera", "mic", "screen"].filter(function(k) { return !hasCoverage(k) })
  readonly property string coverageWarning: !monitoring ? "Live monitoring unavailable"
    : incompleteKinds.length ? "Limited monitoring: " + incompleteKinds.map(kindLabel).join(", ") : ""
  readonly property bool idle: incompleteKinds.length === 0 && !micOn && !cameraOn && !screenOn
  readonly property bool showIdle: setting("idle", "dim") !== "hide"
  readonly property real revealSeconds: {
    var seconds = Number(setting("revealSeconds", 3))
    return Number.isFinite(seconds) ? Math.min(60, Math.max(0, seconds)) : 3
  }

  // Panel content takes the theme's text colour; barForeground (dark over a
  // light wallpaper on a transparent bar) is only for the pill in the bar.
  readonly property color fg: Commons.Color.popups.text
  readonly property color dimFg: Qt.rgba(fg.r, fg.g, fg.b, 0.55)
  readonly property color micColor: svc ? svc.micColor : Commons.Color.urgent
  readonly property color cameraColor: svc ? svc.cameraColor : Commons.Color.accent
  readonly property color screenColor: svc ? svc.screenColor : Commons.Color.accent
  readonly property string font: bar ? bar.fontFamily : Style.font.family

  readonly property var source: Pipewire.defaultAudioSource
  readonly property bool sourceMuted: source && source.audio ? source.audio.muted : false
  // Muted observed streams say nothing about streams a failed probe missed.
  readonly property bool showMicMuted: hasCoverage("mic") && (micOn ? svc.micMuted : sourceMuted)
  PwObjectTracker { objects: root.source ? [root.source] : [] }

  readonly property var stats: svc ? svc.stats : null

  // The apps list: the top few, or all of them with a filter.
  readonly property int topApps: 5
  readonly property var allApps: stats && stats.apps ? stats.apps : []
  readonly property int appCount: allApps.length
  property bool showAllApps: false
  property string appFilter: ""
  readonly property var shownApps: {
    if (!showAllApps) return allApps.slice(0, topApps)
    var q = appFilter.trim().toLowerCase()
    return q === "" ? allApps : allApps.filter(function(a) { return String(a.name).toLowerCase().indexOf(q) >= 0 })
  }

  // Recent sessions follow the filter.
  readonly property var shownRecent: {
    var list = stats && stats.recent ? stats.recent : []
    var q = showAllApps ? appFilter.trim().toLowerCase() : ""
    if (q !== "") list = list.filter(function(r) { return String(r.name).toLowerCase().indexOf(q) >= 0 })
    return list.slice(0, 5)
  }

  function setShowAllApps(on) {
    showAllApps = on
    filterInput.text = ""
    if (on) {
      filterInput.forceActiveFocus()
      Qt.callLater(function() {
        if (showAllApps && opened) viewport.scrollTo(filterInput.mapToItem(column, 0, 0).y - Style.space(32))
      })
    } else keyCatcher.forceActiveFocus()
  }
  // Seconds since the epoch, ticking while the panel is open (live durations).
  property real clock: Date.now() / 1000
  property string page: "main"          // main | settings
  property bool confirmClear: false
  readonly property color urgentColor: bar && bar.urgent ? bar.urgent : Commons.Color.urgent

  property var watchedService: null
  function syncStatsViewer() {
    var next = opened ? svc : null
    if (next === watchedService) return
    if (watchedService) watchedService.watchStats(false)
    watchedService = next
    if (next) next.watchStats(true)
  }
  onSvcChanged: syncStatsViewer()
  onOpenedChanged: {
    syncStatsViewer()
    if (!opened && showAllApps) setShowAllApps(false)
    if (!opened) { page = "main"; confirmClear = false; viewport.scrollTo(0) }
  }
  onPageChanged: {
    if (showAllApps) setShowAllApps(false)
    confirmClear = false
    viewport.scrollTo(0)
    if (page === "settings") back.forceActiveFocus()
    else keyCatcher.forceActiveFocus()
  }
  Component.onDestruction: if (watchedService) watchedService.watchStats(false)

  Timer {
    interval: 1000; repeat: true; running: root.opened
    triggeredOnStart: true
    onTriggered: root.clock = Date.now() / 1000
  }

  // Icons for a list of kinds, camera first.
  function glyphsFor(kinds) {
    return kinds.map(function(k) { return { glyph: root.kindGlyph(k), color: root.kindColor(k) } })
  }
  function kindsLabel(kinds) {
    if (kinds.length === 2 && kinds[0] === "camera" && kinds[1] === "mic") return "Camera and microphone"
    return kinds.map(kindLabel).join(", ")
  }
  // Live attribution shouldn't wait for, or outlive, a history snapshot.
  readonly property var currentApps: {
    if (!monitoring) return []
    var rows = []
    for (var kind of ["camera", "mic", "screen"])
      for (var app of svc[kind])
        rows.push({kind: kind, name: app.name, start: Number.isFinite(app.since) && app.since > 0 ? app.since : Infinity,
                   where: app.where, hidden: app.hidden})
    return PrivacyModel.groupCurrent(rows)
  }

  function kindLabel(kind) { return kind === "camera" ? "Camera" : kind === "screen" ? "Screen" : "Microphone" }
  function kindGlyph(kind) { return kind === "camera" ? "󰄀" : kind === "screen" ? "󰍹" : "󰍬" }
  function kindColor(kind) { return kind === "camera" ? cameraColor : kind === "screen" ? screenColor : micColor }
  function kindActive(kind) { return kind === "camera" ? cameraOn : kind === "screen" ? screenOn : micOn }
  function hasCoverage(kind) {
    return !!(monitoring && svc.available && svc.available[kind] === true)
  }
  function deviceStatus(kind) {
    if (kindActive(kind)) return kind === "mic" && showMicMuted ? "Active · muted" : "Active"
    if (!hasCoverage(kind)) return "Unavailable"
    return kind === "mic" && showMicMuted ? "Idle · muted" : "Idle"
  }

  function duration(sec) {
    sec = Math.max(0, Math.round(sec))
    if (sec < 60) return sec + "s"
    var m = Math.floor(sec / 60)
    if (m < 60) return m + "m"
    var h = Math.floor(m / 60)
    return h + "h " + (m % 60 < 10 ? "0" : "") + (m % 60) + "m"
  }
  // Live, for what's in use now: 4:05 or 1:04:05.
  function running(sec) {
    sec = Math.max(0, Math.floor(sec))
    var h = Math.floor(sec / 3600), m = Math.floor(sec / 60) % 60, s = sec % 60
    var mm = (h > 0 && m < 10 ? "0" : "") + m
    return (h > 0 ? h + ":" : "") + mm + ":" + (s < 10 ? "0" : "") + s
  }
  function ago(ts) {
    var d = clock - ts
    if (d < 90) return "just now"
    if (d < 3600) return Math.round(d / 60) + " min ago"
    if (d < 86400) return Math.round(d / 3600) + " h ago"
    return Math.round(d / 86400) + " d ago"
  }
  // 14:05 today, "Yesterday 14:05", "Wed 14:05" this week, "13 Nov 14:05" before.
  function when(ts) {
    var date = new Date(ts * 1000), now = new Date(clock * 1000)
    var locale = Qt.locale(I18n.formatLocale)
    var y = now.getFullYear(), m = now.getMonth(), d = now.getDate()
    var midnight = new Date(y, m, d).getTime() / 1000
    var hm = date.toLocaleTimeString(locale, "HH:mm")
    if (ts >= midnight) return hm
    if (ts >= new Date(y, m, d - 1).getTime() / 1000) return "Yesterday " + hm
    if (ts >= new Date(y, m, d - 6).getTime() / 1000) return date.toLocaleString(locale, "ddd") + " " + hm
    return date.toLocaleString(locale, "d MMM") + " " + hm
  }
  function withWhere(name, where) { return where ? name + " · " + where : name }
  // A microphone app in use now, from the live state (it knows whether it is muted).
  function liveMic(name) {
    var list = svc ? svc.mic : []
    for (var i = 0; i < list.length; i++) if (list[i].name === name) return list[i]
    return null
  }

  // Today's totals, with what's in use now counted up to this second.
  readonly property real dayStart: new Date(clock * 1000).setHours(0, 0, 0, 0) / 1000
  readonly property var todaySnapshot: stats && stats.now >= dayStart ? stats.today : null
  function todayTotal(kind) {
    if (!stats) return 0
    var total = todaySnapshot ? todaySnapshot[kind] || 0 : 0
    return total + liveExtra(kind)
  }
  function liveExtra(kind) {
    if (!kindActive(kind) || !stats) return 0
    // Ongoing intervals all end at clock: their union is the longest one.
    var extra = 0
    for (var app of svc[kind])
      extra = Math.max(extra, clock - Math.max(dayStart, stats.now, app.since || stats.now))
    return extra
  }

  function tooltip() {
    if (opened) return ""
    if (!monitoring) return coverageWarning
    if (idle) return "No device in use" + (sourceMuted ? "\nDefault microphone muted" : "")
    var lines = []
    if (screenOn) lines.push("Screen: " + svc.names(svc.screen))
    if (cameraOn) lines.push("Camera: " + svc.names(svc.camera))
    if (micOn) lines.push("Microphone" + (showMicMuted ? " (muted): " : ": ") + svc.names(svc.mic))
    if (coverageWarning) lines.push(coverageWarning)
    return PrivacyModel.plainTooltip(lines.join("\n"))
  }

  visible: !idle || showIdle || opened
  implicitWidth: visible ? button.implicitWidth : 0
  implicitHeight: visible ? button.implicitHeight : 0

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: ""
    hasVisualContent: true
    active: root.opened
    tooltipText: root.tooltip()
    Accessible.role: Accessible.Button
    Accessible.name: "Privacy"
    Accessible.description: root.tooltip()
    Accessible.onPressAction: root.toggle()
    horizontalMargin: 4
    fixedWidth: vertical ? -1 : dots.implicitWidth + Style.spaceReal(horizontalMargin) * 2
    fixedHeight: vertical ? dots.implicitHeight + Style.spaceReal(verticalPadding) * 2 : -1

    onPressed: function(b) {
      if (b === Qt.RightButton) { if (root.svc) root.svc.toggleMicMute() }
      else if (b === Qt.MiddleButton) { if (root.bar) root.bar.run("omarchy-shell shell toggle omarchy.audio") }
      else root.toggle()
    }

    Grid {
      id: dots
      anchors.centerIn: parent
      columns: button.vertical ? 1 : 4
      spacing: Style.space(4)

      Label {
        visible: root.coverageWarning !== ""
        text: "!"
        color: root.urgentColor
        font.family: root.font
        font.pixelSize: Style.font.body
        font.bold: true
      }
      PrivacyDot {
        on: root.screenOn
        glyph: "󰍹"
        color: root.screenColor
        revealSeconds: root.revealSeconds
      }
      PrivacyDot {
        on: root.cameraOn
        glyph: "󰄀"
        color: root.cameraColor
        revealSeconds: root.revealSeconds
      }
      PrivacyDot {
        on: root.micOn
        hollow: root.micOn && root.showMicMuted
        glyph: hollow ? "󰍭" : "󰍬"
        color: root.micColor
        revealSeconds: root.revealSeconds
      }
      // Nothing in use: one faint dot, so the panel is always a click away.
      PrivacyDot {
        on: root.idle
        hollow: true
        color: root.barForeground
        opacity: 0.35
        revealSeconds: 0
      }
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(380))
    contentHeight: panel.fittedContentHeight(column.implicitHeight)

    Flickable {
      id: viewport
      anchors.fill: parent
      contentWidth: width
      contentHeight: column.implicitHeight
      flickableDirection: Flickable.VerticalFlick
      boundsBehavior: Flickable.StopAtBounds
      clip: true
      Controls.ScrollBar.vertical: Controls.ScrollBar { id: scrollBar; policy: Controls.ScrollBar.AsNeeded }
      readonly property real gutter: contentHeight > height ? scrollBar.implicitWidth : 0

      function scrollTo(y) { contentY = Math.max(0, Math.min(y, contentHeight - height)) }
      // Native Tab focus can land on controls below the visible part of the panel.
      readonly property Item focusedItem: Window.activeFocusItem
      onFocusedItemChanged: {
        var item = focusedItem
        if (!item || !root.opened || item === keyCatcher) return
        for (var p = item; p; p = p.parent) {
          if (p !== column) continue
          var top = item.mapToItem(column, 0, 0).y
          if (top < contentY) scrollTo(top)
          else if (top + item.height > contentY + height) scrollTo(top + item.height - height)
          break
        }
      }
      Keys.onEscapePressed: function(event) {
        if (root.page === "settings") root.page = "main"
        else if (root.showAllApps) root.setShowAllApps(false)
        else keyCatcher.forceActiveFocus()
        event.accepted = true
      }

      PanelKeyCatcher {
        id: keyCatcher
        onMoveRequested: function(dx, dy) { viewport.scrollTo(viewport.contentY + dy * Style.space(40)) }
        onActivateRequested: (root.page === "settings" ? back : gear).forceActiveFocus()
        onCloseRequested: { if (root.page === "settings") root.page = "main"; else root.close() }
        onTabRequested: function(direction) { root.switchPanel(direction) }
      }

      Column {
        id: column
        x: scrollBar.mirrored ? viewport.gutter : 0
        width: viewport.width - viewport.gutter
        spacing: Style.space(14)

        // ---------- Hero ----------
        Column {
          visible: root.page === "main"
          width: parent.width
          spacing: Style.space(8)

          Item {
            width: parent.width
            implicitHeight: Math.max(gear.height, heading.implicitHeight)
            Label {
              id: heading
              anchors.verticalCenter: parent.verticalCenter
              text: "Privacy"
              color: root.fg
              font.family: root.font
              font.pixelSize: Style.font.title
              font.bold: true
            }
            Label {
              anchors.left: heading.right
              anchors.right: gear.left
              anchors.margins: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              horizontalAlignment: Text.AlignRight
              visible: !root.showAllApps
              text: keyCatcher.activeFocus ? "Enter: controls · Tab: panels" : "Tab: controls · Esc: back"
              font.family: root.font
              font.pixelSize: Style.font.caption
              color: root.dimFg
              elide: Text.ElideRight
            }
            PanelActionButton {
              id: gear
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              iconText: "󰒓"
              tooltipText: "Settings"
              Accessible.name: tooltipText
              focusable: true
              foreground: root.fg
              fontFamily: root.font
              onClicked: root.page = "settings"
            }
          }

          Row {
            id: devices
            width: parent.width
            spacing: Style.space(8)
            Repeater {
              model: ["camera", "mic", "screen"]
              Column {
                id: device
                required property string modelData
                width: (devices.width - 2 * devices.spacing) / 3
                spacing: Style.space(2)
                Accessible.role: Accessible.StaticText
                Accessible.name: root.kindLabel(modelData) + ": " + root.deviceStatus(modelData)
                Row {
                  spacing: Style.space(4)
                  Label {
                    text: device.modelData === "mic" && root.showMicMuted
                      ? "󰍭" : root.kindGlyph(device.modelData)
                    color: root.kindActive(device.modelData) ? root.kindColor(device.modelData) : root.dimFg
                    font.family: root.font
                    font.pixelSize: Style.font.bodySmall
                    Accessible.ignored: true
                  }
                  Label {
                    text: root.kindLabel(device.modelData)
                    color: root.dimFg
                    font.family: root.font
                    font.pixelSize: Style.font.bodySmall
                    Accessible.ignored: true
                  }
                }
                Label {
                  width: parent.width
                  text: root.deviceStatus(device.modelData)
                  color: root.fg
                  font.family: root.font
                  font.pixelSize: Style.font.body
                  font.bold: true
                  wrapMode: Text.Wrap
                  Accessible.ignored: true
                }
              }
            }
          }
          Label {
            width: parent.width
            visible: text !== ""
            text: [root.coverageWarning, root.monitoring && root.svc.hiddenInUse ? "In use outside your session" : ""]
              .filter(function(s) { return !!s }).join("\n")
            color: root.urgentColor
            font.family: root.font
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.Wrap
          }
        }

        // ---------- In use now ----------
        Column {
          visible: root.page === "main" && root.currentApps.length > 0
          width: parent.width
          spacing: Style.space(6)

          PanelSectionHeader { text: "IN USE NOW"; foreground: root.fg; fontFamily: root.font }

          Repeater {
            model: root.currentApps
            AppLine {
              id: nowLine
              required property var modelData
              readonly property var live: modelData.kinds.indexOf("mic") >= 0 ? root.liveMic(modelData.name) : null
              width: parent.width
              glyphs: root.glyphsFor(modelData.kinds)
              title: modelData.name
              titleColor: modelData.hidden ? root.urgentColor : root.fg
              detail: [root.kindsLabel(modelData.kinds), modelData.where, Number.isFinite(modelData.start) ? "since " + root.when(modelData.start) : ""]
                .filter(function(s) { return !!s }).join(" · ")
              value: Number.isFinite(modelData.start) ? root.running(root.clock - modelData.start) : ""
              fg: root.fg
              fontFamily: root.font
              // Only streams through PipeWire can be muted per app.
              actionGlyph: live && live.canMute ? (live.streamMuted ? "󰍭" : "󰍬") : ""
              actionTip: live && live.streamMuted ? "Unmute " + modelData.name : "Mute " + modelData.name + " only"
              actionActive: !!(live && live.streamMuted)
              onAction: if (root.svc) root.svc.muteApp(live)
            }
          }
        }

        // ---------- Today ----------
        Label {
          visible: root.page === "main" && !root.stats && !(root.svc && root.svc.historyError)
          width: parent.width
          text: root.svc ? "Waiting for history…" : "History unavailable"
          color: root.dimFg
          font.family: root.font
          font.pixelSize: Style.font.bodySmall
        }
        Column {
          visible: root.page === "main" && !!root.stats
          width: parent.width
          spacing: Style.space(8)

          PanelSectionHeader { text: "TODAY"; foreground: root.fg; fontFamily: root.font }

          Row {
            id: tiles
            width: parent.width
            spacing: Style.space(8)
            // One size for every tile's number: the largest at which the widest fits.
            FontMetrics { id: numberMetrics; font.family: root.font; font.pixelSize: Style.font.displayLarge; font.bold: true }
            readonly property real tileWidth: (width - spacing * (tileRepeater.count - 1)) / Math.max(1, tileRepeater.count)
            readonly property int numberSize: {
              var kinds = tileRepeater.model || [], room = tileWidth - Style.space(24), widest = 0
              for (var i = 0; i < kinds.length; i++) {
                widest = Math.max(widest, numberMetrics.advanceWidth(root.duration(root.todayTotal(kinds[i]))))
              }
              var size = widest > room ? Math.floor(Style.font.displayLarge * room / widest) : Style.font.displayLarge
              return Math.max(Style.font.subtitle, size)
            }
            Repeater {
              id: tileRepeater
              model: root.todaySnapshot && (root.todaySnapshot.screen > 0 || root.todaySnapshot.shots > 0) || root.screenOn
                ? ["camera", "mic", "screen"] : ["camera", "mic"]
              Rectangle {
                required property string modelData
                width: tiles.tileWidth
                height: tileCol.implicitHeight + Style.space(20)
                radius: Style.space(8)
                color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.06)

                Column {
                  id: tileCol
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.leftMargin: Style.space(12)
                  anchors.rightMargin: Style.space(12)
                  spacing: Style.space(2)

                  Row {
                    spacing: Style.space(6)
                    Label {
                      text: root.kindGlyph(modelData)
                      color: root.kindColor(modelData)
                      font.family: root.font
                      font.pixelSize: Style.font.body
                      anchors.verticalCenter: parent.verticalCenter
                    }
                    Label {
                      text: root.kindLabel(modelData)
                      color: root.dimFg
                      font.family: root.font
                      font.pixelSize: Style.font.bodySmall
                      anchors.verticalCenter: parent.verticalCenter
                    }
                  }
                  Label {
                    // Shrinks with the others when "13h 31m" won't fit a tile.
                    width: parent.width
                    text: root.duration(root.todayTotal(modelData))
                    color: root.fg
                    font.family: root.font
                    font.pixelSize: tiles.numberSize
                    font.bold: true
                    elide: Text.ElideRight
                  }
                  Label {
                    readonly property int shots: root.todaySnapshot ? root.todaySnapshot.shots || 0 : 0
                    // Every tile keeps this line's room, so the tiles stay one height.
                    visible: shots > 0 && tileRepeater.count === 3
                    text: modelData === "screen" ? shots + (shots === 1 ? " screenshot" : " screenshots") : " "
                    color: root.dimFg
                    font.family: root.font
                    font.pixelSize: Style.font.caption
                  }
                }
              }
            }
          }
        }

        // ---------- Last 7 days ----------
        Column {
          visible: root.page === "main" && !!root.stats
          width: parent.width
          spacing: Style.space(8)

          PanelSectionHeader { text: "LAST 7 DAYS"; foreground: root.fg; fontFamily: root.font }

          WeekChart {
            width: parent.width
            days: root.stats && root.stats.days ? root.stats.days : []
            fg: root.fg
            fontFamily: root.font
            micColor: root.micColor
            cameraColor: root.cameraColor
            screenColor: root.screenColor
            formatDuration: root.duration
          }
        }

        // ---------- Per app ----------
        Column {
          visible: root.page === "main" && !!root.stats
          width: parent.width
          spacing: Style.space(6)

          PanelSectionHeader { text: "APPS · 7 DAYS"; foreground: root.fg; fontFamily: root.font }

          // All apps: a filter line (type to filter) over a scrolling list.
          Rectangle {
            visible: root.showAllApps
            width: parent.width
            height: filterRow.implicitHeight + Style.space(12)
            radius: Style.space(6)
            color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.06)

            Row {
              id: filterRow
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              anchors.leftMargin: Style.space(10)
              anchors.rightMargin: Style.space(10)
              spacing: Style.space(8)

              Label {
                anchors.verticalCenter: parent.verticalCenter
                text: "󰍉"
                color: root.dimFg
                font.family: root.font
                font.pixelSize: Style.font.body
              }
              Item {
                width: filterRow.width - Style.space(30)
                height: filterInput.implicitHeight
                anchors.verticalCenter: parent.verticalCenter

                FilterInput {
                  id: filterInput
                  anchors.fill: parent
                  Accessible.name: "Filter apps"
                  maximumLength: 160
                  color: root.fg
                  font.family: root.font
                  font.pixelSize: Style.font.body
                  onTextChanged: root.appFilter = text
                  Keys.onEscapePressed: function(event) {
                    if (text !== "") text = ""
                    else root.setShowAllApps(false)
                    event.accepted = true
                  }
                }
                Label {
                  visible: filterInput.text === ""
                  anchors.verticalCenter: parent.verticalCenter
                  text: "Filter " + root.appCount + " apps"
                  color: root.dimFg
                  font.family: root.font
                  font.pixelSize: Style.font.body
                }
              }
            }
          }

          Label {
            visible: root.appCount === 0 || (root.showAllApps && root.shownApps.length === 0)
            width: parent.width
            wrapMode: Text.Wrap
            text: root.appCount === 0 ? "No recorded app sessions in the last 7 days."
              : "No app matches “" + root.appFilter + "”."
            color: root.dimFg
            font.family: root.font
            font.pixelSize: Style.font.bodySmall
          }

          Column {
            id: appColumn
            width: parent.width
            spacing: Style.space(6)

            Repeater {
              model: root.shownApps
              AppLine {
                required property var modelData
                width: appColumn.width
                title: modelData.name
                detail: modelData.sessions + (modelData.sessions === 1 ? " session · " : " sessions · ")
                  + (root.currentApps.some(function(app) { return app.name === modelData.name }) ? "in use now" : "last " + root.ago(modelData.last))
                fg: root.fg
                fontFamily: root.font
                parts: {
                  var p = []
                  if (modelData.camera > 0) p.push({ glyph: "󰄀", color: root.cameraColor, text: root.duration(modelData.camera) })
                  if (modelData.mic > 0) p.push({ glyph: "󰍬", color: root.micColor, text: root.duration(modelData.mic) })
                  if (modelData.screen > 0) p.push({ glyph: "󰍹", color: root.screenColor, text: root.duration(modelData.screen) })
                  return p
                }
              }
            }
          }

          Button {
            visible: root.appCount > 0
            focusable: true
            width: parent.width
            text: root.appCount <= root.topApps ? (root.showAllApps ? "Close filter" : "Filter apps")
              : root.showAllApps ? "Show the top " + root.topApps : "Show all " + root.appCount + " apps"
            iconText: root.showAllApps ? "󰅃" : "󰅀"
            fontSize: Style.font.bodySmall
            foreground: root.fg
            fontFamily: root.font
            onClicked: root.setShowAllApps(!root.showAllApps)
          }
        }

        // ---------- Recent ----------
        Column {
          visible: root.page === "main" && root.shownRecent.length > 0
          width: parent.width
          spacing: Style.space(4)

          PanelSectionHeader { text: "RECENT"; foreground: root.fg; fontFamily: root.font }

          // The time column is as wide as the widest time shown ("13:34" or
          // "Yesterday 19:19"), so the names don't start after a gap.
          FontMetrics { id: timeMetrics; font.family: root.font; font.pixelSize: Style.font.bodySmall }
          readonly property real timeWidth: {
            var w = 0, rows = root.shownRecent || []
            for (var i = 0; i < rows.length; i++) {
              w = Math.max(w, timeMetrics.advanceWidth(root.when(rows[i].start)))
            }
            return Math.ceil(w) + Style.space(12)
          }

          Repeater {
            model: root.shownRecent
            Item {
              required property var modelData
              width: parent.width
              implicitHeight: recentName.implicitHeight + Style.space(4)

              Label {
                id: recentTime
                width: parent.parent.timeWidth
                anchors.verticalCenter: parent.verticalCenter
                text: root.when(modelData.start)
                color: root.dimFg
                font.family: root.font
                font.pixelSize: Style.font.bodySmall
              }
              Row {
                id: recentGlyph
                anchors.left: recentTime.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(4)
                Repeater {
                  model: modelData.kinds || []
                  Label {
                    required property string modelData
                    text: root.kindGlyph(modelData)
                    color: root.kindColor(modelData)
                    font.family: root.font
                    font.pixelSize: Style.font.bodySmall
                  }
                }
              }
              Label {
                id: recentName
                anchors.left: recentGlyph.right
                anchors.leftMargin: Style.space(4)
                anchors.right: recentDur.left
                anchors.rightMargin: Style.space(8)
                anchors.verticalCenter: parent.verticalCenter
                text: root.withWhere(modelData.name, modelData.where)
                color: root.fg
                font.family: root.font
                font.pixelSize: Style.font.bodySmall
                elide: Text.ElideRight
              }
              Label {
                id: recentDur
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: modelData.end ? root.duration(modelData.end - modelData.start)
                  : root.currentApps.some(function(app) { return app.name === modelData.name }) ? "now" : "—"
                color: modelData.end ? root.dimFg : root.fg
                font.family: root.font
                font.pixelSize: Style.font.bodySmall
              }
            }
          }
        }

        PanelSeparator { visible: root.page === "main"; foreground: root.fg }

        Label {
          visible: root.svc && root.svc.historyError !== ""
          width: parent.width
          wrapMode: Text.Wrap
          text: root.svc ? root.svc.historyError : ""
          color: root.urgentColor
          font.family: root.font
          font.pixelSize: Style.font.caption
        }

        // ---------- Actions ----------
        Button {
          visible: root.page === "main"
          enabled: !!(root.svc && root.source && root.source.audio)
          focusable: true
          width: parent.width
          iconText: root.sourceMuted ? "󰍬" : "󰍭"
          text: root.sourceMuted ? "Unmute default microphone" : "Mute default microphone"
          tooltipText: "For apps using the default input"
          fontSize: Style.font.bodySmall
          foreground: root.fg
          fontFamily: root.font
          bordered: true
          active: root.sourceMuted
          onClicked: if (root.svc) root.svc.toggleMicMute()
        }

        // ==================== SETTINGS ====================
        Item {
          visible: root.page === "settings"
          width: parent.width
          implicitHeight: Math.max(back.height, settingsTitle.implicitHeight)
          PanelActionButton {
            id: back
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            iconText: "󰅁"
            tooltipText: "Back"
            Accessible.name: tooltipText
            focusable: true
            foreground: root.fg
            fontFamily: root.font
            onClicked: root.page = "main"
          }
          Label {
            id: settingsTitle
            anchors.left: back.right
            anchors.leftMargin: Style.space(6)
            anchors.verticalCenter: parent.verticalCenter
            text: "Settings"
            color: root.fg
            font.family: root.font
            font.pixelSize: Style.font.title
            font.bold: true
          }
        }

        Column {
          visible: root.page === "settings"
          width: parent.width
          spacing: Style.space(10)

          Toggle {
            width: parent.width
            enabled: !!root.svc
            label: "Remember the site or window"
            description: "Its title when an app starts, such as the page in a browser"
            checked: root.svc ? root.svc.titles : false
            foreground: root.fg
            fontFamily: root.font
            onClicked: if (root.svc) root.svc.setSetting("titles", !root.svc.titles)
          }
          Toggle {
            width: parent.width
            enabled: !!root.svc
            label: "Tell me about new apps"
            description: "The first time an app uses the camera, mic or screen"
            checked: root.svc ? root.svc.notifyNew : true
            foreground: root.fg
            fontFamily: root.font
            onClicked: if (root.svc) root.svc.setSetting("notifyNew", !root.svc.notifyNew)
          }
          Label {
            visible: !!(root.svc && root.svc.settingsError)
            width: parent.width
            text: root.svc ? root.svc.settingsError : ""
            color: root.urgentColor
            font.family: root.font
            font.pixelSize: Style.font.caption
            wrapMode: Text.Wrap
          }
          Label {
            width: parent.width
            wrapMode: Text.WordWrap
            text: "Always on: warnings when screen sharing starts, or when something outside your session uses the camera or microphone."
            color: root.dimFg
            font.family: root.font
            font.pixelSize: Style.font.caption
          }

          Item { width: 1; height: Style.space(2) }
          PanelSectionHeader { text: "HISTORY"; foreground: root.fg; fontFamily: root.font }
          Label {
            width: parent.width
            wrapMode: Text.WordWrap
            text: "Kept 90 days, only on this computer, readable only by you."
            color: root.dimFg
            font.family: root.font
            font.pixelSize: Style.font.caption
          }
          Button {
            width: parent.width
            iconText: "󰆴"
            focusable: true
            // A held Enter/Space must not confirm its own first press.
            Keys.forwardTo: [clearRepeatGuard]
            Item {
              id: clearRepeatGuard
              Keys.onPressed: function(event) { event.accepted = event.isAutoRepeat }
            }
            enabled: !!(root.svc && !root.svc.clearingHistory)
            text: root.svc && root.svc.clearingHistory ? "Clearing history…"
              : root.confirmClear ? "Confirm: clear everything" : "Clear history"
            fontSize: Style.font.bodySmall
            foreground: root.fg
            fontFamily: root.font
            bordered: true
            active: root.confirmClear
            onClicked: {
              if (!root.confirmClear) { root.confirmClear = true; confirmTimer.restart(); return }
              root.confirmClear = false
              if (root.svc) root.svc.clearHistory()
              root.page = "main"
            }
            Timer { id: confirmTimer; interval: 4000; onTriggered: root.confirmClear = false }
          }
        }
      }
    }
  }
}
