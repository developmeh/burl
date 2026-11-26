#!/usr/bin/env bash
# footer-box-check.sh BASE_REF [--footer=WxH+X+DY | --box=WxH+X+Y] [--fuzz=N%] [--allow=NAME]...
#
# The proof a bulk re-record of the render goldens needs (V38-GOLDENS,
# plan 430 slice 6): a schema bump grows the scenario notebook, so the
# footer's "scenario.burl - 406.1 KB" changes in every golden. For each
# golden whose bytes differ from BASE_REF's, this takes the pixels that
# differ at --fuzz (default 1%, the render gate's) and requires every one
# of them to fall inside the footer size box. A golden whose changed area
# reaches outside the box is a violation, unless it is named with
# --allow=NAME (an intended change, which the report says is allowed and
# still prints its count). A golden that did not exist at BASE_REF is
# listed as new and is not checked. Exit 0 only when there is no
# violation; 2 when the comparison could not be made.
#
# The box is where the size text sits: 14x10 at x=163, DY=16 pixels above the
# bottom of the image (so y=784 in a 1280x800 frame, 434 in 800x450, 504 in
# 800x520), measured at 406.1 KB -> 422.1 KB. The default derives it from each
# golden's own height, so one run covers every window size at once. A different
# final size can put the text elsewhere or make it wider: give the box it draws
# with --footer=WxH+X+DY (per image) or --box=WxH+X+Y (one fixed box). A golden
# whose pixel size changed is a violation: a footer figure cannot do that. Run it from anywhere in
# the checkout; it needs git and ImageMagick's `magick` (nix shell
# nixpkgs#imagemagick -c ...).
set -uo pipefail
base=${1:?usage: footer-box-check.sh BASE_REF [--box=WxH+X+Y] [--fuzz=N%] [--allow=NAME]...}
shift
box=
footer=14x10+163+16
fuzz=1%
allow=" "
for a in "$@"; do
  case $a in
    --box=*) box=${a#--box=} ;;
    --footer=*) footer=${a#--footer=} ;;
    --fuzz=*) fuzz=${a#--fuzz=} ;;
    --allow=*) allow+="${a#--allow=} " ;;
    *) echo "footer-box-check: unknown argument $a" >&2; exit 2 ;;
  esac
done
command -v magick >/dev/null || { echo "footer-box-check: magick is not on PATH" >&2; exit 2; }
repo=$(git rev-parse --show-toplevel) || exit 2
cd "$repo" || exit 2
dir=ui/spec/render/golden
if [ -n "$box" ]; then
  [[ $box =~ ^([0-9]+)x([0-9]+)\+([0-9]+)\+([0-9]+)$ ]] || { echo "footer-box-check: --box is WxH+X+Y" >&2; exit 2; }
  fixed_bw=${BASH_REMATCH[1]} fixed_bh=${BASH_REMATCH[2]} fixed_bx=${BASH_REMATCH[3]} fixed_by=${BASH_REMATCH[4]}
else
  [[ $footer =~ ^([0-9]+)x([0-9]+)\+([0-9]+)\+([0-9]+)$ ]] || { echo "footer-box-check: --footer is WxH+X+DY" >&2; exit 2; }
  fw=${BASH_REMATCH[1]} fh=${BASH_REMATCH[2]} fx=${BASH_REMATCH[3]} fdy=${BASH_REMATCH[4]}
fi
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT

moved=0 inside=0 violations=0 allowed=0 new=0
printf '%-48s %8s  %s\n' scenario pixels "changed area"
while IFS= read -r f; do
  n=$(basename "$f" .png)
  if ! git cat-file -e "$base:$f" 2>/dev/null; then
    new=$((new + 1))
    printf '%-48s %8s  %s\n' "$n" - "new at this tree (not checked)"
    continue
  fi
  git show "$base:$f" >"$tmp/old.png" || exit 2
  cmp -s "$tmp/old.png" "$f" && continue
  moved=$((moved + 1))
  old_size=$(magick identify -format '%wx%h' "$tmp/old.png") || exit 2
  new_size=$(magick identify -format '%wx%h' "$f") || exit 2
  if [ "$old_size" != "$new_size" ]; then
    violations=$((violations + 1))
    printf '%-48s %8s  %s\n' "$n" - "size changed $old_size -> $new_size: NOT allowed"
    continue
  fi
  if [ -n "$box" ]; then
    bw=$fixed_bw bh=$fixed_bh bx=$fixed_bx by=$fixed_by
  else
    bw=$fw bh=$fh bx=$fx by=$(( ${new_size#*x} - fdy ))
  fi
  # The mask: differing pixels white, the rest black. `compare` exits 1
  # when the images differ, which is the case we are measuring.
  magick compare -metric AE -fuzz "$fuzz" "$tmp/old.png" "$f" -compose src \
    -highlight-color white -lowlight-color black "$tmp/mask.png" 2>"$tmp/metric"
  [ -s "$tmp/mask.png" ] || { echo "footer-box-check: could not compare $n" >&2; exit 2; }
  count=$(magick "$tmp/mask.png" -colorspace Gray -threshold 50% -format '%[fx:round(mean*w*h)]' info:) || exit 2
  if [ "$count" = 0 ]; then
    printf '%-48s %8s  %s\n' "$n" 0 "none at $fuzz (bytes differ only below the fuzz)"
    inside=$((inside + 1))
    continue
  fi
  area=$(magick "$tmp/mask.png" -colorspace Gray -threshold 50% -trim -format '%wx%h%X%Y' info:) || exit 2
  [[ $area =~ ^([0-9]+)x([0-9]+)\+([0-9]+)\+([0-9]+)$ ]] || { echo "footer-box-check: cannot read the area of $n: $area" >&2; exit 2; }
  aw=${BASH_REMATCH[1]} ah=${BASH_REMATCH[2]} ax=${BASH_REMATCH[3]} ay=${BASH_REMATCH[4]}
  if [ "$ax" -ge "$bx" ] && [ "$ay" -ge "$by" ] && [ $((ax + aw)) -le $((bx + bw)) ] && [ $((ay + ah)) -le $((by + bh)) ]; then
    inside=$((inside + 1))
    printf '%-48s %8s  %s\n' "$n" "$count" "$area  inside the box (y=$by)"
  elif [[ "$allow" == *" $n "* ]]; then
    allowed=$((allowed + 1))
    printf '%-48s %8s  %s\n' "$n" "$count" "$area  OUTSIDE the box, allowed (intended change)"
  else
    violations=$((violations + 1))
    printf '%-48s %8s  %s\n' "$n" "$count" "$area  OUTSIDE the box: NOT allowed"
  fi
done < <(git ls-files "$dir/*.png"; git ls-files --others --exclude-standard "$dir/*.png")
mode=$([ -n "$box" ] && echo "box $box" || echo "footer $footer per image")
echo "footer-box-check: base $base, $mode, fuzz $fuzz: $moved moved ($inside inside the box, $allowed outside and allowed, $violations outside and not allowed), $new new"
[ "$violations" -eq 0 ]
