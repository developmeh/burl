# Where libglvnd should look for a GL vendor library, per platform.
#
# The problem this solves, because it presents as something else entirely:
#
# raylib does not link mesa. On Linux it links libglvnd's libGL, which
# then *dlopens* a vendor library (libGLX_mesa.so.0) at runtime. nixpkgs'
# libglvnd is patched to search `/run/opengl-driver/lib` for that vendor
# — a path NixOS creates and no other distro has. So a nix-built raylib
# binary running on Ubuntu/Debian/Fedora finds no vendor library at all,
# mesa is never loaded, GLX enumerates zero framebuffer configs, and
# raylib's InitWindow fails with "GLX: No GLXFBConfigs returned".
#
# That failure looks exactly like "this machine has no GPU", which is how
# an earlier session misdiagnosed it (see ADR-0013). It is not. On the
# very same display, the host's own /usr/bin/glxinfo reports a
# hardware-accelerated context; only the nix-built binary sees nothing,
# because only it goes through nix's glvnd.
#
# The fix is just to put a vendor library on the loader path:
#
#   - `/run/opengl-driver/lib` first, so that on NixOS the system's real
#     driver still wins — including proprietary nvidia, which our mesa
#     fallback could not drive.
#   - nixpkgs' own mesa second, as the portable fallback everywhere else.
#     It reaches Intel/AMD hardware through the kernel DRM ABI, which is
#     stable across versions (nixpkgs mesa 26 drives a 5.15 kernel fine),
#     and degrades to llvmpipe software rendering when there is no usable
#     GPU at all.
#
# Deliberately empty on darwin: macOS raylib goes through Cocoa and
# NSOpenGL. There is no glvnd, no GLX, and no driver search path to fix —
# the GL context comes from the system framework and already works.
{ lib, pkgs }:

lib.optionalString pkgs.stdenv.hostPlatform.isLinux
  "/run/opengl-driver/lib:${pkgs.mesa}/lib"
