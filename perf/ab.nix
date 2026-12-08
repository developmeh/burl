# perf/ab.nix -- one perf/ab.sh run: the perf gate's own harness
# (burl-perf, n=5) built from REF, on REF's own synthetic notebook, as
# checks.burl-perf runs it (perf/flake-module.nix, synthRun). STAMP makes
# each run a derivation of its own, so a build really runs instead of
# answering from the store; PARTS is PERF_PARTS ("" for every part).
#
# The output: the harness's own (summary.txt, samples.tsv, frames/), the
# synthetic notebook's ids (synth.json), and load.txt, the 1-minute load
# before and after.
{ ref, stamp, parts ? "" }:
let
  f = builtins.getFlake ref;
  pkgs = f.inputs.nixpkgs.legacyPackages.x86_64-linux;
  p = f.packages.x86_64-linux;
in
pkgs.runCommand "burl-perf-ab-${stamp}"
  {
    nativeBuildInputs = [ p.burl-perf p.burl-perf-synth pkgs.gnused pkgs.coreutils ];
    inherit stamp;
    PERF_PARTS = parts;
  }
  ''
    export HOME=$TMPDIR/home
    mkdir -p $HOME
    burl-perf-synth $TMPDIR/synth.burl > $TMPDIR/synth.json
    field() { sed -E "s/.*\"$1\":\"?([^\",}]*)\"?.*/\1/" $TMPDIR/synth.json; }
    echo "before: $(cut -d' ' -f1-3 /proc/loadavg)" > $TMPDIR/load.txt
    burl-perf $TMPDIR/synth.burl 5 $out \
      "$(field small_id)" "$(field long_id)" "$(field word)" \
      "$(field long)" "long=$(field long)" "table=$(field table)" "todo=$(field todo)" "small=$(field small)"
    echo "after: $(cut -d' ' -f1-3 /proc/loadavg)" >> $TMPDIR/load.txt
    cp $TMPDIR/load.txt $TMPDIR/synth.json $out/
  ''
