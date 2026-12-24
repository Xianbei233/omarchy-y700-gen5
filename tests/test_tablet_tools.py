#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Offline unit tests for omarchy-y700-gen5 scripts, configs, and plugin metadata."""

from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

REPO_ROOT = Path(__file__).resolve().parent.parent
TREE = REPO_ROOT / "packaging" / "tb323fu-omarchy-support" / "tree"
BIN = TREE / "usr" / "bin"


def load_python_script(name, path):
    loader = SourceFileLoader(name, str(path))
    spec = spec_from_loader(name, loader)
    mod = module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class TestSourceJson(unittest.TestCase):
    def setUp(self):
        self.data = json.loads(
            (REPO_ROOT / "packaging" / "omarchy-desktop" / "source.json").read_text(encoding="utf-8")
        )

    def test_no_conflicting_packages_in_lists(self):
        excluded = set(self.data["excluded_packages"])
        core = set(self.data["core_packages"])
        extra = set(self.data["extra_packages"])
        for forbidden in ("linux-aarch64", "mkinitcpio", "omarchy-power-profiles-daemon", "limine", "snapper"):
            self.assertIn(forbidden, excluded)
            self.assertNotIn(forbidden, core)
            self.assertNotIn(forbidden, extra)

    def test_safety_and_tablet_packages_present(self):
        core = set(self.data["core_packages"])
        for required in (
            "omarchy",
            "omarchy-settings",
            "omarchy-keyring",
            "omarchy-screensaver",
            "xdg-terminal-exec",
            "bluez-tools",
            "hyprland",
            "hypridle",
            "quickshell",
            "gtk4",
            "gtk4-layer-shell",
            "wtype",
            "python-gobject",
            "python-cairo",
            "python-evdev",
            "xorg-xwayland",
            "socat",
            "bc",
            "iio-sensor-proxy",
            "swh-plugins",
            "pipewire",
            "wireplumber",
            "alsa-ucm-conf",
            "fcitx5",
            "fcitx5-rime",
        ):
            self.assertIn(required, core)

    def test_ignore_packages_protect_tb323fu(self):
        ignore = set(self.data["ignore_packages"])
        for pkg in ("linux-aarch64", "mkinitcpio", "tb323fu-platform", "tb323fu-helper", "tb323fu-omarchy-support"):
            self.assertIn(pkg, ignore)

    def test_global_mirrors_come_first(self):
        self.assertIn("omarchy.org", self.data["omarchy_servers"][0])
        self.assertIn("omarchy.cn", self.data["omarchy_servers"][1])
        self.assertIn("omarchy.org", self.data["pacman_mirrors"][0])
        self.assertIn("omarchy.cn", self.data["pacman_mirrors"][1])

    def test_ignorepkg_hook_and_default_global_region(self):
        hook = (
            TREE
            / "etc"
            / "skel"
            / ".config"
            / "omarchy"
            / "hooks"
            / "pre-refresh-pacman.d"
            / "10-tb323fu-ignorepkg.sh"
        )
        with tempfile.TemporaryDirectory() as tmp:
            conf = Path(tmp) / "pacman.conf"
            conf.write_text("[options]\nColor\n\n[core]\n", encoding="utf-8")
            env = dict(os.environ, TB323FU_PACMAN_CONF=str(conf), TB323FU_NO_SUDO="1")
            subprocess.check_call([str(hook)], env=env)
            first = conf.read_text(encoding="utf-8")
            self.assertIn("IgnorePkg = linux-aarch64 mkinitcpio tb323fu-platform tb323fu-helper tb323fu-settings tb323fu-omarchy-support", first)
            subprocess.check_call([str(hook)], env=env)
            self.assertEqual(conf.read_text(encoding="utf-8"), first)

        dry = subprocess.check_output(
            [str(REPO_ROOT / "tools" / "build-omarchy-rootfs.sh"), "--target", "/tmp/test", "--dry-run"],
            text=True,
        )
        self.assertIn("region=global", dry)


