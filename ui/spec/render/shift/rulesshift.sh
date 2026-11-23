#!/usr/bin/env bash
# rulesshift.sh VERIFY_LOG EXPECT_DIR > report
#
# DESK-TREENAV path row, H=22. The render harness prints every failing rules
# assertion with its expected and actual values. This rewrites an expectation
# ONLY when the actual value is exactly the expectation moved by the row, and
# lists everything else untouched (the report's lines starting "LEFT"):
#   region NAME x y w h / overlay NAME x y w h / author_card at x y w h
#       got y+22, same x w h                    -> y += 22
#       scrollbar tracks: got y+22 and h-22      -> y += 22, h -= 22
#   read_kept_at x y: got y+22                  -> y += 22
#   body_selection_covers x y, body_link_covers x y URL
#       (the message carries the point, not the new one): y += 22; the next
#       verify run is what proves it
#   body_lines N: got N-1 ; body_scroll N: got N+1   (one row fewer shown)
#   a panel drawn over body.path: the harness's own advice,
#       `covered_by_design body.path panel.X 1`, appended
# An expectation is found in the scenario's rules by its exact text, so a
# line that did not fail is never touched.
set -eu
log=$1; dir=$2
sed 's/^burl-render-verify> *//' "$log" | awk '
  /^FAIL .*: region rules/ {s=$2; sub(/:$/,"",s); next}
  /^FAIL / {s=""}
  /^RULE FAIL:/ { if (s!="") print s "\t" substr($0,12) }' | sort -u |
