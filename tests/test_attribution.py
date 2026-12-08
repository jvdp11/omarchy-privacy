import importlib.machinery
import importlib.util
import json
import os
from pathlib import Path
import contextlib
import io
import unittest
from unittest.mock import Mock, patch

loader = importlib.machinery.SourceFileLoader("privacy_watch", str(Path(__file__).resolve().parents[1] / "bin/privacy-watch"))
spec = importlib.util.spec_from_loader(loader.name, loader)
watch = importlib.util.module_from_spec(spec)
loader.exec_module(watch)


def exes(table):
    def readlink(path):
        pid = int(path.split("/")[2])
        if pid not in table:
            raise OSError
        return table[pid]
    return patch.object(os, "readlink", readlink)


class AttributionTest(unittest.TestCase):
    def test_exe_is_needs_the_expected_binary_in_a_system_directory(self):
        with exes({1: "/usr/bin/quickshell", 2: "/usr/bin/quickshell (deleted)", 3: "/home/u/quickshell", 4: "/usr/bin/other"}):
            self.assertTrue(watch.exe_is(1, watch.METER_EXES))
            self.assertTrue(watch.exe_is(2, watch.METER_EXES))
            self.assertFalse(watch.exe_is(3, watch.METER_EXES))
            self.assertFalse(watch.exe_is(4, watch.METER_EXES))
            self.assertFalse(watch.exe_is(5, watch.METER_EXES))

    def test_a_stream_naming_itself_like_a_meter_is_not_one(self):
        with exes({10: "/usr/bin/quickshell", 11: "/usr/bin/python3.13"}):
            self.assertTrue(watch.is_meter({"node.name": "quickshell"}, 10))
            self.assertTrue(watch.is_meter({"media.name": "Peak detect"}, 10))
            self.assertFalse(watch.is_meter({"node.name": "quickshell"}, 11))
            self.assertFalse(watch.is_meter({"media.name": "Peak detect"}, 0))
            self.assertFalse(watch.is_meter({"node.name": "firefox"}, 10))

    def test_the_server_side_pid_wins_over_the_declared_one(self):
        with exes({20: "/usr/bin/pw-cat", 21: "/usr/bin/pipewire"}):
            self.assertEqual(watch.stream_pid({"application.process.id": "10"}, {"pipewire.sec.pid": "20"}), 20)
            # pipewire-pulse connects for Pulse clients: only the declared pid says which one
            self.assertEqual(watch.stream_pid({"application.process.id": "10"}, {"pipewire.sec.pid": "21"}), 10)
            self.assertEqual(watch.stream_pid({"application.process.id": "10"}, {}), 10)
            self.assertEqual(watch.stream_pid({"application.process.id": "x"}, {"pipewire.sec.pid": "y"}), 0)

    def test_microphone_mute_uses_the_same_source_filter_and_selected_process(self):
        source = lambda index, **kw: {"index": index, **kw}
        output = lambda index, target, pid=40, **kw: {
            "index": index, "source": target, "client": pid, "properties": {"application.process.id": pid}, **kw}
        listings = {
            "sources": [source(1, name="mic", mute=True), source(2, name="output.monitor"),
                        source(4, name="playback", monitor_of_sink=0)],
            "clients": [{"index": pid, "properties": {"pipewire.sec.pid": str(pid)}} for pid in (40, 41, 42)],
            "source-outputs": [output(10, 1, mute=False), output(11, 2), output(12, 1, corked=True),
                               output(13, 1, pid=41), output(14, 3, pid=42), output(15, 4, mute=False), output([], 1)],
        }
        with patch.multiple(watch, run_json=lambda cmd, probe=None: listings[cmd[-1]], app_pid=lambda p: p,
                            owner=lambda p: watch.UID, exe_is=lambda *_: False,
                            app_name=lambda pid, given: "Unknown source" if pid == 42 else "Demo",
                            alsa_capture=lambda probe=None: [], run=Mock(return_value="")):
            mic = watch.mic_apps()[0]
            self.assertTrue(mic["muted"])
            self.assertFalse(mic["streamMuted"], "device mute is not per-stream mute")
            self.assertFalse(mic["canMute"], "a display name can cover more than one process")
            self.assertFalse(watch.mute_app("Demo")["ok"])
            listings["source-outputs"] = [s for s in listings["source-outputs"] if s["source"] != 3]
            self.assertFalse(watch.mute_app("Demo", 40)["ok"], "malformed stream index blocks mutation")
            watch.run.assert_not_called()
            listings["source-outputs"].pop()
            self.assertEqual(watch.mute_app("Demo", 40), {"ok": True, "muted": True})
            watch.run.assert_called_once_with(["pactl", "set-source-output-mute", "10", "1"])
            watch.run.return_value = None
            self.assertFalse(watch.mute_app("Demo", 40)["ok"])
            watch.run.reset_mock()
            with patch.object(watch, "alsa_capture", return_value=[{"name": "Demo", "pid": 40}]):
                self.assertFalse(watch.mute_app("Demo", 40)["ok"])
            watch.run.assert_not_called()

    def test_declared_only_identity_cannot_hide_or_control_a_microphone(self):
        listings = {"sources": [{"index": 1, "name": "mic"}], "clients": [],
                    "source-outputs": [{"index": 10, "source": 1, "mute": False,
                                        "properties": {"media.name": "Peak detect", "pipewire.sec.pid": "42",
                                                       "application.process.id": "42"}}]}
        with patch.multiple(watch, run_json=lambda cmd, probe=None: listings[cmd[-1]], app_pid=lambda p: p,
                            app_name=lambda *_: "Meter", exe_is=lambda *_: True, owner=lambda p: watch.UID,
                            run=Mock()):
            app = list(watch.mic_streams())[0][1]
            self.assertFalse(app["pidVerified"])
            self.assertFalse(app["canMute"])
            self.assertFalse(watch.mute_app("Meter", 42)["ok"])
            watch.run.assert_not_called()

    def test_inactive_graph_links_are_not_camera_or_portal_use(self):
        nodes = {1: {"props": {"media.class": "Video/Source", "device.api": "v4l2"}},
                 2: {"props": {"media.class": "Video/Source", "node.name": "desktop-portal"}},
                 3: {"state": "running", "props": {"application.name": "Call"}}}
        links = [{"output-node-id": i, "input-node-id": 3, "state": "paused"} for i in (1, 2)]
        with patch.object(watch, "pipewire_graph", return_value=(nodes, links, {})):
            self.assertEqual(watch.pipewire_camera_apps(), [])
            self.assertEqual(watch.portal_screen_apps(), [])
            links[0]["state"] = "active"
            self.assertEqual([a["name"] for a in watch.pipewire_camera_apps()], ["Call"])

    def test_device_coverage_is_independent_and_keeps_positive_detections_on_partial_failure(self):
        helper = {"sources": '[{"index":1,"name":"mic"}]', "clients": "[]", "source-outputs": "[]", "pw-dump": "[]"}
        graph = Mock(sock=object())
        graph.sharing.return_value = []
        with patch.multiple(watch, run=lambda cmd: helper[cmd[-1]], casts=graph,
                            alsa_capture=lambda probe: [{"name": "Direct mic", "pid": 42, "muted": False}],
                            remote_apps=lambda probe: [{"name": "Remote desktop", "pid": 5}],
                            camera_holders=lambda probe: {"/dev/video0": [1, 2]},
                            exe_is=lambda p, names: p == 1 and names == watch.PIPEWIRE,
                            app_pid=lambda p: p, app_name=lambda p: "Camera app", owner=lambda p: watch.UID):
            self.assertEqual(watch.state(camera_events=True)["available"], dict.fromkeys(watch.KINDS, True))
            for failed in ("sources", "clients", "source-outputs"):
                old = helper[failed]
                for bad in (None, "", "invalid json", "{}", "[0]", "[{}]"):
                    helper[failed] = bad
                    packet = watch.state(camera_events=True)
                    self.assertEqual(packet["available"], {"mic": False, "camera": True, "screen": True})
                    self.assertEqual([a["name"] for a in packet["mic"]], ["Direct mic"])
                    self.assertFalse(packet["mic"][0]["canMute"])
                helper[failed] = old
            helper["source-outputs"] = json.dumps([{"index": 10, "source": 1, "mute": False,
                                                    "properties": {"application.name": "Call"}}])
            helper["clients"], helper["pw-dump"], graph.sock = None, None, None
            packet = watch.state(camera_events=True)
            self.assertEqual(packet["available"], dict.fromkeys(watch.KINDS, False))
            self.assertEqual([a["name"] for a in packet["mic"]], ["Call", "Direct mic"])
            self.assertEqual([a["name"] for a in packet["camera"]], ["Camera app"])
            self.assertEqual([a["name"] for a in packet["screen"]], ["Remote desktop"])
            helper["sources"] = None
            self.assertEqual([a["name"] for a in watch.state()["mic"]], ["Direct mic"],
                             "unresolved Pulse source might be a monitor, not a confirmed microphone")

    def test_paused_stream_without_a_source_keeps_the_microphone_observable(self):
        # Asahi's speaker/mic safety filter keeps an idle, corked input stream
        # linked to no source (index 0xffffffff); it records nothing.
        listings = {"sources": [{"index": 1, "name": "mic"}], "clients": [],
                    "source-outputs": [{"index": 70, "source": 0xffffffff, "corked": True, "mute": False,
                                        "properties": {"node.name": "sgv2.mic.j716.in",
                                                       "media.name": "MacBook Pro Microphone"}}]}
        with patch.object(watch, "run_json", side_effect=lambda cmd, probe=None: listings[cmd[-1]]):
            probe = watch.Probe()
            self.assertEqual(list(watch.mic_streams(probe)), [])
            self.assertTrue(probe.available)

    def test_camera_without_device_events_and_screen_without_compositor_are_partial(self):
        with patch.multiple(watch, run=lambda cmd: "[]", alsa_capture=lambda probe: [],
                            camera_holders=lambda probe: {}, casts=None, remote_apps=lambda probe: []):
            self.assertEqual(watch.state()["available"], {"mic": True, "camera": False, "screen": False})

    def test_partial_camera_watch_install_is_not_a_healthy_camera_observer(self):
        watcher = watch.Inotify.__new__(watch.Inotify)
        watcher.fd, watcher.libc = 123, Mock()
        watcher.watches, watcher.devs, watcher.net = {}, {}, {}
        with patch.object(watch, "video_devices", return_value=["/dev/video0"]), \
             patch.object(watch.os.path, "isdir", return_value=False), patch.object(watch.glob, "glob", return_value=[]):
            watcher.libc.inotify_add_watch.side_effect = [1, -1, 1, 2]
            watcher.rewatch()
            self.assertFalse(watcher.camera_ready)
            watcher.rewatch()
            self.assertTrue(watcher.camera_ready)

    def test_failed_portal_attribution_keeps_the_positive_compositor_share(self):
        casts = watch.Casts.__new__(watch.Casts)
        casts.portal_until = 0.0
        casts.held, casts.run_start, casts.named, casts.sock = {b"1": 1}, 10, [], object()
        with patch.multiple(watch, casts=casts, run=lambda cmd: None if cmd == ["pw-dump"] else "[]",
                            alsa_capture=lambda probe: [], camera_holders=lambda probe: {},
                            remote_apps=lambda probe: [], recorder_apps=lambda probe: []), \
             patch.object(watch.time, "monotonic", return_value=15):
            packet = watch.state(camera_events=True)
            self.assertEqual(packet["available"], {"mic": True, "camera": True, "screen": False})
            self.assertEqual([app["name"] for app in packet["screen"]], ["Unknown app"])

    def test_preexisting_portal_graph_without_a_start_event_is_observed_and_throttled(self):
        source = {"media.class": "Video/Source", "node.name": "xdg-desktop-portal-hyprland"}
        nodes = {1: {"props": source}, 2: {"state": "running", "props": {"application.name": "Meeting"}}}
        link = {"output-node-id": 1, "input-node-id": 2, "state": "active"}
        casts = watch.Casts.__new__(watch.Casts)
        casts.sock, casts.held, casts.run_start, casts.last, casts.portal_until = object(), {}, None, 0, 0
        with patch.object(watch, "pipewire_graph", return_value=(nodes, [link], {})) as graph, \
             patch.multiple(watch, casts=casts, remote_apps=lambda probe: []), \
             patch.object(watch.time, "monotonic", return_value=25):
            self.assertEqual(watch.screen_apps(baseline=False), [])
            graph.assert_not_called()
            apps = watch.screen_apps()
            self.assertEqual([a["name"] for a in apps], ["Meeting"])
            apps[0]["where"] = "old title"
            self.assertNotIn("where", watch.screen_apps()[0])
            graph.assert_called_once()
            # A stop without a matching start must refresh even inside the cache window.
            with patch.object(watch.time, "monotonic", return_value=26):
                graph.return_value = (nodes, [], {})
                self.assertTrue(casts.event(False, b"1"))
                self.assertEqual(watch.screen_apps(baseline=bool(casts.portal_rows)), [])
                graph.return_value = (nodes, [link], {})
            with patch.object(watch.time, "monotonic", return_value=30):
                source["device.api"] = "v4l2"
                self.assertEqual(watch.screen_apps(), [], "a portal camera is not a screen share")
            source.pop("device.api")
            source["node.name"] = "my portal webcam"
            self.assertEqual(watch.portal_screen_apps(), [], "a substring alone cannot establish a portal")

    def test_failed_idle_baseline_is_unavailable_despite_a_connected_event_socket(self):
        casts = watch.Casts.__new__(watch.Casts)
        casts.sock, casts.held, casts.run_start, casts.last, casts.portal_until = object(), {}, None, 0, 0
        with patch.multiple(watch, casts=casts, remote_apps=lambda probe: [], camera_holders=lambda probe: {},
                            alsa_capture=lambda probe: [], run=lambda cmd: None if cmd == ["pw-dump"] else "[]"):
            packet = watch.state(camera_events=True)
            self.assertFalse(packet["available"]["screen"])
            self.assertEqual(packet["screen"], [])

    def test_camera_evidence_is_matched_per_device(self):
        with patch.multiple(watch, camera_holders=lambda probe=None: {"/dev/video0": [8]},
                            camera_opens={"/dev/video0": 1, "/dev/video1": 1},
                            exe_is=lambda *_: False, app_pid=lambda p: p, app_name=lambda p: "Camera app",
                            owner=lambda p: watch.UID):
            self.assertEqual([a["name"] for a in watch.camera_apps()], ["Camera app", watch.HIDDEN])
            watch.camera_opens.pop("/dev/video1")
            self.assertEqual([a["name"] for a in watch.camera_apps()], ["Camera app"])

    def test_remote_peer_names_never_trigger_a_network_lookup(self):
        with patch.multiple(watch, _hosts={}, run=Mock()), \
             patch("builtins.open", unittest.mock.mock_open(read_data="192.0.2.1 workstation.example\n")):
            self.assertEqual(watch.host_name("workstation"), "")
            self.assertEqual(watch.host_name("192.0.2.1"), "workstation")
            self.assertEqual(watch.host_name("192.0.2.2"), "192.0.2.2")
            watch.run.assert_not_called()

    def test_remote_server_must_belong_to_this_account_and_not_another_compositor(self):
        envs = {1: "SSH_CONNECTION=   ", 2: "HYPRLAND_INSTANCE_SIGNATURE=other", 3: ""}
        with patch.object(watch.os, "listdir", return_value=["1", "2", "3"]), \
             patch.dict(watch.os.environ, HYPRLAND_INSTANCE_SIGNATURE="demo"), \
             patch.multiple(watch, owner=lambda p: watch.UID + (p == 3),
                            proc=lambda p, key: "gliff-server" if key == "comm" else envs[p]):
            self.assertEqual([a["pid"] for a in watch.remote_apps()], [1])

    def test_mute_name_is_not_parsed_as_a_mode(self):
        with patch.object(watch.sys, "argv", ["privacy-watch", "mute", "--watch", "40"]), \
             patch.object(watch, "mute_app", return_value={"ok": True}) as mute, \
             contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(watch.main(), 0)
        mute.assert_called_once_with("--watch", 40)
