import importlib.machinery
import importlib.util
import contextlib
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

loader = importlib.machinery.SourceFileLoader("privacy_watch", str(Path(__file__).resolve().parents[1] / "bin/privacy-watch"))
spec = importlib.util.spec_from_loader(loader.name, loader)
watch = importlib.util.module_from_spec(spec)
loader.exec_module(watch)


class HistoryTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.directory = Path(self.temp.name) / "state"
        self.notes = []
        self.patch = patch.multiple(watch, STATE_DIR=str(self.directory), LOG=str(self.directory / "sessions.jsonl"),
                                    OPEN=str(self.directory / "open.json"), KNOWN=str(self.directory / "known.json"),
                                    SETTINGS=str(Path(self.temp.name) / "settings.json"),
                                    notify=lambda title, body, critical=False: self.notes.append((title, critical)),
                                    run=Mock(return_value='[{"pid": 7, "title": "Weekly call"}]'))
        self.patch.start()
        self.addCleanup(self.patch.stop)

    @staticmethod
    def state(active=True):
        return {"mic": [{"name": "Demo", "pid": 1}] if active else [], "camera": [], "screen": []}

    def test_clear_resets_existing_watcher_and_session_end(self):
        h = watch.History()
        h.update(self.state(), now=1000)
        h.update(self.state(), now=1990)
        with patch.object(watch.time, "time", return_value=2000):
            watch.clear()
        h.update(self.state(), now=2001)
        self.assertEqual(next(iter(h.open.values()))["since"], 2000)
        h.update(self.state(False), now=2010)
        self.assertEqual(watch.read_log()[0]["start"], 2000)

    def test_shutdown_cannot_restore_cleared_state(self):
        h = watch.History()
        h.update(self.state(), now=1000)
        h.update(self.state(), now=1990)
        with patch.object(watch.time, "time", return_value=2000):
            watch.clear()
            h.save()
        self.assertEqual(watch.clean_open(watch.read_json(watch.OPEN, {}))["mic\tDemo"]["since"], 2000)

    def test_clear_does_not_restore_stale_sessions(self):
        h = watch.History()
        h.update(self.state(), now=1000)
        with patch.object(watch.time, "time", return_value=2000):
            watch.clear()
            h.save()
        self.assertEqual(watch.clean_open(watch.read_json(watch.OPEN, {})), {})

    def test_partial_clear_cannot_restore_an_old_open_title(self):
        Path(watch.SETTINGS).write_text('{"titles": true}')
        h = watch.History()
        h.update({"mic": [{"name": "Zen Browser", "pid": 7}], "camera": [], "screen": []}, now=1000)
        Path(watch.LOG).mkdir()  # a malformed log can't be removed as a file
        with patch.object(watch.time, "time", return_value=1010), self.assertRaises(IsADirectoryError):
            watch.clear()
        h.save()
        self.assertNotIn("where", watch.clean_open(watch.read_json(watch.OPEN, {}))["mic\tZen Browser"])

    def test_history_neither_uses_linked_files_nor_blocks_on_special_files(self):
        self.directory.mkdir(mode=0o700)
        safe = Path(self.temp.name) / "old.json"
        safe.write_text("{}")
        safe.chmod(0o644)
        Path(watch.OPEN).symlink_to(safe)
        os.link(safe, watch.KNOWN)
        os.mkfifo(watch.LOG)
        h = watch.History()
        self.assertEqual(h.open, {})
        self.assertEqual(watch.read_log(), [])
        self.assertEqual(safe.stat().st_mode & 0o777, 0o644)
        self.assertEqual(safe.read_text(), "{}")

    def test_history_modes_and_existing_file_migration(self):
        h = watch.History()
        h.update(self.state(), now=1000)
        h.update(self.state(False), now=1010)
        self.directory.chmod(0o755)
        Path(watch.LOG).chmod(0o644)
        Path(watch.OPEN).chmod(0o644)
        watch.History()
        self.assertEqual(self.directory.stat().st_mode & 0o777, 0o700)
        for path in (watch.LOG, watch.OPEN):
            self.assertEqual(Path(path).stat().st_mode & 0o777, 0o600)

    # ---- sites, first use, hidden use, screenshots ----

    def test_site_is_kept_with_the_session(self):
        Path(watch.SETTINGS).write_text('{"titles": true}')
        h = watch.History()
        cur = h.update({"mic": [{"name": "Zen Browser", "pid": 7}], "camera": [], "screen": []}, now=1000)
        self.assertEqual(cur["mic"][0]["where"], "Weekly call")
        h.update(self.state(False), now=1100)
        self.assertEqual(watch.read_log()[0]["where"], "Weekly call")
        with patch.object(watch.time, "time", return_value=1101):
            self.assertEqual(watch.stats()["recent"][0]["where"], "Weekly call")
        Path(watch.SETTINGS).write_text('{"titles": false}')
        h.update({"mic": [{"name": "Zen Browser", "pid": 7}], "camera": [], "screen": []}, now=1200)
        self.assertNotIn("where", next(iter(h.open.values())), "titles off: nothing kept")

    def test_title_opt_out_applies_to_running_sessions_even_before_next_observation(self):
        Path(watch.SETTINGS).write_text('{"titles": true}')
        h = watch.History()
        state = self.state()
        state["mic"][0]["pid"] = 7
        h.update(state, now=1000)
        path = Path(watch.SETTINGS)
        path.write_text('{"titles": false}')
        with patch.object(watch.time, "time", return_value=1001):
            self.assertEqual(watch.stats()["current"][0]["where"], "")
        self.assertNotIn("where", h.update(state, now=1002)["mic"][0])
        h.update(self.state(False), now=1010)
        self.assertNotIn("Weekly call", Path(watch.LOG).read_text())

    def test_unverified_or_changed_pid_cannot_borrow_a_window_title(self):
        Path(watch.SETTINGS).write_text('{"titles": true}')
        h = watch.History()
        active = lambda p, trusted: {"mic": [{"name": "Demo", "pid": p, "pidVerified": trusted}],
                                     "camera": [], "screen": []}
        self.assertNotIn("where", h.update(active(7, False), now=1000)["mic"][0])
        watch.run.assert_not_called()
        h.update(self.state(False), now=1010)
        self.assertEqual(h.update(active(7, True), now=1020)["mic"][0]["where"], "Weekly call")
        self.assertNotIn("where", h.update(active(8, True), now=1030)["mic"][0])

    def test_title_lookup_uses_one_snapshot_for_simultaneous_starts(self):
        Path(watch.SETTINGS).write_text('{"titles": true}')
        active = self.state()
        active["camera"] = [{"name": "Camera", "pid": 7}]
        h = watch.History()
        h.update(active, now=1000)
        watch.run.assert_called_once_with(["hyprctl", "clients", "-j"])

    def test_broken_settings_do_not_reenable_title_collection(self):
        path = Path(watch.SETTINGS)
        self.assertFalse(watch.settings()["titles"], "a first install has not opted in")
        for data in ("broken", "null", "[]", "{}", '{"titles":"false"}', '{"titles":"true"}', '{"titles":1}'):
            path.write_text(data)
            self.assertFalse(watch.settings()["titles"])
        path.unlink()
        target = path.with_suffix(".dotfile")
        path.symlink_to(target)
        self.assertFalse(watch.settings()["titles"])
        target.write_text('{"titles": true}')
        self.assertTrue(watch.settings()["titles"])
        target.unlink()
        os.mkfifo(target)
        self.assertFalse(watch.settings()["titles"])

    def test_sleep_gap_is_not_time_spent_using_the_microphone(self):
        h = watch.History()
        h.update(self.state(), now=1000)
        h.update(self.state(), now=1010)
        cur = h.update(self.state(), now=2010)
        self.assertEqual(cur["mic"][0]["since"], 2010)
        self.assertEqual([(s["start"], s["end"]) for s in watch.read_log()], [(1000, 1010)])

    def test_loss_of_coverage_freezes_missing_app_but_keeps_confirmed_activity(self):
        h = watch.History()
        h.update(self.state(), now=1000)
        h.update(self.state(), now=1010)
        partial = self.state(False)
        partial.update(available={"mic": False, "camera": True, "screen": True})
        partial["mic"] = [{"name": "Direct", "pid": 2}]
        h.update(partial, now=1020)
        self.assertEqual(watch.read_log(), [], "an unavailable source is not a stop")
        with patch.object(watch.time, "time", return_value=1030):
            st = watch.stats()
        self.assertEqual([a["name"] for a in st["current"]], ["Direct"])
        self.assertEqual({a["name"]: a["mic"] for a in st["apps"]}, {"Direct": 10, "Demo": 10})
        h = watch.History()   # survive a watcher restart while a source is unavailable
        h.update(partial, now=1050)
        h.update(self.state(False), now=1060)
        logged = {s["name"]: (s["start"], s["end"]) for s in watch.read_log()}
        self.assertEqual(logged, {"Demo": (1000, 1010), "Direct": (1020, 1060)})

    def test_short_outage_resumes_same_session_but_long_outage_stops_at_last_observation(self):
        h = watch.History()
        missing = dict(self.state(False), available={"mic": False})
        h.update(self.state(), now=1000)
        h.update(missing, now=1010)
        self.assertEqual(h.update(self.state(), now=1020)["mic"][0]["since"], 1000)
        h.update(missing, now=1040)
        h.update(missing, now=1020 + watch.RESUME + 1)
        self.assertEqual([(s["start"], s["end"]) for s in watch.read_log()], [(1000, 1020)])
        self.assertFalse(h.open)

    def test_blocked_history_command_times_out_without_clear_or_device_access(self):
        with watch.state_lock(), patch.object(watch, "LOCK_TIMEOUT", 0.02), \
             patch.object(watch, "Inotify", side_effect=AssertionError("unexpected device access")), \
             patch.object(watch.signal, "signal"):
            for args in (["stats"], ["clear"], ["--watch"]):
                with patch.object(watch.sys, "argv", ["privacy-watch"] + args), \
                     contextlib.redirect_stderr(io.StringIO()) as err, contextlib.redirect_stdout(io.StringIO()) as out:
                    self.assertEqual(watch.main(), 1)
                self.assertIn("timed out waiting for the privacy history lock", err.getvalue())
                self.assertEqual(out.getvalue(), "")
        self.assertFalse(Path(watch.OPEN).exists())
        self.assertEqual(watch.stats()["current"], [], "the next invocation can acquire the released lock")

    def test_concurrent_watchers_have_one_writer_and_reader_takes_over(self):
        with watch.state_lock() as directory:
            a, b = [watch.regular_fd("watcher.lock", os.O_RDWR | os.O_CREAT, directory) for _ in range(2)]
        with os.fdopen(b, "r+"), patch.object(watch.time, "time", return_value=1010):
            with os.fdopen(a, "r+"):
                first, second = watch.WatchHistory(a), watch.WatchHistory(b)
                first.update(self.state())
                self.assertEqual(second.update(self.state())["mic"][0]["since"], 1010)
                first.shots([(1009, "Screenshot")])
                second.shots([(1009, "Screenshot")])
                second.update(self.state(False))
                second.save()
                self.assertEqual(len(watch.stats()["current"]), 1)
                self.assertEqual(len(self.notes), 1)
            with patch.object(watch.time, "time", return_value=1020):
                second.update(self.state())
                second.update(self.state(False))
                self.assertEqual([s["kind"] for s in watch.read_log()], ["shot", "mic"])
                self.assertEqual(watch.stats()["current"], [])

    def test_cli_clear_generation_reaches_writer_reader_and_preserves_real_screenshot_cutoff(self):
        Path(watch.SETTINGS).write_text('{"titles": true}')
        active = lambda: {"mic": [{"name": "Browser", "pid": 7}], "camera": [], "screen": []}
        with watch.state_lock() as directory:
            a, b = [watch.regular_fd("watcher.lock", os.O_RDWR | os.O_CREAT, directory) for _ in range(2)]
        epoch = 1800000000
        with os.fdopen(a, "r+"), os.fdopen(b, "r+"), patch.object(watch, "boot_id", return_value="same-boot"):
            first, second = watch.WatchHistory(a), watch.WatchHistory(b)
            with patch.object(watch.time, "time", return_value=epoch):
                initial = first.update(active())
                self.assertEqual(initial["generation"], "0")
                self.assertEqual(second.update(active())["mic"][0]["where"], "Weekly call")

            def clear_cli(now, mono):
                with patch.object(watch.sys, "argv", ["privacy-watch", "clear"]), \
                     patch.object(watch.time, "time", return_value=now), \
                     patch.object(watch.time, "monotonic", return_value=mono), contextlib.redirect_stdout(io.StringIO()) as out:
                    self.assertIn(watch.main(), (0, None))
                result = json.loads(out.getvalue())
                self.assertEqual(set(result), {"generation"})
                self.assertRegex(result["generation"], r"^[0-9]{1,20}$")
                return result["generation"]

            g1 = clear_cli(epoch + 10, 100)
            with patch.object(watch.time, "time", return_value=epoch + 10):
                for watcher in (second, first):
                    cur = watcher.update(active())
                    self.assertEqual(cur["generation"], g1)
                    self.assertNotIn("where", cur["mic"][0])
            g2 = clear_cli(epoch - 10, 120)
            self.assertEqual(int(g2), int(g1) + 1)
            with patch.object(watch.time, "time", return_value=epoch - 5):
                self.assertEqual(second.update(active())["generation"], g2)
                self.assertEqual(first.update(active())["generation"], g2)
                first.shots([(epoch + 5, "old before clock change", 119), (epoch - 8, "new", 122),
                             (epoch - 9, "legacy new"), (epoch - 11, "legacy old")])
            self.assertEqual([s["name"] for s in watch.read_log()], ["new", "legacy new"])

    def test_reader_alerts_on_its_own_compositor_transitions_but_not_same_compositor_echoes(self):
        with watch.state_lock() as directory:
            fds = [watch.regular_fd("watcher.lock", os.O_RDWR | os.O_CREAT, directory) for _ in range(4)]
        def display(name=None, available=True):
            return {"mic": [], "camera": [], "screen": [{"name": name, "pid": 7}] if name else [],
                    "available": {"screen": available}}
        with contextlib.ExitStack() as stack:
            a, b, c, d = [stack.enter_context(os.fdopen(fd, "r+")) for fd in fds]
            with patch.dict(watch.os.environ, HYPRLAND_INSTANCE_SIGNATURE="desktop"):
                writer, echo = watch.WatchHistory(a.fileno()), watch.WatchHistory(b.fileno())
            with patch.dict(watch.os.environ, HYPRLAND_INSTANCE_SIGNATURE="laptop"):
                reader, duplicate = watch.WatchHistory(c.fileno()), watch.WatchHistory(d.fileno())
            stack.callback(reader.close)
            stack.callback(duplicate.close)
            writer.update(display("Call A"))
            echo.update(display("Call A"))
            reader.update(display("Call B"))
            duplicate.update(display("Call B"))
            reader.update(display(None, False))
            reader.update(display("Call B"))
            duplicate.update(display("Call B"))
            reader.update(display())
            reader.update(display("Call B"))
            duplicate.update(display("Call B"))
            self.assertEqual([n[0] for n in self.notes],
                             ["Call A uses your screen"] + ["Your screen is being shared: Call B"] * 2)
            self.assertEqual([a["name"] for a in watch.stats()["current"]], ["Call A"])
            a.close()
            reader.update(display("Call B"))
            self.assertEqual(len(self.notes), 3, "leadership handoff must not re-alert the same share")

    def test_clear_removes_only_known_legacy_and_crash_temp_names(self):
        h = watch.History()
        outside = Path(self.temp.name) / "keep"
        outside.write_text("unchanged")
        for name in ("open.json.tmp", ".sessions.jsonl." + "a" * 32 + ".tmp", "cleared.json"):
            (self.directory / name).write_text("private history")
        (self.directory / "known.json.tmp").symlink_to(outside)
        (self.directory / "notes.tmp").write_text("keep")
        watch.clear()
        h.save()
        self.assertEqual(outside.read_text(), "unchanged")
        self.assertEqual({p.name for p in self.directory.iterdir()}, {"notes.tmp", "open.json", "history.lock"})

    def test_bounded_history_removes_invalid_records_and_enforces_retention(self):
        h = watch.History()
        now = 10000000
        record = lambda name, t: json.dumps({"kind": "mic", "name": name, "start": t, "end": t + 5})
        Path(watch.LOG).write_text("old private data" * 1000 + "\n" + "\n".join(
            [record("Expired", 1), record("Recent", now - 30), record("Future", now + 60)]) + "\n")
        with patch.object(watch.time, "time", return_value=now), patch.object(watch, "MAX_LOG", 512):
            self.assertEqual([s["name"] for s in watch.stats()["recent"]], ["Recent"])
            h.prune()
            self.assertNotIn("old private data", Path(watch.LOG).read_text())
            self.assertNotIn("Expired", Path(watch.LOG).read_text())
            for i in range(10):
                h.log("mic\tApp" + str(i), now - 10, now - 5)
                self.assertLessEqual(Path(watch.LOG).stat().st_size, 512)
            self.assertEqual(watch.read_log()[-1]["name"], "App9")

    def test_totals_do_not_double_count_overlapping_apps_or_old_duplicate_records(self):
        h = watch.History()
        now = watch.day_start(watch.time.time()) + 3600
        h.log("mic\tA", now - 60, now - 20)
        h.log("mic\tA", now - 60, now - 20)
        h.log("mic\tB", now - 30, now - 10)
        with patch.object(watch.time, "time", return_value=now):
            stats = watch.stats()
        self.assertEqual(stats["today"]["mic"], 50)
        self.assertEqual({a["name"]: a["mic"] for a in stats["apps"]}, {"A": 40, "B": 20})

    def test_first_use_notifies_once_and_hidden_always(self):
        h = watch.History()
        h.update(self.state(), now=1000)
        self.assertEqual(self.notes, [("Demo uses the microphone", False)])
        h.update(self.state(False), now=1010)
        h.update(self.state(), now=1020)
        self.assertEqual(len(self.notes), 1, "not again for a known app")
        hidden = {"mic": [], "camera": [{"name": watch.HIDDEN, "pid": 0, "hidden": True}], "screen": []}
        h.update(hidden, now=1030)
        h.update(self.state(False), now=1040)
        h.update(hidden, now=1050)
        self.assertEqual([n for n in self.notes if n[1]], [("Something outside your session uses the camera", True)] * 2)
        Path(watch.SETTINGS).write_text('{"notifyNew": false}')
        h.update({"mic": [{"name": "Other", "pid": 2}], "camera": [], "screen": []}, now=1060)
        self.assertEqual(len([n for n in self.notes if not n[1]]), 1)

    def test_existing_history_is_not_new(self):
        h = watch.History()
        h.log("mic\tDemo", 100, 200)
        h.update(self.state(), now=1000)
        self.assertEqual(self.notes, [])

    def test_screenshots_counted_per_day(self):
        h = watch.History()
        now = watch.time.time()
        h.shots([(now - 10, "grim"), (now - 5, "Screenshot")])
        st = watch.stats()
        self.assertEqual(st["today"]["shots"], 2)
        self.assertEqual(st["recent"], [], "screenshots are counted, not listed as sessions")

    def test_screenshot_already_pending_at_clear_is_not_restored(self):
        h = watch.History()
        with patch.object(watch.time, "time", return_value=2000):
            watch.clear()
        h.shots([(1999.5, "old"), (2001, "new")])
        self.assertEqual([s["name"] for s in watch.read_log()], ["new"])

    def test_oversized_legacy_generation_does_not_break_screenshot_history(self):
        self.directory.mkdir(mode=0o700)
        (self.directory / "cleared.json").write_text("9" * 1000)
        h = watch.History()
        h.shots([(1000, "Screenshot")])
        self.assertEqual([s["kind"] for s in watch.read_log()], ["shot"])

    def test_bad_state_files_dont_crash(self):
        self.directory.mkdir(mode=0o700)
        Path(watch.OPEN).write_text(json.dumps({"mic\tA": 5, "mic\tB": {"since": "x"}, "nope\tC": {}, "mic\tD": {"since": 10, "seen": 20}}))
        now = int(watch.time.time())
        Path(watch.LOG).write_text('[1, 2]\n{"kind": "mic", "name": "X", "start": "a", "end": 3}\n'
                                   '{"kind": "mic", "name": "Y", "start": %d, "end": %d, "where": 5}\nnot json\n' % (now - 100, now - 50))
        h = watch.History()
        self.assertEqual(list(h.open), ["mic\tD"])
        log = watch.read_log()
        self.assertEqual([s["name"] for s in log], ["Y"])
        self.assertEqual(log[0]["where"], "")
        watch.stats()

    def test_notification_summary_neutralizes_markup_and_body_is_escaped(self):
        calls = []
        self.patch.stop()   # the real notify, with Popen caught
        try:
            with patch.object(watch.subprocess, "Popen", lambda args, **kw: calls.append(args)):
                watch.notify("<b>App</b>\n uses", "<i>x</i>")
        finally:
            self.patch.start()
        title, body = calls[-1][-2:]
        self.assertEqual(title, "‹b›App‹/b› uses")
        self.assertEqual(body, "&lt;i&gt;x&lt;/i&gt;")

    def test_names_are_one_short_line(self):
        apps = watch.dedupe([{"name": "A\x1b[2J\n" + "x" * 300, "pid": 1}])
        self.assertNotIn("\n", apps[0]["name"])
        self.assertLessEqual(len(apps[0]["name"]), 80)
        self.assertEqual(watch.dedupe([{"name": "\n", "pid": 1}])[0]["name"], "Unknown app")

    def test_hidden_flag_reaches_the_panel(self):
        h = watch.History()
        h.update({"mic": [{"name": "Arecord (root)", "pid": 9, "hidden": True}], "camera": [], "screen": []}, now=watch.time.time())
        self.assertTrue(watch.stats()["current"][0]["hidden"])

    def test_screen_start_sends_one_notice_even_if_share_count_is_unchanged(self):
        h = watch.History()
        active = lambda name: {"mic": [], "camera": [], "screen": [{"name": name, "pid": 7}]}
        h.update(active("Meeting"), now=1000)
        h.update(active("Meeting"), now=1001)
        self.assertEqual(self.notes, [("Meeting uses your screen", False)])
        Path(watch.SETTINGS).write_text('{"notifyNew": false}')
        h.update(active("Other meeting"), now=1005)
        h.update(self.state(False), now=1010)
        h.update(active("Meeting"), now=1020)
        self.assertEqual(self.notes[1:], [("Your screen is being shared: Other meeting", False),
                                         ("Your screen is being shared: Meeting", False)])

    def test_screen_share_name_never_reaches_the_notification_body(self):
        h = watch.History()
        Path(watch.SETTINGS).write_text('{"notifyNew": false}')
        app = "Storyboard <b>Preview</b>"
        with patch.object(watch, "notify") as notify:
            h.update({"mic": [], "camera": [], "screen": [{"name": app, "pid": 7}]}, now=1000)
        notify.assert_called_once_with("Your screen is being shared: " + app,
                                       "Privacy Dots detected an active screen share.")

    def test_existing_app_becoming_hidden_is_urgent(self):
        h = watch.History()
        h.update(self.state(), now=1000)
        current = self.state()
        current["mic"][0]["hidden"] = True
        h.update(current, now=1010)
        h.update(current, now=1020)
        self.assertEqual([n for n in self.notes if n[1]],
                         [("Something outside your session uses the microphone", True)])

    def test_stop_during_update_does_not_deadlock(self):
        """SIGTERM while the history lock is held must still end, and save."""
        h = watch.History()
        h.update(self.state(), now=1000)

        handlers = {}

        def busy(history, stopping, cleanup):
            with watch.state_lock():
                handlers[watch.signal.SIGTERM]()
                self.assertTrue(stopping())

        with patch.multiple(watch, History=lambda: h, Casts=Mock(), loop=busy), \
             patch.object(watch.signal, "signal", lambda number, handler: handlers.update({number: handler})):
            watch.watch()
        self.assertIn("mic\tDemo", watch.read_json(watch.OPEN, {}))

    def test_command_output_that_is_not_a_list(self):
        with patch.object(watch, "run", return_value='{"a": 1}'):
            self.assertEqual(watch.run_json(["x"]), [])
        with patch.object(watch, "run", return_value='[1, {"a": 1}]'):
            self.assertEqual(watch.run_json(["x"]), [{"a": 1}])


