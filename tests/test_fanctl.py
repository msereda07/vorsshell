#!/usr/bin/env python3
"""Tests for scripts/sys-fanctl against a fake it87 + k10temp hwmon tree. Run: python3 -I scripts/test_fanctl.py"""
import errno, importlib.machinery, importlib.util, json, os, shutil, signal, subprocess, sys, tempfile, time, unittest

sys.dont_write_bytecode = True                                          # importing sys-fanctl must not drop a .pyc in scripts/

HERE = os.path.dirname(os.path.abspath(__file__))
HELPER = os.path.normpath(os.path.join(HERE, "..", "vorsshell", "scripts", "sys-fanctl"))
_ldr = importlib.machinery.SourceFileLoader("fanctl", HELPER)
_spec = importlib.util.spec_from_loader("fanctl", _ldr)
F = importlib.util.module_from_spec(_spec)
_ldr.exec_module(F)


def put(p, v):
    with open(p, "w") as f:
        f.write(str(v))


def get(p):
    with open(p) as f:
        return int(f.read().strip())


def make_tree(root, pwms=3):
    """hwmon0 = k10temp (Tctl), hwmon1 = it8655 with pwm1..N in chip auto, fan1..N spinning, temp1..3."""
    k = os.path.join(root, "hwmon0")
    os.makedirs(k)
    put(k + "/name", "k10temp\n")
    put(k + "/temp1_input", 45000)
    put(k + "/temp1_label", "Tctl")
    h = os.path.join(root, "hwmon1")
    os.makedirs(h)
    put(h + "/name", "it8655\n")
    for n in range(1, pwms + 1):
        put("%s/pwm%d" % (h, n), 100 + n)
        put("%s/pwm%d_enable" % (h, n), 2)
        put("%s/fan%d_input" % (h, n), 1000 + n)
    for n, c in ((1, 38000), (2, 41000), (3, -128000)):   # temp3 = unconnected sensor
        put("%s/temp%d_input" % (h, n), c)
    return k, h


class Clock:
    def __init__(self):
        self.t = 1000.0

    def __call__(self):
        return self.t


