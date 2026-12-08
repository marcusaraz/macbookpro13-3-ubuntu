#!/bin/bash
# Post-install fixes for Ubuntu on a MacBookPro13,3 (2016 15" Touch Bar).
# Read README.md first. Usage:
#   sudo ./setup.sh 1 [wifi-mac]  -> Intel GPU, IOMMU off, Wi-Fi NVRAM, NVMe suspend fix. Then reboot.
#   sudo ./setup.sh 2             -> audio + Touch Bar/camera drivers via DKMS (needs internet). Then reboot.
#   sudo ./setup.sh nosuspend     -> optional: lid close powers off; let the user session read the power button.
#   ./setup.sh desktop            -> optional, no sudo: no idle suspend; power button locks and blanks the screen.
#   sudo ./setup.sh efi           -> restore your own EFI/APPLE backup (only if it was wiped). Untested.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
APT="apt-get -o DPkg::Lock::Timeout=300"
GRUB=/etc/default/grub
need_root() { [ "$(id -u)" -eq 0 ] || { echo "Run this step with sudo."; exit 1; }; }

# Append a kernel parameter to GRUB_CMDLINE_LINUX_DEFAULT unless it is already there.
add_kparam() {
  grep -q "^GRUB_CMDLINE_LINUX_DEFAULT=.*[\" ]$1[\" ]" "$GRUB" ||
    sed -i "s/^\(GRUB_CMDLINE_LINUX_DEFAULT=\"[^\"]*\)\"/\1 $1\"/" "$GRUB"
}

stage1() {
  need_root
  echo "== GPU: set the firmware preference to the Intel iGPU =="
  V=/sys/firmware/efi/efivars/gpu-power-prefs-fa4ce28d-b62f-4c99-9cc3-6815686e30f9
  chattr -i "$V" 2>/dev/null || true
  printf '\007\000\000\000\001\000\000\000' > "$V"
  od -An -tx1 "$V"

  echo "== GRUB: keep amdgpu from loading, turn the Intel IOMMU off =="
  cp -n "$GRUB" "$GRUB.bak-mbp133"
  sed -i '/^GRUB_CMDLINE_LINUX_DEFAULT=/s/ \?nomodeset//' "$GRUB"
  add_kparam modprobe.blacklist=amdgpu
  add_kparam intel_iommu=off
  update-grub
  grep '^GRUB_CMDLINE_LINUX_DEFAULT=' "$GRUB"

  echo "== Wi-Fi: BCM43602 NVRAM file and driver option =="
  N="$HERE/brcmfmac43602-pcie.txt"
  if [ -f "$N" ]; then
    if [ -n "$2" ]; then
      echo "$2" | grep -qiE '^([0-9a-f]{2}:){5}[0-9a-f]{2}$' || { echo "Bad MAC address: $2"; exit 1; }
      if grep -q '^macaddr=' "$N"; then sed -i "s/^macaddr=.*/macaddr=$2/" "$N"; else echo "macaddr=$2" >> "$N"; fi
    fi
    grep -qiE '^macaddr=([0-9a-f]{2}:){5}[0-9a-f]{2}$' "$N" ||
      { echo "The NVRAM file has no real MAC address. Run: sudo ./setup.sh 1 <your-wifi-mac>  (see README, 'Wi-Fi')"; exit 1; }
    grep '^macaddr=' "$N"
    D=/lib/firmware/brcm
    install -o root -g root -m 644 "$N" "$D/brcmfmac43602-pcie.txt"
    install -o root -g root -m 644 "$N" "$D/brcmfmac43602-pcie.Apple Inc.-MacBookPro13,3.txt"
    echo "options brcmfmac feature_disable=0x82000" > /etc/modprobe.d/brcmfmac.conf
  else
    echo "SKIPPED: brcmfmac43602-pcie.txt is not next to this script (see README, 'Wi-Fi')."
  fi

  echo "== Suspend: never put the NVMe SSD into D3cold (otherwise it does not resume) =="
  cat > /etc/udev/rules.d/99-apple-nvme-d3cold.rules <<'R'
ACTION=="add", SUBSYSTEM=="pci", ATTR{class}=="0x010802", ATTR{d3cold_allowed}="0"
R
  echo; echo "STAGE 1 DONE. Now: sudo reboot"
}