class CastsTest(unittest.TestCase):
    """Hyprland's screencast events: a run of frames is recording, a short one a screenshot."""

    def setUp(self):
        p = patch.multiple(watch, recorder_apps=lambda probe=None: [], portal_screen_apps=lambda probe=None: [])
        p.start()
        self.addCleanup(p.stop)
        with patch.object(watch.Casts, "connect"):
            self.c = watch.Casts()

    def frames(self, start, seconds, fps=30):
        t = start
        while t < start + seconds:
            self.c.event(True, "DP-2", t)
            self.c.event(False, "DP-2", t + 0.01)
            t += 1 / fps
        return t

    def test_screenshot(self):
        self.frames(100, 0.05)
        self.assertFalse(self.c.capturing(100.5))
        self.assertTrue(self.c.tick(102))
        self.assertEqual(len(self.c.shots), 1)

    def test_two_monitors_one_screenshot(self):
        self.c.event(True, "DP-2", 100); self.c.event(True, "DP-6", 100.01)
        self.c.event(False, "DP-2", 100.02); self.c.event(False, "DP-6", 100.03)
        self.c.tick(102)
        self.assertEqual(len(self.c.shots), 1)

    def test_recording_per_frame(self):
        end = self.frames(100, 3)
        self.assertTrue(self.c.capturing(end))
        self.assertFalse(self.c.tick(end + 0.5), "a short gap between frames is still the same recording")
        self.assertTrue(self.c.tick(end + 2))
        self.assertEqual(self.c.shots, [], "a recording is not a screenshot")
        self.assertFalse(self.c.capturing(end + 2))

    def test_quiet_grace_does_not_turn_a_short_run_into_both_a_share_and_a_screenshot(self):
        self.frames(100, 1.2)
        self.assertFalse(self.c.capturing(101.6))
        self.assertTrue(self.c.tick(103))
        self.assertEqual(len(self.c.shots), 1)

    def test_portal_holds_the_capture(self):
        self.c.event(True, "DP-2", 100)
        self.assertTrue(self.c.capturing(110), "started and not stopped: still sharing")
        self.assertFalse(self.c.tick(110))
        self.c.event(False, "DP-2", 120)
        self.assertTrue(self.c.tick(122))

    def test_socket_records_pair_by_owner_and_drop_state_on_disconnect(self):
        self.c.sock = Mock()
        self.c.sock.recv.side_effect = [b"screencast>>1,", b"1\nscreencastv2>>1,1,Old title\n"
                                                        b"screencast>>1,1\n", b"screencast>>0,1\n"
                                                        b"screencastv2>>0,1,New title\n", b""]
        self.assertFalse(self.c.read(100))
        self.assertTrue(self.c.read(100))
        self.assertFalse(self.c.read(105))
        self.assertTrue(self.c.capturing(105))
        self.assertTrue(self.c.read(106))
        self.assertFalse(self.c.capturing(106))
        self.assertEqual(self.c.shots, [])

    def test_unmatched_stop_is_not_a_screenshot(self):
        self.c.event(False, "window", 100)
        self.assertFalse(self.c.tick(102))
        self.assertEqual(self.c.shots, [])