class Base(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp(prefix="fantest-", dir=os.environ.get("FANTEST_DIR"))
        self.k, self.h = make_tree(os.path.join(self.root, "sys"))
        self.state = os.path.join(self.root, "state.json")
        self.clock = Clock()
        self.ev = []
        self.ctl = F.Ctl(os.path.join(self.root, "sys"), self.state, out=self.ev.append, now=self.clock)
        self.ctl.nvsmi = None

    def tearDown(self):
        shutil.rmtree(self.root, ignore_errors=True)

    def p(self, name):
        return os.path.join(self.h, name)

    def run_ticks(self, n, dt=1.0, sim=None):
        for _ in range(n):
            self.clock.t += dt
            if sim:
                sim()
            self.ctl.last_hb = self.clock.t
            self.ctl.tick()

    def config(self, chans, crit=None):
        self.ctl.command(json.dumps({"cmd": "config", "chans": chans, "crit": crit or {}}))

    def events(self, kind):
        return [e for e in self.ev if e.get("t") == "event" and e.get("kind") == kind]


class Pure(unittest.TestCase):
    def test_interp(self):
        pts = [[40, 30], [80, 100]]
        self.assertEqual(F.interp(pts, 20), 30)
        self.assertEqual(F.interp(pts, 90), 100)
        self.assertAlmostEqual(F.interp(pts, 60), 65)
        self.assertAlmostEqual(F.interp([[80, 100], [40, 30]], 60), 65)   # unsorted input
        self.assertEqual(F.interp([], 50), 100)                            # no curve -> full speed

    def test_hysteresis(self):
        pts = [[40, 30], [80, 100]]
        v = F.curve_pct(pts, 60, None)
        self.assertAlmostEqual(v, 65)
        self.assertAlmostEqual(F.curve_pct(pts, 59, v), 65)                # 1 °C drop: held
        self.assertAlmostEqual(F.curve_pct(pts, 57, v), F.interp(pts, 59))  # 3 °C drop: follows, 2 °C behind
        self.assertAlmostEqual(F.curve_pct(pts, 70, v), F.interp(pts, 70))  # rising: immediate

    def test_ramp_and_floor(self):
        self.assertEqual(F.ramp(30, 100), 30 + F.UP_STEP)
        self.assertEqual(F.ramp(100, 30), 100 - F.DOWN_STEP)
        self.assertEqual(F.ramp(50, 52), 52)
        self.assertEqual(F.ramp(None, 40), 40)
        self.assertEqual(F.to_pwm(10, 77, False), 77)
        self.assertEqual(F.to_pwm(0, 77, False), 77)
        self.assertEqual(F.to_pwm(0, 77, True), 0)
        self.assertEqual(F.to_pwm(100, 77, False), 255)


class Control(Base):
    def test_discovery_and_status(self):
        self.run_ticks(1)
        st = self.ev[-1]
        self.assertEqual([c["id"] for c in st["chans"]], ["it8655:1", "it8655:2", "it8655:3"])
        self.assertEqual(st["chans"][0]["rpm"], 1001)
        self.assertEqual(st["chans"][0]["state"], "auto")
        ids = {t["id"]: t["c"] for t in st["temps"]}
        self.assertEqual(ids["cpu"], 45.0)
        self.assertIsNone(ids["it8655:temp3"])                              # invalid reading hidden
        self.assertEqual(st["perm"], "ok")

    def test_manual_ramp_then_restore(self):
        self.config({"it8655:1": {"mode": "manual", "pct": 80, "minPwm": 50}})
        self.run_ticks(1)
        self.assertEqual(get(self.p("pwm1_enable")), 1)
        with open(self.state) as f:
            self.assertEqual(json.load(f)["chans"][self.p("pwm1")], [2, 101])
        first = get(self.p("pwm1"))
        self.assertLess(first, 204)                                         # ramped, not jumped
        self.run_ticks(10)
        self.assertEqual(get(self.p("pwm1")), 204)
        self.assertEqual(get(self.p("pwm2_enable")), 2)                     # untouched channel
        self.config({"it8655:1": {"mode": "auto"}})
        self.run_ticks(1)
        self.assertEqual(get(self.p("pwm1_enable")), 2)                     # auto: pwm is the chip's again (EBUSY to write)
        self.assertFalse(os.path.exists(self.state))

    def test_restore_manual_original(self):
        put(self.p("pwm2_enable"), 1)
        put(self.p("pwm2"), 140)
        self.config({"it8655:2": {"mode": "manual", "pct": 100}})
        self.run_ticks(12)
        self.assertEqual(get(self.p("pwm2")), 255)
        self.ctl.command('{"cmd":"restore"}')
        self.assertEqual((get(self.p("pwm2_enable")), get(self.p("pwm2"))), (1, 140))

    def test_curve_follows_temperature(self):
        self.config({"it8655:1": {"mode": "curve", "curve": [[40, 30], [80, 100]], "src": ["cpu"], "minPwm": 0}})
        self.run_ticks(15)
        self.assertEqual(get(self.p("pwm1")), F.to_pwm(F.interp([[40, 30], [80, 100]], 45), 0, False))
        put(self.k + "/temp1_input", 70000)
        self.run_ticks(15)
        self.assertEqual(get(self.p("pwm1")), F.to_pwm(F.interp([[40, 30], [80, 100]], 70), 0, False))
        self.assertEqual(self.ev[-1]["chans"][0]["temp"], 70.0)

    def test_curve_max_of_sources(self):
        self.config({"it8655:1": {"mode": "curve", "curve": [[30, 0], [50, 100]], "src": ["cpu", "it8655:temp2"], "minPwm": 0}})
        self.run_ticks(20)
        self.assertEqual(self.ev[-1]["chans"][0]["temp"], 45.0)             # max(cpu 45, temp2 41)

    def test_floor_and_stoppable(self):
        self.config({"it8655:1": {"mode": "manual", "pct": 0, "minPwm": 60}})
        self.run_ticks(40)
        self.assertEqual(get(self.p("pwm1")), 60)
        self.config({"it8655:1": {"mode": "manual", "pct": 0, "minPwm": 60, "stoppable": True}})
        self.run_ticks(40)
        self.assertEqual(get(self.p("pwm1")), 0)

    def test_failsafe_critical_temp(self):
        self.config({"it8655:1": {"mode": "manual", "pct": 40}}, {"cpu": 85})
        self.run_ticks(5)
        put(self.k + "/temp1_input", 90000)
        self.run_ticks(1)
        self.assertEqual(get(self.p("pwm1")), 255)
        self.assertEqual(self.ev[-1]["chans"][0]["state"], "failsafe")
        self.run_ticks(5)
        self.assertEqual(len(self.events("failsafe")), 1)                   # notified once
        put(self.k + "/temp1_input", 82000)                                 # below limit but within 5 °C: still held
        self.run_ticks(40)
        self.assertIsNotNone(self.ctl.fs)
        put(self.k + "/temp1_input", 60000)
        self.run_ticks(31)
        self.assertIsNone(self.ctl.fs)
        self.run_ticks(40)
        self.assertEqual(get(self.p("pwm1")), F.to_pwm(40, F.DEFAULT_FLOOR, False))

    def test_failsafe_temp_unreadable(self):
        self.config({"it8655:1": {"mode": "curve", "curve": [[40, 30], [80, 100]], "src": ["cpu"]}})
        self.run_ticks(3)
        os.unlink(self.k + "/temp1_input")
        self.run_ticks(5)
        self.assertIsNone(self.ctl.fs)                                      # within 5 s: last value used
        self.run_ticks(2)
        self.assertEqual(self.ctl.fs["kind"], "temp")
        self.assertEqual(get(self.p("pwm1")), 255)

    def test_gpu_source(self):
        self.ctl.nvsmi = "/bin/false"
        self.config({"it8655:1": {"mode": "manual", "pct": 50, "src": ["gpu"]}})
        self.run_ticks(12)
        self.assertIsNone(self.ctl.fs)                                      # GPU unreadable, but no curve needs it
        self.ctl.gpu_val, self.ctl.gpu_ts = 70.0, self.clock.t
        self.config({"it8655:1": {"mode": "curve", "curve": [[40, 0], [80, 100]], "src": ["cpu", "gpu"], "minPwm": 0}})
        self.run_ticks(1)
        self.assertEqual(self.ev[-1]["chans"][0]["temp"], 70.0)             # hottest of cpu 45 / gpu 70
        self.ctl.gpu_val, self.ctl.gpu_ts = 91.0, self.clock.t
        self.run_ticks(1)
        self.assertEqual(self.ctl.fs["kind"], "crit")                       # GPU limit 90
        self.ctl.gpu_val = 50.0                                             # cool, but no fresh reading from now on
        self.run_ticks(int(F.GPU_EVERY + F.TEMP_FAIL_S + F.FS_CLEAR_S) + 5)
        self.assertIsNotNone(self.ctl.fs)                                   # a curve needs the GPU: stale keeps failsafe
        self.assertEqual(get(self.p("pwm1")), 255)

    def test_stall_detection(self):
        self.config({"it8655:1": {"mode": "manual", "pct": 50}})
        self.run_ticks(3)
        put(self.p("fan1_input"), 0)
        self.run_ticks(4)
        self.assertIsNone(self.ctl.fs)
        self.run_ticks(2)
        self.assertEqual(self.ctl.fs["kind"], "stall")
        self.assertEqual(get(self.p("pwm1")), 255)
        put(self.p("fan1_input"), 1500)
        self.run_ticks(40)
        self.assertIsNotNone(self.ctl.fs)                                   # stall latches until re-config
        self.config({"it8655:1": {"mode": "manual", "pct": 50}})
        self.run_ticks(1)
        self.assertIsNone(self.ctl.fs)

    def test_no_stall_for_dead_header(self):
        put(self.p("fan3_input"), 0)                                        # never spun: no fan connected
        self.config({"it8655:3": {"mode": "manual", "pct": 50}})
        self.run_ticks(20)
        self.assertIsNone(self.ctl.fs)

    def test_fan_mapping(self):
        self.config({"it8655:1": {"mode": "auto", "fan": "3"}, "it8655:2": {"mode": "auto", "fan": ""}})
        self.run_ticks(1)
        st = {c["id"]: c for c in self.ev[-1]["chans"]}
        self.assertEqual((st["it8655:1"]["fan"], st["it8655:1"]["rpm"]), ("3", 1003))
        self.assertEqual((st["it8655:2"]["fan"], st["it8655:2"]["rpm"]), (None, None))
        self.assertEqual(st["it8655:3"]["fan"], "3")                         # uncalibrated guess

    def test_einval_on_one_channel(self):
        real = F.wr

        def wr(p, v):
            if p.endswith("pwm2_enable") and int(v) == 1:
                raise OSError(errno.EINVAL, "Invalid argument")
            return real(p, v)

        F.wr = wr
        try:
            self.config({"it8655:1": {"mode": "manual", "pct": 60}, "it8655:2": {"mode": "manual", "pct": 60}})
            self.run_ticks(3)
        finally:
            F.wr = real
        st = {c["id"]: c for c in self.ev[-1]["chans"]}
        self.assertEqual(st["it8655:2"]["state"], "error")
        self.assertIn("EINVAL", st["it8655:2"]["err"])
        self.assertEqual(get(self.p("pwm2_enable")), 2)
        self.assertEqual(get(self.p("pwm1_enable")), 1)
        with open(self.state) as f:
            self.assertEqual(list(json.load(f)["chans"]), [self.p("pwm1")])

    def test_restore_falls_back_when_original_rejected(self):
        self.config({"it8655:1": {"mode": "manual", "pct": 60}})
        self.run_ticks(1)
        put(self.p("pwm1_enable"), 1)
        real = F.wr

        def wr(p, v):
            if p.endswith("pwm1_enable") and int(v) == 2:
                raise OSError(errno.EINVAL, "Invalid argument")              # it87: inconsistent trip points
            return real(p, v)

        F.wr = wr
        try:
            self.ctl.release_all()
        finally:
            F.wr = real
        self.assertEqual(get(self.p("pwm1_enable")), 0)                     # full speed, never stuck low

    def test_retake_after_chip_reset(self):
        self.config({"it8655:1": {"mode": "manual", "pct": 70}})
        self.run_ticks(10)
        put(self.p("pwm1_enable"), 2)                                       # resume: BIOS put the chip back in auto
        put(self.p("pwm1"), 90)
        self.run_ticks(1)
        self.assertEqual(get(self.p("pwm1_enable")), 1)
        self.assertEqual(get(self.p("pwm1")), F.to_pwm(70, F.DEFAULT_FLOOR, False))

    def test_heartbeat_and_parent(self):
        self.clock.t += F.HEARTBEAT_S + 1
        self.assertEqual(self.ctl.should_stop(), "heartbeat lost")
        self.ctl.command('{"cmd":"hb"}')
        self.assertIsNone(self.ctl.should_stop())
        self.ctl.ppid = -1
        self.assertEqual(self.ctl.should_stop(), "parent died")

    def test_permission_reasons(self):
        if os.geteuid() == 0:
            self.skipTest("root can always write")
        for n in (1, 2, 3):
            os.chmod(self.p("pwm%d" % n), 0o444)
        self.config({"it8655:1": {"mode": "manual", "pct": 60}})
        self.run_ticks(1)
        st = self.ev[-1]
        self.assertEqual(st["perm"], "denied")
        self.assertIn("fanctl", st["reason"])
        self.assertEqual(get(self.p("pwm1_enable")), 2)

    def test_driver_missing(self):
        shutil.rmtree(self.h)
        self.ctl.discover()
        self.run_ticks(1)
        self.assertEqual(self.ev[-1]["perm"], "none")
        self.assertIn("nixos-rebuild", self.ev[-1]["reason"])


class Calibration(Base):
    def sim_factory(self, wiring, stop=40, start=56):
        """Fan model: pwm N drives fan wiring[N]; a spinning fan stops below `stop`, a stopped one needs `start`."""
        spinning = {f: True for f in wiring.values()}

        def sim():
            for n, f in wiring.items():
                pw = get(self.p("pwm%d" % n))
                if spinning[f] and pw < stop:
                    spinning[f] = False
                elif not spinning[f] and pw >= start:
                    spinning[f] = True
                put(self.p("fan%d_input" % f), 300 + pw * 6 if spinning[f] else 0)
        return sim

    def test_identify_and_measure(self):
        F.CAL_SETTLE = 1.0
        sim = self.sim_factory({1: 2, 2: 1, 3: 3})                          # pwm1 is wired to fan2
        self.ctl.command('{"cmd":"calibrate","id":"it8655:1"}')
        res = None
        for _ in range(120):
            self.run_ticks(1, sim=sim)
            res = next((e for e in self.ev if e.get("t") == "cal" and e.get("done")), None)
            if res:
                break
        self.assertIsNotNone(res, "calibration did not finish")
        self.assertEqual(res["fan"], "2")
        self.assertEqual(res["maxRpm"], 300 + 255 * 6)
        self.assertEqual(res["stopPwm"], 37)
        self.assertEqual(res["startPwm"], 61)
        self.assertTrue(res["stoppable"])
        self.assertEqual(get(self.p("pwm1_enable")), 2)                     # restored afterwards

    def test_no_fan_on_header(self):
        F.CAL_SETTLE = 1.0
        self.ctl.command('{"cmd":"calibrate","id":"it8655:3"}')             # no sim: rpm never changes
        self.run_ticks(20)
        res = [e for e in self.ev if e.get("t") == "cal" and e.get("done")][0]
        self.assertIsNone(res["fan"])
        self.assertIn("No fan speed changed", res["error"])
        self.assertEqual(get(self.p("pwm3_enable")), 2)

    def test_abort_on_failsafe(self):
        F.CAL_SETTLE = 1.0
        sim = self.sim_factory({1: 1, 2: 2, 3: 3})
        self.config({"it8655:1": {"mode": "auto"}}, {"cpu": 85})
        self.ctl.command('{"cmd":"calibrate","id":"it8655:1"}')
        self.run_ticks(8, sim=sim)
        put(self.k + "/temp1_input", 95000)
        self.run_ticks(1, sim=sim)
        cal = [e for e in self.ev if e.get("t") == "cal" and "error" in e]
        self.assertTrue(cal and cal[-1]["error"].startswith("aborted"))
        self.assertFalse(any(e.get("done") for e in self.ev if e.get("t") == "cal"))
        self.assertIsNone(self.ctl.chans["it8655:1"].cal)
        self.assertEqual(get(self.p("pwm1_enable")), 2)                     # channel was in auto: chip has it

    def test_one_at_a_time(self):
        self.ctl.command('{"cmd":"calibrate","id":"it8655:1"}')
        self.ctl.command('{"cmd":"calibrate","id":"it8655:2"}')
        self.assertEqual(self.ev[-1]["error"], "another calibration is running")
        self.assertIsNone(self.ctl.chans["it8655:2"].cal)

    def test_cancel(self):
        F.CAL_SETTLE = 1.0
        self.ctl.command('{"cmd":"calibrate","id":"it8655:1"}')
        self.run_ticks(3)
        self.assertEqual(get(self.p("pwm1_enable")), 1)
        self.ctl.command('{"cmd":"cancel"}')
        self.assertEqual(get(self.p("pwm1_enable")), 2)
        self.assertIsNone(self.ctl.chans["it8655:1"].cal)


class Process(unittest.TestCase):
    """The real helper as a subprocess: every exit path must restore the originals."""

    def setUp(self):
        self.root = tempfile.mkdtemp(prefix="fanproc-", dir=os.environ.get("FANTEST_DIR"))
        self.sys = os.path.join(self.root, "sys")
        self.k, self.h = make_tree(self.sys)
        self.state = os.path.join(self.root, "state.json")
        self.procs = []

    def tearDown(self):
        for p in self.procs:
            if p.poll() is None:
                p.kill()
            p.wait()
            for f in (p.stdin, p.stdout, p.stderr):
                if f:
                    f.close()
        shutil.rmtree(self.root, ignore_errors=True)

    def p(self, name):
        return os.path.join(self.h, name)

    def argv(self):
        return [sys.executable, "-I", HELPER, "--hwmon", self.sys, "--state", self.state]

    def start(self):
        pr = subprocess.Popen(self.argv(), stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.procs.append(pr)
        pr.stdin.write(b'{"cmd":"config","chans":{"it8655:1":{"mode":"manual","pct":90}}}\n')
        pr.stdin.flush()
        self.wait_for(lambda: get(self.p("pwm1_enable")) == 1)
        return pr

    def wait_for(self, cond, timeout=8.0):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            if cond():
                return
            time.sleep(0.1)
        self.fail("condition not met in %.0f s" % timeout)

    def restored(self):
        return get(self.p("pwm1_enable")) == 2 and not os.path.exists(self.state)

    def test_sigterm(self):
        pr = self.start()
        pr.send_signal(signal.SIGTERM)
        pr.wait(5)
        self.assertTrue(self.restored())

    def test_sighup_and_sigint(self):
        for sig in (signal.SIGHUP, signal.SIGINT):
            pr = self.start()
            pr.send_signal(sig)
            pr.wait(5)
            self.assertTrue(self.restored(), sig)

    def test_stdin_eof(self):
        pr = self.start()
        pr.stdin.close()
        pr.wait(5)
        self.assertTrue(self.restored())

    def test_quit(self):
        pr = self.start()
        pr.stdin.write(b'{"cmd":"quit"}\n')
        pr.stdin.flush()
        pr.wait(5)
        self.assertTrue(self.restored())
        self.assertIn(b'"kind":"restored"', pr.stdout.read())

    def test_stdout_reader_stalled(self):
        pr = self.start()                                                   # we never read stdout
        import fcntl
        fcntl.fcntl(pr.stdout.fileno(), 1031, 4096)                         # F_SETPIPE_SZ: fills in a few ticks
        time.sleep(9)
        self.assertIsNone(pr.poll())
        pr.stdin.write(b'{"cmd":"quit"}\n')
        pr.stdin.flush()
        pr.wait(5)
        self.assertTrue(self.restored())

    def test_parent_sigkill(self):
        r, w = os.pipe()
        code = ("import subprocess,sys,time;p=subprocess.Popen(sys.argv[1:],stdin=%d,stdout=subprocess.DEVNULL,pass_fds=(%d,));"
                "print(p.pid,flush=True);time.sleep(600)") % (r, r)
        par = subprocess.Popen([sys.executable, "-I", "-c", code] + self.argv(), stdout=subprocess.PIPE, pass_fds=(r,))
        self.procs.append(par)
        os.close(r)
        pid = int(par.stdout.readline())
        os.write(w, b'{"cmd":"config","chans":{"it8655:1":{"mode":"manual","pct":90}}}\n')
        self.wait_for(lambda: get(self.p("pwm1_enable")) == 1)
        par.kill()                                                          # SIGKILL the parent; stdin stays open (we hold w)
        self.wait_for(self.restored, 6)
        os.close(w)
        self.wait_for(lambda: not os.path.exists("/proc/%d" % pid) or open("/proc/%d/stat" % pid).read().split()[2] == "Z", 5)

    def test_heartbeat_loss(self):
        pr = self.start()                                                   # keep stdin open, send nothing more
        self.wait_for(self.restored, F.HEARTBEAT_S + 5)
        pr.wait(5)

    def test_shim_sigkill(self):
        pr = self.start()
        pr.kill()                                                           # the shell SIGKILLs its direct child
        pr.wait()
        self.wait_for(self.restored, 5)

    def test_stale_state_recovery(self):
        pr = self.start()
        with open(self.state) as f:
            worker = json.load(f)["pid"]
        os.kill(worker, signal.SIGKILL)                                     # worker crash: no chance to restore
        pr.wait(5)
        self.assertEqual(get(self.p("pwm1_enable")), 1)
        self.assertTrue(os.path.exists(self.state))
        nxt = subprocess.run(self.argv(), input=b'{"cmd":"quit"}\n', capture_output=True, timeout=10)
        self.assertTrue(self.restored())
        self.assertIn(b'"kind":"recovered"', nxt.stdout)


if __name__ == "__main__":
    unittest.main(verbosity=2)