stage2() {
  need_root
  KV=$(uname -r | cut -d- -f1)
  $APT update
  $APT install -y gcc make patch wget git dkms build-essential "linux-headers-$(uname -r)" "linux-source-$KV"
  T=/usr/src/linux-source-$KV.tar.bz2
  [ -e "$T" ] || { [ -e "/usr/src/linux-source-$KV/linux-source-$KV.tar.bz2" ] && ln -s "/usr/src/linux-source-$KV/linux-source-$KV.tar.bz2" "$T"; } || true
  mkdir -p /usr/local/src && cd /usr/local/src
  echo "== Audio driver (davidjo/snd_hda_macbookpro) =="
  dkms remove snd_hda_macbookpro/0.1 --all 2>/dev/null || true
  rm -rf /usr/src/snd_hda_macbookpro-0.1 snd_hda_macbookpro
  git clone --depth 1 https://github.com/davidjo/snd_hda_macbookpro.git
  ( cd snd_hda_macbookpro && ./install.cirrus.driver.sh -i )
  echo "== Touch Bar driver (AJ-dev-i60/t1-touchbar) =="
  cd /usr/local/src
  rm -rf t1-touchbar
  git clone --depth 1 https://github.com/AJ-dev-i60/t1-touchbar.git
  ( cd t1-touchbar && bash ./install.sh --yes --no-service )
  echo; dkms status
  echo "STAGE 2 DONE. Now: sudo reboot"
}

nosuspend() {
  need_root
  echo "== Lid close powers the machine off instead of suspending =="
  mkdir -p /etc/systemd/logind.conf.d
  printf '[Login]\nHandleLidSwitch=poweroff\nHandleLidSwitchExternalPower=poweroff\n' > /etc/systemd/logind.conf.d/lid-poweroff.conf
  echo "== Let the logged-in user read the power button =="
  echo 'SUBSYSTEM=="input", KERNEL=="event*", ATTRS{name}=="Power Button", TAG+="uaccess"' > /etc/udev/rules.d/70-power-button.rules
  echo "DONE. Now: sudo reboot, then ./setup.sh desktop"
}

desktop() {
  [ "$(id -u)" -ne 0 ] || { echo "Run this step without sudo."; exit 1; }
  gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-battery-type nothing
  gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-ac-type nothing
  gsettings set org.gnome.settings-daemon.plugins.power power-button-action nothing
  mkdir -p ~/.local/bin ~/.config/systemd/user
  install -m 755 "$HERE/power-button/power-button-lock.py" ~/.local/bin/power-button-lock.py
  install -m 644 "$HERE/power-button/power-button-lock.service" ~/.config/systemd/user/power-button-lock.service
  systemctl --user daemon-reload
  systemctl --user enable --now power-button-lock.service
  echo "DONE."
}

efi() {
  need_root
  B="$HERE/EFI-APPLE-backup/APPLE"
  [ -d "$B/EMBEDDEDOS" ] || { echo "No backup at $B (see README, 'Back up EFI/APPLE')."; exit 1; }
  if [ -e /boot/efi/EFI/APPLE/EMBEDDEDOS/combined.memboot ]; then echo "EFI/APPLE is already in place; nothing done."; exit 0; fi
  cp -r "$B" /boot/efi/EFI/
  ls -l /boot/efi/EFI/APPLE/EMBEDDEDOS
  echo "Restored. Power the machine fully OFF and on again (not a reboot), then: lsusb | grep 05ac  -> expect 8600."
}

case "$1" in 1) stage1 "$@";; 2) stage2;; nosuspend) nosuspend;; desktop) desktop;; efi) efi;; *) sed -n 2,9p "$0";; esac
