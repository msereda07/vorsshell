#!/usr/bin/env python3
"""Unit tests for vorsshell/scripts/sys-gaming. Run: python3 -I tests/test_gaming.py"""
import importlib.machinery
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(os.path.dirname(HERE), "vorsshell", "scripts", "sys-gaming")


def load_script(name, path):
    ldr = importlib.machinery.SourceFileLoader(name, path)
    mod = importlib.util.module_from_spec(importlib.util.spec_from_loader(name, ldr))
    ldr.exec_module(mod)
    return mod


G = load_script("sys_gaming", SCRIPT)


def read_text(path):
    with open(path) as f:
        return f.read()


def make_fake_cpufreq(root, cpus=("cpu0", "cpu1"), avail="performance schedutil", initial="schedutil", writable=True):
    for c in cpus:
        d = os.path.join(root, c, "cpufreq")
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "scaling_available_governors"), "w") as f:
            f.write(avail + "\n")
        gov = os.path.join(d, "scaling_governor")
        with open(gov, "w") as f:
            f.write((initial[c] if isinstance(initial, dict) else initial) + "\n")
        os.chmod(gov, 0o644 if writable else 0o444)


class PureTests(unittest.TestCase):
    def test_parse_bool_line(self):
        self.assertIs(G.parse_bool_line("true\n"), True)
        self.assertIs(G.parse_bool_line("on"), True)
        self.assertIs(G.parse_bool_line("false"), False)
        self.assertIs(G.parse_bool_line("off\n"), False)
        self.assertIsNone(G.parse_bool_line("maybe"))

    def test_parse_power_profiles(self):
        out = """* balanced:
    PlatformDriver: placeholder

  performance:
    CpuDriver: amd_pstate

  power-saver:
    PlatformDriver: placeholder
"""
        avail, cur = G.parse_power_profiles(out)
        self.assertEqual(avail, ["balanced", "performance", "power-saver"])
        self.assertEqual(cur, "balanced")

    def test_parse_docker_ps(self):
        out = "1bae65a0b29f\thomemon-cloudflared-1\n66d6c535b52a\thomemon-api-1\n\n"
        self.assertEqual(
            G.parse_docker_ps(out),
            [{"id": "1bae65a0b29f", "name": "homemon-cloudflared-1"},
             {"id": "66d6c535b52a", "name": "homemon-api-1"}],
        )
        self.assertEqual(G.parse_docker_ps(""), [])

    def test_parse_service_specs(self):
        specs = G.parse_service_specs("ollama.service, user:syncthing system:tailscaled --bad ;rm -rf foo@1.service")
        self.assertEqual(specs, [
            ("auto", "ollama.service"),
            ("user", "syncthing"),
            ("system", "tailscaled"),
            ("auto", "foo@1.service"),
        ])


