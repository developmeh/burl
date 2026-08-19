# assets/burl.svg -> burl.icns, the icon format macOS reads out of a
# bundle's Contents/Resources.
#
# Written by hand rather than with a tool because both obvious tools are
# wrong here. `iconutil` is the Apple one and exists only on a Mac, so it
# cannot run in a Linux build or be checked from one. `png2icns` (libicns)
# is in nixpkgs and does run anywhere, but it writes the *raw ARGB* payload
# for the large types -- its own output says `Using icns type 'ic08'
# (ARGB)` -- and ic07 through ic10 are defined as PNG (or JPEG 2000) data.
# Whether a given macOS decodes the raw variant of a type it expects to be
# PNG is exactly the kind of thing that silently degrades to a generic
# document icon with no error anywhere.
#
# The container is simple enough that not depending on either is cheap:
#
#   'icns' + uint32be(total file length)
#   then, repeated: 4-byte type + uint32be(8 + payload length) + payload
#
# Every length counts its own 8-byte header, which is the one detail worth
# getting wrong once and never again. All integers are big-endian.
{ lib, pkgs, svg, version }:

let
  # type:pixels. Both the 1x types and the @2x types are written, because
  # a Mac picks the element matching the display it is actually on and
  # falls back to scaling the nearest one it has: ic11 is 16pt@2x, ic12 is
  # 32pt@2x, ic13 128pt@2x, ic14 256pt@2x, ic10 512pt@2x. Sharing a pixel
  # size (ic13 and ic08 are both 256px) is normal -- the type says what the
  # icon is *for*, the payload is the same square.
  #
  # icp4/icp5 rather than the classic is32/il32 pairs for 16 and 32: those
  # carry a separate 1-bit-per-pixel mask element, PNG carries its own
  # alpha, and burl.svg is a shape on transparency.
  elements = [
    "icp4:16" "icp5:32" "ic11:32" "ic12:64" "ic07:128"
    "ic13:256" "ic08:256" "ic14:512" "ic09:512" "ic10:1024"
  ];
in
pkgs.runCommand "burl-icns-${version}"
{
  nativeBuildInputs = [ pkgs.librsvg ];
  passthru.elements = elements;
  meta.description = "burl's application icon, as a macOS .icns";
} ''
  # printf twice: the inner one turns a number into the *text*
  # `\x00\x00\x04\xd2`, the outer one turns that text into four bytes.
  # There is no bash builtin that writes a big-endian integer directly,
  # and reaching for python or perl to do it would cost more closure than
  # this whole derivation.
  emit_be32() {
    printf "$(printf '\\x%02x\\x%02x\\x%02x\\x%02x' \
      $(( ($1 >> 24) & 255 )) $(( ($1 >> 16) & 255 )) \
      $(( ($1 >> 8) & 255 )) $(( $1 & 255 )))"
  }

  : > body.bin
  for spec in ${lib.concatStringsSep " " elements}; do
    type=''${spec%%:*}
    size=''${spec##*:}
    # `wc -c`, not `stat`: the size flag is -c on GNU and -f on darwin,
    # and this derivation builds on both.
    [ -f "px-$size.png" ] || rsvg-convert -w "$size" -h "$size" ${svg} -o "px-$size.png"
    printf '%s' "$type" >> body.bin
    emit_be32 $(( $(wc -c < "px-$size.png") + 8 )) >> body.bin
    cat "px-$size.png" >> body.bin
  done

  printf 'icns' > $out
  emit_be32 $(( $(wc -c < body.bin) + 8 )) >> $out
  cat body.bin >> $out
''