while IFS=$'\t' read -r name msg; do
  [ -z "${ONLY:-}" ] || [ "$name" = "$ONLY" ] || continue
  f="$dir/$name.rules"
  [ -f "$f" ] || { echo "LEFT $name: no rules file: $msg"; continue; }
  if [[ $msg =~ ^expected\ region\ ([^ ]+)\ rectangle\ [0-9]+\ at\ \[(-?[0-9]+),\ (-?[0-9]+),\ (-?[0-9]+),\ (-?[0-9]+)\],\ got\ \[(-?[0-9]+),\ (-?[0-9]+),\ (-?[0-9]+),\ (-?[0-9]+)\] ]]; then
    kw="region ${BASH_REMATCH[1]}"; old="${BASH_REMATCH[2]} ${BASH_REMATCH[3]} ${BASH_REMATCH[4]} ${BASH_REMATCH[5]}"
    new="${BASH_REMATCH[6]} ${BASH_REMATCH[7]} ${BASH_REMATCH[8]} ${BASH_REMATCH[9]}"
    ox=${BASH_REMATCH[2]}; oy=${BASH_REMATCH[3]}; ow=${BASH_REMATCH[4]}; oh=${BASH_REMATCH[5]}
    nx=${BASH_REMATCH[6]}; ny=${BASH_REMATCH[7]}; nw=${BASH_REMATCH[8]}; nh=${BASH_REMATCH[9]}
    if [ "$nx" = "$ox" ] && [ "$nw" = "$ow" ] && [ "$ny" = $((oy+22)) ] && { [ "$nh" = "$oh" ] || [ "$nh" = $((oh-22)) ]; }; then
      :
    else echo "LEFT $name: $msg"; continue; fi
  elif [[ $msg =~ ^expected\ overlay\ ([^ ]+)\ at\ \[(-?[0-9]+),\ (-?[0-9]+),\ (-?[0-9]+),\ (-?[0-9]+)\],\ got\ [^\[]*\[(-?[0-9]+),\ (-?[0-9]+),\ (-?[0-9]+),\ (-?[0-9]+)\] ]]; then
    kw="overlay ${BASH_REMATCH[1]}"; old="${BASH_REMATCH[2]} ${BASH_REMATCH[3]} ${BASH_REMATCH[4]} ${BASH_REMATCH[5]}"
    new="${BASH_REMATCH[6]} ${BASH_REMATCH[7]} ${BASH_REMATCH[8]} ${BASH_REMATCH[9]}"
    [ "${BASH_REMATCH[7]}" = $((BASH_REMATCH[3]+22)) ] || { echo "LEFT $name: $msg"; continue; }
  elif [[ $msg =~ ^expected\ the\ author\ card\ at\ \[(-?[0-9]+),\ (-?[0-9]+),\ (-?[0-9]+),\ (-?[0-9]+)\],\ got\ [a-z]+\ at\ \[(-?[0-9]+),\ (-?[0-9]+),\ (-?[0-9]+),\ (-?[0-9]+)\] ]]; then
    kw="author_card at"; old="${BASH_REMATCH[1]} ${BASH_REMATCH[2]} ${BASH_REMATCH[3]} ${BASH_REMATCH[4]}"
    new="${BASH_REMATCH[5]} ${BASH_REMATCH[6]} ${BASH_REMATCH[7]} ${BASH_REMATCH[8]}"
    [ "${BASH_REMATCH[6]}" = $((BASH_REMATCH[2]+22)) ] || { echo "LEFT $name: $msg"; continue; }
  elif [[ $msg =~ ^expected\ read_kept_at\ \{(-?[0-9]+),\ (-?[0-9]+)\},\ got\ \{(-?[0-9]+),\ (-?[0-9]+)\} ]]; then
    kw="read_kept_at"; old="${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"; new="${BASH_REMATCH[3]} ${BASH_REMATCH[4]}"
    [ "${BASH_REMATCH[4]}" = $((BASH_REMATCH[2]+22)) ] || { echo "LEFT $name: $msg"; continue; }
  elif [[ $msg =~ ^expected\ a\ selection\ band\ over\ \((-?[0-9]+),(-?[0-9]+)\) ]]; then
    kw="body_selection_covers"; old="${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"; new="${BASH_REMATCH[1]} $((BASH_REMATCH[2]+22))"
  elif [[ $msg =~ ^expected\ a\ \"([^\"]+)\"\ link\ at\ \((-?[0-9]+),(-?[0-9]+)\),\ got\ nil ]]; then
    kw="body_link_covers"; old="${BASH_REMATCH[2]} ${BASH_REMATCH[3]} ${BASH_REMATCH[1]}"; new="${BASH_REMATCH[2]} $((BASH_REMATCH[3]+22)) ${BASH_REMATCH[1]}"
  elif [[ $msg =~ ^expected\ ([0-9]+)\ wrapped\ body\ line\(s\),\ got\ ([0-9]+) ]]; then
    kw="body_lines"; old="${BASH_REMATCH[1]}"; new="${BASH_REMATCH[2]}"
    [ "${BASH_REMATCH[2]}" = $((BASH_REMATCH[1]-1)) ] || { echo "LEFT $name: $msg"; continue; }
  elif [[ $msg =~ ^expected\ body_scroll\ ([0-9]+),\ got\ ([0-9]+) ]]; then
    kw="body_scroll"; old="${BASH_REMATCH[1]}"; new="${BASH_REMATCH[2]}"
    [ "${BASH_REMATCH[2]}" = $((BASH_REMATCH[1]+1)) ] || { echo "LEFT $name: $msg"; continue; }
  elif [[ $msg =~ say\ \`(covered_by_design\ body.path\ panel\.[a-z_]+\ [0-9]+)\` ]]; then
    line="${BASH_REMATCH[1]}"
    if grep -qxF "$line" "$f"; then echo "DONE $name: $line already there"; else printf '%s\n' "$line" >>"$f"; echo "ADD  $name: $line"; fi
    continue
  else
    echo "LEFT $name: $msg"; continue
  fi
  # Replace the first line that is exactly "$kw $old" (a rules line may carry a trailing comment).
  from="$kw $old"; to="$kw $new"
  if grep -qxF "$from" "$f"; then
    awk -v from="$from" -v to="$to" 'BEGIN{d=0} !d && $0==from {print to; d=1; next} {print}' "$f" >"$f.new" && mv "$f.new" "$f"
    echo "SHIFT $name: $from -> $new"
  else
    echo "LEFT $name: no line '$from' in $f"
  fi
done