class TestPluginMetadata(unittest.TestCase):
    def setUp(self):
        self.plugin = TREE / "usr" / "share" / "tb323fu-omarchy" / "plugins" / "tb323fu.tablet-controls"

    def test_manifest_and_i18n(self):
        manifest = json.loads((self.plugin / "manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(manifest["schemaVersion"], 1)
        self.assertEqual(manifest["id"], "tb323fu.tablet-controls")
        self.assertIn("bar-widget", manifest["kinds"])
        self.assertTrue((self.plugin / manifest["entryPoints"]["barWidget"]).is_file())

        zh = json.loads((self.plugin / "i18n" / "zh-CN.json").read_text(encoding="utf-8"))
        en = json.loads((self.plugin / "i18n" / "en.json").read_text(encoding="utf-8"))
        self.assertEqual(set(zh.keys()), set(en.keys()))
        for key in (
            "android_confirm",
            "ledring",
            "led_off",
            "settings",
            "rotate_locked",
            "rotate_auto",
            "win_actions",
            "win_apps",
            "win_float",
            "win_fullscreen",
            "win_close",
            "trackpad",
            "sleep",
        ):
            self.assertIn(key, zh)

    def test_qml_has_no_reserved_property_collisions_or_idle_timers(self):
        qml = (self.plugin / "BarWidget.qml").read_text(encoding="utf-8")
        for forbidden in ("property int state", "property bool visible", "property bool enabled", "Timer {"):
            self.assertNotIn(forbidden, qml)
        self.assertIn("import qs.Commons as Commons", qml)
        self.assertIn("import Quickshell.Io", qml)

    def test_qml_repeater_models_are_static_ids(self):
        import re

        qml = (self.plugin / "BarWidget.qml").read_text(encoding="utf-8")
        for match in re.finditer(r"Repeater\s*\{[^}]*model\s*:\s*([^\n]+)", qml, re.DOTALL):
            model_expr = match.group(1).strip()
            self.assertFalse(
                model_expr.startswith("["),
                f"Inline Repeater model risks destroying delegates mid-click: {model_expr}",
            )
        for legacy in ("dispatch togglefloating", "dispatch fullscreen 0", "dispatch killactive"):
            self.assertNotIn(legacy, qml)
        for lua_dsp in ("hl.dsp.window.float", "hl.dsp.window.fullscreen", "hl.dsp.window.close"):
            self.assertIn(lua_dsp, qml)


class TestAutorotate(unittest.TestCase):
    def setUp(self):
        self.mod = load_python_script("tb323fu_hypr_autorotate", BIN / "tb323fu-hypr-autorotate")
        self.cfg = self.mod.parse_kv_file(TREE / "etc" / "tb323fu" / "tablet-display.conf")

    def test_ignores_undefined_wake_reading(self):
        for val in ("", "undefined", "Undefined", "unknown", None):
            self.assertTrue(self.mod.should_ignore_orientation(val))
            self.assertIsNone(self.mod.orientation_to_transform(val, self.cfg))

    def test_orientation_mapping(self):
        self.assertEqual(self.mod.orientation_to_transform("normal", self.cfg), 0)
        self.assertEqual(self.mod.orientation_to_transform("left-up", self.cfg), 1)
        self.assertEqual(self.mod.orientation_to_transform("bottom-up", self.cfg), 2)
        self.assertEqual(self.mod.orientation_to_transform("right-up", self.cfg), 3)

    def test_eval_updates_monitor_touch_and_tablet(self):
        expr = self.mod.build_hyprctl_eval("DSI-1", 3, scale=2, width=1904, height=3040, refresh=120)
        self.assertIn('hl.monitor({ output = "DSI-1", mode = "1904x3040@120", position = "auto", scale = 2, transform = 3 })', expr)
        self.assertIn('touchdevice = { output = "DSI-1", transform = 3 }', expr)
        self.assertIn('tablet = { output = "DSI-1", transform = 3 }', expr)
        with self.assertRaises(ValueError):
            self.mod.build_hyprctl_eval('DSI-1";os.execute("id")', 0)

    def test_lock_file_blocks_rotation(self):
        with tempfile.TemporaryDirectory() as tmp:
            env = dict(os.environ, XDG_RUNTIME_DIR=tmp)
            lock = Path(tmp) / "tb323fu-autorotate-locked"
            lock.touch()
            old = os.environ.get("XDG_RUNTIME_DIR")
            os.environ["XDG_RUNTIME_DIR"] = tmp
            try:
                last, applied = self.mod.apply_transform("right-up", self.cfg, dry_run=True, last_transform=1)
                self.assertFalse(applied)
                self.assertEqual(last, 1)
            finally:
                if old is None:
                    os.environ.pop("XDG_RUNTIME_DIR", None)
                else:
                    os.environ["XDG_RUNTIME_DIR"] = old
            self.assertEqual(env["XDG_RUNTIME_DIR"], tmp)

    def test_modeless_lock_uses_flock_not_existence(self):
        import fcntl

        with tempfile.TemporaryDirectory() as tmp:
            lock_path = Path(tmp) / "omarchy-monitor-modeless.lock"
            self.assertFalse(self.mod.modeless_lock_active(lock_path))
            lock_path.touch()
            self.assertFalse(self.mod.modeless_lock_active(lock_path))
            with lock_path.open("a+") as fh:
                fcntl.flock(fh.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
                try:
                    self.assertTrue(self.mod.modeless_lock_active(lock_path))
                finally:
                    fcntl.flock(fh.fileno(), fcntl.LOCK_UN)
            self.assertFalse(self.mod.modeless_lock_active(lock_path))

    def test_claim_gate_and_stall_detection(self):
        self.assertFalse(self.mod.should_claim_on_owner(False))
        self.assertTrue(self.mod.should_claim_on_owner(True))
        self.assertTrue(self.mod.is_sensor_reading_stalled(True, "undefined", "undefined"))
        self.assertFalse(self.mod.is_sensor_reading_stalled(True, "undefined", "face-up"))
        self.assertFalse(self.mod.is_sensor_reading_stalled(True, "left-up", "tilted-up"))
        self.assertFalse(self.mod.is_sensor_reading_stalled(False, "undefined", "undefined"))

        src = (BIN / "tb323fu-hypr-autorotate").read_text(encoding="utf-8")
        self.assertIn("ReleaseAccelerometer", src)
        self.assertIn("AccelerometerTilt", src)
        self.assertIn("NO_AUTO_START", src)
        self.assertIn("omarchy-monitor-modeless.lock", src)
        self.assertIn("configreloaded>>", src)

    def test_should_hold_accelerometer_and_toggle_signal(self):
        with tempfile.TemporaryDirectory() as tmp:
            lock_p = Path(tmp) / "tb323fu-autorotate-locked"
            dark_p = Path(tmp) / "tb323fu-screen-dark"
            self.assertTrue(self.mod.should_hold_accelerometer(lock_p, dark_p))
            lock_p.touch()
            self.assertFalse(self.mod.should_hold_accelerometer(lock_p, dark_p))
            lock_p.unlink()
            dark_p.touch()
            self.assertFalse(self.mod.should_hold_accelerometer(lock_p, dark_p))
            lock_p.touch()
            self.assertFalse(self.mod.should_hold_accelerometer(lock_p, dark_p))

        toggle_src = (BIN / "tb323fu-autorotate-toggle").read_text(encoding="utf-8")
        # SIGUSR1 must be sent outside the if/else so both lock and unlock notify autorotate.
        self.assertIn("kill -USR1", toggle_src.split("\nfi\n", 1)[1])

    def test_osk_watcher_event_driven_and_usb_autosuspend(self):
        watcher = (BIN / "tb323fu-osk-watcher").read_text(encoding="utf-8")
        self.assertIn("udevadm monitor --udev --subsystem-match=input", watcher)
        self.assertNotIn("tr '[:upper:]' '[:lower:]'", watcher)
        usb_conf = (TREE / "etc" / "modprobe.d" / "99-tb323fu-usb-autosuspend.conf").read_text(encoding="utf-8")
        self.assertIn("options usbcore autosuspend=2", usb_conf)
        lua = (TREE / "usr" / "share" / "tb323fu-omarchy" / "hypr-tablet.lua").read_text(encoding="utf-8")
        self.assertIn("blur = {", lua)
        self.assertIn("enabled = false", lua)

    def test_logical_monitor_size_and_compact_bar_sync(self):
        self.assertEqual(self.mod.logical_monitor_size(1904, 3040, 3.2, 0), (595, 950))
        self.assertEqual(self.mod.logical_monitor_size(1904, 3040, 3.2, 3), (950, 595))
        self.assertEqual(self.mod.logical_monitor_size(1904, 3040, 2, 1), (1520, 952))

        wide_layout = {
            "left": [{"id": "omarchy.menu"}, {"id": "omarchy.workspaces"}, {"id": "omarchy.spacer"}],
            "centerBegin": [{"id": "omarchy.indicators"}],
            "center": [{"id": "omarchy.clock", "format": "dddd HH:mm", "formatAlt": "d MMMM"}],
            "centerEnd": [{"id": "omarchy.elsewhen"}, {"id": "omarchy.weather"}, {"id": "omarchy.system-update"}],
            "right": [
                {"id": "omarchy.tray"},
                {"id": "omarchy.camera"},
                {"id": "omarchy.bluetooth"},
                {"id": "omarchy.audio"},
                {"id": "omarchy.network"},
                {"id": "omarchy.monitor"},
                {"id": "tb323fu.tablet-controls"},
                {"id": "omarchy.power"},
            ],
        }
        compact = self.mod.build_compact_bar_layout(wide_layout)
        self.assertEqual(compact["centerBegin"], [])
        self.assertEqual(compact["centerEnd"], [])
        self.assertEqual(compact["center"][0]["format"], "HH:mm")
        self.assertEqual(compact["center"][0]["formatAlt"], "d MMMM")
        self.assertEqual(
            [e["id"] for e in compact["right"]],
            ["omarchy.tray", "omarchy.audio", "omarchy.network", "tb323fu.tablet-controls", "omarchy.power"],
        )

        with tempfile.TemporaryDirectory() as tmp:
            shell_json = Path(tmp) / "shell.json"
            state_dir = Path(tmp) / "state"
            shell_json.write_text(
                json.dumps({"version": 1, "bar": {"position": "top", "layout": wide_layout}}),
                encoding="utf-8",
            )
            cfg = {"PORTRAIT_COMPACT_BAR": "1", "BAR_COMPACT_MAX_WIDTH": "760"}

            # Wide -> compact saves wide layout
            r1 = self.mod.sync_bar_layout_for_width(595, cfg, shell_json_path=shell_json, state_dir=state_dir, dry_run=True)
            self.assertEqual(r1, "compact")
            saved_wide = json.loads((state_dir / "bar-wide-layout.json").read_text(encoding="utf-8"))
            self.assertEqual(saved_wide, wide_layout)

            # Repeat compact does not overwrite saved wide layout
            r2 = self.mod.sync_bar_layout_for_width(595, cfg, shell_json_path=shell_json, state_dir=state_dir, dry_run=True)
            self.assertEqual(r2, "unchanged")
            self.assertEqual(json.loads((state_dir / "bar-wide-layout.json").read_text(encoding="utf-8")), wide_layout)

            # Compact -> wide restores exact wide layout
            r3 = self.mod.sync_bar_layout_for_width(950, cfg, shell_json_path=shell_json, state_dir=state_dir, dry_run=True)
            self.assertEqual(r3, "wide")
            restored = json.loads(shell_json.read_text(encoding="utf-8"))
            self.assertEqual(restored["bar"]["layout"], wide_layout)

            # Vertical bar skips compaction
            shell_json.write_text(
                json.dumps({"version": 1, "bar": {"position": "left", "layout": wide_layout}}),
                encoding="utf-8",
            )
            r4 = self.mod.sync_bar_layout_for_width(595, cfg, shell_json_path=shell_json, state_dir=state_dir, dry_run=True)
            self.assertEqual(r4, "unchanged")


class TestRefreshCycle(unittest.TestCase):
    def setUp(self):
        self.mod = load_python_script("tb323fu_refresh_cycle", BIN / "tb323fu-refresh-cycle")

    def test_cycles_rates(self):
        rates = [90, 120, 144, 164]
        self.assertEqual(self.mod.pick_next_rate(90, rates), 120)
        self.assertEqual(self.mod.pick_next_rate(120.02, rates), 144)
        self.assertEqual(self.mod.pick_next_rate(144, rates), 164)
        self.assertEqual(self.mod.pick_next_rate(164, rates), 90)
        self.assertEqual(self.mod.pick_next_rate(None, rates), 90)

    def test_preserves_scale_and_transform(self):
        cmd = self.mod.build_monitor_cmd("DSI-1", 1904, 3040, 144, 2, 3)
        self.assertEqual(
            cmd,
            'hl.monitor({ output = "DSI-1", mode = "1904x3040@144", position = "auto", scale = 2, transform = 3 })',
        )


class TestChromeAndSwitchWrappers(unittest.TestCase):
    def test_chrome_wrapper_flags_and_optional_fd_flush(self):
        with tempfile.TemporaryDirectory() as tmp:
            conf = Path(tmp) / "chrome.conf"
            conf.write_text("ENABLE_FD_FLUSH=1\nENABLE_VAAPI=1\n", encoding="utf-8")
            flags_conf = Path(tmp) / "chrome-flags.conf"
            flags_conf.write_text(
                "# user flags\n--enable-features=OverlayScrollbar,VaapiVideoDecoder\n",
                encoding="utf-8",
            )
            env = dict(
                os.environ,
                TB323FU_CHROME_CONF=str(conf),
                TB323FU_CHROME_FLAGS_CONF=str(flags_conf),
                TB323FU_CHROME_PRINT="1",
            )
            out = subprocess.check_output(
                [str(BIN / "tb323fu-google-chrome"), "--app=https://example.com"],
                env=env,
                text=True,
            )
            self.assertIn("FD_MESA_DEBUG=flush", out)
            self.assertIn("--touch-events=enabled", out)
            self.assertIn("--touch-selection-strategy=direction", out)
            self.assertIn("--enable-wayland-ime", out)
            self.assertIn("--ozone-platform=wayland", out)
            feat_lines = [line for line in out.splitlines() if line.startswith("--enable-features=")]
            self.assertEqual(len(feat_lines), 1)
            feats = feat_lines[0].split("=", 1)[1].split(",")
            for expected in (
                "OverlayScrollbar",
                "TouchTextEditingRedesign",
                "LongPressLinkSelectText",
                "VaapiVideoDecoder",
            ):
                self.assertIn(expected, feats)
            self.assertEqual(feats.count("VaapiVideoDecoder"), 1)
            self.assertIn("--app=https://example.com", out)

    def test_switch_to_android_refuses_missing_or_bad_hash(self):
        with tempfile.TemporaryDirectory() as tmp:
            missing = Path(tmp) / "missing.sha256"
            res = subprocess.run(
                [str(BIN / "tb323fu-switch-to-android")],
                env=dict(os.environ, TB323FU_ANDROID_HASH_FILE=str(missing), PATH="/usr/bin:/bin"),
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(res.returncode, 0)

            bad = Path(tmp) / "bad.sha256"
            bad.write_text("deadbeef\n", encoding="utf-8")
            res2 = subprocess.run(
                [str(BIN / "tb323fu-switch-to-android")],
                env=dict(os.environ, TB323FU_ANDROID_HASH_FILE=str(bad), PATH="/usr/bin:/bin"),
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(res2.returncode, 0)

            good = Path(tmp) / "good.sha256"
            digest = "a" * 64
            good.write_text(f"{digest}\n", encoding="utf-8")
            res3 = subprocess.run(
                [str(BIN / "tb323fu-switch-to-android")],
                env=dict(
                    os.environ,
                    TB323FU_ANDROID_HASH_FILE=str(good),
                    TB323FU_DRY_RUN="1",
                ),
                capture_output=True,
                text=True,
            )
            self.assertEqual(res3.returncode, 0)
            self.assertIn(digest, res3.stdout)


class TestFcitx5Osk(unittest.TestCase):
    def setUp(self):
        self.mod = load_python_script("tb323fu_fcitx5_osk", BIN / "tb323fu-fcitx5-osk")

    def test_resolve_key_event_letters_and_modifiers(self):
        self.assertEqual(self.mod.resolve_key_event("a"), (ord("a"), 30 + 8, 0))
        self.assertEqual(self.mod.resolve_key_event("a", shift=True), (ord("A"), 30 + 8, 1))
        self.assertEqual(self.mod.resolve_key_event("a", caps=True), (ord("A"), 30 + 8, 2))
        self.assertEqual(self.mod.resolve_key_event("a", shift=True, caps=True), (ord("a"), 30 + 8, 3))
        self.assertEqual(self.mod.resolve_key_event("c", ctrl=True), (ord("c"), 46 + 8, 4))
        self.assertEqual(self.mod.resolve_key_event("Tab", alt=True), (0xFF09, 15 + 8, 8))

    def test_resolve_key_event_symbols_and_editing(self):
        self.assertEqual(self.mod.resolve_key_event("@"), (ord("@"), 3 + 8, 1))
        self.assertEqual(self.mod.resolve_key_event("#"), (ord("#"), 4 + 8, 1))
        self.assertEqual(self.mod.resolve_key_event("!"), (ord("!"), 2 + 8, 1))
        self.assertEqual(self.mod.resolve_key_event("_"), (ord("_"), 12 + 8, 1))
        self.assertEqual(self.mod.resolve_key_event("1", shift=True), (ord("!"), 2 + 8, 1))
        self.assertEqual(self.mod.resolve_key_event("BackSpace"), (0xFF08, 14 + 8, 0))
        self.assertEqual(self.mod.resolve_key_event("Return"), (0xFF0D, 28 + 8, 0))
        with self.assertRaises(KeyError):
            self.mod.resolve_key_event("NonExistentKey")

    def test_dbus_xml_declares_virtualkeyboard1_methods(self):
        xml = self.mod.DBUS_XML
        self.assertIn('org.fcitx.Fcitx5.VirtualKeyboard1', xml)
        for method in (
            "ShowVirtualKeyboard",
            "HideVirtualKeyboard",
            "IsVirtualKeyboardVisible",
            "UpdatePreeditArea",
            "UpdatePreeditCaret",
            "UpdateCandidateArea",
            "NotifyIMActivated",
            "NotifyIMDeactivated",
            "NotifyIMListChanged",
        ):
            self.assertIn(f'name="{method}"', xml)

    def test_slice_candidates_caps_and_preserves_indices(self):
        cands = [f"c{i}" for i in range(200)]
        head = self.mod.slice_candidates(cands, 0)
        self.assertEqual(len(head), 40)
        self.assertEqual(head[0], (0, "c0"))
        self.assertEqual(head[-1], (39, "c39"))

        mid = self.mod.slice_candidates(cands, 100)
        self.assertEqual(len(mid), 40)
        self.assertIn((100, "c100"), mid)

        tail = self.mod.slice_candidates(cands, 199)
        self.assertEqual(len(tail), 40)
        self.assertEqual(tail[-1], (199, "c199"))

    def test_build_wtype_args_for_modifier_combos(self):
        self.assertEqual(
            self.mod.build_wtype_args("c", ctrl=True),
            ["wtype", "-M", "ctrl", "-k", "c", "-m", "ctrl"],
        )
        self.assertEqual(
            self.mod.build_wtype_args("d", ctrl=True),
            ["wtype", "-M", "ctrl", "-k", "d", "-m", "ctrl"],
        )
        self.assertEqual(
            self.mod.build_wtype_args("Tab", alt=True),
            ["wtype", "-M", "alt", "-k", "Tab", "-m", "alt"],
        )
        self.assertEqual(
            self.mod.build_wtype_args("c", shift=True, ctrl=True),
            ["wtype", "-M", "ctrl", "-M", "shift", "-k", "c", "-m", "shift", "-m", "ctrl"],
        )

    def test_is_compact_viewport(self):
        self.assertTrue(self.mod.is_compact_viewport(950, 595))
        self.assertFalse(self.mod.is_compact_viewport(1520, 952))
        self.assertFalse(self.mod.is_compact_viewport(952, 1520))
        self.assertFalse(self.mod.is_compact_viewport(0, 0))

    def test_floating_geometry_and_size_class(self):
        w, x, y = self.mod.clamp_float_geometry(950, 595, None, None, None, est_h=230)
        self.assertEqual(w, 494)
        self.assertEqual(x, (950 - 494) // 2)
        self.assertEqual(y, 595 - 230 - 16)

        w2, x2, y2 = self.mod.clamp_float_geometry(950, 595, 100, -50, -50, est_h=230)
        self.assertEqual(w2, 340)
        self.assertEqual(x2, 8)
        self.assertEqual(y2, 28)

        w3, x3, y3 = self.mod.clamp_float_geometry(950, 595, 1200, 9999, 9999, est_h=230)
        self.assertEqual(w3, 860)
        self.assertEqual(x3, 950 - 860 - 8)
        self.assertEqual(y3, 595 - 230 - 8)

        self.assertEqual(self.mod.floating_size_class(440), "osk-mini")
        self.assertEqual(self.mod.floating_size_class(520), "osk-compact")
        self.assertEqual(self.mod.floating_size_class(720), "")

        # Portrait defaults use 78% width and honor top_safe below the bar
        pw, px, py = self.mod.clamp_float_geometry(595, 950, None, None, None, est_h=230, top_safe=30)
        self.assertEqual(pw, 460)
        self.assertEqual(px, (595 - 460) // 2)
        self.assertEqual(py, 950 - 230 - 16)
        self.assertEqual(
            self.mod.compute_drag_position(100, 300, 120, -400, 595, 950, 460, 250, top_safe=30),
            (127, 30),
        )
        self.assertEqual(
            self.mod.compute_drag_position(100, 300, -500, 900, 595, 950, 460, 250, top_safe=30),
            (8, 692),
        )

    def test_monitor_logical_rect_and_orientation_state(self):
        self.assertEqual(
            self.mod.compute_monitor_logical_rect(
                {"width": 1904, "height": 3040, "scale": 3.2, "transform": 3, "reserved": [0, 26, 0, 0]}
            ),
            (950, 595, 26),
        )
        self.assertEqual(
            self.mod.compute_monitor_logical_rect(
                {"width": 1904, "height": 3040, "scale": 3.2, "transform": 0, "reserved": [0, 26, 0, 0]}
            ),
            (595, 950, 26),
        )
        self.assertEqual(self.mod.orientation_bucket(595, 950), "portrait")
        self.assertEqual(self.mod.orientation_bucket(950, 595), "landscape")

        doc = {"mode": "floating", "float_w": 494, "float_x": 228, "float_y": 337}
        self.assertEqual(self.mod.get_orientation_float_state(doc, "portrait"), (0, None, None))
        self.mod.set_orientation_float_state(doc, "portrait", 460, 67, 680)
        self.assertEqual(self.mod.get_orientation_float_state(doc, "portrait"), (460, 67, 680))
        self.assertEqual(doc["float_w"], 460)

    def test_osk_state_roundtrip(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "tb323fu" / "osk.json"
            self.assertEqual(self.mod.load_osk_state(path)["mode"], "docked")
            saved = {"mode": "floating", "float_w": 460, "float_x": 32, "float_y": 300}
            self.mod.save_osk_state(path, saved)
            self.assertEqual(self.mod.load_osk_state(path), saved)

    def test_omarchy_theme_parsing_dark_and_light_and_css(self):
        gruvbox_colors = """
mode = "dark"
accent = "#7daea3"
selection = "#504945"
muted = "#665c54"
background = "#282828"
dark_background = "#1e1e1e"
darker_background = "#161616"
lighter_background = "#3c3836"
foreground = "#d4be98"
dark_foreground = "#7c6f64"
bright_foreground = "#d4be98"
red = "#ea6962"
green = "#a9b665"
"""
        shell_toml = """
[hyprland]
active-border = "#7daea3"

[popups]
border = "hyprland.active-border"
"""
        latte_colors = """
mode = "light"
accent = "#1e66f5"
selection = "#ccd0da"
muted = "#acb0be"
background = "#eff1f5"
dark_background = "#e3e4e8"
darker_background = "#d7d8dc"
lighter_background = "#dce0e8"
foreground = "#4c4f69"
dark_foreground = "#9ca0b0"
bright_foreground = "#4c4f69"
red = "#d20f39"
green = "#40a02b"
"""
        parsed_dark = self.mod.parse_omarchy_colors_toml(gruvbox_colors)
        self.assertEqual(parsed_dark["mode"], "dark")
        self.assertEqual(parsed_dark["accent"], "#7daea3")
        parsed_shell = self.mod.parse_omarchy_shell_toml(shell_toml)
        self.assertEqual(parsed_shell["popups.border"], "hyprland.active-border")

        with tempfile.TemporaryDirectory() as tmp:
            tdir = Path(tmp) / "theme"
            tdir.mkdir()
            (tdir / "colors.toml").write_text(gruvbox_colors, encoding="utf-8")
            (tdir / "shell.toml").write_text(shell_toml, encoding="utf-8")
            dark_theme = self.mod.resolve_omarchy_theme(
                theme_dir=tdir,
                user_shell_toml=Path(tmp) / "none.toml",
                rounding=0,
                font_family="Maple Mono NF CN",
            )
            self.assertFalse(dark_theme["is_light"])
            self.assertEqual(dark_theme["key_bg"], "#3c3836")
            self.assertEqual(dark_theme["outer_border"], "#7daea3")
            self.assertEqual(dark_theme["outer_radius"], 0)
            self.assertEqual(dark_theme["enter_fg"], "#161616")
            css = self.mod.build_theme_css(dark_theme).decode("utf-8")
            self.assertIn("Maple Mono NF CN", css)
            self.assertIn("#3c3836", css)
            self.assertIn("#7daea3", css)
            self.assertNotIn("backdrop-filter", css)
            self.assertNotIn("var(--", css)

            (tdir / "colors.toml").write_text(latte_colors, encoding="utf-8")
            light_theme = self.mod.resolve_omarchy_theme(
                theme_dir=tdir,
                user_shell_toml=Path(tmp) / "none.toml",
                rounding=8,
                font_family="Maple Mono NF CN",
            )
            self.assertTrue(light_theme["is_light"])
            # Light themes must use brighter background for keycaps, darker_background for fn keys
            self.assertEqual(light_theme["key_bg"], "#eff1f5")
            self.assertEqual(light_theme["key_fn_bg"], "#d7d8dc")
            self.assertEqual(light_theme["outer_radius"], 8)
            self.assertEqual(light_theme["enter_fg"], "#ffffff")

    def test_gboard_layout_coverage(self):
        letters = set()
        digit_hints = set()
        for ch, hint in self.mod.GBOARD_ABC_ROW1:
            letters.add(ch)
            digit_hints.add(hint)
            self.mod.resolve_key_event(ch)
            self.mod.resolve_key_event(hint)
        for ch, hint in self.mod.GBOARD_ABC_ROW2 + self.mod.GBOARD_ABC_ROW3:
            letters.add(ch)
            self.mod.resolve_key_event(ch)
            self.mod.resolve_key_event(hint)
        self.assertEqual(letters, set("abcdefghijklmnopqrstuvwxyz"))
        self.assertEqual(digit_hints, set("1234567890"))

        sym_tokens = (
            self.mod.GBOARD_SYM1_ROW1
            + self.mod.GBOARD_SYM1_ROW2
            + self.mod.GBOARD_SYM1_ROW3
            + self.mod.GBOARD_SYM2_ROW1
            + self.mod.GBOARD_SYM2_ROW2
            + self.mod.GBOARD_SYM2_ROW3
            + [",", "."]
        )
        for tok in sym_tokens:
            self.mod.resolve_key_event(tok)
        expected_punct = set("!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~")
        self.assertTrue(set("0123456789").issubset(set(sym_tokens)))
        self.assertTrue(expected_punct.issubset(set(sym_tokens)))

        for tok in self.mod.GBOARD_FN_KEYS + self.mod.GBOARD_FN2_KEYS:
            self.mod.resolve_key_event(tok)

    def test_clipboard_store_merge_pin_delete_and_preview(self):
        with tempfile.TemporaryDirectory() as tmp:
            hist_path = Path(tmp) / "clipboard-history.json"
            store_path = Path(tmp) / "clipboard-pins.json"
            hist_data = [
                {"type": "text", "text": "hello world\nsecond line"},
                {"type": "text", "text": "   "},
                {"type": "text", "text": "duplicate"},
                {"type": "text", "text": "duplicate"},
                {"type": "image", "path": "/tmp/shot.png", "mime": "image/png", "capturedAt": "12:30"},
            ]
            hist_path.write_text(json.dumps(hist_data), encoding="utf-8")
            loaded = self.mod.load_omarchy_clipboard_history(hist_path)
            self.assertEqual(len(loaded), 3)

            store = self.mod.load_clipboard_store(store_path)
            # Pin duplicate, hide first? First test pin order
            self.assertTrue(self.mod.toggle_clipboard_pin(store, {"type": "text", "text": "duplicate"}))
            self.mod.save_clipboard_store(store_path, store)
            reloaded_store = self.mod.load_clipboard_store(store_path)
            self.assertEqual(len(reloaded_store["pins"]), 1)

            merged, changed = self.mod.merge_clipboard_entries(loaded, reloaded_store)
            self.assertFalse(changed)
            self.assertEqual(merged[0]["entry"]["text"], "duplicate")
            self.assertTrue(merged[0]["pinned"])
            self.assertEqual(len(merged), 3)

            # Delete unpinned image -> hidden; delete pin -> unpinned
            self.mod.delete_clipboard_entry(reloaded_store, loaded[2], pinned=False)
            merged2, _ = self.mod.merge_clipboard_entries(loaded, reloaded_store)
            self.assertEqual(len(merged2), 2)

            # Auto-unhide when dismissed item becomes newest history[0]
            fresh_hist = [loaded[2], loaded[0]]
            merged3, changed3 = self.mod.merge_clipboard_entries(fresh_hist, reloaded_store)
            self.assertTrue(changed3)
            self.assertEqual(merged3[1]["entry"]["type"], "image")

            self.mod.delete_clipboard_entry(reloaded_store, {"type": "text", "text": "duplicate"}, pinned=True)
            self.assertEqual(reloaded_store["pins"], [])

            # Previews
            p_txt, m_txt = self.mod.format_clipboard_preview({"type": "text", "text": "a\n  b"})
            self.assertEqual(p_txt, "a b")
            self.assertEqual(m_txt, "5 字")
            p_file, m_file = self.mod.format_clipboard_preview({"type": "text", "text": "file:///home/u/test%20doc.pdf"})
            self.assertEqual(p_file, "test doc.pdf")
            self.assertEqual(m_file, "文件")
            p_img, m_img = self.mod.format_clipboard_preview(
                {"type": "image", "path": "/tmp/x.png", "mime": "image/png", "capturedAt": "14:05"}
            )
            self.assertEqual(p_img, "图片 · 14:05")
            self.assertEqual(m_img, "PNG")


class TestPowerAndIdle(unittest.TestCase):
    def test_hypridle_config_has_dim_dpms_and_suspend(self):
        cfg = (TREE / "etc" / "tb323fu" / "hypridle.conf").read_text(encoding="utf-8")
        self.assertIn("timeout = 120", cfg)
        self.assertIn("timeout = 180", cfg)
        self.assertIn("timeout = 300", cfg)
        self.assertIn("before_sleep_cmd = /usr/bin/tb323fu-screen-power before-sleep", cfg)
        self.assertIn("tb323fu-idle-action dim", cfg)
        self.assertIn("tb323fu-idle-action undim", cfg)
        self.assertIn("tb323fu-idle-action dpms-off", cfg)
        self.assertNotIn("tb323fu-idle-action dpms-on", cfg)
        self.assertIn("tb323fu-idle-action suspend", cfg)
        self.assertIn("after_sleep_cmd = /usr/bin/tb323fu-screen-power after-resume", cfg)

    def test_idle_action_honors_stay_awake(self):
        with tempfile.TemporaryDirectory() as tmp:
            stay_awake = Path(tmp) / "stay-awake"
            stay_awake.touch()
            env = dict(
                os.environ,
                XDG_RUNTIME_DIR=tmp,
                TB323FU_STAY_AWAKE_FILE=str(stay_awake),
                TB323FU_SKIP_SHELL_CHECK="1",
                TB323FU_DRY_RUN="1",
            )
            script = str(BIN / "tb323fu-idle-action")
            for action in ("dim", "dpms-off", "suspend"):
                out = subprocess.check_output([script, action], env=env, text=True)
                self.assertEqual(out.strip(), "")
            self.assertFalse((Path(tmp) / "tb323fu-idle-dimmed").exists())
            self.assertFalse((Path(tmp) / "tb323fu-idle-dpms-off").exists())

            stay_awake.unlink()
            self.assertEqual(subprocess.check_output([script, "dim"], env=env, text=True).strip(), "dim")
            self.assertTrue((Path(tmp) / "tb323fu-idle-dimmed").exists())
            self.assertEqual(subprocess.check_output([script, "undim"], env=env, text=True).strip(), "undim")
            self.assertEqual(subprocess.check_output([script, "undim"], env=env, text=True).strip(), "")
            self.assertEqual(subprocess.check_output([script, "dpms-off"], env=env, text=True).strip(), "dpms-off")
            self.assertTrue((Path(tmp) / "tb323fu-idle-dpms-off").exists())
            self.assertEqual(subprocess.check_output([script, "dpms-on"], env=env, text=True).strip(), "dpms-on")
            self.assertEqual(subprocess.check_output([script, "dpms-on"], env=env, text=True).strip(), "")
            self.assertEqual(subprocess.check_output([script, "suspend"], env=env, text=True).strip(), "suspend")
            self.assertEqual(subprocess.check_output([script, "post-resume"], env=env, text=True).strip(), "post-resume")
            self.assertTrue((Path(tmp) / "tb323fu-last-resume").read_text(encoding="utf-8").strip().isdigit())

    def test_resume_stamp_hook(self):
        hook = str(TREE / "usr" / "lib" / "systemd" / "system-sleep" / "tb323fu-resume-stamp")
        with tempfile.TemporaryDirectory() as tmp:
            stamp = Path(tmp) / "sys-last-resume"
            env = dict(os.environ, TB323FU_SYS_RESUME_FILE=str(stamp))
            subprocess.check_call([hook, "pre", "suspend"], env=env)
            self.assertFalse(stamp.exists())
            subprocess.check_call([hook, "post", "suspend"], env=env)
            self.assertTrue(stamp.read_text(encoding="utf-8").strip().isdigit())

    def test_power_button_dry_run_and_debounce(self):
        script_text = (BIN / "tb323fu-power-button").read_text(encoding="utf-8")
        self.assertNotIn('"$DISPLAY_BIN" on\n', script_text.split("systemctl suspend")[-1])
        self.assertNotIn("$RESUME_FILE", script_text.split("systemctl suspend")[-1])

        with tempfile.TemporaryDirectory() as tmp:
            fake_hyprctl = Path(tmp) / "hyprctl"
            fake_hyprctl.write_text('#!/bin/sh\necho \'[{"dpmsStatus": false}]\'\n', encoding="utf-8")
            fake_hyprctl.chmod(0o755)
            sys_resume = Path(tmp) / "sys-resume"
            uptime = Path(tmp) / "uptime"
            uptime.write_text("500.25 1000.00\n", encoding="utf-8")
            base_env = dict(
                os.environ,
                XDG_RUNTIME_DIR=tmp,
                TB323FU_SYS_RESUME_FILE=str(sys_resume),
                TB323FU_UPTIME_FILE=str(uptime),
                TB323FU_DRY_RUN="1",
                PATH=f"{tmp}:{os.environ['PATH']}",
            )
            out = subprocess.check_output([str(BIN / "tb323fu-power-button")], env=base_env, text=True)
            self.assertIn("wake-display", out)

            fake_hyprctl.write_text('#!/bin/sh\necho \'[{"dpmsStatus": true}]\'\n', encoding="utf-8")
            out2 = subprocess.check_output([str(BIN / "tb323fu-power-button")], env=base_env, text=True)
            self.assertIn("screen-off-and-suspend", out2)

            now_s = subprocess.check_output(["date", "+%s"], text=True)
            # 1) user resume stamp debounce
            (Path(tmp) / "tb323fu-last-resume").write_text(now_s, encoding="utf-8")
            out3 = subprocess.check_output([str(BIN / "tb323fu-power-button")], env=base_env, text=True)
            self.assertEqual(out3.strip(), "")
            (Path(tmp) / "tb323fu-last-resume").unlink()

            # 2) systemd system-sleep resume stamp debounce
            sys_resume.write_text(now_s, encoding="utf-8")
            out4 = subprocess.check_output([str(BIN / "tb323fu-power-button")], env=base_env, text=True)
            self.assertEqual(out4.strip(), "")
            sys_resume.unlink()

            # 3) monotonic sleep timestamp debounce (pauses across s2idle)
            (Path(tmp) / "tb323fu-last-sleep-mono").write_text("499\n", encoding="utf-8")
            out5 = subprocess.check_output([str(BIN / "tb323fu-power-button")], env=base_env, text=True)
            self.assertEqual(out5.strip(), "")

            uptime.write_text("505.00 1005.00\n", encoding="utf-8")
            out6 = subprocess.check_output([str(BIN / "tb323fu-power-button")], env=base_env, text=True)
            self.assertIn("screen-off-and-suspend", out6)


class TestTouchGestures(unittest.TestCase):
    def test_hypr_tablet_lua_loads_hyprgrass_conditionally(self):
        lua = (TREE / "usr" / "share" / "tb323fu-omarchy" / "hypr-tablet.lua").read_text(encoding="utf-8")
        self.assertIn("workspace_swipe_cancel_ratio = 0.15", lua)
        self.assertIn('local hyprgrass_so = "/usr/lib/tb323fu-omarchy/hyprgrass.so"', lua)
        self.assertIn("io.open(hyprgrass_so, \"r\")", lua)
        self.assertIn("if hl.plugin and hl.plugin.hyprgrass then", lua)
        self.assertIn("tb323fu-hyprgrass-extras.lua", lua)
        for token in (
            'kind = "swipe", fingers = 3, direction = "horizontal"',
            'kind = "edge", origin = "down", direction = "horizontal"',
            'kind = "edge", origin = "down", direction = "up"',
            'kind = "edge", origin = "up", direction = "down"',
            'kind = "edge", origin = "left", direction = "vertical"',
            'kind = "edge", origin = "right", direction = "vertical"',
            'kind = "swipe", fingers = 3, direction = "up"',
            'kind = "swipe", fingers = 3, direction = "down"',
            'kind = "tap", fingers = 3',
            'kind = "longpress", fingers = 3',
            'kind = "swipe", fingers = 4, direction = "down"',
            'kind = "swipe", fingers = 4, direction = "up"',
            'kind = "swipe", fingers = 4, direction = "left"',
            'kind = "swipe", fingers = 4, direction = "right"',
            'kind = "tap", fingers = 4',
            "/usr/bin/tb323fu-trackpad-toggle",
            "extras.brightness_action",
            "extras.volume_action",
            "omarchy-shell omarchy.dock apps",
            "omarchy-hyprland-window-minimize",
        ):
            self.assertIn(token, lua)
        self.assertNotIn("hypr-osk", lua.split("do NOT load hypr-osk")[-1])

    def test_hyprgrass_extras_lua_is_non_blocking_and_explicit(self):
        extras = (
            TREE / "usr" / "share" / "tb323fu-omarchy" / "tb323fu-hyprgrass-extras.lua"
        ).read_text(encoding="utf-8")
        self.assertIn("function M.brightness_action", extras)
        self.assertIn("function M.volume_action", extras)
        self.assertIn("local increase = flip and (delta < 0) or (delta > 0)", extras)
        self.assertIn(">&1 &", extras)
        self.assertIn("--limit %.2f", extras)
        self.assertIn("--min-value=%s", extras)

    def test_lisgd_wrapper_skips_when_hyprgrass_present(self):
        with tempfile.TemporaryDirectory() as tmp:
            fake_so = Path(tmp) / "hyprgrass.so"
            fake_so.touch()
            res = subprocess.run(
                [str(BIN / "tb323fu-touch-gestures")],
                env=dict(
                    os.environ,
                    HYPRLAND_INSTANCE_SIGNATURE="test",
                    TB323FU_HYPRGRASS_SO=str(fake_so),
                ),
                capture_output=True,
                text=True,
            )
            self.assertEqual(res.returncode, 0)
            self.assertEqual(res.stdout, "")


class TestTrackpadAndRightClick(unittest.TestCase):
    def setUp(self):
        self.tp = load_python_script("tb323fu_trackpad_injector", BIN / "tb323fu-trackpad-injector")
        self.rc = load_python_script("tb323fu_two_finger_rightclick", BIN / "tb323fu-two-finger-rightclick")

    def test_injector_command_parser_and_allowed_uids(self):
        self.assertEqual(self.tp.parse_injector_command("MOVE 12 -5"), ("MOVE", 12, -5))
        self.assertEqual(self.tp.parse_injector_command("SCROLL 0 -120"), ("SCROLL", 0, -120))
        self.assertEqual(self.tp.parse_injector_command("CLICK right"), ("CLICK", "right"))
        self.assertEqual(self.tp.parse_injector_command("DOWN left"), ("DOWN", "left"))
        self.assertEqual(self.tp.parse_injector_command("UP left"), ("UP", "left"))
        self.assertEqual(self.tp.parse_injector_command("KEY esc"), ("KEY", "esc"))
        self.assertEqual(
            self.tp.parse_injector_command("DEADZONE 120 160 380 240 1520 952 1"),
            ("DEADZONE", 120, 160, 380, 240, 1520, 952, 1),
        )
        self.assertEqual(self.tp.parse_injector_command("DEADZONE_OFF"), ("DEADZONE_OFF",))
        for bad in ("", "MOVE 1", "MOVE a b", "CLICK bogus", "KEY rm", "DEADZONE 1 2 0 4 100 100 0"):
            self.assertIsNone(self.tp.parse_injector_command(bad))

        self.assertEqual(self.tp.resolve_allowed_uids(env_uid="1001"), {0, 1001})
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "1002").mkdir()
            self.assertEqual(self.tp.resolve_allowed_uids(env_uid="", run_user_dir=tmp), {0, 1002})

    def test_deadzone_hit_classification_and_relay_controller(self):
        pad = (100, 100, 400, 240)
        self.assertEqual(self.tp.classify_pad_hit(50, 50, pad), "pass")
        self.assertEqual(self.tp.classify_pad_hit(200, 115, pad), "pad_drag")
        self.assertEqual(self.tp.classify_pad_hit(485, 115, pad), "pad_close")
        self.assertEqual(self.tp.classify_pad_hit(485, 325, pad), "pad_resize")
        self.assertEqual(self.tp.classify_pad_hit(140, 320, pad), "pad_btn_left")
        self.assertEqual(self.tp.classify_pad_hit(230, 320, pad), "pad_btn_hold")
        self.assertEqual(self.tp.classify_pad_hit(310, 320, pad), "pad_btn_right")
        self.assertEqual(self.tp.classify_pad_hit(400, 320, pad), "pad_btn_middle")
        self.assertEqual(self.tp.classify_pad_hit(250, 200, pad), "pad_surface")

        events = []
        ctrl = self.tp.DeadzoneController(
            x_min=0,
            x_max=1000,
            y_min=0,
            y_max=1000,
            on_move=lambda dx, dy: events.append(("MOVE", dx, dy)),
            on_scroll=lambda dx, dy: events.append(("SCROLL", dx, dy)),
            on_click=lambda b: events.append(("CLICK", b)),
            on_down=lambda b: events.append(("DOWN", b)),
            on_up=lambda b: events.append(("UP", b)),
            on_geom=lambda x, y, w, h: events.append(("GEOM", x, y, w, h)),
            on_hold=lambda a: events.append(("HOLD", a)),
            on_close=lambda: events.append(("CLOSE",)),
        )
        ctrl.set_geometry(100, 100, 400, 240, 1000, 1000, transform=0)

        # 1) Multi-stroke relay movement inside pad_surface emits MOVE and zero passthrough.
        p1, b1 = ctrl.process_frame({0: {"tracking_id": 1, "x": 200, "y": 200}}, now=1.0)
        p2, b2 = ctrl.process_frame({0: {"x": 250, "y": 210}}, now=1.05)
        p3, b3 = ctrl.process_frame({0: {"tracking_id": -1}}, now=1.4)
        p4, b4 = ctrl.process_frame({0: {"tracking_id": 2, "x": 200, "y": 200}}, now=1.8)
        p5, b5 = ctrl.process_frame({0: {"x": 240, "y": 200}}, now=1.85)
        p6, b6 = ctrl.process_frame({0: {"tracking_id": -1}}, now=2.2)
        self.assertEqual((p1, p2, p3, p4, p5, p6), ([], [], [], [], [], []))
        self.assertEqual((b1, b2, b3, b4, b5, b6), (None, None, None, None, None, None))
        moves = [ev for ev in events if ev[0] == "MOVE"]
        self.assertGreaterEqual(len(moves), 2)
        self.assertGreater(sum(dx for _, dx, _ in moves), 150)

        # 2) Touch outside padCard passes through cleanly with BTN_TOUCH 1 -> 0.
        events.clear()
        p_out, b_out = ctrl.process_frame({0: {"tracking_id": 3, "x": 50, "y": 50}}, now=3.0)
        p_up, b_up = ctrl.process_frame({0: {"tracking_id": -1}}, now=3.1)
        self.assertEqual(len(p_out), 1)
        self.assertEqual(b_out, 1)
        self.assertEqual(b_up, 0)
        self.assertEqual(events, [])

        # 3) Bottom buttons: left click + sticky hold on/off with zero passthrough.
        events.clear()
        self.assertEqual(ctrl.process_frame({0: {"tracking_id": 4, "x": 140, "y": 320}}, now=4.0)[0], [])
        ctrl.process_frame({0: {"tracking_id": -1}}, now=4.05)
        ctrl.process_frame({0: {"tracking_id": 5, "x": 230, "y": 320}}, now=4.2)
        ctrl.process_frame({0: {"tracking_id": -1}}, now=4.25)
        ctrl.process_frame({0: {"tracking_id": 6, "x": 230, "y": 320}}, now=4.4)
        ctrl.process_frame({0: {"tracking_id": -1}}, now=4.45)
        self.assertEqual(
            events,
            [("CLICK", "left"), ("DOWN", "left"), ("HOLD", True), ("UP", "left"), ("HOLD", False)],
        )

        # 4) Drag bar moves card via GEOM with zero MOVE and zero passthrough.
        events.clear()
        p_d1, _ = ctrl.process_frame({0: {"tracking_id": 7, "x": 200, "y": 115}}, now=5.0)
        p_d2, _ = ctrl.process_frame({0: {"x": 260, "y": 145}}, now=5.1)
        ctrl.process_frame({0: {"tracking_id": -1}}, now=5.2)
        self.assertEqual((p_d1, p_d2), ([], []))
        self.assertEqual(events, [("GEOM", 160, 130, 400, 240)])

        # 5) Two-finger scroll and two-finger tap right-click on pad_surface.
        events.clear()
        ctrl.process_frame(
            {0: {"tracking_id": 8, "x": 250, "y": 220}, 1: {"tracking_id": 9, "x": 300, "y": 220}},
            now=6.0,
        )
        ctrl.process_frame({0: {"x": 250, "y": 240}, 1: {"x": 300, "y": 240}}, now=6.05)
        ctrl.process_frame({0: {"tracking_id": -1}, 1: {"tracking_id": -1}}, now=6.4)
        self.assertTrue(any(ev[0] == "SCROLL" for ev in events))

        events.clear()
        ctrl.process_frame(
            {0: {"tracking_id": 10, "x": 250, "y": 220}, 1: {"tracking_id": 11, "x": 300, "y": 220}},
            now=7.0,
        )
        ctrl.process_frame({0: {"tracking_id": -1}, 1: {"tracking_id": -1}}, now=7.08)
        self.assertEqual(events, [("CLICK", "right")])

        # 6) Rotated transform=1 (90 deg): raw (0.20, 0.70) -> screen (1-0.70, 0.20) = (300, 200) -> inside pad!
        ctrl.set_geometry(160, 130, 400, 240, 1000, 1000, transform=1)
        events.clear()
        pr1, _ = ctrl.process_frame({0: {"tracking_id": 12, "x": 200, "y": 700}}, now=8.0)
        ctrl.process_frame({0: {"tracking_id": -1}}, now=8.05)
        self.assertEqual(pr1, [])
        self.assertEqual(events, [("CLICK", "left")])

        # transform=3 (270 deg): raw (0.80, 0.30) -> screen (0.30, 1-0.80) = (300, 200) -> inside pad!
        ctrl.set_geometry(160, 130, 400, 240, 1000, 1000, transform=3)
        events.clear()
        pr2, _ = ctrl.process_frame({0: {"tracking_id": 13, "x": 800, "y": 300}}, now=9.0)
        ctrl.process_frame({0: {"tracking_id": -1}}, now=9.05)
        self.assertEqual(pr2, [])
        self.assertEqual(events, [("CLICK", "left")])

    def test_rightclick_coord_transform_and_exclusions(self):
        u, v = 0.25, 0.75
        self.assertEqual(self.rc.transform_touch_coords(u, v, 0), (0.25, 0.75))
        self.assertEqual(self.rc.transform_touch_coords(u, v, 1), (0.25, 0.25))
        self.assertEqual(self.rc.transform_touch_coords(u, v, 2), (0.75, 0.25))
        self.assertEqual(self.rc.transform_touch_coords(u, v, 3), (0.75, 0.75))

        self.assertTrue(self.rc.point_in_rect(100, 200, (50, 150, 100, 100)))
        self.assertFalse(self.rc.point_in_rect(200, 200, (50, 150, 100, 100)))
        self.assertFalse(self.rc.CHROMIUM_LONGPRESS)
        self.assertFalse(self.rc.should_skip_window_class("google-chrome"))
        self.assertTrue(self.rc.should_skip_window_class("Firefox", skip_list=("firefox",)))
        self.assertFalse(self.rc.should_skip_window_class("foot", skip_list=("firefox",)))

        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "tb323fu-osk.rect").write_text("10 20 300 200\n", encoding="utf-8")
            (Path(tmp) / "tb323fu-trackpad.rect").write_text("400 300 250 180\n", encoding="utf-8")
            rects = self.rc.load_excluded_rects(tmp)
            self.assertEqual(rects, [(10.0, 20.0, 300.0, 200.0), (400.0, 300.0, 250.0, 180.0)])

    def test_trackpad_qml_omarchy_theme_and_hitbox_contracts(self):
        qml_path = TREE / "usr" / "share" / "tb323fu-omarchy" / "trackpad" / "shell.qml"
        qml = qml_path.read_text(encoding="utf-8")
        for token in (
            "theme.generation",
            "colors.toml",
            "shell.toml",
            "decoration:rounding",
            'fontFamily: "monospace"',
            "tb323fu-trackpad.rect",
            "DEADZONE ",
            '"GEOM"',
            '"HOLD"',
            '"CLOSE"',
            "height: 34",
            "height: 36",
            "width: 36",
            "rightMargin: 4",
            "bottomMargin: 8",
            "Canvas {",
        ):
            self.assertIn(token, qml)


class TestCheckTabletPreflight(unittest.TestCase):
    def test_slot_b_fails_preflight(self):
        with tempfile.TemporaryDirectory() as tmp:
            fake_adb = Path(tmp) / "adb"
            fake_adb.write_text(
                """#!/bin/sh
case "$*" in
  *"devices"*) printf 'List of devices attached\\nTB323FUTEST01\\tdevice\\n' ;;
  *"ro.product.model"*) echo 'TB323FU' ;;
  *"ro.build.display.id"*) echo 'ZUXOS_2.0.12.088_ST_260610' ;;
  *"ro.boot.slot_suffix"*) echo '_b' ;;
  *"ro.boot.verifiedbootstate"*) echo 'green' ;;
  *"ro.boot.flash.locked"*) echo '1' ;;
  *"dumpsys battery"*) echo '  level: 85' ;;
  *"su -c id"*) echo '' ;;
esac
""",
                encoding="utf-8",
            )
            fake_adb.chmod(0o755)
            res = subprocess.run(
                [str(REPO_ROOT / "tools" / "check-tablet.sh")],
                env=dict(os.environ, PATH=f"{tmp}:{os.environ['PATH']}"),
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(res.returncode, 0)
            self.assertIn("_b", res.stderr)

    def test_slot_a_with_verified_fw_passes_preflight(self):
        with tempfile.TemporaryDirectory() as tmp:
            fake_adb = Path(tmp) / "adb"
            fake_adb.write_text(
                """#!/bin/sh
case "$*" in
  *"devices"*) printf 'List of devices attached\\nTB323FUTEST01\\tdevice\\n' ;;
  *"ro.product.model"*) echo 'TB323FU' ;;
  *"ro.build.display.id"*) echo 'ZUXOS_2.0.12.088_ST_260610' ;;
  *"ro.boot.slot_suffix"*) echo '_a' ;;
  *"ro.boot.verifiedbootstate"*) echo 'green' ;;
  *"ro.boot.flash.locked"*) echo '1' ;;
  *"dumpsys battery"*) echo '  level: 85' ;;
  *"su -c id"*) echo 'uid=0(root) gid=0(root)' ;;
esac
""",
                encoding="utf-8",
            )
            fake_adb.chmod(0o755)
            res = subprocess.run(
                [str(REPO_ROOT / "tools" / "check-tablet.sh")],
                env=dict(os.environ, PATH=f"{tmp}:{os.environ['PATH']}"),
                capture_output=True,
                text=True,
            )
            self.assertEqual(res.returncode, 0, res.stdout + res.stderr)


class TestOmamobilePorts(unittest.TestCase):
    def setUp(self):
        self.plugins = TREE / "usr" / "share" / "tb323fu-omarchy" / "plugins"
        self.rc = load_python_script("tb323fu_rightclick_om", BIN / "tb323fu-two-finger-rightclick")
        self.patcher = load_python_script("tb323fu_apply_touch", BIN / "tb323fu-apply-omarchy-touch")
        self.enabler = load_python_script("tb323fu_enable_plugins", BIN / "tb323fu-enable-shell-plugins")
        self.winact = load_python_script("tb323fu_window_action", BIN / "tb323fu-window-action")
        self.backact = load_python_script("tb323fu_back_action", BIN / "tb323fu-back-action")

    def test_quicksettings_and_switcher_manifests_and_hygiene(self):
        import re

        for pid, entry_key in (("tb323fu.quicksettings", "panel"), ("tb323fu.switcher", "panel")):
            pdir = self.plugins / pid
            manifest = json.loads((pdir / "manifest.json").read_text(encoding="utf-8"))
            self.assertEqual(manifest["id"], pid)
            self.assertIn("panel", manifest["kinds"])
            self.assertTrue((pdir / manifest["entryPoints"][entry_key]).is_file())
            for f in pdir.iterdir():
                if f.suffix not in (".qml", ".js", ".sh", ".json"):
                    continue
                for line in f.read_text(encoding="utf-8").splitlines():
                    stripped = line.lstrip()
                    if stripped.startswith(("//", "#")):
                        continue
                    self.assertNotIn("omamobile", line, f"Dangling omamobile runtime ref in {f.name}: {line}")

        qs_dir = self.plugins / "tb323fu.quicksettings"
        for sh in ("tile-state.sh", "tile-action.sh", "screenshot.sh"):
            self.assertTrue(os.access(qs_dir / sh, os.X_OK), f"{sh} must be executable")
        tiles_js = (qs_dir / "TilesModel.js").read_text(encoding="utf-8")
        for expected_tile in ("wifi", "bluetooth", "rotation-lock", "trackpad", "keyboard", "torch", "bypass-charge", "refresh-rate", "sleep", "camera"):
            self.assertIn(f'"{expected_tile}"', tiles_js)
        self.assertIsNone(re.search(r'"(mobile-data|nfc|location|fingerprint|dictation|screen-record)"', tiles_js))

    def test_apply_omarchy_touch_apply_idempotent_check_revert(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            # Create mock Omarchy 4.6.2 target files matching exact live anchors.
            files = {
                "usr/share/omarchy/shell/plugins/lock/LockView.qml": (
                    "import QtQuick\n"
                    "import QtQuick.Effects\n"
                    "Item {\n"
                    "    MouseArea {\n"
                    "      anchors.fill: parent\n"
                    "      hoverEnabled: true\n"
                    "      onClicked: { root.wakeRequested(); root.forcePasswordFocus() }\n"
                    "      onPositionChanged: root.wakeRequested()\n"
                    "    }\n"
                    "    BorderSurface {\n"
                    "      id: inputField\n"
                    "      width: root.fieldWidth\n"
                    "      height: root.fieldHeight\n"
                    "      anchors.centerIn: parent\n"
                    "    }\n"
                    "    Text {\n"
                    "      horizontalAlignment: Text.AlignHCenter\n"
                    "    }\n"
                    "  }\n"
                    "}\n"
                ),
                "usr/share/omarchy/shell/plugins/polkit/PolkitAgent.qml": (
                    "function refocus() {\n"
                    "    if (fingerprintMode) keyCatcher.forceActiveFocus()\n"
                    "    else passwordInput.forceActiveFocus()\n"
                    "}\n"
                    "Timer {\n"
                    "    onTriggered: root.errorFlash = false\n"
                    "}\n"
                    "PanelWindow {\n"
                    "    WlrLayershell.layer: WlrLayer.Overlay\n"
                    "    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive\n"
                    "    exclusionMode: ExclusionMode.Ignore\n"
                    "}\n"
                ),
                "usr/share/omarchy/shell/plugins/notifications/Toast.qml": (
                    "Item {\n"
                    "  property var actions: []                   // what the sender put on the wire\n"
                    "                text: card.ageText\n"
                    "                color: card.dimColor\n"
                    "                opacity: card.hovered ? 0 : 1\n"
                    "                implicitWidth: closeMark.implicitWidth + Style.space(6)\n"
                    "                implicitHeight: closeMark.implicitHeight\n"
                    "                enabled: card.hovered\n"
                    "                opacity: card.hovered ? 1 : 0\n"
                    "}\n"
                ),
                "usr/share/omarchy/shell/plugins/notifications/Service.qml": (
                    "    if (key.indexOf(\"placeholder\") !== 0) storeClose(key, reason)\n"
                    "  // A row that closes moves from live to history.\n"
                    "  function storeClose(key, reason) {\n"
                    "  }\n"
                    "  ShellIpc {\n"
                    "    function ping(): string { return \"ok\" }\n"
                    "  }\n"
                ),
                "usr/share/omarchy/shell/plugins/menu/Menu.qml": (
                    "    BorderSurface {\n"
                    "      id: card\n"
                    "      color: root.background\n"
                    "      borderSpec: root.borderSpec\n"
                    "      padding: root.contentMargin\n"
                    "    }\n"
                ),
                "usr/bin/omarchy-battery-status": (
                    "#!/bin/bash\n"
                    "if microwatts=$(read_sysfs_number \"$battery_path/power_now\"); then\n"
                    "  power_rate_raw=$(awk -v microwatts=\"$microwatts\" 'BEGIN { print microwatts / 1000000 }')\n"
                    "elif microamps=$(read_sysfs_number \"$battery_path/current_now\") && microvolts=$(read_sysfs_number \"$battery_path/voltage_now\"); then\n"
                    "  power_rate_raw=$(awk -v microamps=\"$microamps\" -v microvolts=\"$microvolts\" 'BEGIN { print microamps * microvolts / 1000000000000 }')\n"
                    "fi\n"
                    "ac_online=false\n"
                    "for supply in \"$power_supply_path\"/*; do\n"
                    "  [[ -r $supply/type ]] || continue\n"
                    "  [[ $(<\"$supply/type\") == \"Mains\" ]] || continue\n"
                    "  [[ -r $supply/online ]] || continue\n"
                    "done\n"
                    "  health=$(compute_health \"$energy_full\" \"$energy_full_design\" \"$upower_capacity\")\n"
                    "  if [[ -z $health ]]; then\n"
                    "    sysfs_full=$(read_sysfs_number \"$battery_path/energy_full\" || read_sysfs_number \"$battery_path/charge_full\" || true)\n"
                    "    sysfs_design=$(read_sysfs_number \"$battery_path/energy_full_design\" || read_sysfs_number \"$battery_path/charge_full_design\" || true)\n"
                    "    health=$(compute_health \"$sysfs_full\" \"$sysfs_design\" \"\")\n"
                    "  fi\n"
                    "  [[ -n $health ]] && printf 'health\\t%s\\n' \"${health}%\"\n"
                ),
                "usr/share/omarchy/shell/plugins/background/Background.qml": (
                    "    onDoubleClicked: function(mouse) {\n"
                    "      if (mouse.button === Qt.RightButton) service.openThemeSwitcher()\n"
                    "      else service.openSelector()\n"
                    "      mouse.accepted = true\n"
                    "    }\n"
                ),
                "usr/share/omarchy/shell/plugins/bar/Bar.qml": (
                    "      Loader {\n"
                    "        anchors.fill: parent\n"
                    "        sourceComponent: root.vertical ? verticalBar : horizontalBar\n"
                    "      }\n"
                ),
                "usr/share/omarchy/shell/plugins/lock/Service.qml": (
                    "  Process {\n"
                    "    id: wakeProcess\n"
                    "    command: [\"bash\", \"-c\", \"omarchy-system-wake\"]\n"
                    "  }\n"
                    "  Process {\n"
                    "    id: blankProcess\n"
                    "    command: [\"bash\", \"-c\", \"omarchy-brightness-keyboard off; omarchy-brightness-display off\"]\n"
                    "  }\n"
                    "  Timer {\n"
                    "    readonly property int idleMs: 5000\n"
                    "  }\n"
                ),
                "usr/share/omarchy/shell/Ui/BackgroundMedia.qml": (
                    "  property bool constrainDecode: false\n"
                    "  property size decodeSize: Qt.size(0, 0)\n"
                    "      source: !root.constrainDecode || root.decodeSize.width > 0 ? root.imageUrl : \"\"\n"
                    "      fillMode: Image.PreserveAspectCrop\n"
                    "      asynchronous: true\n"
                    "      cache: root.cached\n"
                    "      sourceSize.width: root.constrainDecode ? root.decodeSize.width : (root.version > 0 ? width : 0)\n"
                    "      sourceSize.height: root.constrainDecode ? root.decodeSize.height : (root.version > 0 ? height : 0)\n"
                ),
                "usr/bin/omarchy-network-wifi-powersave": (
                    "    ath11k_pci:0x17cb:0x1103 | \\\n"
                    "    ath12k_pci:0x17cb:0x1112 | \\\n"
                    "    ath12k:0x17cb:0x1112 | \\\n"
                    "    ath12k_wifi7_pci:0x17cb:0x1112)\n"
                    "      return 0\n"
                ),
            }
            originals = {}
            for rel, content in files.items():
                p = root / rel
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_text(content, encoding="utf-8")
                originals[rel] = content

            kp_src = TREE / "usr" / "share" / "tb323fu-omarchy" / "lock" / "TouchKeypad.qml"
            rep1 = self.patcher.run_patcher(root_dir=root, mode="apply", keypad_source=kp_src)
            self.assertEqual(rep1["warnings"], [])
            self.assertEqual(len(rep1["applied"]), 27)
            self.assertTrue((root / "etc/pam.d/omarchy-lock-password").is_file())
            self.assertTrue((root / "usr/share/omarchy/shell/plugins/lock/TouchKeypad.qml").is_file())

            # Second pass is fully idempotent.
            rep2 = self.patcher.run_patcher(root_dir=root, mode="apply", keypad_source=kp_src)
            self.assertEqual(rep2["applied"], [])
            self.assertEqual(rep2["warnings"], [])
            self.assertEqual(len(rep2["already"]), 27)

            # Check passes with 0 missing.
            chk = self.patcher.run_patcher(root_dir=root, mode="check", keypad_source=kp_src)
            self.assertEqual(chk["missing"], [])
            self.assertEqual(chk["warnings"], [])

            # Revert restores exact original contents and removes created files.
            rev = self.patcher.run_patcher(root_dir=root, mode="revert", keypad_source=kp_src)
            self.assertEqual(rev["warnings"], [])
            self.assertFalse((root / "etc/pam.d/omarchy-lock-password").exists())
            self.assertFalse((root / "usr/share/omarchy/shell/plugins/lock/TouchKeypad.qml").exists())
            for rel, orig in originals.items():
                self.assertEqual((root / rel).read_text(encoding="utf-8"), orig, rel)

    def test_chromium_longpress_tracker_and_class_matching(self):
        for cls in ("google-chrome", "chromium", "chromium-browser", "brave-browser", "chrome-web.whatsapp.com__-Default", "brave-app.hey.com__-Default"):
            self.assertTrue(self.rc.is_chromium_window_class(cls), cls)
        for cls in ("firefox", "Firefox", "foot", "org.gnome.Nautilus", "Alacritty", ""):
            self.assertFalse(self.rc.is_chromium_window_class(cls), cls)

        def feed_ev(tr, t, typ, code, val):
            return tr.feed(t, typ, code, val)

        # Still hold for 0.55s then clean lift fires.
        tr = self.rc.LongPressTracker(1000, 1000, hold_s=0.5, slop_percent=3.0)
        self.assertIsNone(feed_ev(tr, 1.0, 3, 57, 1))
        self.assertIsNone(feed_ev(tr, 1.0, 3, 53, 400))
        self.assertIsNone(feed_ev(tr, 1.0, 3, 54, 500))
        self.assertIsNone(feed_ev(tr, 1.0, 0, 0, 0))
        self.assertIsNone(feed_ev(tr, 1.55, 3, 57, -1))
        self.assertEqual(feed_ev(tr, 1.55, 0, 0, 0), (400, 500))

        # Short tap (0.2s) does not fire.
        tr.reset()
        feed_ev(tr, 2.0, 3, 57, 2)
        feed_ev(tr, 2.0, 3, 53, 400)
        feed_ev(tr, 2.0, 3, 54, 500)
        feed_ev(tr, 2.0, 0, 0, 0)
        feed_ev(tr, 2.2, 3, 57, -1)
        self.assertIsNone(feed_ev(tr, 2.2, 0, 0, 0))

        # Hold with drift past slop cancels.
        tr.reset()
        feed_ev(tr, 3.0, 3, 57, 3)
        feed_ev(tr, 3.0, 3, 53, 400)
        feed_ev(tr, 3.0, 3, 54, 500)
        feed_ev(tr, 3.0, 0, 0, 0)
        feed_ev(tr, 3.3, 3, 53, 450)
        feed_ev(tr, 3.3, 0, 0, 0)
        feed_ev(tr, 3.7, 3, 57, -1)
        self.assertIsNone(feed_ev(tr, 3.7, 0, 0, 0))

        # Hold interrupted by second finger cancels.
        tr.reset()
        feed_ev(tr, 4.0, 3, 57, 4)
        feed_ev(tr, 4.0, 3, 53, 400)
        feed_ev(tr, 4.0, 3, 54, 500)
        feed_ev(tr, 4.0, 0, 0, 0)
        feed_ev(tr, 4.2, 3, 47, 1)
        feed_ev(tr, 4.2, 3, 57, 5)
        feed_ev(tr, 4.2, 0, 0, 0)
        feed_ev(tr, 4.7, 3, 57, -1)
        feed_ev(tr, 4.7, 3, 47, 0)
        feed_ev(tr, 4.7, 3, 57, -1)
        self.assertIsNone(feed_ev(tr, 4.7, 0, 0, 0))

    def test_enable_shell_plugins_and_helpers(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            cfg = home / ".config" / "omarchy"
            cfg.mkdir(parents=True)
            real_dir = cfg / "plugins" / "tb323fu.tablet-controls"
            real_dir.mkdir(parents=True)
            (real_dir / "keep.txt").write_text("user", encoding="utf-8")
            shell_json = cfg / "shell.json"
            original_bar = {"position": "top", "layout": {"left": [{"id": "omarchy.menu"}]}}
            shell_json.write_text(json.dumps({"version": 1, "bar": original_bar, "plugins": []}), encoding="utf-8")

            res = self.enabler.enable_plugins(home_dir=home, src_root=self.plugins)
            self.assertEqual(res["skipped_real"], ["tb323fu.tablet-controls"])
            self.assertIn("tb323fu.quicksettings", res["linked"])
            self.assertIn("tb323fu.switcher", res["linked"])
            self.assertTrue((real_dir / "keep.txt").is_file())
            doc = json.loads(shell_json.read_text(encoding="utf-8"))
            self.assertEqual(doc["bar"], original_bar)
            self.assertEqual([p["id"] for p in doc["plugins"]], ["tb323fu.tablet-controls", "tb323fu.quicksettings", "tb323fu.switcher"])

            # Idempotent second call.
            res2 = self.enabler.enable_plugins(home_dir=home, src_root=self.plugins)
            self.assertEqual(res2["linked"], [])
            self.assertEqual(res2["added"], [])

        cmds = self.winact.build_show_with_dispatches(
            "abc123",
            3,
            client_a={"address": "0xabc123", "fullscreen": 1, "floating": True},
            client_b={"address": "0xdef456", "fullscreen": 0, "floating": False},
        )
        self.assertTrue(any('hl.dsp.window.move({ window = "address:0xabc123", workspace = "3" })' in c for c in cmds))
        self.assertTrue(any('hl.dsp.focus({ workspace = "3" })' in c for c in cmds))
        self.assertEqual(
            self.winact.build_own_screen_dispatches("abc123"),
            [
                'hl.dsp.window.move({ window = "address:0xabc123", workspace = "empty" })',
                'hl.dsp.focus({ window = "address:0xabc123" })',
            ],
        )
        layers = {"DSI-1": {"levels": {"3": [{"namespace": "tb323fu-quicksettings"}]}}}
        self.assertEqual(self.backact.find_open_overlay_plugin(layers), "tb323fu.quicksettings")

        lua = (TREE / "usr" / "share" / "tb323fu-omarchy" / "hypr-tablet.lua").read_text(encoding="utf-8")
        for token in (
            "tb323fu.quicksettings",
            "tb323fu.switcher",
            "/usr/bin/tb323fu-back-action",
            "mouse_move_enables_dpms = false",
            "key_press_enables_dpms = false",
            'leaf = "fadeDpms", enabled = false',
            'o.bind("XF86WakeUp", "Wake screen", "/usr/bin/tb323fu-screen-power wake", { locked = true })',
            "/usr/bin/tb323fu-screen-power toggle",
            "/usr/bin/tb323fu-screen-power ensure-lit",
            "/usr/lib/tb323fu-omarchy/tb323fu-rotanim.so",
            "/usr/lib/tb323fu-omarchy/tb323fu-touch-popup.so",
            "hl.plugin.tb323fu_touch_popup.arm_post()",
        ):
            self.assertIn(token, lua)
        self.assertLess(
            lua.index("/usr/lib/tb323fu-omarchy/hyprgrass.so"),
            lua.index("/usr/lib/tb323fu-omarchy/tb323fu-touch-popup.so"),
        )
        self.assertLess(
            lua.index("/usr/lib/tb323fu-omarchy/tb323fu-touch-popup.so"),
            lua.index("hl.plugin.tb323fu_touch_popup.arm_post()"),
        )
        cpp_path = REPO_ROOT / "tools" / "touch-popup" / "tb323fu-touch-popup.cpp"
        self.assertTrue(cpp_path.is_file())
        cpp = cpp_path.read_text(encoding="utf-8")
        for token in (
            "m_events.input.mouse.move.listen(onMouseMove)",
            "m_lastInputTouch",
            "m_touchData.touchFocusSurface",
            "dragController()",
            "dndActive()",
            "sendTouchUp(",
            "sendTouchCancel()",
            '"0.3.0"',
        ):
            self.assertIn(token, cpp)
        self.assertTrue(os.access(REPO_ROOT / "tools" / "build-touch-popup.sh", os.X_OK))


class TestScreenPowerDoubleTapAndBattery(unittest.TestCase):
    def setUp(self):
        self.sp = load_python_script("tb323fu_screen_power", BIN / "tb323fu-screen-power")
        self.dt = load_python_script("tb323fu_doubletap", BIN / "tb323fu-doubletap")
        self.patcher = load_python_script("tb323fu_apply_touch_batt", BIN / "tb323fu-apply-omarchy-touch")

    def test_gamma_curves_and_saved_brightness(self):
        down = self.sp.compute_fade_steps(1000, 0, 28, self.sp.fade_out_curve)
        up = self.sp.compute_fade_steps(0, 1000, 32, self.sp.fade_in_curve)
        self.assertEqual(down[-1], 0)
        self.assertEqual(down, sorted(down, reverse=True))
        self.assertEqual(up[-1], 1000)
        self.assertEqual(up, sorted(up))
        self.assertGreater(len(down), 5)
        self.assertGreater(len(up), 5)

        with tempfile.TemporaryDirectory() as tmp:
            save = Path(tmp) / "saved"
            self.assertIsNone(self.sp.save_brightness_if_lit(0, 4095, save))
            self.assertFalse(save.exists())
            self.assertEqual(self.sp.save_brightness_if_lit(50, 4095, save), 122)
            self.assertEqual(self.sp.load_saved_brightness(4095, save), 122)
            self.assertEqual(self.sp.save_brightness_if_lit(2048, 4095, save), 2048)
            self.assertEqual(self.sp.load_saved_brightness(4095, save), 2048)
            save.write_text("0\n", encoding="utf-8")
            self.assertGreaterEqual(self.sp.load_saved_brightness(4095, save), 122)

    def test_screen_power_dry_run_transitions_and_debounce(self):
        with tempfile.TemporaryDirectory() as tmp:
            rt = Path(tmp) / "rt"
            bl = Path(tmp) / "bl"
            rt.mkdir()
            bl.mkdir()
            (bl / "max_brightness").write_text("4095\n", encoding="utf-8")
            (bl / "brightness").write_text("1200\n", encoding="utf-8")
            drm_dpms = Path(tmp) / "drm-dpms"
            drm_dpms.write_text("On\n", encoding="utf-8")
            self.assertTrue(self.sp.read_drm_dpms_state(drm_dpms))
            drm_dpms.write_text("Off\n", encoding="utf-8")
            self.assertFalse(self.sp.read_drm_dpms_state(drm_dpms))
            drm_dpms.write_text("On\n", encoding="utf-8")

            sys_res = Path(tmp) / "sys-res"
            uptime = Path(tmp) / "uptime"
            uptime.write_text("200.0 400.0\n", encoding="utf-8")
            env = dict(
                os.environ,
                XDG_RUNTIME_DIR=str(rt),
                TB323FU_BACKLIGHT_DIR=str(bl),
                TB323FU_DRM_DPMS_FILE=str(drm_dpms),
                TB323FU_SYS_RESUME_FILE=str(sys_res),
                TB323FU_UPTIME_FILE=str(uptime),
                TB323FU_DRY_RUN="1",
                TB323FU_DRY_DPMS="true",
            )
            script = str(BIN / "tb323fu-screen-power")
            out_sleep = subprocess.check_output([script, "sleep"], env=env, text=True)
            self.assertIn("lock-start", out_sleep)
            self.assertIn("fade:1200->0:", out_sleep)
            self.assertIn("dpms:disable", out_sleep)
            self.assertIn("suspend-scheduled:15", out_sleep)
            self.assertTrue((rt / "tb323fu-screen-dark").exists())
            self.assertTrue((rt / "tb323fu-suspend-timer.pid").exists())
            self.assertEqual((rt / "tb323fu-saved-brightness").read_text(encoding="utf-8").strip(), "1200")

            # Immediately calling lock-wake after sleep is suppressed and keeps suspend timer intact.
            env_wake = dict(env, TB323FU_DRY_DPMS="false")
            (bl / "brightness").write_text("0\n", encoding="utf-8")
            out_lw = subprocess.check_output([script, "lock-wake"], env=env_wake, text=True)
            self.assertIn("ignored-lock-wake", out_lw)
            self.assertTrue((rt / "tb323fu-screen-dark").exists())
            self.assertTrue((rt / "tb323fu-suspend-timer.pid").exists())

            # sleep-now cancels grace timer and suspends immediately.
            out_now = subprocess.check_output([script, "sleep-now"], env=env_wake, text=True)
            self.assertIn("suspend-cancelled:999999", out_now)
            self.assertIn("suspend", out_now)

            # Immediately toggling after sleep-now hits monotonic debounce.
            out_deb = subprocess.check_output([script, "toggle"], env=env, text=True)
            self.assertIn("debounced", out_deb)

            # Wake after resume cancels pending suspend timer and fades back up from 0.
            (rt / "tb323fu-suspend-timer.pid").write_text("888888\n", encoding="utf-8")
            out_wake = subprocess.check_output([script, "after-resume"], env=env_wake, text=True)
            self.assertIn("suspend-cancelled:888888", out_wake)
            self.assertIn("brightness:0 dpms:enable lock brightness:1200 fade:0->1200:", out_wake)
            self.assertFalse((rt / "tb323fu-screen-dark").exists())
            self.assertFalse((rt / "tb323fu-suspend-timer.pid").exists())

            # Calling wake while already lit does not flash.
            (bl / "brightness").write_text("1200\n", encoding="utf-8")
            out_lit = subprocess.check_output([script, "wake"], env=env, text=True)
            self.assertIn("already-lit", out_lit)

            # ensure-lit restores stuck 0 when not intentionally dark.
            (bl / "brightness").write_text("0\n", encoding="utf-8")
            out_ensure = subprocess.check_output([script, "ensure-lit"], env=env, text=True)
            self.assertIn("brightness:1200", out_ensure)

    def test_screen_power_dim_undim_and_blank_preserves_brightness(self):
        self.assertEqual(self.sp.compute_dim_target(1200, 4095), 420)
        self.assertEqual(self.sp.compute_dim_target(532, 4095), 186)
        self.assertEqual(self.sp.compute_dim_target(120, 4095), 60)
        self.assertEqual(self.sp.compute_dim_target(30, 4095), 30)

        with tempfile.TemporaryDirectory() as tmp:
            rt = Path(tmp) / "rt"
            bl = Path(tmp) / "bl"
            rt.mkdir()
            bl.mkdir()
            (bl / "max_brightness").write_text("4095\n", encoding="utf-8")
            (bl / "brightness").write_text("1200\n", encoding="utf-8")
            drm_dpms = Path(tmp) / "drm-dpms"
            drm_dpms.write_text("On\n", encoding="utf-8")
            uptime = Path(tmp) / "uptime"
            uptime.write_text("200.0 400.0\n", encoding="utf-8")
            env = dict(
                os.environ,
                XDG_RUNTIME_DIR=str(rt),
                TB323FU_BACKLIGHT_DIR=str(bl),
                TB323FU_DRM_DPMS_FILE=str(drm_dpms),
                TB323FU_UPTIME_FILE=str(uptime),
                TB323FU_DRY_RUN="1",
            )
            script = str(BIN / "tb323fu-screen-power")

            # dim -> undim saves and restores original brightness 1200
            out_dim = subprocess.check_output([script, "dim"], env=env, text=True)
            self.assertIn("fade:1200->420:", out_dim)
            self.assertTrue((rt / "tb323fu-dim-active").exists())
            self.assertEqual((rt / "tb323fu-saved-brightness").read_text(encoding="utf-8").strip(), "1200")
            (bl / "brightness").write_text("420\n", encoding="utf-8")

            out_undim = subprocess.check_output([script, "undim"], env=env, text=True)
            self.assertIn("fade:420->1200:", out_undim)
            self.assertFalse((rt / "tb323fu-dim-active").exists())

            # dim -> blank preserves pre-dim 1200 and clears dim flag
            (bl / "brightness").write_text("1200\n", encoding="utf-8")
            subprocess.check_output([script, "dim"], env=env, text=True)
            (bl / "brightness").write_text("420\n", encoding="utf-8")
            out_blank = subprocess.check_output([script, "blank"], env=env, text=True)
            self.assertIn("fade:420->0:", out_blank)
            self.assertIn("dpms:disable", out_blank)
            self.assertFalse((rt / "tb323fu-dim-active").exists())
            self.assertEqual((rt / "tb323fu-saved-brightness").read_text(encoding="utf-8").strip(), "1200")

            # undim while blanked does nothing
            (bl / "brightness").write_text("0\n", encoding="utf-8")
            drm_dpms.write_text("Off\n", encoding="utf-8")
            (rt / "tb323fu-dim-active").write_text("1\n", encoding="utf-8")
            out_skip = subprocess.check_output([script, "undim"], env=env, text=True)
            self.assertIn("undim-skipped-dark", out_skip)
            self.assertFalse((rt / "tb323fu-dim-active").exists())

            # wake after dim->blank restores pre-dim 1200
            out_wake = subprocess.check_output([script, "wake"], env=env, text=True)
            self.assertIn("fade:0->1200:", out_wake)

    def test_doubletap_detector_sequences(self):
        def down(det, t_down, x, y, tid):
            self.assertFalse(det.feed(t_down, 3, 57, tid))
            self.assertFalse(det.feed(t_down, 3, 53, x))
            self.assertFalse(det.feed(t_down, 3, 54, y))
            return det.feed(t_down, 0, 0, 0)

        def up(det, t_up):
            self.assertFalse(det.feed(t_up, 3, 57, -1))
            return det.feed(t_up, 0, 0, 0)

        def tap(det, t_down, dur, x, y, tid):
            if down(det, t_down, x, y, tid):
                return True
            return up(det, t_down + dur)

        # Fires immediately on 2nd tap finger-DOWN, and cooldown suppresses immediate 3rd tap.
        det = self.dt.DoubleTapDetector(span_x=10000)
        self.assertFalse(down(det, 1.00, 4000, 5000, 1))
        self.assertFalse(up(det, 1.08))
        self.assertTrue(down(det, 1.25, 4100, 5050, 2))
        self.assertFalse(up(det, 1.33))
        self.assertFalse(tap(det, 1.45, 0.08, 4100, 5050, 3))
        self.assertFalse(tap(det, 1.65, 0.08, 4100, 5050, 4))

        # Gap too large -> does not fire.
        det.reset()
        self.assertFalse(tap(det, 2.00, 0.08, 4000, 5000, 5))
        self.assertFalse(tap(det, 2.60, 0.08, 4000, 5000, 6))

        # Distance too large -> does not fire.
        det.reset()
        self.assertFalse(tap(det, 3.00, 0.08, 1000, 5000, 7))
        self.assertFalse(tap(det, 3.20, 0.08, 5000, 5000, 8))

        # Long hold -> does not fire.
        det.reset()
        self.assertFalse(tap(det, 4.00, 0.45, 4000, 5000, 9))
        self.assertFalse(tap(det, 4.55, 0.08, 4000, 5000, 10))

        # Two-finger touch cancels.
        det.reset()
        det.feed(5.00, 3, 57, 11)
        det.feed(5.00, 3, 53, 4000)
        det.feed(5.00, 3, 54, 5000)
        det.feed(5.00, 0, 0, 0)
        det.feed(5.04, 3, 47, 1)
        det.feed(5.04, 3, 57, 12)
        det.feed(5.04, 0, 0, 0)
        det.feed(5.10, 3, 57, -1)
        det.feed(5.10, 3, 47, 0)
        det.feed(5.10, 3, 57, -1)
        self.assertFalse(det.feed(5.10, 0, 0, 0))
        self.assertFalse(tap(det, 5.25, 0.08, 4000, 5000, 13))

    def test_patched_battery_status_qcom_battmgr_mock(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            mock_bin = root / "bin"
            mock_bin.mkdir()
            (mock_bin / "upower").write_text(
                "#!/bin/sh\n"
                "if [ \"$1\" = \"-e\" ]; then\n"
                "  echo /org/freedesktop/UPower/devices/battery_qcom_battmgr_bat\n"
                "else\n"
                "  cat <<'UP'\n"
                "  native-path:          qcom-battmgr-bat\n"
                "  power supply:         yes\n"
                "    state:              discharging\n"
                "    energy:             0 Wh\n"
                "    energy-full:        0 Wh\n"
                "    energy-full-design: 0 Wh\n"
                "    energy-rate:        0 W\n"
                "    percentage:         82%\n"
                "UP\n"
                "fi\n",
                encoding="utf-8",
            )
            (mock_bin / "upower").chmod(0o755)
            (mock_bin / "omarchy-i18n").write_text(
                "#!/bin/sh\n"
                "shift\n"
                "printf '%s' \"$*\"\n",
                encoding="utf-8",
            )
            (mock_bin / "omarchy-i18n").chmod(0o755)

            ps = root / "power_supply"
            bat = ps / "qcom-battmgr-bat"
            bat.mkdir(parents=True)
            for k, v in {
                "type": "Battery",
                "power_now": "0",
                "current_now": "-423000",
                "voltage_now": "4243000",
                "voltage_max": "4530000",
                "charge_counter": "7554000",
                "state_of_health": "100",
                "time_to_empty_avg": "64020",
                "time_to_full_avg": "0",
                "cycle_count": "8",
            }.items():
                (bat / k).write_text(f"{v}\n", encoding="utf-8")

            usb = ps / "qcom-battmgr-usb"
            usb.mkdir()
            (usb / "type").write_text("USB\n", encoding="utf-8")
            (usb / "online").write_text("1\n", encoding="utf-8")

            # Standalone mock script reproducing the exact patched sections of omarchy-battery-status.
            batt_script = root / "usr/bin/omarchy-battery-status"
            batt_script.parent.mkdir(parents=True)
            batt_script.write_text(
                "#!/bin/bash\n"
                "power_supply_path=\"${OMARCHY_POWER_SUPPLY_PATH}\"\n"
                "battery_path=\"$power_supply_path/qcom-battmgr-bat\"\n"
                "read_sysfs_number() { local v; { v=$(<\"$1\"); } 2>/dev/null || return 1; [[ $v =~ ^-?[0-9]+$ ]] || return 1; echo \"$v\"; }\n"
                "battery_info=$(upower -i x)\n"
                "percentage=$(awk '/percentage/ { print int($2); exit }' <<<\"$battery_info\")\n"
                "capacity=$(awk '/energy-full:/ { printf \"%d\", $2; exit }' <<<\"$battery_info\")\n"
                "energy=$(awk '/^ *energy:/ { print $2; exit }' <<<\"$battery_info\")\n"
                "energy_full=$(awk '/energy-full:/ { print $2; exit }' <<<\"$battery_info\")\n"
                "energy_full_design=$(awk '/energy-full-design:/ { print $2; exit }' <<<\"$battery_info\")\n"
                "upower_capacity=\"\"\n"
                "upower_hours=\"\"\n"
                "power_rate_raw=0\n"
                "state=$(awk '/state/ { print $2; exit }' <<<\"$battery_info\")\n"
                "if microwatts=$(read_sysfs_number \"$battery_path/power_now\"); then\n"
                "  power_rate_raw=$(awk -v microwatts=\"$microwatts\" 'BEGIN { print microwatts / 1000000 }')\n"
                "elif microamps=$(read_sysfs_number \"$battery_path/current_now\") && microvolts=$(read_sysfs_number \"$battery_path/voltage_now\"); then\n"
                "  power_rate_raw=$(awk -v microamps=\"$microamps\" -v microvolts=\"$microvolts\" 'BEGIN { print microamps * microvolts / 1000000000000 }')\n"
                "fi\n"
                "power_rate=$(awk -v rate=\"${power_rate_raw:-0}\" 'BEGIN { if (rate < 0) rate = -rate; r = sprintf(\"%.1f\", rate); sub(/\\.0$/, \"\", r); print r }')\n"
                "charge_limit=100\n"
                "minutes_remaining=$(awk -v energy=\"$energy\" -v full=\"$energy_full\" -v rate=\"${power_rate_raw:-0}\" -v state=\"$state\" -v limit=\"$charge_limit\" -v fallback=\"$upower_hours\" 'BEGIN { if (rate < 0) rate = -rate; if (energy != \"\" && full != \"\" && rate > 0.2) { hours = energy / rate } else { hours = fallback } if (hours == \"\" || hours <= 0) exit; printf \"%d\", int(hours * 60 + 0.5) }')\n"
                "time_remaining=\"$minutes_remaining\"\n"
                "ac_online=false\n"
                "for supply in \"$power_supply_path\"/*; do\n"
                "  [[ -r $supply/type ]] || continue\n"
                "  [[ $(<\"$supply/type\") == \"Mains\" ]] || continue\n"
                "  [[ -r $supply/online ]] || continue\n"
                "  if [[ $(<\"$supply/online\") == \"1\" ]]; then ac_online=true; break; fi\n"
                "done\n"
                "compute_health() { awk -v f=\"$1\" -v d=\"$2\" -v c=\"$3\" 'BEGIN { if (f+0>0 && d+0>0) p=(f/d)*100; else if (c+0>0) p=c+0; else exit; printf \"%d\", int(p+0.5) }'; }\n"
                "printf 'rate\\t%sW\\n' \"$power_rate\"\n"
                "printf 'size\\t%sWh\\n' \"$capacity\"\n"
                "printf 'time\\t%s\\n' \"$time_remaining\"\n"
                "printf 'ac\\t%s\\n' \"$ac_online\"\n"
                "  health=$(compute_health \"$energy_full\" \"$energy_full_design\" \"$upower_capacity\")\n"
                "  if [[ -z $health ]]; then\n"
                "    sysfs_full=$(read_sysfs_number \"$battery_path/energy_full\" || read_sysfs_number \"$battery_path/charge_full\" || true)\n"
                "    sysfs_design=$(read_sysfs_number \"$battery_path/energy_full_design\" || read_sysfs_number \"$battery_path/charge_full_design\" || true)\n"
                "    health=$(compute_health \"$sysfs_full\" \"$sysfs_design\" \"\")\n"
                "  fi\n"
                "  [[ -n $health ]] && printf 'health\\t%s\\n' \"${health}%\"\n",
                encoding="utf-8",
            )
            batt_script.chmod(0o755)
            rep = self.patcher.run_patcher(root_dir=root, mode="apply")
            self.assertEqual(
                [w for w in rep["warnings"] if "omarchy-battery-status" in w],
                [],
            )
            env = dict(os.environ, OMARCHY_POWER_SUPPLY_PATH=str(ps), PATH=f"{mock_bin}:{os.environ['PATH']}")
            out = subprocess.check_output([str(batt_script)], env=env, text=True)
            kv = dict(line.split("\t", 1) for line in out.strip().splitlines())
            self.assertEqual(kv["rate"], "1.8W")
            self.assertEqual(kv["size"], "36Wh")
            self.assertEqual(kv["health"], "100%")
            self.assertEqual(kv["ac"], "true")
            self.assertTrue(int(kv["time"]) > 900)

    def test_camera_toggle_and_default_seeding(self):
        script = str(BIN / "tb323fu-camera-toggle")
        self.assertTrue(os.access(script, os.X_OK), "tb323fu-camera-toggle must be executable")
        with tempfile.TemporaryDirectory() as tmp:
            wp_dir = Path(tmp) / "wp"
            st_dir = Path(tmp) / "state"
            env = dict(
                os.environ,
                TB323FU_WP_CONF_DIR=str(wp_dir),
                TB323FU_STATE_DIR=str(st_dir),
            )
            conf = wp_dir / "90-tb323fu-disable-libcamera.conf"
            marker = st_dir / "camera-toggle-initialized"

            # Initial status is on (no config file yet).
            self.assertEqual(subprocess.check_output([script, "status"], env=env, text=True).strip(), "on")
            # init-default writes disabled config and marker once.
            self.assertEqual(subprocess.check_output([script, "init-default", "--no-restart"], env=env, text=True).strip(), "off")
            self.assertTrue(conf.is_file())
            self.assertIn("monitor.libcamera = disabled", conf.read_text(encoding="utf-8"))
            self.assertTrue(marker.exists())
            self.assertEqual(subprocess.check_output([script, "status"], env=env, text=True).strip(), "off")

            # Turning camera on removes config but keeps marker so init-default won't revert it.
            self.assertEqual(subprocess.check_output([script, "on", "--no-restart"], env=env, text=True).strip(), "on")
            self.assertFalse(conf.exists())
            self.assertTrue(marker.exists())
            self.assertEqual(subprocess.check_output([script, "init-default", "--no-restart"], env=env, text=True).strip(), "on")
            self.assertFalse(conf.exists())

            # toggle flips on -> off -> on.
            self.assertEqual(subprocess.check_output([script, "toggle", "--no-restart"], env=env, text=True).strip(), "off")
            self.assertEqual(subprocess.check_output([script, "toggle", "--no-restart"], env=env, text=True).strip(), "on")

        with tempfile.TemporaryDirectory() as tmp:
            wp_dir = Path(tmp) / "wp"
            st_dir = Path(tmp) / "state"
            self.assertEqual(self.patcher.seed_camera_power_default(wp_dir, st_dir, mode="check"), "missing")
            self.assertEqual(self.patcher.seed_camera_power_default(wp_dir, st_dir, mode="apply"), "applied")
            self.assertTrue((wp_dir / "90-tb323fu-disable-libcamera.conf").is_file())
            self.assertEqual(self.patcher.seed_camera_power_default(wp_dir, st_dir, mode="apply"), "already")
            # User removes conf to re-enable camera; seeding respects marker and does not recreate it.
            (wp_dir / "90-tb323fu-disable-libcamera.conf").unlink()
            self.assertEqual(self.patcher.seed_camera_power_default(wp_dir, st_dir, mode="apply"), "already")
            self.assertFalse((wp_dir / "90-tb323fu-disable-libcamera.conf").exists())


if __name__ == "__main__":
    unittest.main()