class NamesTest(unittest.TestCase):
    def test_titles(self):
        self.assertEqual(watch.clean_title("(3) Weekly call — Zen Browser", "Zen Browser"), "Weekly call")
        self.assertEqual(watch.clean_title("Meet - abc-defg-hij - Google Chrome", "Google Chrome"), "Meet - abc-defg-hij")
        self.assertEqual(watch.clean_title("Slack", "Slack"), "")
        self.assertEqual(watch.clean_title("a\x1b[31mb", "X"), "a [31mb")
        self.assertLessEqual(len(watch.clean_title("x" * 500, "Y")), 80)

    def test_alsa_capture_by_root_is_named(self):
        status = "state: RUNNING\nowner_pid   : 4242\n"
        with patch.object(watch.glob, "glob", return_value=["/proc/asound/card0/pcm0c/sub0/status"]), \
             patch("builtins.open", unittest.mock.mock_open(read_data=status)), \
             patch.multiple(watch, proc=lambda pid, what: "arecord\n" if what == "comm" else "",
                            owner=lambda pid: 0, user_name=lambda uid: "root", app_pid=lambda pid: pid), \
             patch.object(watch.os.path, "exists", return_value=True):
            apps = watch.alsa_capture()
        self.assertEqual(apps[0]["name"], "Arecord (root)")
        self.assertTrue(apps[0]["hidden"])

    def test_alsa_speaker_sense_is_not_a_microphone(self):
        files = {"/proc/asound/card0/pcm2c/sub0/status": "state: RUNNING\nowner_pid   : 1013\n",
                 "/proc/asound/card0/pcm2c/info": "card: 0\nstream: CAPTURE\nid: Speaker Sense (*)\nname: \n"}
        with patch.object(watch.glob, "glob", return_value=["/proc/asound/card0/pcm2c/sub0/status"]), \
             patch("builtins.open", lambda path, *a, **k: io.StringIO(files[path])), \
             patch.multiple(watch, proc=lambda pid, what: "speakersafetyd\n" if what == "comm" else "",
                            owner=lambda pid: 961, user_name=lambda uid: "speakersafetyd", app_pid=lambda pid: pid), \
             patch.object(watch.os.path, "exists", return_value=True):
            self.assertEqual(watch.alsa_capture(), [])

    def test_chrome_stream_name(self):
        with patch.multiple(watch, proc=lambda pid, what: "chrome\n" if what in ("exe", "comm") else "",
                            desktop_names=lambda: {}, owner=lambda pid: watch.UID):
            self.assertEqual(watch.app_name(5, "Google Chrome input"), "Google Chrome")


