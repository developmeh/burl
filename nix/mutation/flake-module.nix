# `checks.burl-mutation-selftest`: #532's gate, checking itself.
#
# ## Why a check at all
#
# The gate is made **entirely of refusals** -- a survivors file the tag
# will not cut without, a chain that refuses on a denominator that does
# not reconcile, a writer that refuses on a drifted site. There is no
# positive output to notice going wrong, so a guard that stopped working
# would look exactly like a guard that had nothing to say.
#
# `nix/arch/flake-module.nix` makes the same argument for the same kind
# of instrument: *a check needs a check when its finding is an absence.*
#
# ## The fileset is `mutation/` WHOLE, and that is deliberate
#
# Not `mutation/*.sh`. One selftest sources the other's subject, both
# read `.awk` files, and both need `fixtures/` and `OPERATOR_SET`. **An
# awk file dropped from the fileset would make this check pass while
# testing a different program** -- and this tree has produced two fileset
# surprises already: `burl-format` unions `../../ui` whole, and
# `burl-unreachable` includes `../ui/spec` entire. *"The source of a
# Crystal check is Crystal files"* is wrong twice here.
#
# It is also how the only comparable check is written: `burl-arch-selftest`
# copies `${../arch}` -- a whole directory rather than a fileset -- so
# this matches the tree's existing precedent rather than inventing a
# shape for the next reader to copy.
#
# **Nothing outside `mutation/` is needed**, which is the point of the
# synthetic fixture tree: `survivors.sh` opens the file every survivor
# row names, and `fixtures/tree/` supplies those rather than
# `backend/src`. A gate about `mutation/` that rebuilt on every source
# change would have a fileset that stopped describing its subject.
#
# ## Three sandbox facts, measured rather than assumed
#
#   - **`git` is not implicitly present.** Both selftests build a git
#     repo; without it in `nativeBuildInputs` they refuse.
#   - **`HOME` is unset** and git wants one.
#   - **there is no global identity**, so the selftest passes
#     `user.email` and `user.name` per commit.
#
# **`crystal` is an input since #532's entry fix**, and still nothing
# outside `mutation/` is: the entry cases build their own throwaway
# spec trees and ask the compiler what `crystal spec` would compile
# (`Dir["spec/**/*_spec.cr"]`), so the oracle for the generator is
# Crystal rather than this directory's idea of it. The REAL entries are
# compiled by `checks.burl-mutation-entry-backend` and `-ui`, beside the
# spec checks whose sources they share.
#
# **`util-linux` and `procps` too**, for `setsid` and `ps` in
# `mut_run_with_deadline`. Measured: without them the case that runs a
# command through it read status `127` -- command not found -- which is
# a fourth sandbox fact of the same kind as the three above.
#
# **`selftest-runner.sh` runs here too since lane-mutation-532b**, with
# `perl` for its `perl -i` edits. It holds the cases for
# `mut_assert_landed`, the reaper and the deadline, and it was written
# 15 minutes before this check (`cc789b7c`, `601c6d25`) and never added
# to it; nothing recorded why. Its cases need live processes and
# `setsid`, which `util-linux` and `procps` now supply, and it passes in
# the sandbox.
#
# **`mawk` since lane-mutmask.** lenovo-server, where the whole-tree run
# happens, has mawk 1.3.4 as its `awk`; this sandbox's `awk` is gawk.
# `selftest-gate.sh` reads every `mask.awk` fixture under both and
# fails, rather than skips, when mawk is missing.
#
# **Each selftest has a deadline** (lane-mutmask): a mask.awk whose
# occurrence counter never stops hung the gate in sites.awk with no
# output, and a check that never ends is not a red one. 600 s each for
# the gate (26 s measured) and the runner (~75 s); selftest-mutations.sh
# bounds its own baseline and every arm.
#
# The selftests were made to build their own repo rather than borrow the
# one they stand in precisely so this check can exist -- see the commit
# before this one. A sandbox gets git's tracked set and no `.git`, so the
# previous harness could not have run here at all: it would have taken
# its fallback and gone green against the wrong tree.
{ ... }:
{
  perSystem = { pkgs, ... }:
    {
      checks.burl-mutation-selftest =
        pkgs.runCommand "burl-mutation-selftest"
          { nativeBuildInputs = [ pkgs.git pkgs.crystal pkgs.util-linux pkgs.procps pkgs.perl pkgs.mawk ]; } ''
          cp -r ${../../mutation} mutation
          chmod -R u+w mutation
          export HOME=$TMPDIR
          timeout 600 bash mutation/selftest-gate.sh
          timeout 600 bash mutation/selftest-runner.sh
          timeout 600 bash mutation/selftest-sampler.sh
          # selftest-affine.sh reads the real source and spec trees (it refuses without them).
          mkdir -p tree/backend tree/ui
          cp -r ${../../backend/src} tree/backend/src
          cp -r ${../../backend/spec} tree/backend/spec
          cp -r ${../../ui/src} tree/ui/src
          cp -r ${../../ui/spec} tree/ui/spec
          AFFINE_TREE=$PWD/tree timeout 600 bash mutation/selftest-affine.sh
          bash mutation/selftest-mutations.sh
          touch $out
        '';
    };
}
