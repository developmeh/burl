# The NVIDIA driver version the desktop's kernel module runs, and the hash
# of NVIDIA's installer for that version (plan 1857, DESKGPU). The bench's
# NVIDIA userspace is built from these, and it works only with a kernel
# module of exactly this version, so this file changes when the desktop's
# driver does, and the hardware bench refuses to run when they differ.
#
# The desktop runs 595.99.02 (its /proc/driver/nvidia/version, 2026-11-27,
# note 1895). The hash is NVIDIA's own published sha256 for
# https://download.nvidia.com/XFree86/Linux-x86_64/<version>/NVIDIA-Linux-x86_64-<version>.run
#
# acceptLicense is Paul's answer to NVIDIA's driver license (yes, 2026-11-27,
# note 1895, DESKGPU item 1), which nixpkgs
# asks for before it builds the userspace
# (https://www.nvidia.com/content/DriverDownloads/licence.php?lang=us).
{
  version = "595.99.02";
  sha256_64bit = "sha256-6HR3lYv3YwcFSTJL1a1slI66btIQ5EAFs+/4SUD24ew=";
  acceptLicense = true;
}