class SamplingTest(unittest.TestCase):
    def test_helper_limits_stop_slow_and_oversized_output(self):
        python = watch.sys.executable
        self.assertIsNone(watch.run([python, "-c", "import time; time.sleep(20)"], timeout=0.1))
        self.assertIsNone(watch.run([python, "-c", "import sys; sys.stdout.buffer.write(b'x' * (8*1024**2+1))"]))
        self.assertEqual(watch.run([python, "-c", "print('ok')"]), "ok\n")

    def run_samples(self, packet, duration):
        t = [100.0]
        def wait(read, write, error, timeout):
            t[0] += timeout
            return [], [], []

        ino, casts, pactl = Mock(fd=-1, camera_ready=False), Mock(), Mock()
        ino.open_cameras.return_value = set()
        casts.tick.return_value, casts.next_check.return_value, casts.shots = False, None, []
        pactl.poll.return_value = None
        sent = []
        def sample(camera_events):
            self.assertFalse(camera_events)
            t[0] += 0.2   # normal sampling work takes nonzero time
            return packet(t[0])

        def emit(line, flush):
            sent.append((t[0], json.loads(line)))
        h = Mock()
        h.update.side_effect = lambda state: state
        with patch.multiple(watch, Inotify=lambda: ino, casts=casts, stop_process=Mock(),
                            state=sample, screen_apps=lambda **kw: []), \
             patch.object(watch.subprocess, "Popen", return_value=pactl), \
             patch.object(watch.os, "set_blocking"), patch.object(watch.time, "monotonic", lambda: t[0]), \
             patch.object(watch.select, "select", wait), contextlib.ExitStack() as cleanup, \
             patch("builtins.print", emit):
            watch.loop(h, lambda: t[0] >= 100 + duration, cleanup)
        return sent

    def test_periodic_snapshot_is_emitted_even_without_an_event(self):
        current = {"mic": [], "camera": [], "screen": [], "available": {"mic": True, "camera": False, "screen": True}}
        sent = self.run_samples(lambda _: current, 80)
        self.assertGreaterEqual(len(sent), 3)
        self.assertTrue(all(packet == current for _, packet in sent))
        self.assertTrue(all(0 < b[0] - a[0] <= 30 for a, b in zip(sent, sent[1:])))

    def test_portal_share_clears_on_first_fast_sample_even_without_stop_event(self):
        def packet(now):
            return {"mic": [], "camera": [],
                    "screen": [{"name": "Meeting", "pid": 7}] if now < 101 else []}

        sent = self.run_samples(packet, 5)
        self.assertEqual(len(sent), 2)
        self.assertEqual(sent[0][1]["screen"][0]["name"], "Meeting")
        self.assertEqual(sent[1][1]["screen"], [])

    def test_notify_reaps_finished_children(self):
        done = Mock()
        done.poll.return_value = 0
        running = Mock()
        running.poll.return_value = None
        watch._notify_procs.clear()
        with patch.object(watch.subprocess, "Popen", side_effect=[done, running]):
            watch.notify("First", "Static")
            watch.notify("Second", "Static")
        self.assertEqual(watch._notify_procs, [running])
        running.poll.return_value = 0
        watch.reap_notifications()
        self.assertEqual(watch._notify_procs, [])

    def test_loop_recovers_from_transient_history_busy_and_wakes_on_stop_fd(self):
        t = [100.0]
        attempts = [0]
        sent = []
        wake_r, wake_w = os.pipe2(os.O_NONBLOCK | os.O_CLOEXEC)
        self.addCleanup(os.close, wake_r)
        self.addCleanup(os.close, wake_w)
        stopped = [False]

        def is_stopping():
            return stopped[0]

        is_stopping.wake_fd = wake_r

        def wait(fds, _w, _x, timeout):
            if attempts[0] >= 2:
                stopped[0] = True
                os.write(wake_w, b"x")
                return [wake_r], [], []
            t[0] += timeout
            return [], [], []

        def update(pkt):
            attempts[0] += 1
            if attempts[0] == 1:
                raise watch.HistoryBusy("busy")
            return pkt

        ino, casts, pactl = Mock(fd=-1, camera_ready=False), Mock(sock=None, portal_rows=[]), Mock()
        ino.open_cameras.return_value = set()
        casts.tick.return_value, casts.next_check.return_value, casts.shots = False, None, []
        pactl.poll.return_value = None
        h = Mock()
        h.update.side_effect = update
        sample = {"mic": [], "camera": [], "screen": [], "available": {"mic": True, "camera": False, "screen": True}}
        with patch.multiple(watch, Inotify=lambda: ino, casts=casts, stop_process=Mock(),
                            state=lambda camera_events: sample, screen_apps=lambda **kw: []), \
             patch.object(watch.subprocess, "Popen", return_value=pactl), \
             patch.object(watch.os, "set_blocking"), patch.object(watch.time, "monotonic", lambda: t[0]), \
             patch.object(watch.select, "select", wait), contextlib.ExitStack() as cleanup, \
             patch("builtins.print", lambda line, flush=False: sent.append(json.loads(line))):
            watch.loop(h, is_stopping, cleanup)
        self.assertEqual(attempts[0], 2)
        self.assertEqual(sent, [sample])


if __name__ == "__main__":
    unittest.main()
