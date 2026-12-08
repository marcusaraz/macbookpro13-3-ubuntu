# Ubuntu on the MacBook Pro 13,3 (2016, 15", Touch Bar)

Notes and a post-install script for running a current Ubuntu on a `MacBookPro13,3`
(Core i7, Radeon Pro + Intel HD 530, T1 chip, Touch Bar).

Everything here was worked out on **one machine** in December 2026:
Ubuntu 26.10, kernel 7.3.0, GNOME 51 on Wayland, dual boot with macOS Monterey.
Treat it as a field report, not a supported installer. Read the script before you run it.

## What works

| Component | State | How |
|---|---|---|
| Display | Works on the Intel iGPU | Firmware `gpu-power-prefs` set to Intel, `amdgpu` kept from loading |
| Wi-Fi (BCM43602) 2.4 and 5 GHz | Works | NVRAM file with the card's real MAC, `feature_disable=0x82000`, `intel_iommu=off` |
| Audio (speakers, mic) | Works | [davidjo/snd_hda_macbookpro](https://github.com/davidjo/snd_hda_macbookpro) via DKMS |
| Touch Bar (function keys) and camera | Works | [AJ-dev-i60/t1-touchbar](https://github.com/AJ-dev-i60/t1-touchbar) via DKMS |
| Keyboard, trackpad, keyboard backlight | Works | Out of the box |
| Suspend (S3) and resume | Resumes, with caveats | NVMe `d3cold_allowed=0` (see below) |
| Touch Bar after resume | **Broken** | Stays dark until reboot |
| Thunderbolt / USB-C after resume | **Broken** | Controllers fail to come back; USB devices on those ports may stop working until reboot |
| Touch ID | Not set up | See "Touch ID" |
| Radeon dGPU | Unused | The `amdgpu` driver froze the machine within a minute or two |
| Fan speed | Not visible | Temperatures are (e.g. with the Vitals GNOME extension) |

## Before you install: do not lose EFI/APPLE

The T1 chip (Touch Bar, camera, Touch ID) boots its firmware from `EFI/APPLE` on the EFI
system partition. If the Ubuntu installer formats that partition ("Erase disk and install"),
the T1 comes up in recovery mode and the Touch Bar and camera are gone:
`lsusb | grep 05ac` then shows `1281 ... Recovery Mode` instead of `8600 iBridge`.
On this machine, reinstalling macOS (Internet Recovery, Cmd+Option+R) brought the firmware back.

So:

- Keep a small macOS partition. It is also the only way to get firmware updates.
- In the installer choose **manual partitioning**, mount the existing EFI partition at
  `/boot/efi` and leave **Format unchecked**.
- Back up your own copy while it is intact. From macOS:

  ```bash
  sudo diskutil mount disk0s1
  cp -R /Volumes/EFI/EFI/APPLE ~/Desktop/EFI-APPLE-backup/
  ```

  or from Linux: `sudo cp -r /boot/efi/EFI/APPLE ~/EFI-APPLE-backup/`.
  The files are Apple firmware tied to your machine, so this repository does not ship them.
  `setup.sh efi` copies `EFI-APPLE-backup/APPLE` back if it sits next to the script;
  that restore path has **not** been tested.

While you are in macOS, also note the Wi-Fi MAC address:

```bash
networksetup -getmacaddress Wi-Fi
```

## Installing Ubuntu

1. Boot the USB stick holding **Option**, pick **EFI Boot**.
2. Start the installer with **safe graphics** (`nomodeset`). On this machine the GRUB menu of
   the stick was invisible (black screen): wait ~15 seconds, press **Down**, then **Enter**.
   Check with `cat /proc/cmdline` that `nomodeset` is there. Without it the Radeon driver
   freezes the session after a minute or two.
3. Manual partitioning as described above. Do not touch the APFS partition.
4. On the first boot of the installed system the same freeze applies. Press **Esc** for the
   GRUB menu, then **Advanced options → recovery mode → resume**, or press **e** and add
   `nomodeset` to the `linux` line.

## Applying the fixes

Copy this repository to the machine on a USB stick (there is no Wi-Fi yet).

### Wi-Fi NVRAM file

The BCM43602 needs a calibration file. A commonly shared one for this model is in
[nohzafk/omarchy-macbookpro-t1](https://github.com/nohzafk/omarchy-macbookpro-t1/blob/HEAD/firmware/brcmfmac43602-pcie.txt).
Download it on another computer and save it as `brcmfmac43602-pcie.txt` next to `setup.sh`.
Stage 1 writes your MAC address into it and installs it.

### Stage 1: GPU, IOMMU, Wi-Fi, suspend (offline)

```bash
sudo ./setup.sh 1 aa:bb:cc:dd:ee:ff
```

```bash
sudo reboot
```

Replace the address with your card's real MAC. Stage 1:

- writes `07 00 00 00 01 00 00 00` to the `gpu-power-prefs` EFI variable, so the firmware
  routes the panel to the Intel iGPU on the next boot;
- adds `modprobe.blacklist=amdgpu intel_iommu=off` to the GRUB command line and removes
  `nomodeset` (a backup is kept as `/etc/default/grub.bak-mbp133`);
- installs the NVRAM file and sets `options brcmfmac feature_disable=0x82000`;
- adds a udev rule that sets `d3cold_allowed=0` on NVMe controllers.

### Stage 2: audio and Touch Bar drivers (needs internet)

```bash
sudo ./setup.sh 2
```

```bash
sudo reboot
```

This installs build tools and the kernel source package, then clones and installs the two
community drivers through DKMS. They are downloaded from their own repositories at run time;
if those move or disappear, point the script at a current fork.

After a major kernel update, run stage 2 again if audio stops working.

### Optional: live without suspend

Because resume loses the Touch Bar (below), this machine was set up to avoid suspend:

```bash
sudo ./setup.sh nosuspend
```

```bash
sudo reboot
```

```bash
./setup.sh desktop
```

- `nosuspend`: closing the lid **powers the machine off** (unsaved work is lost), and a udev
  rule lets the logged-in user read the "Power Button" input device.
- `desktop` (GNOME only, no sudo): disables automatic suspend when idle and installs a small
  user service, [`power-button-lock.py`](power-button/power-button-lock.py), so a short press
  of the power / Touch ID button locks the session and turns the display off without suspending.

Why a service: under GNOME, `gsd-media-keys` holds a logind inhibitor for the power key, so
`HandlePowerKey=` in `logind.conf` has no effect, and GNOME's own `power-button-action` only
offers nothing / suspend / hibernate / interactive.

## Findings worth knowing

### Resume from suspend needs `d3cold_allowed=0` on the SSD

With defaults the machine suspended (S3, `deep`) and never came back. Keeping the Apple NVMe
controller out of D3cold fixed it:

```
ACTION=="add", SUBSYSTEM=="pci", ATTR{class}=="0x010802", ATTR{d3cold_allowed}="0"
```

Resume is still slow: open the lid, press a key, and allow up to a minute.

### 5 GHz Wi-Fi needed the IOMMU off

Wi-Fi on 5 GHz networks only became usable with `intel_iommu=off`. The trade-off is no DMA
protection: do not plug in Thunderbolt devices you do not trust.

### Do NOT reload the Touch Bar modules on a running system

`modprobe -r apple_touchbar` / `apple_ibridge` on the running machine caused a **kernel panic**
and reboot here, twice. That rules out the usual "reload the driver in a sleep hook" workaround.

### The Touch Bar does not come back after resume

Things tried on the driver, none of which lit the bar again (all reverted afterwards):

- adding a `.resume` callback next to `.reset_resume` in `apple-touchbar.c`;
- relaxing the resume condition for T1 machines, where the display interface is bound to
  `hid-sensor-hub` and `disp_iface.hdev` is NULL (after this the driver logged
  "Touchbar resumed." but the bar stayed dark);
- forcing USB power control of the iBridge device (`05ac:8600`) to `on`;
- re-sending the display-on feature report;
- running the ACPI `SOCW` calls on suspend/resume despite `skip_acpi_power`.

A reboot always brings it back. If you know what the T1 expects after resume, an issue or
pull request is very welcome.

### Thunderbolt controllers fail on every resume

After resume the Alpine Ridge controllers log `tb_cfg_read: -108` and "HC died".
`pcie_ports=compat` did not help.

### Touch ID

Not attempted here. [standardagents/t1bridge](https://github.com/standardagents/t1bridge)
is a newer project that targets Touch ID, Touch Bar and camera on T1 machines through `fprintd`.
It replaces the Touch Bar driver used here and was not tested on this setup.

### Other notes

- Booting macOS or resetting NVRAM can flip the GPU preference back to the Radeon, and Ubuntu
  freezes again. Boot through recovery mode and re-run stage 1.
- The Touch Bar turns itself off after a few minutes without input and wakes on a key press.
  That is normal.

## Undoing things

| Change | Undo |
|---|---|
| GRUB parameters | restore `/etc/default/grub.bak-mbp133`, `sudo update-grub` |
| Wi-Fi | remove `/lib/firmware/brcm/brcmfmac43602-pcie*.txt` and `/etc/modprobe.d/brcmfmac.conf` |
| NVMe rule | remove `/etc/udev/rules.d/99-apple-nvme-d3cold.rules` |
| Lid power-off | remove `/etc/systemd/logind.conf.d/lid-poweroff.conf` |
| Power button | `systemctl --user disable --now power-button-lock.service`, remove `/etc/udev/rules.d/70-power-button.rules`, `gsettings reset org.gnome.settings-daemon.plugins.power power-button-action` |
| Drivers | `sudo dkms remove apple-ib-drv/0.1 --all`, `sudo dkms remove snd_hda_macbookpro/0.1 --all` |

Reboot afterwards.

## Caveats

- Tested on a single machine. The individual fixes were applied by hand there and all work;
  `setup.sh` bundles them, but the script as a whole has **not** been run end to end on a
  fresh install.
- The script changes an EFI variable, the kernel command line and system configuration.
  You run it at your own risk.

## Credits

- [davidjo/snd_hda_macbookpro](https://github.com/davidjo/snd_hda_macbookpro): audio driver
- [AJ-dev-i60/t1-touchbar](https://github.com/AJ-dev-i60/t1-touchbar): Touch Bar driver
- [nohzafk/omarchy-macbookpro-t1](https://github.com/nohzafk/omarchy-macbookpro-t1): reference setup and Wi-Fi NVRAM file
- [Kernel bug 193121](https://bugzilla.kernel.org/show_bug.cgi?id=193121): BCM43602 background

The fixes were worked out with the help of Claude (Anthropic).

## License

MIT, see [LICENSE](LICENSE). The drivers and firmware files referenced above have their own licenses.
