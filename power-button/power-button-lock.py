#!/usr/bin/python3
"""Lock and blank the screen on a short press of the power (Touch ID) button.

Does not suspend or power off. Runs as a systemd user service under GNOME and
only listens to input devices named "Power Button" (needs the udev uaccess rule
installed by `setup.sh nosuspend`)."""
import glob, os, select, struct, subprocess, sys, time

EV = struct.Struct("llHHi")          # timeval, type, code, value
EV_KEY, KEY_POWER = 1, 116
MUTTER = ["org.gnome.Mutter.DisplayConfig", "/org/gnome/Mutter/DisplayConfig",
          "org.gnome.Mutter.DisplayConfig", "PowerSaveMode"]

def screen_is_on():
    try:
        out = subprocess.run(["busctl", "--user", "get-property", *MUTTER],
                             capture_output=True, text=True, timeout=5).stdout
        return out.strip() == "i 0"
    except Exception:
        return True

def lock_and_blank():
    if not screen_is_on():
        return                        # screen already off: let the key wake it
    subprocess.run(["dbus-send", "--session", "--dest=org.gnome.ScreenSaver", "--type=method_call",
                    "/org/gnome/ScreenSaver", "org.gnome.ScreenSaver.Lock"], timeout=5)
    time.sleep(1.5)
    subprocess.run(["busctl", "--user", "set-property", *MUTTER, "i", "1"], timeout=5)

fds = []
for n in glob.glob("/sys/class/input/event*/device/name"):
    if open(n).read().strip() != "Power Button":
        continue
    dev = "/dev/input/" + n.split("/")[4]
    try:
        fds.append(os.open(dev, os.O_RDONLY))
    except OSError as e:
        print("cannot open:", dev, e, flush=True)
if not fds:
    sys.exit("No access to a Power Button device (udev rule missing?).")
print("listening on", len(fds), "device(s)", flush=True)
last = 0.0
while True:
    for fd in select.select(fds, [], [])[0]:
        data = os.read(fd, EV.size * 16)
        for off in range(0, len(data) - EV.size + 1, EV.size):
            _, _, typ, code, val = EV.unpack_from(data, off)
            if typ == EV_KEY and code == KEY_POWER and val == 1 and time.time() - last > 3:
                last = time.time()
                try:
                    lock_and_blank()
                except Exception as e:
                    print("error:", e, flush=True)
