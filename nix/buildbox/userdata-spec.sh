#!/usr/bin/env bash
# userdata-spec.sh REPO FETCHER: the build box's user data, rendered by the
# same tofu module the launch template uses (nix/buildbox/userdata), offline
# and with fixture values (checks.burl-buildbox-userdata, plan 1272).
# REPO is a copy of the repository holding nix/buildbox and flake.lock;
# FETCHER is the pinned nixpkgs' ec2-metadata-fetcher.sh, the script the
# box's image runs on its user data before amazon-init reads it. Exits 1
# if any case goes wrong, naming it.
set -uo pipefail
repo="$1"
fetcher="$2"
fetcher_rev="$3"
box_nixpkgs="$4"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failed=0
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1: $2"; failed=1; }

cp -r "$repo" "$work/repo"
chmod -R u+w "$work/repo"
root="$work/repo/nix/buildbox/userdata/check"
export TF_IN_AUTOMATION=1 TF_CLI_ARGS="-no-color"
(cd "$root" && tofu init -input=false -backend=false >"$work/init.log" 2>&1) \
  || { echo "FAIL: tofu init: $(cat "$work/init.log")"; exit 1; }

# render NAME [tofu -var arguments...]: applies the fixture root into its
# own state; its log is $work/NAME.log, its exit status $work/NAME.rc.
render() {
  local name="$1"
  shift
  (cd "$root" && tofu apply -input=false -auto-approve -state="$work/$name.tfstate" "$@" >"$work/$name.log" 2>&1)
  echo $? >"$work/$name.rc"
}
output() { # state name: the output's exact text
  (cd "$root" && tofu output -state="$work/$1.tfstate" -raw "$2")
}

# A certificate as the laptop's is: certificate only.
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 \
  -subj /CN=laptop -keyout "$work/key.pem" -out "$work/cert.pem" >/dev/null 2>&1

# --- The real tree: rendered, gzipped, and under the limit.
render real -var "client_cert_file=$work/cert.pem"
if [ "$(cat "$work/real.rc")" != 0 ]; then
  bad "the real tree renders" "$(tail -20 "$work/real.log")"
  exit 1
fi
output real rendered >"$work/rendered.nix"
output real user_data >"$work/user_data.b64"
base64 -d <"$work/user_data.b64" >"$work/user_data.gz"
raw=$(wc -c <"$work/rendered.nix")
gz=$(wc -c <"$work/user_data.gz")
b64=$(wc -c <"$work/user_data.b64")
echo "sizes: rendered $raw B, gzip $gz B, base64 of gzip $b64 B (limit 14336, EC2's 16384)"
if [ "$b64" -le 14336 ]; then
  ok "the user data sent is $b64 bytes, $((14336 - b64)) under the limit and $((16384 - b64)) under EC2's"
else
  bad "the user data's size" "$b64 bytes"
fi

# --- The fetcher is the box's: the nixpkgs-buildbox input is the revision
# variables.tf's nixos_release boots, and the fixture root renders that
# release too.
release="$(awk '/variable "nixos_release"/ { on = 1 } on && /default/ { gsub(/"/, "", $3); print $3; exit }' "$work/repo/nix/buildbox/variables.tf")"
if [ -n "$release" ] && [ "${fetcher_rev:0:12}" = "${release##*.}" ] && grep -q "\"$release\"" "$root/main.tf"; then
  ok "the fetcher's nixpkgs ($fetcher_rev) is the release the box boots ($release)"
