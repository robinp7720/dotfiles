# HP OmniBook Ultra 14 speakers on Arch Linux

This optional package targets the 14-kd0xxx, board 8EB4, with four TAS2783
amplifiers. Tested on BIOS F.06 and Arch Linux 7.3.11-arch1-2. Install only on
this model. The DKMS modules replace shared audio drivers for the whole system.

- [SOF #6056](https://github.com/thesofproject/linux/pull/6056) disables the
  timing qualifier on the two amplifier links.
- [SOF #6057](https://github.com/thesofproject/linux/pull/6057) supplies the
  SmartAmp function type when firmware omits it.
- Linux [f42fbd560cd8](https://github.com/torvalds/linux/commit/f42fbd560cd8)
  and [3e56757584d6](https://github.com/torvalds/linux/commit/3e56757584d6)
  backport TAS2783 firmware and register handling.
- A card-specific ALSA configuration loads the upstream speaker profile
  alongside the distribution's headset, microphone and HDMI configuration.

## Install

Check that `cat /sys/class/dmi/id/board_name` prints `8EB4` and that the
running kernel and installed headers match. Run from this directory as a
regular user with base-devel installed.

```bash
sudo pacman -S --needed linux-headers
makepkg -si
dkms status
```

Reboot after installation. DKMS builds for 7.3.x only, using pinned 7.3.11
source. Before a kernel series upgrade, review
[SOF #5732](https://github.com/thesofproject/linux/issues/5732) and check
whether the new kernel and alsa-ucm-conf already include the fixes. Remove
this package before testing native support. The local DKMS signing key must
be trusted on systems enforcing module signatures.

## Verify

```bash
cat /sys/bus/soundwire/devices/sdw:*/status
aplay -l
wpctl status
speaker-test -D pipewire -c 2 -t wav -l 1
```

Expect five attached devices, Speaker on PCM 2 and a Speaker sink.
Check left and right placement at a comfortable volume. Repeat after suspend.

## Roll back

Run `sudo pacman -R omnibook-audio-dkms` and reboot. The DKMS removal hook
restores the original modules. The package owns its UCM files separately
from alsa-ucm-conf.
