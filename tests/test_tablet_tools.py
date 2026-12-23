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
            env = dict(
                os.environ,
                TB323FU_CHROME_CONF=str(conf),
                TB323FU_CHROME_PRINT="1",
            )
            out = subprocess.check_output(
                [str(BIN / "tb323fu-google-chrome"), "--app=https://example.com"],
                env=env,
                text=True,
            )
            self.assertIn("FD_MESA_DEBUG=flush", out)
            self.assertIn("--touch-events=enabled", out)
            self.assertIn("--enable-wayland-ime", out)
            self.assertIn("--ozone-platform=wayland", out)
            self.assertIn("VaapiVideoDecoder", out)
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


class TestPowerAndIdle(unittest.TestCase):
    def test_hypridle_config_has_dim_dpms_and_suspend(self):
        cfg = (TREE / "etc" / "tb323fu" / "hypridle.conf").read_text(encoding="utf-8")
        self.assertIn("timeout = 120", cfg)
        self.assertIn("timeout = 180", cfg)
        self.assertIn("timeout = 300", cfg)
        self.assertIn("omarchy-brightness-display off", cfg)
        self.assertIn("tb323fu-idle-action dim", cfg)
        self.assertIn("tb323fu-idle-action undim", cfg)
        self.assertIn("tb323fu-idle-action dpms-off", cfg)
        self.assertIn("tb323fu-idle-action dpms-on", cfg)
        self.assertIn("tb323fu-idle-action suspend", cfg)
        self.assertIn("after_sleep_cmd = /usr/bin/tb323fu-idle-action post-resume", cfg)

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
        for bad in ("", "MOVE 1", "MOVE a b", "CLICK bogus", "KEY rm"):
            self.assertIsNone(self.tp.parse_injector_command(bad))

        self.assertEqual(self.tp.resolve_allowed_uids(env_uid="1001"), {0, 1001})
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "1002").mkdir()
            self.assertEqual(self.tp.resolve_allowed_uids(env_uid="", run_user_dir=tmp), {0, 1002})

    def test_rightclick_coord_transform_and_exclusions(self):
        u, v = 0.25, 0.75
        self.assertEqual(self.rc.transform_touch_coords(u, v, 0), (0.25, 0.75))
        self.assertEqual(self.rc.transform_touch_coords(u, v, 1), (0.25, 0.25))
        self.assertEqual(self.rc.transform_touch_coords(u, v, 2), (0.75, 0.25))
        self.assertEqual(self.rc.transform_touch_coords(u, v, 3), (0.75, 0.75))

        self.assertTrue(self.rc.point_in_rect(100, 200, (50, 150, 100, 100)))
        self.assertFalse(self.rc.point_in_rect(200, 200, (50, 150, 100, 100)))
        self.assertTrue(self.rc.should_skip_window_class("google-chrome"))
        self.assertTrue(self.rc.should_skip_window_class("Firefox"))
        self.assertFalse(self.rc.should_skip_window_class("foot"))

        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "tb323fu-osk.rect").write_text("10 20 300 200\n", encoding="utf-8")
            (Path(tmp) / "tb323fu-trackpad.rect").write_text("400 300 250 180\n", encoding="utf-8")
            rects = self.rc.load_excluded_rects(tmp)
            self.assertEqual(rects, [(10.0, 20.0, 300.0, 200.0), (400.0, 300.0, 250.0, 180.0)])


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


if __name__ == "__main__":
    unittest.main()
