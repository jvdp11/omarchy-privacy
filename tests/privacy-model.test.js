const test = require("node:test");
const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { plainTooltip, readLive, readStats, readClear, generationAtLeast, groupCurrent } = require("../PrivacyModel.js");

const source = name => readFileSync(`${__dirname}/../${name}`, "utf8");

test("dynamic names stay literal at both shared tooltip sinks and in local labels", () => {
  assert.equal(source("PrivacyModel.js").includes("\ufffd"), false);
  assert.equal(plainTooltip("Camera: <b>Meeting & Notes</b>"), "Camera: \u2039b\u203aMeeting & Notes\u2039/b\u203a");
  assert.match(source("BarWidget.qml"), /return PrivacyModel\.plainTooltip\(lines\.join\(/);
  assert.match(source("BarWidget.qml"), /tooltipText: root\.tooltip\(\)/);
  assert.match(source("AppLine.qml"), /tooltipText: PrivacyModel\.plainTooltip\(root\.actionTip\)/);
  assert.match(source("Label.qml"), /textFormat: Text\.PlainText/);
});

test("ordinary property-like app names group without collisions", () => {
  const rows = [
    {name: "constructor", kind: "mic", start: 5},
    {name: "constructor", kind: "camera", start: 4, hidden: true},
    {name: "__proto__", kind: "mic", start: 6},
  ];
  assert.deepEqual(groupCurrent(rows), [
    {name: "constructor", kinds: ["camera", "mic"], start: 4, hidden: true, where: ""},
    {name: "__proto__", kinds: ["mic"], start: 6, hidden: false, where: ""},
  ]);
});

test("watcher output does not mistake malformed state for idle or cap live apps at 20", () => {
  const app = {name: "Meeting"};
  assert.equal(readLive('{"mic":[]}'), null);
  assert.equal(readLive(" ".repeat(262145)), null);
  const state = readLive(JSON.stringify({mic: [null, {}, ...Array(25).fill(app)], camera: [], screen: []}));
  assert.equal(state.mic.length, 25);
  assert.equal(readLive('{"mic":[null],"camera":[],"screen":[]}'), null);
  assert.equal(readLive(JSON.stringify({mic: [{name: "App"}], camera: [], screen: []})).mic[0].since, null);
});

test("malformed mute fields cannot authorize a UI mute action", () => {
  const live = (mic) => readLive(JSON.stringify({mic, camera: [], screen: []})).mic;
  assert.equal(live([{name: "App", pid: 12, canMute: true}])[0].canMute, true);
  for (const fields of [{pid: "12"}, {pid: -12}, {hidden: true}, {canMute: "true"}]) {
    const row = live([{name: "App", pid: 12, canMute: true, ...fields}])[0];
    assert.equal(row.canMute, false);
  }
});

test("live coverage is independent of positive detections and blank history epochs", () => {
  const live = {mic: [{name: "Direct capture", direct: true}], camera: [], screen: [], generation: "123"};
  const available = {mic: false, camera: true, screen: false};
  const decoded = readLive(JSON.stringify({...live, available}));
  assert.deepEqual(decoded.available, available);
  assert.equal(decoded.mic[0].direct, true);
  assert.equal(decoded.generation, "123");
  assert.equal(readLive(JSON.stringify({...live, available: {mic: "no"}})), null);
  assert.deepEqual(readLive(JSON.stringify(live)).available, {mic: true, camera: true, screen: true});
  assert.equal(readClear('{"generation":"123"}'), "123");
  assert.equal(readClear('{"generation":123}'), "");
  const before = "1785000000000000000", after = "1785000000000000001";
  assert.equal(generationAtLeast(before, after), false);
  assert.equal(generationAtLeast("", after), false);
  assert.equal(generationAtLeast(after, after), true);
  assert.equal(generationAtLeast("1000", "999"), true);
});

test("history only accepts valid, bounded rows", () => {
  const tally = {mic: 0, camera: 0, screen: 3, shots: 0};
  const row = {name: "Demo", kind: "screen", start: 5, end: null, where: ""};
  const stats = {now: 10, today: tally, days: [{...tally, date: "2026-12-05", label: "Sat"}],
    current: [row], apps: [{...tally, name: "Demo", last: 10, sessions: 1}],
    recent: [{...row, kinds: ["screen"]}]};
  assert.deepEqual(readStats(JSON.stringify(stats)), stats);
  const legacy = {...stats, recent: [{...row, start: 5.25, end: 5, kinds: ["screen"]}]};
  assert.deepEqual(readStats(JSON.stringify(legacy)), legacy);
  for (const change of [{days: [null]}, {apps: {}}, {current: [{...row, kind: "bad"}]},
    {recent: [{...row, kinds: "screen"}]}, {today: {...tally, screen: -4}}, {now: 1e15}]) {
    assert.equal(readStats(JSON.stringify({...stats, ...change})), null);
  }
});
