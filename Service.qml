import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "PrivacyModel.js" as PrivacyModel

// Which apps use the microphone and the camera, and who is watching the
// screen (a remote desktop such as gliff), once for all bars, from
// `bin/privacy-watch --watch` (one JSON line per change).
Item {
  id: root

  property var shell: null
  property var manifest: null
  property var barWidgetRegistry: null
  property var pluginRegistry: null

  readonly property string bin: decodeURIComponent(String(Qt.resolvedUrl("bin/privacy-watch")).replace(/^file:\/\//, ""))
  readonly property string settingsPath: {
    var config = Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")
    return config + "/omarchy/omarchy-privacy.json"
  }

  // ---- Settings (~/.config/omarchy/omarchy-privacy.json, also read by privacy-watch) ----
  property bool titles: false    // opt in to keeping window titles
  property bool notifyNew: true   // a notification the first time an app uses something
  property string settingsError: ""

  function setSetting(name, value) {
    if (name !== "titles" && name !== "notifyNew") return
    root[name] = !!value
    settingsFile.setText(JSON.stringify({ titles: root.titles, notifyNew: root.notifyNew }, null, 2) + "\n")
  }

  FileView {
    id: settingsFile
    path: root.settingsPath
    printErrors: false
    atomicWrites: true
    watchChanges: true
    onFileChanged: reload()
    onSaved: root.settingsError = ""
    onSaveFailed: {
      root.settingsError = "Could not save privacy settings."
      reload()
    }
    onLoadFailed: { root.titles = false; root.notifyNew = true }
    onLoaded: {
      var s = {}
      try { s = JSON.parse(text()) } catch (e) { s = {} }
      if (!s || typeof s !== "object" || Array.isArray(s)) s = {}
      root.titles = s.titles === true
      root.notifyNew = s.notifyNew !== false
    }
  }

  // Something outside this user's session: root or another user.
  readonly property bool hiddenInUse: mic.concat(camera, screen).some(function(a) { return !!a.hidden })

  property var mic: []
  property var camera: []
  property var screen: []
  property var available: ({mic: false, camera: false, screen: false})
  property bool monitoring: false
  property string lastLine: ""
  property string liveGeneration: ""
  property string requiredGeneration: ""
  readonly property bool micInUse: mic.length > 0
  readonly property bool cameraInUse: camera.length > 0
  readonly property bool screenInUse: screen.length > 0
  // Every app that has the microphone open is muted.
  readonly property bool micMuted: micInUse && mic.every(function(a) { return a.muted })

  // iPhone colours, taken from the theme: orange for the microphone, green for
  // the camera.
  property color micColor: "#fb9a77"
  property color cameraColor: "#adda78"
  // Blue for the screen, like iPhone screen mirroring.
  property color screenColor: "#7aa2f7"

  function distinct(a, b) {
    var x = Qt.color(a), y = Qt.color(b)
    return Math.abs(x.r - y.r) + Math.abs(x.g - y.g) + Math.abs(x.b - y.b) > 0.35
  }

  function names(apps) {
    return apps.slice(0, 10).map(function(a) { return a.name }).join(", ")
      + (apps.length > 10 ? " (+" + (apps.length - 10) + ")" : "")
  }

  function onState(line) {
    if (monitoring && line === lastLine) { sampleDeadline.restart(); return }
    var data = PrivacyModel.readLive(line)
    if (!data) { invalidateLive(); return }
    lastLine = line
    liveGeneration = data.generation
    if (generationIsCurrent()) requiredGeneration = ""
    mic = requiredGeneration ? withoutSessionDetails(data.mic) : data.mic
    camera = requiredGeneration ? withoutSessionDetails(data.camera) : data.camera
    screen = requiredGeneration ? withoutSessionDetails(data.screen) : data.screen
    available = data.available
    monitoring = true
    sampleDeadline.restart()
    if (statsViewers > 0) refreshStats()
  }

  function generationIsCurrent() {
    return PrivacyModel.generationAtLeast(liveGeneration, requiredGeneration)
  }

  function withoutSessionDetails(apps) {
    return apps.map(function(app) { return Object.assign({}, app, { since: null, where: "" }) })
  }

  function invalidateLive() {
    monitoring = false
    lastLine = ""
    liveGeneration = ""
    available = {mic: false, camera: false, screen: false}
    mic = []
    camera = []
    screen = []
  }

  // ---- History (bin/privacy-watch stats), loaded while a panel is open ------
  property var stats: null
  property int statsViewers: 0
  property bool statsPending: false
  property bool statsFailed: false
  property bool clearFailed: false
  readonly property string historyError: clearFailed ? "Could not clear all privacy history."
    : statsFailed ? "Privacy history unavailable." : ""
  property bool clearRequested: false
  readonly property bool clearingHistory: clearRequested || clearProc.awaitingExit

  function refreshStats() {
    if (statsViewers === 0) return
    if (statsProc.awaitingExit || clearingHistory) { statsPending = true; return }
    statsPending = false
    statsProc.awaitingExit = true
    statsProc.running = true
  }
  function watchStats(on) {
    statsViewers = Math.max(0, statsViewers + (on ? 1 : -1))
    if (statsViewers > 0) refreshStats()
  }
  function clearHistory() {
    if (clearingHistory) return
    clearFailed = false
    clearRequested = true
    if (!statsProc.awaitingExit) startClear()
  }

  function startClear() {
    clearProc.awaitingExit = true
    clearRequested = false
    clearProc.running = true
  }

  Process {
    id: statsProc
    property bool awaitingExit: false
    property string payload: ""
    command: [root.bin, "stats"]
    stdout: StdioCollector { onStreamFinished: statsProc.payload = text }
    function finish(ok) {
      if (!awaitingExit) return
      awaitingExit = false
      if (!root.clearingHistory) {
        const history = ok ? PrivacyModel.readStats(payload) : null
        root.stats = history
        root.statsFailed = !history
      }
      payload = ""
      if (root.clearRequested) Qt.callLater(root.startClear)
      else if (root.statsPending) Qt.callLater(root.refreshStats)
    }
    onExited: function(exitCode, exitStatus) { finish(exitCode === 0 && exitStatus === 0) }
    onRunningChanged: if (!running) finish(false)
  }
  Process {
    id: clearProc
    property bool awaitingExit: false
    property string payload: ""
    command: [root.bin, "clear"]
    stdout: StdioCollector { onStreamFinished: clearProc.payload = text }
    function finish(ok) {
      if (!awaitingExit) return
      awaitingExit = false
      if (ok) {
        root.stats = null
        root.requiredGeneration = PrivacyModel.readClear(payload)
        if (!root.requiredGeneration || !root.generationIsCurrent()) {
          root.mic = root.withoutSessionDetails(root.mic)
          root.camera = root.withoutSessionDetails(root.camera)
          root.screen = root.withoutSessionDetails(root.screen)
        } else root.requiredGeneration = ""
      }
      payload = ""
      root.clearFailed = !ok
      Qt.callLater(root.refreshStats)
    }
    onExited: function(exitCode, exitStatus) { finish(exitCode === 0 && exitStatus === 0) }
    onRunningChanged: if (!running) finish(false)
  }
  Timer { interval: 30000; repeat: true; running: root.statsViewers > 0; onTriggered: root.refreshStats() }
  Timer {
    interval: 12000
    running: statsProc.awaitingExit || clearProc.awaitingExit
    onTriggered: {
      const process = clearProc.awaitingExit ? clearProc : statsProc
      if (process.processId > 0) process.signal(15)
    }
  }

  // Mute or unmute one app's microphone, leaving the others alone.
  function muteApp(app) {
    if (monitoring && app && app.canMute && app.pid > 0)
      Quickshell.execDetached([root.bin, "mute", app.name, String(app.pid)])
  }

  function toggleMicMute() {
    Quickshell.execDetached(["wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "toggle"])
  }

  FileView {
    id: colorsFile
    path: Commons.Color.currentThemePath + "/colors.toml"
    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      var t = text()
      var orange = /^\s*orange\s*=\s*"(#[0-9a-fA-F]{6})"/m.exec(t) || /^\s*yellow\s*=\s*"(#[0-9a-fA-F]{6})"/m.exec(t)
      var green = /^\s*green\s*=\s*"(#[0-9a-fA-F]{6})"/m.exec(t)
      root.micColor = orange ? orange[1] : "#ff9f0a"
      root.cameraColor = green ? green[1] : "#30d158"
      // The theme's blue, unless it looks like the other two (Ristretto's blue
      // is orange): then its magenta or cyan.
      root.screenColor = "#0a84ff"
      var names = ["blue", "magenta", "cyan"]
      for (var i = 0; i < names.length; i++) {
        var m = new RegExp('^\\s*' + names[i] + '\\s*=\\s*"(#[0-9a-fA-F]{6})"', "m").exec(t)
        if (m && root.distinct(m[1], root.micColor) && root.distinct(m[1], root.cameraColor)) {
          root.screenColor = m[1]
          break
        }
      }
    }
  }
  // A theme switch swaps the folder the path goes through.
  Connections {
    target: Commons.Color
    function onAccentChanged() { colorsFile.reload() }
  }

  Process {
    id: watcher
    command: [root.bin, "--watch"]
    stdout: SplitParser { onRead: function(line) { root.onState(line) } }
    onRunningChanged: {
      if (running) sampleDeadline.restart()
      else { sampleDeadline.stop(); root.invalidateLive(); restart.restart() }
    }
  }
  Component.onCompleted: watcher.running = true
  Timer { id: restart; interval: 3000; onTriggered: watcher.running = true }
  Timer {
    id: sampleDeadline
    interval: 90000
    onTriggered: {
      root.invalidateLive()
      if (watcher.processId > 0) watcher.signal(9)
    }
  }

  // omarchy-shell jvdp.privacy <method>
  IpcHandler {
    target: "jvdp.privacy"

    function status(): string {
      return JSON.stringify({ monitoring: root.monitoring, available: root.available,
                              mic: root.mic, camera: root.camera, screen: root.screen })
    }
    function toggleMicMute(): void { root.toggleMicMute() }
  }
}
