function plainTooltip(text) {
  // Keep the text readable on both plain-text and older auto-text tooltips.
  return String(text).replace(/</g, "‹").replace(/>/g, "›")
}

var kinds = ["mic", "camera", "screen"]

function isName(value) {
  return typeof value === "string" && value.length > 0 && value.length <= 160
}

function nonnegative(value) {
  return typeof value === "number" && Number.isFinite(value) && value >= 0
}

function timestamp(value) {
  // Keep the value inside the range supported by JavaScript Date.
  return nonnegative(value) && value <= 8640000000000
}

function title(value) {
  return typeof value === "string" ? value.replace(/[\x00-\x1f\x7f]/g, " ").slice(0, 160) : ""
}

function validGeneration(value) {
  return typeof value === "string" && /^\d{1,20}$/.test(value) ? value : ""
}

function generationAtLeast(actual, expected) {
  // Nanosecond epochs travel as strings so JavaScript cannot round them.
  return !expected || actual.length > expected.length
    || (actual.length === expected.length && actual >= expected)
}

function readClear(text) {
  if (typeof text !== "string" || text.length > 128) return ""
  try {
    var data = JSON.parse(text)
    return data ? validGeneration(data.generation) : ""
  } catch (_) { return "" }
}

function readLive(line) {
  if (typeof line !== "string" || line.length > 262144) return null
  var data
  try { data = JSON.parse(line) } catch (_) { return null }
  if (!data || !Array.isArray(data.mic) || !Array.isArray(data.camera) || !Array.isArray(data.screen))
    return null
  var out = {available: {}, generation: validGeneration(data.generation)}
  if ("available" in data && (!data.available || !kinds.every(function(kind) {
    return typeof data.available[kind] === "boolean"
  }))) return null
  for (var kind of kinds) {
    out.available[kind] = data.available ? data.available[kind] : true
    out[kind] = data[kind].filter(function(a) { return a && isName(a.name) }).map(function(a) {
      var pid = Number.isInteger(a.pid) && a.pid > 0 && a.pid <= 2147483647 ? a.pid : 0
      return { name: a.name, pid: pid, since: timestamp(a.since) ? a.since : null, where: title(a.where),
        hidden: a.hidden === true, direct: a.direct === true, muted: a.muted === true, streamMuted: a.streamMuted === true,
        canMute: a.canMute === true && pid > 0 && a.hidden !== true }
    })
    if (data[kind].length && !out[kind].length) return null
  }
  return out
}

function readStats(text) {
  if (typeof text !== "string" || text.length > 1048576) return null
  var d
  try { d = JSON.parse(text) } catch (_) { return null }
  function usage(row) {
    return row && kinds.every(function(kind) { return nonnegative(row[kind]) })
  }
  function session(row) {
    return row && isName(row.name) && timestamp(row.start) && (row.end === null || (timestamp(row.end) && row.end >= Math.floor(row.start)))
      && typeof row.where === "string" && row.where.length <= 160
  }
  if (!d || !timestamp(d.now) || !usage(d.today) || !nonnegative(d.today.shots)
      || !Array.isArray(d.days) || d.days.length > 7 || !d.days.every(function(row) {
        return usage(row) && /^\d{4}-\d{2}-\d{2}$/.test(row.date) && typeof row.label === "string" && row.label.length <= 32
          && nonnegative(row.shots)
      }) || !Array.isArray(d.apps) || d.apps.length > 200 || !d.apps.every(function(row) {
        return usage(row) && isName(row.name) && timestamp(row.last) && nonnegative(row.sessions)
      }) || !Array.isArray(d.recent) || d.recent.length > 200 || !d.recent.every(function(row) {
        return session(row) && Array.isArray(row.kinds) && row.kinds.length > 0 && row.kinds.length <= kinds.length
          && row.kinds.every(function(kind) { return kinds.indexOf(kind) >= 0 })
      }) || !Array.isArray(d.current) || d.current.length > 8192 || !d.current.every(function(row) {
        return session(row) && kinds.indexOf(row.kind) >= 0
      })) return null
  return d
}

function groupCurrent(list) {
  var byName = Object.create(null), out = []
  for (var i = 0; i < list.length; i++) {
    var c = list[i], e = byName[c.name]
    if (!e) {
      e = byName[c.name] = { name: c.name, kinds: [], start: c.start, where: "", hidden: false }
      out.push(e)
    }
    if (e.kinds.indexOf(c.kind) < 0) e.kinds.push(c.kind)
    e.where = e.where || c.where || ""
    e.hidden = e.hidden || !!c.hidden
    e.start = Math.min(e.start, c.start)
  }
  for (var j = 0; j < out.length; j++) out[j].kinds.sort()
  return out
}

if (typeof module !== "undefined") module.exports = { plainTooltip, readLive, readStats, readClear, generationAtLeast, groupCurrent }
