#!/usr/bin/env python3
"""Parser checks for scripts/sys-gcc (ddcutil + openrgb output, gpu-set/rgb-set args). Run: python3 -I scripts/test_gcc.py"""
import importlib.machinery, importlib.util, os, sys

sys.dont_write_bytecode = True
_ldr = importlib.machinery.SourceFileLoader("gcc", os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "vorsshell", "scripts", "sys-gcc")))
G = importlib.util.module_from_spec(importlib.util.spec_from_loader("gcc", _ldr))
_ldr.exec_module(G)

DETECT = """Display 1
   I2C bus:  /dev/i2c-4
   DRM connector:           card1-DP-1
   Monitor:                 GBT:M27Q:24020B002214

Invalid display
   I2C bus:  /dev/i2c-6
   Monitor:                 XXX:Bad:1
"""
CAPS = """Model: M27Q
VCP Features:
   Feature: 02 (New control value)
   Feature: 10 (Brightness)
   Feature: 14 (Select color preset)
      Values:
         05: 6500 K
         0b: User 1
   Feature: 60 (Input Source)
      Values:
         0f: DisplayPort-1
         11: HDMI-1
   Feature: 62 (Audio speaker volume)
"""
GETVCP = "VCP 10 C 70 100\nVCP 14 SNC x05\nVCP 60 SNC x0f\nVCP 62 ERR\n"

d = G.parse_detect(DETECT)
assert d == [{"display": "1", "model": "GBT M27Q", "id": "GBT:M27Q:24020B002214"}], d
c = G.parse_caps(CAPS)
assert c["60"]["values"] == {"0f": "DisplayPort-1", "11": "HDMI-1"} and c["10"]["values"] == {} and "62" in c, c
v = G.parse_getvcp(GETVCP)
assert v == {"10": {"cur": 70, "max": 100}, "14": {"cur": 5}, "60": {"cur": 15}}, v
assert G.parse_kv(["power=200", "core=-50", "fan=-1"]) == {"power": 200, "core": -50, "fan": -1}
for bad in (["fan=5;rm"], ["volt=1"], ["power="]):
    try:
        G.parse_kv(bad)
        raise AssertionError(bad)
    except ValueError:
        pass
RGB = """0: Gigabyte GeForce RTX 3070 Gaming OC LHR V3
  Type:           GPU
  Description:    Gigabyte RGB Fusion GPU
  Location:       I2C: /dev/i2c-3, address 0x62
  Modes: Direct Breathing Flashing 'Dual Flashing' ['Color Cycle'] 'Spectrum Cycle'
  Zones: 'GPU Zone'
  LEDs: 'GPU LED'

1: ENE DRAM
  Type:           DRAM
  Modes: [Direct] Off Static
"""
r = G.parse_rgb_list(RGB)
assert [x["type"] for x in r] == ["GPU", "DRAM"] and r[0]["index"] == 0, r
assert r[0]["modes"] == ["Direct", "Breathing", "Flashing", "Dual Flashing", "Color Cycle", "Spectrum Cycle"] and r[0]["mode"] == "Color Cycle", r[0]
assert G.rgb_args(r[:1], "dual flashing", "ff0000", 80, 50) == ["openrgb", "-d", "0", "-m", "Dual Flashing", "-c", "ff0000", "-b", "80", "-s", "50"]
assert G.rgb_args(r, "Off", "ff0000", 80, 50)[1:] == ["-d", "0", "-m", "Direct", "-c", "000000", "-b", "80", "-s", "50",
                                                      "-d", "1", "-m", "Off", "-c", "ff0000", "-b", "80", "-s", "50"]
try:
    G.rgb_args(r[:1], "--server", "ff0000", 1, 1)
    raise AssertionError("unknown mode accepted")
except ValueError:
    pass
print("ok")
