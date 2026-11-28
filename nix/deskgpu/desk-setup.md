# Give the desktop's GPU to nix builds

What Paul runs as root, on the desktop and on the laptop, so a nix build that asks for the `gpu` feature runs the shader-icon bench on the desktop's GeForce RTX 3060 instead of on llvmpipe. Drafted 2026-11-27 by burl-release for plan 1857 (DESKGPU), against master bab9a8aad plus branch `lane-deskgpu`. Nothing here has been run.

## What the desktop has today

A probe build in the desktop's store read the host's `/proc` from inside the sandbox:

- The card is `NVIDIA Corporation GA106 [GeForce RTX 3060 Lite Hash Rate] [10de:2504]`, at PCI 06:00.0.
- The desktop runs Ubuntu 24.04 with kernel `7.0.0-44-generic`.
- No GPU kernel driver is loaded: no `nvidia`, `nouveau` or `nova` module, no `nvidia` device major, nothing under `/proc/driver` but `rtc`. The picture a monitor gets comes from the firmware.
- A build's sandbox has no `/dev/dri`, no `/dev/nvidia*` and no `/sys`.

So the driver is a fresh install. With it, NVIDIA's EGL renders with no monitor and no X server, which is how the bench runs: through an EGL device, not a window.

## 1. Desktop: install the NVIDIA driver, and hold its version

```
sudo ubuntu-drivers list
sudo ubuntu-drivers install
```

`ubuntu-drivers install` picks the driver Ubuntu recommends for this card and this kernel, and installs Ubuntu's prebuilt, signed kernel modules for it where Ubuntu publishes them for this kernel. Those follow HWE kernel updates and need no Secure Boot key enrollment; if it falls back to building the module with DKMS, the reboot may ask to enroll a key. If `list` shows a series you would rather have, name it, for example `sudo ubuntu-drivers install nvidia:595-open`.

Then hold every NVIDIA package at the version just installed:

```
dpkg-query -W -f='${Package}\n' 'nvidia-*' 'libnvidia-*' 'linux-modules-nvidia-*' 2>/dev/null | xargs sudo apt-mark hold
sudo reboot
```

The hold is what pins the version. The bench's NVIDIA libraries come from nixpkgs and work only with a kernel module of exactly their version, so an unattended driver update would break the match. If an update does get through, the bench refuses to run and names both versions (step 6). Ubuntu's `nvidia-persistenced` is started by udev when the module loads, and it creates the `/dev/nvidia*` nodes with no X server running, so it needs no step of its own.

If an earlier install from NVIDIA's own CUDA repository left packages of another driver series behind, they block this one. On the desktop on 2026-11-27, 620-series leftovers had to be removed with `dpkg --remove --force-depends`, and that repository pinned below Ubuntu's with an apt preference of priority -1 for origin `developer.download.nvidia.com`, so it cannot bring them back. Note 1895 has the commands as run.

A held module package can hold back a kernel update that needs a new build of it. To update the driver on purpose, `apt-mark unhold` the same packages, upgrade, and tell the coordinator the new version, so `nix/deskgpu/nvidia.nix` follows.

## 2. Desktop: check that the driver took

```
nvidia-smi
cat /proc/driver/nvidia/version
ls -l /dev/nvidia*
```

`nvidia-smi` names the RTX 3060 and the driver version. `/dev/nvidiactl` and `/dev/nvidia0` must exist; `/dev/nvidia-uvm` may not, and is not needed. The lane re-reads `/proc/modules` and `/proc/driver/nvidia/version` with a probe build, so it can confirm this without a shell.

## 3. Desktop: let nix builds that ask for `gpu` see the card

First read the features the desktop's nix has now, because setting `system-features` replaces the list:

```
nix config show system-features
```

Append to `/etc/nix/nix.conf`, keeping every feature that command printed and adding `gpu`:

```
system-features = <what it printed> gpu
extra-sandbox-paths = /dev/nvidiactl /dev/nvidia0 /dev/nvidia-modeset? /dev/nvidia-uvm? /dev/nvidia-uvm-tools?
```

A `?` marks a path nix skips when it is missing. Every build's sandbox gets these device nodes, and only a build that brings NVIDIA's userspace can draw with them; today that is only the bench. Then:

```
sudo systemctl restart nix-daemon
nix config show system-features
nix config show extra-sandbox-paths
```

## 4. Laptop: advertise `gpu` on the desktop

In `/etc/nixos/configuration.nix`, in the `nix.buildMachines` entry with `hostName = "deskbox"`, add `"gpu"` to `supportedFeatures`:

```
    supportedFeatures = [ "big-parallel" "benchmark" "gpu" ];
```

Then `sudo nixos-rebuild switch`. Check: the `deskbox` line of `/etc/nix/machines` ends its feature column with `gpu`, and the `buildbox` line does not, so a `gpu` build can go only to the desktop.

## 5. NVIDIA's license

nixpkgs builds NVIDIA's userspace only after its license is accepted (https://www.nvidia.com/content/DriverDownloads/licence.php?lang=us). The lane sets `acceptLicense = true` in `nix/deskgpu/nvidia.nix` only on Paul's word.

## 6. What the lane does after steps 1 to 5

- A probe build reads the module's version from `/proc/driver/nvidia/version`.
- `nix/deskgpu/nvidia.nix` gets that version and the hash of NVIDIA's installer for it.
- `legacyPackages.shaderIconBenchHeadless { device = "hardware"; }` runs on the desktop. It checks the loaded module's version against the pinned one first, and exits 1 naming both when they differ. Its log names the EGL device it used, and raylib's line `Renderer:` must name the GeForce RTX 3060, not llvmpipe.

If NVIDIA's EGL also wants `/sys` to enumerate the card, the bench says so by listing no hardware device, and a further sandbox path is the next step.

## References

- **plan 1857, DESKGPU.** Todo note 1894; branch `lane-deskgpu`.
- **the probe build.** Two `runCommand` derivations built in the desktop's store over the builder key, reading `/proc/bus/pci/devices`, `/proc/modules`, `/proc/devices` and `/proc/driver`.
- **the bench's NVIDIA libraries.** `linuxPackages.nvidiaPackages.mkDriver { version; sha256_64bit; useSettings = false; usePersistenced = false; }` with `.override { libsOnly = true; }`, from the repository's pinned nixpkgs (26.11.20260805.b7c2ada); its `production` is 595.84.
- **the desktop's root steps so far.** Note 1347, ROOT STEPS -- DESKBOX.