else
  bad "the fetcher's nixpkgs" "input $fetcher_rev, variables.tf $release, fixture $(grep -o 'nixos_release *= *"[^"]*"' "$root/main.tf")"
fi

# --- The box's decompress: try_decompress, taken from the pinned nixpkgs
# as it stands, run on the bytes IMDS hands the box (the user data with
# its base64 undone), must give back the rendered configuration exactly.
awk '/^try_decompress\(\) \{/ { on = 1 } on { print } on && /^}/ { exit }' "$fetcher" >"$work/try_decompress.sh"
if grep -q zcat "$work/try_decompress.sh"; then
  ok "try_decompress found in the pinned nixpkgs' ec2-metadata-fetcher.sh, with gzip"
else
  bad "try_decompress in $fetcher" "not there, or no gzip: $(cat "$work/try_decompress.sh")"
fi
cp "$work/user_data.gz" "$work/user-data"
(
  # shellcheck source=/dev/null
  source "$work/try_decompress.sh"
  try_decompress "$work/user-data"
) >"$work/decompress.log" 2>&1
if cmp -s "$work/user-data" "$work/rendered.nix" && grep -q '^decompressing:' "$work/decompress.log"; then
  ok "the image's try_decompress gives back the rendered configuration, byte for byte"
else
  bad "the image's try_decompress" "log: $(cat "$work/decompress.log"); cmp: $(cmp "$work/user-data" "$work/rendered.nix" 2>&1)"
fi
if nix-instantiate --store dummy:// --parse "$work/user-data" >/dev/null 2>"$work/parse.log"; then
  ok "and it parses as Nix"
else
  bad "the decompressed configuration parses" "$(cat "$work/parse.log")"
fi
if head -1 "$work/user-data" | grep -q '^### https://releases.nixos.org/nixos/26.05/' ||
  grep -q '^### https://releases.nixos.org/nixos/26.05/' "$work/user-data"; then
  ok "its ### channel line, which amazon-init reads, survives"
else
  bad "the channel line" "no ### line in the decompressed configuration"
fi

# --- kwike-build can fetch kwik-e-mart with what its unit has. The
# rendered configuration is evaluated as the box's NixOS (the box's
# nixpkgs; evaluating, not building) for kwike-build's PATH, and the box's
# nix, found on that PATH, runs the same fetchGit with that PATH and
# nothing else. There is no network here, so the fetch fails either way;
# what matters is how. builtins.fetchGit runs the git binary: with git on
# the PATH, git itself runs and says it cannot reach sr.ht; without it,
# nix says `executing "git": No such file or directory`, which is what
# the first box to boot this logged every minute (burl-coordinator,
# 2026-11-08). The laptop and every check before ran where git was on
# PATH, so none of them could see it.
unit_path="$(nix-instantiate --store dummy:// --eval --strict -E \
  "(import $box_nixpkgs/nixos { configuration = import $work/rendered.nix; system = \"x86_64-linux\"; }).config.systemd.services.kwike-build.environment.PATH" \
  2>"$work/unitpath.err" | tr -d '"')"
if [ -n "$unit_path" ]; then
  ok "kwike-build's PATH, from the box's NixOS: $(echo "$unit_path" | tr ':' '\n' | sed 's|^/nix/store/[a-z0-9]*-||; s|/s\{0,1\}bin$||' | sort -u | tr '\n' ' ')"
else
  bad "kwike-build's PATH" "$(tail -5 "$work/unitpath.err")"
fi
url="$(grep -m1 -o 'url = "https://[^"]*"' "$work/rendered.nix" | sed 's/^url = "//; s/"$//')"
rev="$(grep -m1 -o 'rev = "[0-9a-f]\{40\}"' "$work/rendered.nix" | sed 's/^rev = "//; s/"$//')"
unit_nix="$(PATH="$unit_path" command -v nix-instantiate || true)"
mkdir -p "$work/fetch-home"
env -i HOME="$work/fetch-home" PATH="$unit_path" "${unit_nix:-nix-instantiate}" --store dummy:// --eval \
  -E "builtins.fetchGit { url = \"$url\"; rev = \"$rev\"; }" >"$work/fetch.out" 2>"$work/fetch.err"
sed -i 's/\x1b\[[0-9;]*m//g' "$work/fetch.err"
if [ -n "$unit_nix" ] && [ -n "$url" ] && [ -n "$rev" ] && ! grep -q 'executing "git"' "$work/fetch.err" && grep -q '^fatal: ' "$work/fetch.err"; then
  ok "with only kwike-build's PATH, the box's nix ($unit_nix) runs git to fetch $url: git ran, and failed only for want of a network"
else
  bad "kwike-build's fetch" "nix '$unit_nix', url '$url', rev '$rev': $(grep -E 'error|fatal|executing' "$work/fetch.err" | head -4)"
fi

# --- The limit refuses: random bytes do not compress, so these push the
# sent size past 14336 however well the rest compresses.
pad="$(head -c 4000 /dev/urandom | base64 -w0)"
render padded -var "client_cert_file=$work/cert.pem" -var "padding=$pad"
if [ "$(cat "$work/padded.rc")" != 0 ] && grep -q 'over the 14336 allowed' "$work/padded.log"; then
  ok "user data past the limit after gzip is refused: $(grep -o 'is [0-9]* bytes gzipped' "$work/padded.log" | head -1)"
else
  bad "user data past the limit" "rc $(cat "$work/padded.rc"): $(tail -8 "$work/padded.log")"
fi

# --- A key in the certificate file is refused.
cat "$work/cert.pem" "$work/key.pem" >"$work/cert-and-key.pem"
render withkey -var "client_cert_file=$work/cert-and-key.pem"
if [ "$(cat "$work/withkey.rc")" != 0 ] && grep -q "laptop's certificate alone" "$work/withkey.log"; then
  ok "a certificate file holding a private key is refused"
else
  bad "a key in the certificate file" "rc $(cat "$work/withkey.rc"): $(tail -8 "$work/withkey.log")"
fi
# ...without printing it: tofu shows the values a failed condition names.
if grep -q 'PRIVATE KEY-----' "$work/withkey.log" || grep -qF "$(sed -n 2p "$work/key.pem")" "$work/withkey.log"; then
  bad "the refusal" "it printed the private key"
else
  ok "and the refusal does not print the key"
fi

# --- What the first merge sent, base64 of the plain configuration, is
# over the limit: the check that would have caught it.
plain=$(base64 -w0 <"$work/rendered.nix" | wc -c)
if [ "$plain" -gt 14336 ]; then
  ok "base64 of the plain configuration, as first sent, is $plain bytes: over the limit, as EC2 found"
else
  bad "the plain form" "$plain bytes, under the limit: this check could not have caught the first merge"
fi

exit "$failed"