class FlowTests(unittest.TestCase):
    def make_paths(self, td):
        return {
            "state": os.path.join(td, "gaming.json"),
            "python": sys.executable,
        }

    def test_backup_from_before_reboot_restores_what_reboot_kept(self):
        with tempfile.TemporaryDirectory() as td:
            paths = self.make_paths(td)
            G.write_json_atomic(paths["state"], {
                "active": True,
                "bootId": "old-boot",
                "umbrielUnset": ["animation.enabled"],
                "noctalia": {"shellAnimPrev": True, "dndPrev": False, "desktopWidgetsHidden": True},
                "docker": {"mode": "service", "units": ["docker.service"], "containers": [{"id": "aaa111", "name": "web"}]},
                "powerProfile": {"prev": "balanced", "set": "performance"},
                "cpuGovernor": {"prev": {"cpu0": "schedutil"}, "set": "performance"},
                "services": {"user": ["syncthing.service"], "system": ["ollama.service"]},
                "service": {"fanProfile": "silent", "keepAwake": True, "rgbMode": "Breathing"},
            })
            calls = []

            def fake_run(cmd, timeout=30):
                calls.append(cmd)
                return 0, "", ""

            with mock.patch.object(G, "run_cmd", side_effect=fake_run), \
                 mock.patch.object(G.shutil, "which", return_value="/usr/bin/fake"), \
                 mock.patch.object(G, "detect_caps", return_value={}), \
                 mock.patch.object(G, "boot_id", return_value="new-boot"), \
                 mock.patch.object(G, "invoke_pkexec") as mock_pk:
                res = G.cmd_status(paths)
            self.assertFalse(res["active"])
            self.assertEqual(res["service"], {"rgbMode": "Breathing"})
            self.assertEqual(calls, [
                ["noctalia", "msg", "config-set", "shell.animation.enabled", "true"],
                ["powerprofilesctl", "set", "balanced"],
                ["systemctl", "--user", "start", "--", "syncthing.service"],
                ["docker", "start", "aaa111"],
            ])
            mock_pk.assert_not_called()
            self.assertFalse(os.path.exists(paths["state"]))

            # Same boot: the backup is live Gaming Mode, nothing is touched
            G.write_json_atomic(paths["state"], {"active": True, "bootId": "new-boot"})
            with mock.patch.object(G, "detect_caps", return_value={}), \
                 mock.patch.object(G, "boot_id", return_value="new-boot"):
                self.assertTrue(G.cmd_status(paths)["active"])

    def test_umbriel_noctalia_docker_containers_apps_governor_and_hooks(self):
        with tempfile.TemporaryDirectory() as td:
            paths = self.make_paths(td)
            cpudir = os.path.join(td, "cpu")
            make_fake_cpufreq(cpudir, cpus=("cpu0", "cpu1"), initial={"cpu0": "schedutil", "cpu1": "schedutil"}, writable=True)
            hook_log = os.path.join(td, "hooks.txt")
            calls = []

            def fake_run(cmd, timeout=30):
                calls.append(cmd)
                if cmd[:3] == ["umbriel", "config", "get"]:
                    return 0, "true\n", ""
                if cmd[:3] in (["umbriel", "config", "set"], ["umbriel", "config", "unset"]):
                    return 0, "", ""
                if cmd == ["umbriel", "windows", "--json"]:
                    return 0, json.dumps([
                        {"id": "w1", "app_id": "code"},
                        {"id": "w2", "app_id": "noctalia"},
                        {"id": "w3", "app_id": "firefox"},
                    ]), ""
                if cmd[:3] == ["umbriel", "msg", "window-close"]:
                    return 0, "", ""
                if cmd == ["noctalia", "msg", "config-get", "shell.animation.enabled"]:
                    return 0, "true\n", ""
                if cmd[:3] == ["noctalia", "msg", "config-set"]:
                    return 0, "", ""
                if cmd == ["noctalia", "msg", "notification-dnd-status"]:
                    return 0, "off\n", ""
                if cmd[:3] == ["noctalia", "msg", "notification-dnd-set"]:
                    return 0, "", ""
                if cmd in (["noctalia", "msg", "desktop-widgets-hide"], ["noctalia", "msg", "desktop-widgets-show"]):
                    return 0, "", ""
                if cmd[:2] == ["docker", "ps"]:
                    return 0, "aaa111\tweb\nbbb222\tdb\n", ""
                if cmd[:2] in (["docker", "stop"], ["docker", "start"]):
                    return 0, "", ""
                if cmd[0] == "powerprofilesctl":
                    if cmd[1] == "list":
                        return 0, "* balanced:\n  performance:\n", ""
                    if cmd[1] == "set":
                        return 0, "", ""
                if cmd[:2] == ["sh", "-c"]:
                    p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
                    return p.returncode, p.stdout, p.stderr
                return 0, "", ""

            with mock.patch.object(G, "run_cmd", side_effect=fake_run), \
                 mock.patch.object(G.shutil, "which", return_value="/usr/bin/fake"), \
                 mock.patch.object(G, "invoke_pkexec") as mock_pk:
                plan = {
                    "docker": "containers",
                    "stopAnimations": True,
                    "disableBlur": True,
                    "dnd": True,
                    "hideDesktopWidgets": True,
                    "powerProfile": "performance",
                    "cpuGovernor": "performance",
                    "closeApps": "code, noctalia",
                    "onEnableCmd": f'echo enter >> "{hook_log}"',
                    "service": {"fanProfile": "silent", "keepAwake": True, "rgbMode": "Breathing"},
                }
                res = G.cmd_enter(paths, plan, cpu_root=cpudir)
                self.assertTrue(res["ok"] and res["active"])
                self.assertEqual(res["warnings"], [])
                mock_pk.assert_not_called()

                self.assertIn(["umbriel", "config", "set", "animation.enabled", "false"], calls)
                self.assertIn(["umbriel", "config", "set", "appearance.blur.enabled", "false"], calls)
                self.assertIn(["umbriel", "config", "set", "appearance.shadow.enabled", "false"], calls)
                self.assertIn(["noctalia", "msg", "config-set", "shell.animation.enabled", "false"], calls)
                self.assertIn(["noctalia", "msg", "notification-dnd-set", "on"], calls)
                self.assertIn(["noctalia", "msg", "desktop-widgets-hide"], calls)
                self.assertIn(["docker", "stop", "aaa111", "bbb222"], calls)
                self.assertIn(["powerprofilesctl", "set", "performance"], calls)
                self.assertIn(["umbriel", "msg", "window-close", "w1"], calls)
                # Protected app "noctalia" must never be closed
                self.assertNotIn(["umbriel", "msg", "window-close", "w2"], calls)
                self.assertEqual(read_text(os.path.join(cpudir, "cpu0/cpufreq/scaling_governor")).strip(), "performance")

                # Second enter is idempotent
                res2 = G.cmd_enter(paths, plan, cpu_root=cpudir)
                self.assertTrue(res2.get("alreadyActive"))

                # Leave restores every runtime override cleanly
                calls.clear()
                lres = G.cmd_leave(paths, {"onDisableCmd": f'echo leave >> "{hook_log}"'}, cpu_root=cpudir)
                self.assertTrue(lres["ok"] and not lres["active"])
                self.assertEqual(lres["warnings"], [])
                self.assertEqual(lres["service"], {"fanProfile": "silent", "keepAwake": True, "rgbMode": "Breathing"})
                self.assertIn(["umbriel", "config", "unset", "animation.enabled"], calls)
                self.assertIn(["umbriel", "config", "unset", "appearance.blur.enabled"], calls)
                self.assertIn(["umbriel", "config", "unset", "appearance.shadow.enabled"], calls)
                self.assertIn(["noctalia", "msg", "config-set", "shell.animation.enabled", "true"], calls)
                self.assertIn(["noctalia", "msg", "notification-dnd-set", "off"], calls)
                self.assertIn(["noctalia", "msg", "desktop-widgets-show"], calls)
                self.assertIn(["docker", "start", "aaa111", "bbb222"], calls)
                self.assertIn(["powerprofilesctl", "set", "balanced"], calls)
                self.assertEqual(read_text(os.path.join(cpudir, "cpu0/cpufreq/scaling_governor")).strip(), "schedutil")
                self.assertFalse(os.path.exists(paths["state"]))
                self.assertEqual(read_text(hook_log).splitlines(), ["enter", "leave"])
                mock_pk.assert_not_called()

    def test_root_batching_and_pkexec_cancel(self):
        with tempfile.TemporaryDirectory() as td:
            paths = self.make_paths(td)
            cpudir = os.path.join(td, "cpu")
            make_fake_cpufreq(cpudir, cpus=("cpu0",), initial="schedutil", writable=False)
            order = []

            def fake_run(cmd, timeout=30):
                order.append(cmd[:2])
                if cmd[:2] == ["docker", "ps"]:
                    return 0, "aaa111\tweb\n", ""
                if cmd[:3] == ["systemctl", "is-active", "--quiet"]:
                    unit = cmd[-1]
                    return (0 if unit in ("docker.socket", "docker.service", "ollama.service") else 3), "", ""
                if cmd[:4] == ["systemctl", "--user", "is-active", "--quiet"]:
                    unit = cmd[-1]
                    return (0 if unit == "syncthing.service" else 3), "", ""
                return 0, "", ""

            pk_calls = []

            def fake_pk(_py, subcmd, payload):
                pk_calls.append((subcmd, payload))
                order.append(["pkexec", subcmd])
                return {"dockerUnits": payload.get("dockerUnits", []), "services": payload.get("services", []), "governor": True, "errors": []}, ""

            with mock.patch.object(G, "run_cmd", side_effect=fake_run), \
                 mock.patch.object(G.shutil, "which", return_value="/usr/bin/fake"), \
                 mock.patch.object(G, "invoke_pkexec", side_effect=fake_pk):
                plan = {
                    "docker": "service",
                    "cpuGovernor": "performance",
                    "stopServices": "syncthing.service, ollama.service",
                }
                res = G.cmd_enter(paths, plan, cpu_root=cpudir)
                self.assertEqual(len(pk_calls), 1)
                self.assertEqual(pk_calls[0][0], "root-enter")
                self.assertEqual(pk_calls[0][1]["dockerUnits"], ["docker.socket", "docker.service"])
                self.assertEqual(pk_calls[0][1]["services"], ["ollama.service"])
                self.assertEqual(pk_calls[0][1]["governor"], "performance")
                self.assertEqual(res["state"]["services"]["user"], ["syncthing.service"])
                self.assertEqual(res["state"]["services"]["system"], ["ollama.service"])
                self.assertEqual(res["state"]["docker"]["containers"], [{"id": "aaa111", "name": "web"}])

                pk_calls.clear()
                order.clear()
                lres = G.cmd_leave(paths, {}, cpu_root=cpudir)
                self.assertEqual(len(pk_calls), 1)
                self.assertEqual(pk_calls[0][0], "root-leave")
                self.assertEqual(pk_calls[0][1]["dockerUnits"], ["docker.socket", "docker.service"])
                self.assertEqual(pk_calls[0][1]["services"], ["ollama.service"])
                self.assertEqual(pk_calls[0][1]["governors"], {"cpu0": "schedutil"})
                self.assertFalse(lres["active"])
                # containers that ran before start only once the daemon is back
                self.assertLess(order.index(["pkexec", "root-leave"]), order.index(["docker", "start"]))

            # pkexec cancelled -> warning, un-applied root actions not saved, leave needs no pkexec
            with mock.patch.object(G, "run_cmd", side_effect=fake_run), \
                 mock.patch.object(G.shutil, "which", return_value="/usr/bin/fake"), \
                 mock.patch.object(G, "invoke_pkexec", return_value=(None, "pkexec authorization was cancelled")) as mock_pk:
                res = G.cmd_enter(paths, {"docker": "service", "cpuGovernor": "performance", "stopServices": "syncthing.service"}, cpu_root=cpudir)
                self.assertTrue(res["active"])
                self.assertTrue(any("cancelled" in w for w in res["warnings"]))
                self.assertEqual(res["state"]["docker"], {})
                self.assertEqual(res["state"]["cpuGovernor"], {})
                self.assertEqual(res["state"]["services"]["user"], ["syncthing.service"])

                mock_pk.reset_mock()
                lres = G.cmd_leave(paths, {}, cpu_root=cpudir)
                mock_pk.assert_not_called()
                self.assertFalse(lres["active"])

    def test_root_validation_rejects_bad_inputs(self):
        with tempfile.TemporaryDirectory() as td:
            cpudir = os.path.join(td, "cpu")
            make_fake_cpufreq(cpudir, cpus=("cpu0",), initial="schedutil", writable=True)
            calls = []
            with mock.patch.object(G, "run_cmd", side_effect=lambda c, timeout=30: (calls.append(c) or (0, "", ""))):
                r = G.do_root_enter({
                    "dockerUnits": ["sshd.service", "docker.service"],
                    "services": ["--evil", "good.service", "bad;cmd"],
                    "governor": "nonexistent",
                }, cpu_root=cpudir)
                self.assertEqual(r["dockerUnits"], ["docker.service"])
                self.assertEqual(r["services"], ["good.service"])
                self.assertFalse(r["governor"])
                self.assertIn(["systemctl", "stop", "--", "docker.service"], calls)
                self.assertIn(["systemctl", "stop", "--", "good.service"], calls)
                self.assertEqual(len(calls), 2)


if __name__ == "__main__":
    unittest.main(verbosity=2)
