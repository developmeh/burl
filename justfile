# burl's runbook, as recipes instead of as prose.
#
# Nothing in this file is new. Every gate below is already written down
# somewhere -- CLAUDE.md, HANDOFF.md, a comment sitting directly above
# the code it protects -- and every one of them has still cost somebody
# an afternoon, because prose cannot fail a build. A paragraph that says
# "remember to `git add` first" is read once and obeyed for about a
# week; a recipe that refuses to start is obeyed forever. So the bar for
# a recipe here is not "wraps the command" -- `nix flake check` is
# already one word -- it is "makes the trap impossible, or makes it
# loud".
#
# Where the two conflict, loud wins. Several of these recipes could
# quietly do the right thing on your behalf (stage your files, re-record
# your goldens, reuse a fixture) and deliberately do not, because the
# difference between "it worked" and "it worked because something fixed
# it behind me" is the difference you need to see the next time it does
# not.
#
#
# GETTING `just`
#
# It is not assumed present, because it is not: this repo's dev shells
# did not carry it until the commit that added this file.
#
#     nix develop -c just --list           # the default dev shell now has it
#     nix shell nixpkgs#just -c just check # no shell, no flake, one command
#
# The second is the honest recommendation for a one-off. The two are not
# quite the same shell, either: `nix develop` exports `LD_LIBRARY_PATH`
# and `nix shell` does not, and `LD_LIBRARY_PATH` is one of the variables
# this project's notes blame for `nix run .#update-render-golden` failing
# with a GLX error about something else. So the shell that hands you
# `just` would be the shell that breaks the renderer -- which is why
# every recipe below that starts an Xvfb strips the environment itself
# rather than trusting the caller's shell hygiene, and why both entry
# points behave identically. See `strip` for what that claim survived
# when it was actually tested.

# Bare recipes get bash rather than sh, with `nounset` and `pipefail`,
# so a typo'd variable is an error rather than an empty string. Longer
# recipes carry their own `#!/usr/bin/env bash` shebang instead, which
# is what lets them use local variables and multi-line control flow at
# all -- just runs a non-shebang recipe one line per shell.
set shell := ["bash", "-uo", "pipefail", "-c"]

# A Crystal cache of this worktree's own, because the shared one is not
# safe to share (#541).
#
# `crystal spec` and `crystal run` link their executable to a SINGLE
# filename -- `~/.cache/crystal/crystal-run-spec.tmp`,
# `crystal-run-play.tmp` -- created and deleted per run, the same one
# for every worktree on the machine. The *object* caches beside it are
# per-worktree (`...-lane-517-clamp-backend-spec`), which is exactly why
# this survived a fleet that runs several lanes at once by design: the
# part anybody would think to check is the isolated part, and the
# executable is not.
#
# Measured 2026-09-13, six concurrent pairs of two trivial projects each
# naming itself in its one example. Three pairs went wrong:
#
#   - two died with `Text file busy (IO::Error)`, which Crystal wraps
#     into "Error: you've found a bug in the Crystal compiler. Please
#     open an issue" -- a message that sends you to GitHub rather than
#     to your neighbour;
#   - one was SILENT: project B compiled its own tree, executed A's
#     binary, printed A's example name and reported `1 examples, 0
#     failures`, exit 0. A green run measuring another worktree.
#
# Same test with this variable set per project: 0 of 8 pairs wrong. The
# three-of-six is the positive control, so the zero is a result rather
# than an absence.
#
# `nix develop -c` passes the environment through (measured, not
# assumed), so exporting it here covers every shard of `just spec` and
# both `crystal run` recipes without any of them mentioning it.
#
# **Outside the worktree on purpose.** A cache directory inside the tree
# would be untracked, and `just check` refuses on untracked files by
# design -- trading a collision for a permanently red gate is not a fix.
# It is keyed on the full path rather than the basename because two
# worktrees can share a basename under different parents, and it is
# persistent rather than per-run so incremental compilation still works.
#
# **What it does not reach:** a bare `crystal spec` typed in a plain
# shell, which is how #541 was found. Nothing the repo ships can set a
# variable in a shell it was never asked about; `just spec` is the
# covered loop and is the reason it exists. A `nix develop` shell is
# asked: every dev shell with Crystal in it sets this same value
# (nix/crystal-cache-hook.sh, checks.burl-devshell-crystal-cache).
export CRYSTAL_CACHE_DIR := env_var_or_default("XDG_CACHE_HOME", home_directory() / ".cache") / "burl-crystal" / replace(justfile_directory(), "/", "%")

# The environment the render entry points are given, rather than the one
# they happen to inherit.
#
# The documented trap: `nix run .#update-render-golden` with `DISPLAY`
# inherited "dies claiming Xvfb has no GLX, which is not the real
# problem" (HANDOFF.md), and the same session found `LD_LIBRARY_PATH`
# does it too, with the identical message.
#
#     Xvfb came up without the GLX extension; server log: ...
#
# **That does not reproduce on this tree, and the check was worth
# making.** Both apps were run here from inside `nix develop` with
# `DISPLAY=:0`, `XAUTHORITY` and the dev shell's `LD_LIBRARY_PATH` all
# inherited, and both started their own Xvfb and rendered normally.
# e79b224 is why: `softwareGlPreamble` used to start Xvfb only inside
# `if [ -z "$DISPLAY" ]`, so an inherited `DISPLAY` sent it down the
# host-GL path entirely, and it used a hardcoded `:99` that a desktop
# session can already have locked. That commit made the Xvfb
# unconditional and switched to `-displayfd`, which is exactly the shape
# of fix that retires a workaround without anybody noticing the
# workaround is retired.
#
# It is kept anyway, and the reasoning is worth being explicit about
# because "keep the incantation, nobody remembers why" is how a file
# like this rots. Four words of `env -u` buy: independence from which
# shell you typed `just` in (this matters -- see the header); immunity
# if that `DISPLAY` gate ever comes back; and one live caveat HANDOFF
# still records, that `-displayfd` "can silently pick `:0` if the
# environment already points at it", which an unset `DISPLAY` makes
# impossible rather than unlikely. What it is *not* is a fix for a bug
# that is currently there.
#
# Stripping rather than overriding, because the preamble sets every one
# of these correctly itself when they are absent; the only thing it
# cannot do is un-set something it did not set.
strip := "env -u DISPLAY -u LD_LIBRARY_PATH -u LIBGL_DRIVERS_PATH -u XAUTHORITY"

# What each recipe is for.
default:
    @"{{ just_executable() }}" --list --unsorted

# ---------------------------------------------------------------------

# The full gate: refuse on untracked files, then `nix flake check`, then
# print the counts.
#
# Three separate traps, none of which is obvious and all of which have
# been hit:
#
# 1. Nix's git source filter sees *tracked files only*. Modifications to
#    a tracked file are picked up from the working tree, which is why
#    this feels like it works -- but a brand new `foo_spec.cr` or a new
#    golden PNG is invisible to the sandbox, `crystal spec` never
#    compiles it, and the check passes on the strength of a file that
#    was never read. The suite reports the same green it reported
#    yesterday and means something weaker.
#
#    So the untracked list is a hard refusal rather than an implicit
#    `git add -A`. Staging on somebody's behalf writes to their index --
#    the thing they are about to build a commit out of -- and it hides
#    the very fact the gate exists to show. It also cannot tell a new
#    spec from a scratch file, and quietly committing the second is a
#    worse outcome than refusing to run. `git add -A` is one line in the
#    message below; the decision stays with the person who knows what
#    the files are.
#
#    Not covered, and worth knowing: a file matching a `.gitignore`
#    pattern is invisible to nix *and* to this gate. If a new spec ever
#    fails to run for no reason anybody can see, check
#    `git check-ignore -v` on it before checking anything else.
#
# 2. `nix flake check | tail` reports `tail`'s exit status. Every
#    invocation here redirects to a file and reads `$?` off the command
#    itself, then prints from the file -- so what you see and what the
#    recipe decided are the same fact.
#
# 3. Counts must be read out, never remembered. A commit in this repo
#    carries example and scenario counts that its own run never printed:
#    the derivations were cached, nix said nothing, and the numbers came
#    from a previous run's memory. They happened to be right. The fix is
#    `nix log`, which serves the log the cached derivation was *built*
#    with, so a cached check reports the same counts a fresh one does,
#    at no cost.
#
#    `--rebuild` is the tempting alternative, and is the wrong tool for
#    two reasons that do not depend on each other. It pays a full
#    rebuild of every check to re-derive numbers `nix log` already
#    holds. And it asks a different question -- *are these outputs bit
#    for bit reproducible* -- which is a real question and not this one.
#    Most of these checks `touch $out` and answer it vacuously;
#    `burl-ui-render` does not, its `$out` being a directory of
#    generated PNGs and per-scenario logs, so it can answer `no` on a
#    run where every scenario passed. A flag that can turn a green
#    check red is not a way to read a number off it.

# Gated: refuse on untracked files, show what each component would build, build it, print the counts.
# `just check` is the lane check and the merge gate; `just check ui backend` runs only those components.
# The components arrive as "$@", never pasted into the script (plan 281).
[positional-arguments]
check *COMPONENTS:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"

    untracked="$(git ls-files --others --exclude-standard)"
    if [ -n "$untracked" ]; then
      echo "refusing to run: nix cannot see these files, so nothing here would check them." >&2
      echo >&2
      printf '    %s\n' $untracked >&2
      echo >&2
      echo "Nix builds this flake from git's tracked set.  Edits to a file that is" >&2
      echo "already tracked do get picked up, which is what makes this feel like it" >&2
      echo "works -- but an untracked spec compiles nowhere, an untracked golden is" >&2
      echo "never compared, and the check passes anyway.  Track them, or remove them:" >&2
      echo >&2
      echo "    git add -A && just check" >&2
      echo "    git clean -n     # what would go, if they are scratch" >&2
      exit 1
    fi

    # Which tree this run verifies, named on every verdict below, green or
    # red (plan 281 slice 1, #427). A dirty tree is checked as it is --
    # nothing here refuses it or touches the tree or the index -- and the
    # verdict says so in words, with the recipe that checks HEAD itself.
    head="$(git rev-parse --short HEAD)"
    modified="$(git status --porcelain --untracked-files=no | wc -l | tr -d ' ')"
    if [ "$modified" -eq 0 ]; then
      tree="HEAD $head, clean"
    else
      files="files"; [ "$modified" -eq 1 ] && files="file"
      tree="HEAD $head, dirty ($modified tracked $files modified): this verdict describes the working tree, not HEAD; \`just check-commit\` checks HEAD itself"
    fi

    # Every check is in one component of nix/check-components.tsv, which
    # checks.burl-check-components proves. PlantUML's checks live in
    # legacyPackages.<system>.plantumlChecks, outside `checks`, so
    # `nix flake check` never builds them; this recipe builds them when
    # the dry run below says they changed (plan 281, CHECKSPLIT).
    tsv=nix/check-components.tsv
    all_components="$(sed -n 's/^# components: //p' "$tsv")"
    system="$(nix eval --raw --impure --expr builtins.currentSystem 2>/dev/null)"
    attr_of() {
      if [ "$2" = plantuml ]; then printf '.#plantumlChecks.%s' "$1"
      else printf '.#checks.%s.%s' "$system" "$1"; fi
    }
    checks_of() {
      grep -v '^#' "$tsv" | while IFS=$'\t' read -r n comp; do
        [ "$comp" = "$1" ] && printf '%s\n' "$n"
      done
    }
    # As arguments, not pasted in: pasting the parameter into the script ran
    # what it was given as shell, so `just check '$(cmd)'` ran cmd, and an argument
    # that expanded to nothing left no component named, which is a full
    # check, run here rather than through the build wrapper (plan 281).
    requested=("$@")
    for c in "${requested[@]}"; do
      case " $all_components " in
        *" $c "*) ;;
        *) echo "no component named '$c'.  The components are: $all_components" >&2; exit 2 ;;
      esac
    done
    if [ "${#requested[@]}" -gt 0 ]; then shown=("${requested[@]}"); else read -ra shown <<<"$all_components"; fi

    # What runs is what changed, and nix decides it: a derivation whose
    # inputs are unchanged is already in the store and is not rebuilt, so
    # an untouched component costs nothing (Paul, 2026-10-31: "full check
    # is not needed on merge if we didnt touch it dont test it"). This
    # table shows that selection before anything builds. A dry run that
    # fails to evaluate prints FAILED, never 0: a 0 there would read as
    # "untouched" (plan 281, CHECKSPLIT).
    echo "to build, by component (nix's dry run; 0 = untouched, already in the store):"
    declare -A to_build
    for c in "${shown[@]}"; do
      targets=()
      while read -r n; do targets+=("$(attr_of "$n" "$c")"); done < <(checks_of "$c")
      if dry="$(nix build --dry-run --no-link "${targets[@]}" 2>&1)"; then
        to_build[$c]="$(printf '%s\n' "$dry" | grep -cE '^ +/nix/store/[^ ]+\.drv$')"
        printf '  %-9s %4s\n' "$c" "${to_build[$c]}"
      else
        to_build[$c]=FAILED
        printf '  %-9s %4s   the dry run did not evaluate; the build below says why\n' "$c" FAILED
      fi
    done
    echo

    log="$(mktemp -t burl-flake-check-XXXXXXXX.log)"
    echo "logs  ->  $log"
    echo "(minutes, and CPU-hungry; another worktree running the same thing"
    echo " shares the store and doubles the wall clock, not the work)"
    # Printed here because this is the moment somebody is about to spend
    # the minutes, and because `just spec` being green is no evidence
    # about either of these -- `crystal spec` neither lints nor reads
    # the formatter (#452).
    echo "(cheaper first, and blind spots of the fast loop: \`just lint\` and"
    echo " \`just format-check\`, about a second each)"
    echo

    # The limit on this box is memory, not cores. Before the CHECKMEM fixes,
    # quiet-box full checks measured, by max-jobs: 14 (nix.conf) 1762 s and
    # 28.5 GiB peak used; 4: 1733 s, 21.1 GiB; 2: 2127 s, 16.7 GiB (plan
    # 281, 2026-10-30). So the default is 4. BURL_CHECK_JOBS overrides it,
    # and set but empty leaves nix's own setting. BURL_CHECK_CORES, when
    # set, is passed as --cores.
    jobs="${BURL_CHECK_JOBS-4}"
    cores="${BURL_CHECK_CORES-}"
    limits=()
    [ -n "$jobs" ] && limits+=(--max-jobs "$jobs")
    [ -n "$cores" ] && limits+=(--cores "$cores")
    # On an ssh-ng store, the desk-pinned route (burl-route sets `store =`
    # in NIX_CONFIG), none of these reach the daemon: the client forwards
    # no setting (see rounds, below), and the builder's own nix.conf
    # decides. So the line names that instead, asked of the builder key's
    # read-only `limits` (plan 281, SSHNG-LIMITS), or says why it could
    # not. The flags are still passed; they do no harm.
    store="$(timeout 20 nix config show store 2>/dev/null)"
    case "$store" in
      ssh-ng://*)
        sshhost="${store#ssh-ng://}"; sshhost="${sshhost%%\?*}"; sshhost="${sshhost%%/*}"
        sshargs=(-o BatchMode=yes -o ConnectTimeout=10)
        case "$store" in
          *'?'*ssh-key=*) sshkey="${store#*ssh-key=}"; sshargs+=(-i "${sshkey%%&*}" -o IdentitiesOnly=yes) ;;
        esac
        ans="$(timeout 30 ssh "${sshargs[@]}" "$sshhost" limits 2>&1)"; arc=$?
        if [ ${#limits[@]} -gt 0 ]; then unforwarded="an ssh-ng store takes no client setting, so ${limits[*]} does not reach it"; else unforwarded="an ssh-ng store takes no client setting"; fi
        if [ $arc -eq 0 ] && [[ $ans =~ ^max-jobs\ [0-9]+\ cores\ [0-9]+$ ]]; then
          echo "limits: ${sshhost#*@}'s own nix.conf, $ans ($unforwarded)"
        else
          if [[ $ans == *"this key runs only"* ]]; then why="its burl-boxd has no limits verb (nix/deskbox/install.sh boxd installs one)"
          elif [ $arc -eq 124 ]; then why="no answer in 30 s"
          elif [ -n "$ans" ]; then why="ssh exited $arc: ${ans%%$'\n'*}"
          else why="ssh exited $arc"
          fi
          echo "limits: ${sshhost#*@}'s own nix.conf, unread: $why ($unforwarded)"
        fi ;;
      *) echo "limits: ${limits[*]:-none, so nix.conf max-jobs and cores}" ;;
    esac

    # With no argument, the burl set runs as `nix flake check`, which also
    # evaluates every other flake output, and PlantUML's set is built only
    # when its dry run above was not 0. Named components are built with
    # `nix build`. Either way, `built` holds the checks `nix build` is run
    # on, which its verdict below names.
    comp_of() { grep -v '^#' "$tsv" | awk -F'\t' -v n="$1" '$1 == n { print $2 }'; }

    # Each named check's derivation, as `name<TAB>drv` lines: one eval per
    # attribute set, never one per check, because on the desk-pinned route
    # every nix call opens an ssh connection (about ten seconds, measured).
    drvs_of() {
      local n set
      local -A names_in=()
      for n in "$@"; do
        if [ "$(comp_of "$n")" = plantuml ]; then set=".#plantumlChecks"; else set=".#checks.$system"; fi
        # As a Nix string: a check's name may hold a quote (CHECKQUOTE),
        # and a backslash, a double quote or a dollar would end or splice it.
        names_in[$set]+=" \"$(printf '%s' "$n" | sed -E 's/[\\"$]/\\&/g')\""
      done
      for set in "${!names_in[@]}"; do
        timeout 280 nix eval --raw --apply \
          "cs: builtins.concatStringsSep \"\\n\" (map (n: n + \"\\t\" + cs.\${n}.drvPath) [${names_in[$set]} ])" \
          "$set" 2>/dev/null
        echo
      done
    }

    # Build the named checks again, round after round, until every one has
    # a verdict (plan 281, CHECKALL). It sets r_failed (the checks that
    # failed), r_deps (failed derivations that are no check, only a
    # dependency of one) and r_noverdict, and returns 0 when every check
    # it was given either passed or is in r_failed.
    #
    # Why rounds, when nix has --keep-going: **an ssh-ng store drops it.**
    # nix's SSHStore::setOptions is empty (src/libstore/ssh-store.cc, nix
    # 2.34.8: "TODO Add a way to explicitly ask for some options to be
    # forwarded"), so no client setting reaches the remote daemon, which
    # keeps its own `keep-going = false` and stops at the first failure.
    # That is the desk-pinned route (store = ssh-ng://...). Measured
    # 2026-12-05 on a scratch flake of one failing check and four passing
    # ones, each passing check waiting on a 5 s derivation so the failure
    # always came first: on the desk's store, `nix flake check
    # --keep-going` and `nix build --keep-going` alike built the failure
    # and none of the four (each probed with `nix path-info --store`); on
    # the laptop's own store the same flake built all four. Three red
    # batch checks that day each named one failure for this reason.
    #
    # So each round leaves out every check already named and builds the
    # rest: a passing check is in the store after its first build and is
    # not built again, and a round that fails names at least one new
    # check, or the loop stops and says which checks have no verdict.
    # Where --keep-going does work, the first round finds everything
    # already built, and costs an evaluation.
    rounds() {
      local base="$1"; shift
      local rest=("$@") round=0 rlog rc d n hit
      local -a targets new
      local -A gone
      r_failed=(); r_deps=(); r_noverdict=()
      while [ "${#rest[@]}" -gt 0 ]; do
        round=$((round + 1))
        rlog="${base%.log}-round$round.log"
        # `logs  ->` is what the stall watchdog follows (burl-route, internal/stall).
        echo "logs  ->  $rlog"
        echo "round $round: building the ${#rest[@]} check(s) with no verdict yet"
        targets=()
        for n in "${rest[@]}"; do targets+=("$(attr_of "$n" "$(comp_of "$n")")"); done
        nix build --no-link --keep-going --print-build-logs "${limits[@]}" "${targets[@]}" >"$rlog" 2>&1
        rc=$?
        if [ "$rc" -eq 0 ]; then
          echo "round $round: exit 0, all ${#rest[@]} built"
          return 0
        fi
        # `nix build` names a failed derivation, never an attribute, and it
        # does name a check whose dependency failed (`Reason: 1 dependency
        # failed`), which `nix flake check` on the same route did not.
        drvs_of "${rest[@]}" >"$rlog.drvs"
        new=()
        while IFS= read -r d; do
          hit="$(awk -F'\t' -v d="$d" '$2 == d { print $1 }' "$rlog.drvs")"
          if [ -n "$hit" ]; then
            while IFS= read -r n; do new+=("$n"); done <<<"$hit"
          else
            r_deps+=("$(basename "$d" | sed -E 's/^[a-z0-9]{32}-//; s/\.drv$//')")
          fi
        done < <(grep -oE "^error: Cannot build '/nix/store/[^']+\.drv'" "$rlog" \
          | sed -E "s|^error: Cannot build '||; s|'$||" | sort -u)
        if [ "${#new[@]}" -eq 0 ]; then
          echo "round $round: nix build exited $rc and named none of them"
          r_noverdict=("${rest[@]}")
          return 1
        fi
        echo "round $round: ${#new[@]} failed"
        r_failed+=("${new[@]}")
        gone=()
        for n in "${new[@]}"; do gone[$n]=1; done
        targets=("${rest[@]}")
        rest=()
        for n in "${targets[@]}"; do [ -n "${gone[$n]:-}" ] || rest+=("$n"); done
      done
      return 0
    }

    flake=0
    built=()
    if [ "${#requested[@]}" -eq 0 ]; then
      flake=1
      if [ "${to_build[plantuml]}" = 0 ]; then
        echo "plantuml: 0 to build, skipped"
      else
        while read -r n; do built+=("$n"); done < <(checks_of plantuml)
      fi
    else
      for c in "${requested[@]}"; do
        while read -r n; do built+=("$n"); done < <(checks_of "$c")
      done
    fi

    # The perf checks first, with the builder to themselves (plan 281,
    # PERF-QUIET-B'). On a shared builder, load moves the perf gate's
    # timings more than most changes do (PERF-READLARGE, 2026-12-08), and a
    # batch's own 8-wide builds would run beside it. So when the gate is in
    # this run's set, its inputs are built first, unquiet, and then the two
    # perf checks alone under `burl-route quiet`, which takes every other
    # lock of the builder this run holds, waiting up to
    # BURL_PERF_QUIET_WAIT s (1800) for their runs to end; past that it runs
    # them unquiet and says so, and perf/budgets.tsv's load lines do the
    # rest. The verdict here is the gate's: a FAIL in the window stays red
    # whatever the build below does (nix keeps no failure, so it builds the
    # gate again, unquiet).
    quiet_verdict="" quiet_load="" quiet_ran=""
    # Measured in the window only when the harness (burl-perf-gate-run)
    # was built there; otherwise both perf checks came from the store, and
    # their load is an earlier run's, which the line must not call quiet.
    perf_quiet_line() {
      [ -n "$quiet_verdict" ] || return 0
      if [ -n "$quiet_ran" ]; then
        echo "perf gate, quiet window (start load ${quiet_load:-unread}): $quiet_verdict"
      else
        echo "perf gate, from the store (measured at load ${quiet_load:-unread} by an earlier run, not in this window): $quiet_verdict"
      fi
    }
    perf_in=0
    if [ "$flake" = 1 ]; then
      grep -v '^#' "$tsv" | cut -f1 | grep -qx burl-perf-gate && perf_in=1
    elif printf '%s\n' "${built[@]}" | grep -qx burl-perf-gate; then
      perf_in=1
    fi
    if [ "$perf_in" = 1 ]; then
      echo "perf: building its inputs, then the perf checks with the builder to themselves..."
      # `logs  ->` is what the stall watchdog follows (burl-route,
      # internal/stall): a log it is not told about is silence, and a long
      # input build or wait for the window there got a real run killed
      # (2026-12-08). The window also says every 5 min that it still waits.
      ilog="${log%.log}-perf-inputs.log" qlog="${log%.log}-perf-quiet.log"
      echo "logs  ->  $ilog"
      echo "logs  ->  $qlog"
      : >"$qlog"
      nix build --no-link --print-build-logs "${limits[@]}" ".#burl-perf" ".#burl-perf-synth" \
        >"$ilog" 2>&1 || echo "perf: its inputs did not all build ($ilog); the window builds what is left"
      qcmd=(nix build --no-link --print-build-logs "${limits[@]}" "$(attr_of burl-perf ui)" "$(attr_of burl-perf-gate ui)")
      qroute="${BURL_ROUTE:-$HOME/.local/state/burl-route/burl-route/bin/burl-route}"
      qstatus=0
      if [ ! -x "$qroute" ]; then
        echo "burl-route quiet: no burl-route at $qroute; the perf checks build unquiet" >"$qlog"
        "${qcmd[@]}" >>"$qlog" 2>&1 || qstatus=$?
      # A burl-route from before `quiet` answers usage (exit 64), which must
      # not read as the gate failing: asked first, with a command that
      # cannot fail, so this recipe can land before that binary does.
      elif ! BURL_ROUTE_LOCK= "$qroute" quiet -- true >/dev/null 2>&1; then
        echo "burl-route quiet: $qroute has no quiet (deploy this revision's burl-route); the perf checks build unquiet" >"$qlog"
        "${qcmd[@]}" >>"$qlog" 2>&1 || qstatus=$?
      else
        "$qroute" quiet --wait "${BURL_PERF_QUIET_WAIT:-1800}" -- "${qcmd[@]}" >"$qlog" 2>&1 || qstatus=$?
      fi
      # The window's lines and the holders it names under them ("  <lock>: ").
      grep -E '^(burl-route quiet: |  [A-Za-z][A-Za-z0-9-]*[0-9]+: )' "$qlog" | sed 's/^/  /'
      # The window's start load: the harness's own machine line, which
      # checks.burl-perf keeps in its summary.txt.
      perf_out="$(timeout 280 nix eval --raw "$(attr_of burl-perf ui).outPath" 2>/dev/null)"
      quiet_load="$(timeout 280 nix store cat "$perf_out/summary.txt" 2>/dev/null | sed -n 's/^# machine: .*, load \([0-9.]*\) .*/\1/p' | head -1)"
      grep -E '^burl-perf-gate> (FAIL|FLAKY|WARN|gate:)' "$qlog" | sed 's/^burl-perf-gate> /  /'
      if [ "$qstatus" = 0 ]; then quiet_verdict="PASS"; else quiet_verdict="FAIL (exit $qstatus; $qlog)"; fi
      grep -qE "^building '/nix/store/[^']*-burl-perf-gate-run\.drv'" "$qlog" && quiet_ran=1
      perf_quiet_line
    fi

    # No pipe. The status below is nix's; with `| tee` it would be
    # tee's, which is 0 essentially always.
    status=0
    if [ "$flake" = 1 ]; then
      nix flake check --keep-going --print-build-logs "${limits[@]}" >"$log" 2>&1
      status=$?
    fi
    bstatus=0
    # The first round's log, which the messages below name.
    blog="${log%.log}-build-round1.log"
    bcomplete=1
    if [ "${#built[@]}" -gt 0 ]; then
      rounds "${log%.log}-build.log" "${built[@]}" || bcomplete=0
      b_failed=("${r_failed[@]}"); b_deps=("${r_deps[@]}"); b_noverdict=("${r_noverdict[@]}")
      [ "${#b_failed[@]}" -gt 0 ] || [ "$bcomplete" = 0 ] && bstatus=1
    fi

    if [ "$bstatus" -ne 0 ]; then
      if [ "${#b_failed[@]}" -gt 0 ]; then
        echo "--- every check that failed in the nix build ---"
        printf '    %s\n' "${b_failed[@]}"
        if [ "${#b_deps[@]}" -gt 0 ]; then
          echo "--- dependencies that failed (no check themselves; a check above needs them) ---"
          printf '    %s\n' "${b_deps[@]}" | sort -u
        fi
      fi
      if [ "$bcomplete" = 1 ]; then
        echo "--- every other check built and passed, so this list is complete ---"
      elif [ "${#b_failed[@]}" -gt 0 ]; then
        echo "--- this list is NOT complete: ${#b_noverdict[@]} check(s) have no verdict, because the last round failed without naming any of them ---"
        printf '    %s\n' "${b_noverdict[@]}"
        echo "    The last round's log says why:  grep -n '^error:' ${log%.log}-build-round*.log"
      else
        # As for `nix flake check` below: an empty list from a red run is
        # the pattern gone stale, never "nothing failed".
        echo "--- WHICH checks failed could NOT be determined ---"
        echo "    nix build exited non-zero and no line matched; the names are in the log:"
        echo
        echo "        grep -n '^error:' $blog"
        # The usual cause is an evaluation error. nix build evaluates every
        # target before it builds any, and --keep-going does not cover
        # evaluation, so nothing was built: a component whose own checks
        # are fine has no verdict either (measured by burl-support on nix
        # 2.34.8: one eval break under mod left repo's 2 unbuilt).
        echo
        echo "--- components with NO verdict (most likely an evaluation error stopped nix build before it built any) ---"
        for n in "${built[@]}"; do comp_of "$n"; done | awk '!seen[$0]++ { print "    " $0 }'
      fi
      echo
      echo "--- last 40 lines of $blog ---"
      tail -n 40 "$blog"
      echo
      echo "nix build FAILED (exit $bstatus) -- $tree.  Full log: $blog"
      [ "$status" -eq 0 ] && exit "$bstatus"
      echo
    fi

    if [ "$status" -ne 0 ]; then
      # Both phrasings, anchored to the start of a line (#524).
      #
      # nix 2.31.5 says `error: Cannot build '<drv>'.`; this used to read
      # only `builder for '<drv>' failed`, and against a real 2.31.5
      # failure log that pattern matched **zero** times -- so the heading
      # below printed over an empty list while asserting the list was
      # complete. The drv path is what the two messages share, so this
      # anchors on that rather than on a trailing word. `error: ` is
      # optional because no log of the old form survives on this box to
      # read the prefix off, and covering both costs nothing.
      #
      # **The `^` is load-bearing rather than tidiness.**
      # `--print-build-logs` interleaves every check's own output, and nix
      # quotes a failing builder's last lines back at you under
      # `Last N log lines:` -- so a check whose output contains this
      # phrase makes an unanchored grep name a derivation that never ran.
      # HANDOFF.md holds the phrase verbatim, and its own note on this
      # asks for the anchor and predates this recipe. Measured: a builder
      # printing `error: Cannot build '<fabricated drv>'` yields two names
      # unanchored and one anchored.
      #
      # **nix 2.34.8 names the check itself, and that is read first**
      # (plan 281; measured 2026-10-14 on that nix, against a red full
      # check and a flake of four failing checks and one passing). Each
      # failed check gets exactly one line,
      #   error: failed to build attribute 'checks.<system>.<name>', build of ...
      # and nothing else does: a failing *dependency* of a check gets its
      # own `error: Cannot build '<dep>'` too, which the older pattern
      # below reads as a check that does not exist, and a check whose
      # derivation is named unlike its attribute is only named right this
      # way. The quoted builder output nix interleaves starts `<drv>> ` or
      # `       > `, so the `^` keeps it out, as above. The name ends at
      # the `', build of '` that follows it, not at the next quote, since
      # a check's name may hold one (`it's` would otherwise print as `it`).
      attrs="$(grep -E "^error: failed to build attribute '.+', build of '" "$log" \
        | sed -E "s|^error: failed to build attribute '(.*)', build of '.*$|\1|; s|^|    |" | sort -u)"
      # A check that fails to *evaluate* is never built (the others still
      # are: measured, the four build failures were named beside it); its
      # trace's first frame names it, indented:
      #   … while checking the derivation 'checks.<system>.<name>'
      # `[^ >]+` stands for the ellipsis, so the locale grep runs under
      # cannot change what matches, and is never a quoted builder line's `>`.
      # The frame's closing quote ends the line, so the name runs to it.
      evals="$(grep -oE "^ +[^ >]+ while checking the derivation '.+'$" "$log" \
        | sed -E "s|^.* while checking the derivation '||; s|'$||; s|^|    |" | sort -u)"
      failed="$(grep -oE "^(error: )?(builder for|Cannot build) ./nix/store/[a-z0-9]+-[^']+\.drv" "$log" \
        | sed -E "s|.*/nix/store/[a-z0-9]+-||; s|\.drv$||; s|^|    |" | sort -u)"

      # nix flake check on an ssh-ng store stops at the first failure
      # whatever --keep-going says, and names no check whose dependency
      # failed (see rounds, above). So every check it did not name is built
      # again in rounds, until each has a verdict, and the list below says
      # whether it is complete rather than assuming so.
      prefix="checks.$system."
      fcomplete=0
      all="$(timeout 280 nix eval --raw --apply \
        'cs: builtins.concatStringsSep "\n" (builtins.attrNames cs)' ".#checks.$system" 2>/dev/null)"
      r_failed=(); r_deps=(); r_noverdict=()
      if [ -n "$all" ]; then
        declare -A named=()
        while IFS= read -r a; do
          a="${a#    }"
          [ -n "$a" ] && named[${a#"$prefix"}]=1
        done <<<"$attrs"$'\n'"$evals"
        rest=()
        while IFS= read -r n; do
          [ -n "$n" ] && [ -z "${named[$n]:-}" ] && rest+=("$n")
        done <<<"$all"
        rounds "$log" "${rest[@]}" && fcomplete=1
        if [ "${#r_failed[@]}" -gt 0 ]; then
          attrs="$( { printf '%s\n' "$attrs"; printf "    $prefix%s\n" "${r_failed[@]}"; } | grep -v '^$' | sort -u)"
        fi
      fi

      if [ -n "$attrs" ] || [ -n "$evals" ]; then
        if [ -n "$attrs" ]; then
          echo "--- every check that failed, by flake attribute ---"
          printf '%s\n' "$attrs"
        fi
        if [ -n "$evals" ]; then
          echo "--- every check that failed to evaluate ---"
          printf '%s\n' "$evals"
        fi
        if [ "${#r_deps[@]}" -gt 0 ]; then
          echo "--- dependencies that failed (no check themselves; a check above needs them) ---"
          printf '    %s\n' "${r_deps[@]}" | sort -u
        fi
        if [ "$fcomplete" = 1 ]; then
          echo "--- every other check built and passed, so this list is complete ---"
        elif [ -n "$all" ]; then
          echo "--- this list is NOT complete: ${#r_noverdict[@]} check(s) have no verdict, because the last round failed without naming any of them ---"
          printf '    %s\n' "${r_noverdict[@]}"
          echo "    The last round's log says why:  grep -n '^error:' ${log%.log}-round*.log"
        else
          echo "--- this list may NOT be complete: the checks' names did not evaluate, so the checks nix flake check left unbuilt were not built again ---"
        fi
      elif [ -n "$failed" ]; then
        # A nix that names no attribute (2.31.5, #524): the derivations
        # that failed, which can include a dependency that is not a check.
        echo "--- every derivation that failed (this nix names no flake attribute) ---"
        printf '%s\n' "$failed"
      elif [ "$fcomplete" = 1 ]; then
        # Every check has a verdict and none failed, so what failed is
        # another flake output: nix flake check evaluates them all.
        echo "--- every check built and passed: what failed is not a check ---"
        echo "    nix flake check exited $status.  The error is in the log:"
        echo
        echo "        grep -n '^error:' $log"
      else
        # A red run with an empty enumeration is a contradiction, and this
        # recipe is the only thing positioned to notice it. Printing the
        # heading over nothing is worse than printing no heading at all:
        # it asserts the empty list is exhaustive, and a reader takes it
        # as "the check failed and no derivation did", which is not a
        # state that exists.
        #
        # Widening the pattern above fixes today's wording. This is the
        # half that survives nix changing it again.  #524 is what that
        # costs: HANDOFF.md recorded nix saying `Cannot build` on 2026-09-06,
        # which is the same day this pattern landed saying `builder for`.
        echo "--- WHICH checks failed could NOT be determined ---"
        echo "    nix exited $status and no failing derivation matched the"
        echo "    pattern this recipe greps for.  Read that as the pattern"
        echo "    having gone stale against $(nix --version 2>/dev/null)"
        echo "    -- never as 'nothing failed'.  The names are in the log:"
        echo
        echo "        grep -n '^error:' $log"
        if [ "${#r_noverdict[@]}" -gt 0 ]; then
          echo
          echo "--- ${#r_noverdict[@]} check(s) have NO verdict: building them again failed without naming any ---"
          printf '    %s\n' "${r_noverdict[@]}"
        fi
      fi
      echo
      echo "--- last 40 lines of $log ---"
      tail -n 40 "$log"
      echo
      perf_quiet_line
      echo "nix flake check FAILED (exit $status) -- $tree.  Full log: $log"
      # Deliberately no counts here.  A count from a red run is a
      # number nobody should be quoting anywhere.
      exit "$status"
    fi

    if [ "$bstatus" -ne 0 ]; then perf_quiet_line; exit "$bstatus"; fi
    [ "$flake" = 1 ] && echo "nix flake check: exit 0 -- $tree"
    [ "${#built[@]}" -gt 0 ] && echo "nix build of ${#built[@]} check(s): exit 0 -- $tree"
    # A FAIL in the quiet window is the gate's verdict. The build above
    # took the gate again, unquiet (nix keeps no failure), and its pass
    # cannot clear it (PERF-QUIET-B').
    perf_quiet_line
    case $quiet_verdict in
      FAIL*)
        echo "perf gate FAILED in its quiet window (start load ${quiet_load:-unread}); the unquiet build after it does not change that -- $tree"
        exit 1 ;;
    esac
    # Before the header, not after: this prints nix's "Git tree is dirty"
    # warning on stderr, and a warning landing in the middle of a table of
    # numbers looks like it is about one of them.
    names=""
    if [ "$flake" = 1 ]; then
      names="$(nix eval --raw --apply \
        'cs: builtins.concatStringsSep "\n" (builtins.attrNames cs)' \
        ".#checks.$system")"
    fi
    names="$(printf '%s\n' $names "${built[@]}")"

    # The perf gate's verdict is read here, on the host, not in its check:
    # inside the sandbox an outsider's machine with no rows in
    # perf/budgets.tsv and one of our builders whose key moved look the
    # same. A maintainer -- burl's builders config present,
    # $BURL_BUILDERS or ~/.config/burl/builders.toml -- gets red for an
    # unjudged gate; anyone else gets a NOT JUDGED line naming the file
    # looked for, and no red (perf/unjudged.sh; plan 1509, ruled by
    # burl-coordinator 2026-11-20). Before the counts, so a red run prints
    # none. **The hole, accepted:** a bare `nix flake check` skips this
    # recipe, so a maintainer running it directly sees an unjudged gate
    # as green, as it already skips the untracked-file refusal above.
    #
    # The output is found by evaluating its path and asking the store for
    # it, never by building it again: a `nix build` here would re-run the
    # whole perf harness on this host, silently, if the output were gone
    # (a GC between the check and this line), and judge this host instead.
    # Every nix call follows the store burl-route pins under a reservation
    # (the box's), and so does perf/unjudged.sh's read (burl-support2).
    #
    # **Progress, and a bound on every call (plan 281, DESKCOUNTS).** On the
    # desk-pinned route each nix call opens an ssh connection (about ten
    # seconds, measured), and this step twice wrote nothing for twenty
    # minutes and was killed by the stall guard after "nix flake check: exit
    # 0". Every call below is cut off at 280 s, so a hung one becomes a
    # message instead of silence, and each step says it is starting: no
    # step goes more than five minutes without a line in the log.
    if printf '%s\n' $names | grep -qx burl-perf-gate; then
      echo "perf gate: reading its verdict (each nix call is cut off at 280 s)..."
      gate_out="$(timeout 280 nix eval --raw "$(attr_of burl-perf-gate ui).outPath" 2>/dev/null)"
      if [ -z "$gate_out" ] || ! timeout 280 nix path-info "$gate_out" >/dev/null 2>&1; then
        echo "perf gate: built, but its output ${gate_out:-(path not evaluated)} is not in the store, so whether it judged anything is unknown" >&2
        exit 2
      fi
      ustatus=0
      timeout 280 bash perf/unjudged.sh "$gate_out" || ustatus=$?
      [ "$ustatus" -eq 124 ] && echo "perf gate: its verdict read was cut off at 280 s, so whether it judged anything is unknown" >&2
      [ "$ustatus" -ne 0 ] && exit "$ustatus"
    fi

    echo
    # The table lives in nix/deskbox/check-counts.sh so a spec can feed it
    # logs (checks.burl-check-counts). It names every check whose counts it
    # could not read, and marks the total INCOMPLETE (plan 281, DESKLOG).
    count_args=()
    for name in $names; do
      count_args+=("$name=$(attr_of "$name" "$(comp_of "$name")")")
    done
    # Where each row came from (plan 281 slice 1, #515): `built in this run`
    # when nix's own `building '<drv>'` line for the check's derivation is
    # in this run's log, `from the store` otherwise. Read off the log, not
    # inferred from whether counts were found -- "no counts in this log" is
    # the table's own separate fact. The derivation paths come from one
    # eval over the flake's checks, and one per attribute set for the
    # checks built by name (drvs_of), never one per check: on the
    # desk-pinned route each nix call is an ssh connection, and one per
    # check, printing nothing, ran a `just check ui` past the stall
    # watchdog's 20 min (plan 281, COUNTS-EVAL, 2026-12-08).
    # `nix eval --raw` ends with no newline, so the read keeps the last line.
    echo "counts: reading each check's derivation path (each nix call is cut off at 280 s)..."
    built_drvs="$(cat "$log" "$blog" 2>/dev/null | grep -oE "^building '/nix/store/[^']+\.drv'" \
      | sed -E "s|^building '||; s|'$||" | sort -u)"
    declare -A drv_of
    if [ "$flake" = 1 ]; then
      while IFS=$'\t' read -r n d || [ -n "$n" ]; do
        [ -n "$n" ] && drv_of[$n]="$d"
      done < <(timeout 280 nix eval --raw --apply \
        'cs: builtins.concatStringsSep "\n" (map (n: n + "\t" + cs.${n}.drvPath) (builtins.attrNames cs))' \
        ".#checks.$system" 2>/dev/null)
    fi
    if [ "${#built[@]}" -gt 0 ]; then
      while IFS=$'\t' read -r n d || [ -n "$n" ]; do
        [ -n "$n" ] && drv_of[$n]="$d"
      done < <(drvs_of "${built[@]}")
    fi
    # The run's own log holds the log of each check built in it, and the
    # pinned store holds none (an ssh-ng store has no log operation), so
    # check-counts.sh reads those from the files named here. Cached checks
    # have no log anywhere on this route and are named unreadable.
    counts_drvs="${log%.log}-counts.drvs"
    for n in "${!drv_of[@]}"; do printf '%s\t%s\n' "$n" "${drv_of[$n]}"; done >"$counts_drvs"
    export BURL_COUNTS_DRVS="$counts_drvs" BURL_COUNTS_RUNLOGS="$log $blog"
    # A pipe, not a capture: each row reaches the log as it is read
    # (plan 281, DESKCOUNTS). The script's own status is PIPESTATUS[0].
    bash nix/deskbox/check-counts.sh "$system" "${count_args[@]}" | while IFS= read -r line; do
      n="$(printf '%s' "$line" | sed -nE 's/^  ([A-Za-z0-9._-]+)  .*/\1/p')"
      if [ -n "$n" ] && [ -n "${drv_of[$n]:-}" ]; then
        if printf '%s\n' "$built_drvs" | grep -qxF "${drv_of[$n]}"; then
          line="$line   [built in this run]"
        else
          line="$line   [from the store]"
        fi
      fi
      printf '%s\n' "$line"
    done
    exit "${PIPESTATUS[0]}"


# `just check` on a commit, never on this working tree (plan 281 slice 2,
# #427). REF is HEAD unless named -- a branch, a sha, a merge commit.
#
# A detached worktree of REF is made in a temporary directory, the
# commit's OWN `check` recipe runs there (its `cd {{ justfile_directory() }}`
# would put the caller's recipe back in the caller's tree), and the worktree
# is removed on every way out: success, failure, Ctrl-C and SIGTERM. So an
# unstaged edit here is not what is checked, and the verdict names REF's
# sha and `clean`. Nothing is routed differently from `just check`: no
# build slot, box or builder is chosen here, and the environment goes
# through untouched, so `burl-buildslot.sh ... just check-commit` routes
# exactly as `... just check` does. nix's store is content-addressed, so a
# commit that equals the working tree costs about an eval (#427, recalled).
[doc("just check on a commit (HEAD by default), in a worktree of its own that is removed on every exit; never this working tree")]
[positional-arguments]
check-commit REF="HEAD" *COMPONENTS:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"
    ref="${1:-HEAD}"
    shift || true
    if ! sha="$(git rev-parse --verify --quiet "$ref^{commit}")"; then
      echo "no commit named '$ref'" >&2
      exit 2
    fi
    dir="$(mktemp -d -t burl-check-commit-XXXXXXXX)"
    tree="$dir/tree"
    cleanup() {
      # A second SIGTERM can arrive while this runs (a supervisor repeating
      # it), and a signal sent to the group reaches `git` as well as this
      # shell. Ignored signals are inherited across exec, so ignoring them
      # here keeps every step below from being cut off; a half-done cleanup
      # leaves the worktree or the directory behind.
      trap '' TERM INT HUP
      git worktree remove --force "$tree" >/dev/null 2>&1
      rm -rf "$dir"
      git worktree prune
    }
    # EXIT covers a Ctrl-C: a SIGINT that kills the child `just` makes this
    # shell exit as interrupted, and its EXIT trap runs (measured: the
    # spec's Ctrl-C case holds with no INT trap). A SIGTERM does not, so it
    # is turned into an exit (measured: without this, a worktree is left).
    trap cleanup EXIT
    # The handler ignores further signals before it does anything else: a
    # repeat arriving while the shell unwinds to its EXIT trap would
    # otherwise kill it with the cleanup not yet begun (measured on the
    # build box: 3 of 150 double-SIGTERM runs, the trap printed 2-3 times
    # and no cleanup line followed).
    trap 'trap "" TERM INT HUP; exit 143' TERM
    if ! git worktree add --quiet --detach "$tree" "$sha"; then
      echo "could not make a worktree of $ref" >&2
      exit 1
    fi
    echo "checking commit $(git rev-parse --short "$sha") ($ref) in a worktree of its own: $tree"
    echo "(this working tree is not what is checked, and is not touched)"
    echo
    just --justfile "$tree/justfile" check "$@"
# ---------------------------------------------------------------------
# The local Crystal loop: `just spec [todotxt|plantuml|raylib-widgets|raylib-compose|burl-otel|backend|ui] [args]`.
#
# Not a substitute for `just check` -- it runs against this checkout's
# `lib/`, which is a hand-vendored symlink farm rather than the pinned
# tree the nix checks build, so it can disagree with them. It is the
# loop you use between edits, which is worth having because
# `nix flake check` is minutes and this is seconds-to-two-minutes.
#
# `todotxt`, `plantuml` and `raylib-widgets` have no dependencies at all
# -- milliseconds each once compiled -- so they run on whatever
# `crystal` is on PATH and fall back to the dev shell only if there is
# none. `backend` and `ui` cannot: both reach
# `require "cmark"`, whose shard `postinstall` git-clones and
# cmake-builds cmark-gfm, `cmake` is not on this host, and a bare
# checkout therefore fails to *compile* rather than to pass. Those two
# go through `nix develop`, and through the guard below that refuses
# early with the vendoring instructions rather than letting Crystal
# report a missing archive.
#
# `burl-otel` goes through `nix develop` too, and for a different C
# library: it links OpenSSL (the exporter's TLS), which a bare host
# `crystal` may not find. It requires no shards, so it skips the
# vendoring guard -- that guard is about the cmark farm, which it never
# reads. It was missing from this recipe altogether, with nothing
# recording why, while `checks.burl-otel-spec` ran its specs; the local
# loop should run what the checks run.
#
# The split is not "which shards are small" but **which shards link a C
# library**, which is why the test below names the ones that link one
# rather than listing the fast ones: a new zero-dependency shard
# should get the fast path by default rather than by being remembered.

# The local Crystal loop -- one shard or all eight, seconds instead of minutes.
spec *ARGS:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"
    set -- {{ ARGS }}

    # One list. The shard names accepted as the first argument, and the
    # ones named when it is not one, are both this array; they used to
    # be three copies in this recipe.
    all_shards=(todotxt plantuml burl-md burl-mount burl-recipe raylib-widgets raylib-compose burl-otel backend ui muta-cr codeql-cr)
    shards=("${all_shards[@]}")
    named=
    case "${1:-}" in
      "") ;;
      -*) ;;
      *)
        if printf '%s\n' "${all_shards[@]}" | grep -qxF -- "$1"; then
          shards=("$1"); named="$1"; shift
        else
          # Array slice and a negative index: bash 4.3+ (this box has 5.x). The
          # bash here lacks the completion builtins (`compgen`), so do not
          # assume more than that from it.
          expected="$(printf '%s, ' "${all_shards[@]:0:${#all_shards[@]}-1}")"
          echo "unknown shard ${1:?}; expected ${expected%, } or ${all_shards[-1]}" >&2; exit 2
        fi ;;
    esac

    # The suites' scratch files go on /dev/shm, a tmpfs, where there is one,
    # as in their nix checks (nix/spec-binary.nix): an ext4 run of the
    # backend suite is mostly fsync waits. It is removed on exit, with the
    # nix develop scratch made inside it. Darwin has no /dev/shm; the line
    # says which branch ran (plan 281, slice 3).
    if [ -d /dev/shm ] && spec_tmp="$(mktemp -d /dev/shm/burl-spec.XXXXXX 2>/dev/null)"; then
      trap 'rm -rf "$spec_tmp"' EXIT
      export TMPDIR="$spec_tmp"
      echo "spec TMPDIR: $TMPDIR ($(stat -f -c %T "$TMPDIR" 2>/dev/null || echo unknown))"
    else
      echo "spec TMPDIR: ${TMPDIR:-/tmp} (no writable /dev/shm)"
    fi

    rc=0
    for shard in "${shards[@]}"; do
      echo "=== $shard"
      # burl-md vendors cr-cmark-gfm, whose postinstall needs cmake and the
      # network, so its specs run only in their nix check (nix/cmark-gfm.nix).
      # burl-recipe depends on burl-md and burl-mount on backend, so the same
      # holds for them. muta-cr's
      # specs need kcov and libyaml, which its nix check provides.
      # codeql-cr's TRAP goldens are what burl's Crystal parses, and another
      # Crystal on PATH can differ (1.19.1 leaves an end location out), so
      # its specs run in their nix check too.
      # Arguments cannot reach a sandboxed spec run: refused when the shard
      # is the one asked for, and said aloud when it is one of all of them.
      if [ "$shard" = burl-md ] || [ "$shard" = burl-mount ] || [ "$shard" = burl-recipe ] || [ "$shard" = muta-cr ] || [ "$shard" = codeql-cr ]; then
        if [ "$#" -gt 0 ]; then
          echo "$shard: arguments cannot reach its nix check, so it is not run: $*" >&2
          [ "$named" = "$shard" ] && rc=1
          continue
        fi
        nix build --no-link -L ".#checks.$(nix eval --raw --impure --expr builtins.currentSystem).$shard-spec" || rc=1
        continue
      fi
      if [ "$shard" = burl-otel ]; then
        ( cd "$shard" && nix develop "../#$shard" -c crystal spec --no-color "$@" ) || rc=1
        continue
      fi
      if [ "$shard" != backend ] && [ "$shard" != ui ] && command -v crystal >/dev/null; then
        ( cd "$shard" && crystal spec --no-color "$@" ) || rc=1
        continue
      fi
      "{{ just_executable() }}" _vendored "$shard" || { rc=1; continue; }
      ( cd "$shard" && nix develop "../#$shard" -c crystal spec --no-color "$@" ) || rc=1
    done
    exit "$rc"

# Four separate things have to be true before a shard can compile in a
# checkout, and none of them announces itself well.
# The shard needs a `lib/`, which here is a symlink into the one checkout
# `shards install` has ever populated (see the long note in
# `.gitignore` -- an *absolute* one of these reached master once, which
# is why this only ever writes a relative link). And `lib/todotxt` has
# to be in that farm, which no `shards install` ever puts there because
# it is a `path:` dependency (#280). And `lib/cmark/ext/` needs the two
# static archives that the shard's postinstall would have built if this
# machine had cmake, which is the hand-vendoring step CLAUDE.md
# describes and which nothing automates. And, since #207,
# `lib/clay-cr/ext/` needs `libclay.a` -- same class of problem arriving
# by a much easier road, because Clay needs no cmake and no network, only
# `make`.
#
# The two links are repaired silently because they are derived,
# gitignored, and have exactly one correct value each. The archives are
# not, because copying binaries out of nixpkgs into a source tree on
# somebody's behalf is a different kind of act.

# Assert that SHARD can compile in this checkout; say how to fix it if not.
_vendored shard:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"

    # ## The farm first, and each missing piece named for what it is
    #
    # Every shard reaches its dependencies through the ROOT `lib`, a
    # symlink to `ui/lib` (the one directory `shards install` populates).
    # Three separate things can be missing, each with its own fix, and this
    # used to fold them into one refusal: a missing root `lib` was reported
    # as "lib/cmark/ext/ has no cmark-gfm archives", and the advice under
    # it installed shards and copied archives into ui/lib -- two steps that
    # cannot satisfy a test failing for the want of the link. Now each
    # condition is tested and named on its own, the archives are looked for
    # where the root `lib` actually RESOLVES, and the advice lists only what
    # is missing, in the order that fixes it.
    #
    # Checked before the links below, because `lib/todotxt` is created
    # inside the farm and cannot be while it is missing.
    farm_target=ui/lib
    [ -d lib ] && farm_target="$(cd lib && pwd -P)"
    missing=()
    fixes=()
    # A root `lib` can point at a farm other than this checkout's ui/lib,
    # and lanes have pointed it at the main checkout's. Every item is
    # tested in that farm, but no fix line writes into it: `shards
    # install` there would rewrite another checkout's lib and shard.lock,
    # and the archive copy would write into its lib too. So every fix
    # line relinks the root `lib` to ui/lib first (`ln -sfn` again is a
    # no-op) and targets ui/lib. Measured with the farm in a scratch
    # directory: the .shards.info item used to read ui/lib, so it refused
    # a complete farm and passed one with nothing installed.
    #
    # A real directory named `lib` is its own item, because `ln -sfn`
    # does not replace a directory: it makes `lib/lib` inside it, and the
    # relink prefix would fail silently.
    relink=
    fix_target=$farm_target
    if [ -d lib ] && [ "$farm_target" != "$(pwd -P)/ui/lib" ]; then
      fix_target=ui/lib
      if [ -L lib ]; then
        relink="ln -sfn ui/lib lib && "
      else
        missing+=("the root lib is a directory, not the symlink to ui/lib it should be")
        fixes+=("mv lib lib.orig && ln -s ui/lib lib")
      fi
    fi
    # Run through the ui shell, which has `shards` (and `git`, which it
    # needs); a login shell here has neither `shards` nor `crystal`, so the
    # bare `( cd ui && shards install ... )` printed before could not run as
    # printed (plan 281, lane-shardsfix's backlog).
    install_fix="${relink}nix develop .#ui -c sh -c 'cd ui && shards install --skip-postinstall'"
    # `.shards.info`, not `-d ui/lib`: the directory alone is also what
    # the archive step's `mkdir -p` below creates, and it proved nothing
    # (measured: a failed `shards install` followed by that step passed).
    # `shards install` writes this file; a `cp -a` of a real ui/lib
    # carries it.
    if [ ! -f "$farm_target/.shards.info" ]; then
      missing+=("$farm_target has no .shards.info: no shards are installed in the farm the root lib reaches")
      fixes+=("$install_fix")
    fi
    if [ ! -d lib ]; then
      if [ -L lib ]; then
        missing+=("the root lib is a dangling symlink (-> $(readlink lib)), so no shard can reach the farm")
        fixes+=("ln -sfn ui/lib lib")
      else
        missing+=("there is no root lib (it should be a symlink to ui/lib), so no shard can reach the farm")
        fixes+=("ln -s ui/lib lib")
      fi
    fi
    if [ ! -f "$farm_target/cmark/ext/libcmark-gfm.a" ] || [ ! -f "$farm_target/cmark/ext/libcmark-gfm-extensions.a" ]; then
      missing+=("$farm_target/cmark/ext/ has no cmark-gfm archives; the shard's postinstall builds them with cmake, which is not on this host, so they are vendored by hand")
      # `--inputs-from .`: `nixpkgs#` alone resolves through the user's
      # registry, which had drifted from flake.lock (2026-11-19: the
      # registry's cmark-gfm was dw72r3hx..., the flake's and every check's
      # 26lb67zm...), so a checkout linked other archives than the checks
      # vendor (plan 281). With it, nixpkgs is the flake's locked input.
      fixes+=("${relink}mkdir -p $fix_target/cmark/ext && cp -f \"\$(nix build --no-link --print-out-paths --inputs-from . nixpkgs#cmark-gfm)\"/lib/libcmark-gfm*.a $fix_target/cmark/ext/")
    fi
    # `.shards.info` says shards were installed, not which ones. A farm
    # installed before backend depended on openssl_ext (plan 420) passes
    # every check above, and `just spec backend` then fails at
    # `require "openssl_ext/pkey/ed25519"`. Skipped when nothing is
    # installed at all, which the first item already reports with the same
    # fix.
    if [ -f "$farm_target/.shards.info" ] && [ ! -d "$farm_target/openssl_ext" ]; then
      missing+=("$farm_target has no openssl_ext, which backend/shard.yml requires (plan 420); this farm was installed before that dependency")
      fixes+=("$install_fix")
    fi
    if [ "${#missing[@]}" -gt 0 ]; then
      echo "{{ shard }}: cannot compile in this checkout -- this would fail at a require, not at a spec:" >&2
      for m in "${missing[@]}"; do echo "  - $m" >&2; done
      echo >&2
      echo "  Run, in this order (each line fixes the item above it):" >&2
      for f in "${fixes[@]}"; do echo "    $f" >&2; done
      echo >&2
      echo "  Or skip all of it and run the suites where they are pinned: just check" >&2
      exit 1
    fi

    # `-d` follows the link, so this is false for a dangling one and for
    # a missing one, and true for a real directory a `shards install`
    # left here -- which must not be replaced with a link.
    #
    # Every `ln` here is checked: `set -e` is off, and a success line
    # printed over a failed link sent the next reader to a missing file.
    if [ ! -d "{{ shard }}/lib" ]; then
      [ -L "{{ shard }}/lib" ] && rm -f "{{ shard }}/lib"
      if ! ln -s ../lib "{{ shard }}/lib"; then
        echo "{{ shard }}: could not link {{ shard }}/lib -> ../lib (see the error above)" >&2
        exit 1
      fi
      echo "  (linked {{ shard }}/lib -> ../lib)"
    fi

    # `todotxt` (#280) is a `path:` dependency, so nothing fetches it and
    # `shards install` has never put it in the symlink farm. Without this
    # `just spec backend` fails at `require "todotxt"` -- a missing-file
    # error naming a shard that is sitting right there in the checkout,
    # which is precisely the class of failure this recipe exists to
    # convert into a sentence.
    #
    # Linked rather than refused, on the `lib` link's reasoning above and
    # not the cmark archives': it is derived, gitignored, has exactly one
    # correct value, and copies no binary into anybody's source tree.
    #
    # `ln -sr`, not a hand-written `../../todotxt`: the farm is reached
    # through the root `lib` symlink, so the relative path depends on
    # where that link points, and coreutils computes it from the link's
    # real parent rather than from the spelling.
    #
    # `burl-md` (plan 308) and `burl-otel` (#563) are the same case:
    # `path:` dependencies of backend, so linked the same way. Without
    # burl-otel here, a fresh worktree failed at `require "burl-otel"`.
    for dep in todotxt burl-md burl-recipe burl-otel; do
      if [ ! -e "lib/$dep" ]; then
        [ -L "lib/$dep" ] && rm -f "lib/$dep"
        if ! ln -sr "$dep" "lib/$dep"; then
          echo "{{ shard }}: could not link lib/$dep (see the error above)" >&2
          exit 1
        fi
        echo "  (linked lib/$dep -> {{ justfile_directory() }}/$dep)"
      fi
    done

    # clay-cr, and only for `ui` -- backend does not depend on it.
    #
    # Built rather than refused, which is the opposite call to the cmark
    # block above and the difference is real: that one asks you to copy a
    # prebuilt binary out of nixpkgs into your source tree, and this one
    # compiles one vendored C file that is already sitting there. It is
    # derived, gitignored, has exactly one correct value, and is the same
    # `make` clay-cr's own postinstall and devShell shellHook run -- the
    # `lib` symlink above is repaired on that same reasoning.
    #
    # `make` is not on a bare NixOS PATH, so nix supplies it when the host
    # cannot; that is also the failure clay-cr's flake carries a note
    # about, because `make: command not found` reads as a broken Makefile.
    if [ "{{ shard }}" = ui ] && [ ! -f lib/clay-cr/ext/libclay.a ]; then
      if [ ! -f lib/clay-cr/ext/Makefile ]; then
        echo "ui: lib/clay-cr/ is not installed, so this will fail at" >&2
        echo "  require \"clay-cr/clay_cr\" rather than at a spec:" >&2
        echo >&2
        echo "    $install_fix" >&2
        echo >&2
        echo "  Or skip all of it and run the suites where they are pinned: just check" >&2
        exit 1
      fi
      echo "  (building lib/clay-cr/ext/libclay.a -- Clay is header-only, so nothing ships one)"
      if command -v make >/dev/null; then
        make -C lib/clay-cr/ext >/dev/null || exit 1
      else
        nix shell nixpkgs#gnumake -c make -C lib/clay-cr/ext >/dev/null || exit 1
      fi
    fi

# ---------------------------------------------------------------------
# `crystal tool format` is not idempotent (#310), so this runs it to a
# fixed point instead of once.
#
# `checks.burl-format` is a single `crystal tool format --check` over the
# committed tree and stays one: a check that reformats in order to decide
# whether reformatting is needed can never fail. That leaves a gap on the
# writing side, and it is a nasty one, because the obvious recovery from
# a red `burl-format` is "run the formatter" and that is exactly what
# does not clear it. The next four guesses are all wrong -- a stale
# `result`, the wrong paths, a version mismatch between the formatter on
# PATH and the one the check uses, the check reading a different tree --
# and nobody's fifth guess is "run the identical command a second time".
#
# WHAT WAS ACTUALLY MEASURED (crystal 1.19.1, the version the flake pins;
# a different formatter would give a different answer, so the version is
# part of the finding)
#
# The tree #303 reformatted is the honest sample: 51 files across
# backend/, todotxt/, raylib-widgets/, ui/, play.cr and
# seed_playground.cr that one pass rewrote. Formatting all of them twice
# and diffing the passes, **exactly one file did not converge in one
# pass** -- `backend/src/burl/cli.cr` -- and it converged in two. So this
# is an edge and not broad non-convergence, which is what makes "one more
# pass, then refuse" the right shape rather than an unbounded loop.
#
# Minimising it: the trigger is a `rescue` at *def* level with a
# **multi-paragraph** comment (one carrying a bare `#` line) as the last
# thing before it, and at least two statements in the body above. Drop
# any one of the three and the formatter converges in a single pass --
# which is why the obvious hand-written repro of "a comment above a
# rescue" does not reproduce it at all.
#
# The mechanism, and the reason two passes is enough: the layout that
# shape settles on has **two** blank lines between the comment and the
# `rescue`, and a pass only ever adds **one**. Counted, from the same
# source with different numbers of blank lines already present:
#
#     0 blank lines -> 2 changing passes  (this is cli.cr)
#     1 blank line  -> 1 changing pass
#     2 blank lines -> 0; already the fixed point
#     3 blank lines -> 1 changing pass    (collapses back to 2)
#
# So a third pass would not be this edge. It would be a formatter bug or
# a genuine oscillation, and either is worth stopping on rather than
# looping over -- hence the refusal below rather than `while`.

# Format the Crystal tree to a fixed point; refuse if a third pass is needed.
format:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"

    # The same eight paths `checks.burl-format` covers, in the same order.
    # Two lists that must agree, and the check is the one that decides;
    # if a ninth path is ever added there, it belongs here too.
    #
    # **They did not agree, and the prediction above is how it was
    # found.** #563 S1 added `burl-otel/` to the fileset and the
    # `crystal tool format --check` line in `nix/format/flake-module.nix`
    # and not to this list, so `just format` reported *clean after one
    # pass* over a tree whose new shard it had never opened -- and the
    # only thing that said otherwise was `just lint`, because ameba's
    # `Lint/Formatting` inspects every file it is given. A writer that
    # silently skips a directory reads exactly like a directory with
    # nothing to fix.
    #
    # This is one of twelve hand-kept lists a shard's name has to appear
    # in, and no two of them are compared by anything. The grid of which
    # shard is in which, measured rather than recalled, is in
    # CONTRIBUTING.md under "Adding a shard".
    paths=(backend burl-otel todotxt plantuml burl-md burl-mount burl-recipe raylib-widgets raylib-compose ui muta-cr codeql-cr play.cr seed_playground.cr)
    # Never opened: codeql-cr's extractor is tested on these as written,
    # including code that does not parse. nix/format's formatExcludes is
    # the same list.
    excludes=(-e codeql-cr/fixtures -e codeql-cr/demo/broken)

    # `just spec`'s rule: use the `crystal` on PATH if there is one, and
    # fall back to the dev shell only if there is not. The formatter
    # links nothing and reads no shard, so unlike a spec run this needs
    # no vendored `lib/` either way.
    crystal_cmd=(crystal)
    command -v crystal >/dev/null || crystal_cmd=(nix develop -c crystal)

    # Printed, not asserted. The measurement above is a property of
    # crystal 1.19.1 and a different formatter could converge in one pass
    # or in three, so the version belongs in the output of the thing that
    # acts on it -- but refusing to format on a version bump would be a
    # gate on the wrong question.
    echo "  $("${crystal_cmd[@]}" --version | head -1)  (the finding in #310 is 1.19.1's)"

    # Pass 1, then ask. `--check` exits non-zero the moment any file
    # would change, and its exit code is read off the command rather than
    # off a pipe -- the trap this file opens with, and the one that made
    # `grep -q` report 141 for succeeding.
    "${crystal_cmd[@]}" tool format "${excludes[@]}" "${paths[@]}" || exit 1
    if "${crystal_cmd[@]}" tool format --check "${excludes[@]}" "${paths[@]}"; then
      echo "  clean after one pass"
      exit 0
    fi

    # Pass 2: the documented edge. Say so *before* running it, because a
    # second format appearing in the output with no explanation is the
    # same confusion one layer along.
    echo "  not a fixed point after one pass -- this is #310's edge; formatting again"
    "${crystal_cmd[@]}" tool format "${excludes[@]}" "${paths[@]}" || exit 1
    if "${crystal_cmd[@]}" tool format --check "${excludes[@]}" "${paths[@]}"; then
      echo "  clean after two passes"
      exit 0
    fi

    # A third pass would mean the formatter is oscillating or has a bug,
    # and looping would turn that into a hang or a silent churn of
    # somebody's tree. Stop, and say what would have to be true.
    echo >&2
    echo "burl: crystal tool format did not reach a fixed point in two passes." >&2
    echo "  Two is what #310 measured as the worst case (crystal 1.19.1) and this" >&2
    echo "  is past it, so it is not that edge: either the formatter is oscillating" >&2
    echo "  or a construct here converges more slowly than anything the tree held." >&2
    echo "  The files still failing --check are listed above; diff a third pass by" >&2
    echo "  hand rather than looping, and note the crystal version in the ticket." >&2
    exit 1

# ---------------------------------------------------------------------

# ## The two gates the local loop cannot reach (#452)
#
# `just spec` is the fast loop and it is **structurally blind to both
# of these**. `crystal spec` does not lint and does not read the
# formatter, so a lane doing everything right still discovers an ameba
# finding by spending a rationed full-check slot. That is the sharper
# version of this ticket's own framing: it is not that the cheapest
# gate is the one nobody runs, it is that on this repo **the cheapest
# gate is not reachable from the local loop at all**.
#
# Measured, which is what decides that neither wants a build slot:
#
#     nix build .#checks.x86_64-linux.burl-lint    1.0s cached, 4.3s cold
#     nix build .#checks.x86_64-linux.burl-format  1.6s
#
# The slot wrapper exists for the ext4 journal and for `crystal` peaking
# near 2.4 GB (#379). ameba parses rather than compiles and links
# nothing, so these are seconds and belong in the loop rather than in
# the queue. **Do not put them behind `burl-buildslot.sh`** -- a gate
# you have to ask permission for is a gate that gets skipped, which is
# the whole failure this ticket records.
#
# ## Why these wrap the check rather than running the tool
#
# `just format` runs `crystal` directly, and that is right for it: it
# **fixes**, so it has to touch your tree. These two only **ask**, and
# for a question whose answer must agree with `nix flake check`.
#
# Running the tool directly would mean `nix shell nixpkgs#ameba`, whose
# ameba is whatever the *registry* nixpkgs holds rather than the one
# `flake.lock` pins. Measured today they are the same, 1.6.4 and 1.6.4
# -- and **nothing keeps them the same**. The day they part, `just
# lint` goes green while `checks.burl-lint` goes red, which is a new
# instance of the exact bug this ticket is about: a green thing that
# does not mean what its name implies.
#
# The same argument covers `format-check`, and there it closes a gap
# that already exists. `just format` keeps its own `paths=(...)` list
# and `checks.burl-format` keeps another, and the recipe's own comment
# says the two must agree. They do agree today. Nothing checks that
# they still will, and wrapping the derivation makes the agreement a
# property rather than a coincidence.

# Run ameba -- the gate `crystal spec` cannot see. Seconds; no slot.
lint:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"

    # `checks.burl-lint` is built from a fileset, so nix reads git's
    # tracked set and an untracked `.cr` is linted by nothing. This
    # refuses rather than warns, on the lint module's own argument:
    # #205, #290 and #194 were each a gate that reported a number and
    # passed anyway, and a linter is the easiest place to make that
    # mistake again.
    #
    # Narrower than `just check`'s blanket refusal, deliberately. Only
    # the paths `.ameba.yml`'s `Globs` actually inspect can change this
    # answer, so a scratch file anywhere else is not this gate's
    # business and blocking on it would teach people to skip the gate.
    untracked="$(git ls-files --others --exclude-standard -- \
      .ameba.yml backend/src burl-otel/src todotxt/src plantuml/src burl-md/src burl-mount/src burl-recipe/src raylib-widgets/src raylib-compose/src \
      ui/src muta-cr/src codeql-cr/src play.cr seed_playground.cr)"
    if [ -n "$untracked" ]; then
      echo "refusing to run: nix cannot see these, so ameba would not read them." >&2
      echo >&2
      printf '    %s\n' $untracked >&2
      echo >&2
      echo "This check is built from git's tracked set.  Edits to a tracked file" >&2
      echo "are picked up, which is what makes this feel like it works -- an" >&2
      echo "untracked one is inspected by nothing and the check passes anyway." >&2
      echo >&2
      echo "    git add -A && just lint" >&2
      exit 1
    fi

    system="$(nix eval --raw --impure --expr builtins.currentSystem)"

    # No pipe: the status below is nix's. With `| tee` it would be
    # tee's, which is 0 essentially always -- the trap this file opens
    # with.
    log="$(mktemp -t burl-lint-XXXXXXXX.log)"
    nix build ".#checks.$system.burl-lint" --no-link --print-build-logs >"$log" 2>&1
    status=$?

    if [ "$status" -ne 0 ]; then
      # ameba's own findings, which is the entire point of running it
      # here rather than reading it out of a full check twenty minutes
      # later. Every finding names a file and a rule.
      sed -n 's/^ *> \{0,1\}//p' "$log" | grep -vE '^(Running phase|@nix|unpacking|source root|no configure)' \
        || tail -n 40 "$log"
      echo
      echo "ameba FAILED (exit $status).  Full log: $log" >&2
      exit "$status"
    fi

    # Read back out of the derivation's own log rather than off this
    # run, because a cached check prints nothing here and "no output"
    # would read as "no findings" -- which it also is, but for a
    # different reason, and the two must not look the same.
    counts="$(nix log ".#checks.$system.burl-lint" 2>/dev/null | grep -E '[0-9]+ inspected' | tail -1)"
    echo "ameba: exit 0${counts:+  -- $counts}"
    rm -f "$log"

# ---------------------------------------------------------------------

# `just format` is the one that fixes; this one only asks, so it is safe
# to run against a tree you are not ready to change.
# Ask whether the Crystal tree is formatted, without touching it.
format-check:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"

    system="$(nix eval --raw --impure --expr builtins.currentSystem)"

    log="$(mktemp -t burl-format-check-XXXXXXXX.log)"
    nix build ".#checks.$system.burl-format" --no-link --print-build-logs >"$log" 2>&1
    status=$?

    if [ "$status" -ne 0 ]; then
      sed -n 's/^ *> \{0,1\}//p' "$log" | grep -vE '^(Running phase|@nix|unpacking|source root|no configure)' \
        || tail -n 40 "$log"
      echo
      echo "formatting FAILED (exit $status).  Full log: $log" >&2
      echo "  \`just format\` fixes this, and runs a second pass if #310's edge needs one." >&2
      exit "$status"
    fi

    echo "crystal tool format --check: exit 0"
    rm -f "$log"

# The codeql-cr demo needs the CodeQL CLI, which is unfree and may not be
# redistributed, so it is a recipe and never a check: no check may depend
# on the CLI (`just codeql-cr-no-codeql`). It runs codeql-cr/demo/run.sh in
# devShells.codeql-cr; its output should match codeql-cr/demo/EXPECTED.txt.
[doc("codeql-cr's demo with the CodeQL CLI: build the pack and the toy app, make databases, run the queries; compare with codeql-cr/demo/EXPECTED.txt")]
codeql-demo:
    @bash "{{ justfile_directory() }}/codeql-cr/demo/run.sh"

# Needs the CLI, so a recipe and never a check, like codeql-demo. It has
# no file of expected output: the counts it prints change with backend/src,
# and it compares them itself.
[doc("codeql-cr's AST tables read back with the CodeQL CLI: make a database of backend/src, compare each class's node count with the extractor's TRAP, list the Def nodes in file and line order")]
codeql-ast-query:
    @bash "{{ justfile_directory() }}/codeql-cr/demo/ast-query.sh"

# Needs the CLI, so a recipe and never a check. The rows it finds in burl
# are places to read, and plan 2459 says who rules on them.
[doc("codeql-cr's security queries with the CodeQL CLI: each query on its fixture against the .expected file beside it (codeql test run), then over backend/src and ui/src; SECURITY_WORK=<dir> keeps the rows")]
codeql-security:
    @bash "{{ justfile_directory() }}/codeql-cr/demo/security.sh"

# Needs the CLI, so a recipe and never a check. checks.codeql-cr-dist
# reads the same README without it and runs none of its commands.
[doc("codeql-cr's README for others, followed as written with the CodeQL CLI: build codeql-cr-dist, run every command of codeql-cr/dist/README.md in an empty directory outside the repository, compare the files it shows; TRY_WORK=<dir> keeps the log")]
codeql-dist-try:
    @bash "{{ justfile_directory() }}/codeql-cr/dist/try.sh"

# Needs the CLI, so a recipe and never a check; checks.codeql-cr-sarif
# keeps the queries, the suite and the workflow in step without it. The
# GitHub Actions workflow (.github/workflows/codeql-cr.yml) runs this same
# analyze.sh per tree and uploads each SARIF to code scanning. Both pass
# burl's own model pack, codeql-cr/burl-names.
[doc("codeql-cr's security queries as @kind problem over backend/src and ui/src with the CodeQL CLI, writing a SARIF per tree into ./codeql-cr-sarif/ (as the GitHub workflow does); SARIF_OUT=<dir> changes where")]
codeql-sarif:
    #!/usr/bin/env bash
    set -euo pipefail
    export SARIF_MODEL_PACK_DIR="{{ justfile_directory() }}/codeql-cr/burl-names"
    export SARIF_MODEL_PACK=burl/crystal-burl-names
    out="${SARIF_OUT:-{{ justfile_directory() }}/codeql-cr-sarif}"
    for tree in backend ui; do
      bash "{{ justfile_directory() }}/codeql-cr/dist/analyze.sh" "$tree" "$out"
    done
    echo "SARIF in $out"

# A measurement and not a gate: codeql-cr/resolved/README.md says what it
# found. The tool links LLVM through the compiler's own sources, so it is a
# recipe and never a check, and LLVM_CONFIG has to say where llvm-config is.
[doc("codeql-cr's resolved_calls, which asks the compiler what each call reaches: build it and compare its facts for codeql-cr/resolved/control/program.cr with EXPECTED.tsv; needs LLVM_CONFIG")]
codeql-resolved:
    @nix develop --option warn-dirty false "{{ justfile_directory() }}#codeql-cr" -c bash "{{ justfile_directory() }}/codeql-cr/resolved/run.sh"

# crystal.dbscheme, Ast.qll and AllAst.qll are generated from the
# Crystal::ASTNode subclasses of the Crystal that builds the extractor, so
# a new Crystal can change them.
[doc("rewrite codeql-cr/ql/lib/crystal.dbscheme, Ast.qll and AllAst.qll with what the extractor generates (nix build .#codeql-cr-extractor, then its `dbscheme`, `qll` and `qll-all` commands); checks.codeql-cr-dbscheme fails while any differs")]
codeql-cr-generate:
    #!/usr/bin/env bash
    set -euo pipefail
    cd "{{ justfile_directory() }}"
    out="$(nix build .#codeql-cr-extractor --no-link --print-out-paths)"
    "$out/bin/codeql-cr-extractor" dbscheme > codeql-cr/ql/lib/crystal.dbscheme
    "$out/bin/codeql-cr-extractor" qll > codeql-cr/ql/lib/Ast.qll
    "$out/bin/codeql-cr-extractor" qll-all > codeql-cr/ql/lib/AllAst.qll
    git diff --stat -- codeql-cr/ql/lib/crystal.dbscheme codeql-cr/ql/lib/Ast.qll codeql-cr/ql/lib/AllAst.qll

# Not a check, because no check can read these closures on this setup:
# codeql-cr/no-codeql-check.sh and codeql-cr/flake-module.nix say why.
[doc("no codeql-cr check or package needs the unfree CodeQL CLI to build (nix-store -qR on each .drv; builds nothing); devShells.codeql-cr is the control that does")]
codeql-cr-no-codeql:
    @bash "{{ justfile_directory() }}/codeql-cr/no-codeql-check.sh" "{{ justfile_directory() }}"

# The tool that asks the compiler what each macro expanded to. It links
# LLVM through the compiler's own sources, so it is a recipe and never a
# check, like codeql-resolved, and LLVM_CONFIG has to say where
# llvm-config is. codeql-cr/expanded/README.md says what it records.
[doc("codeql-cr's expansions tool, which records what the compiler expanded each macro to: build it and compare what it prints for codeql-cr/ql/test/macros/program.cr, for Linux and for macOS, with the two *.expansions.jsonl files there; needs LLVM_CONFIG")]
codeql-expanded:
    @nix develop --option warn-dirty false "{{ justfile_directory() }}#codeql-cr" -c bash "{{ justfile_directory() }}/codeql-cr/expanded/run.sh"

# Needs the CLI, so a recipe and never a check. It does not need the
# compiler: it loads expansions that codeql-expanded's tool printed.
[doc("codeql-cr's macro queries with the CodeQL CLI: each query on codeql-cr/ql/test/macros against the .expected file beside it (codeql test run), then the same program with and without expansions loaded, where the written code must read the same; MACROS_TREE and MACROS_EXPANSIONS run them over one of burl's trees, MACROS_WORK=<dir> keeps the rows")]
codeql-macros:
    @bash "{{ justfile_directory() }}/codeql-cr/demo/macros.sh"
# ---------------------------------------------------------------------

# `--out-link result-ui`, not the default `result`, because
# docs/how-to/regenerate-screenshots.sh looks for exactly that path and
# `.gitignore` already covers `/result-*`. Printing the version matters
# more than it looks: `result-ui` is a symlink that survives a checkout
# of a different revision perfectly happily, and a stale one is
# indistinguishable from a fresh one at a glance.

# Build the UI binary into ./result-ui.
ui:
    @nix build .#burl-ui --out-link result-ui
    @echo "result-ui -> $(readlink -f result-ui)"

# Sign the phone's APK with the one release key, so an update installs
# over the app already on the phone and keeps its copy (plan 1507, REVIEW
# 1585). Once: `just droid-sign --init` makes the key in
# ~/.config/burl/android (back that directory up). Then `just droid-sign`
# builds the APK and signs it into ~/.local/share/burl/android/burl.apk,
# and `just droid-sign APK [OUT]` signs a given unsigned APK. The key
# never enters the nix store or the repo; android/sign.sh refuses both.
droid-sign *ARGS:
    #!/usr/bin/env bash
    set -euo pipefail
    signer=$(nix build --no-link --print-out-paths .#burl-android-signer)
    if [ -z "{{ARGS}}" ]; then
      apk=$(nix build --no-link --print-out-paths .#burl-android)
      exec "$signer/bin/burl-android-sign" "$apk/burl-unsigned.apk"
    fi
    exec "$signer/bin/burl-android-sign" {{ARGS}}

# ---------------------------------------------------------------------

# Verify every render scenario on this machine, without touching the
# goldens.
#
# `checks.burl-ui-render` runs the identical harness inside `just check`,
# so this is not extra coverage -- it is the same assertion with a much
# shorter feedback loop, and it leaves the actual/diff PNGs somewhere you
# can open them. On darwin it is the only way to run the harness at all,
# since that check needs Xvfb.
#
# Non-destructive, and named apart from `goldens` for that reason: see
# the note there.

# Verify the render goldens on this machine. Reads them; never writes them.
render out="":
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"
    "{{ just_executable() }}" _scenario-census || exit 1
    {{ strip }} nix run .#verify-render -- {{ out }}

# Re-record every golden, then say what actually moved.
#
# Split from `render` above rather than folded into it with a flag,
# because the two have opposite risk profiles -- one reads every golden and
# one overwrites them -- and a single name that could mean either is a
# name you will eventually type in the wrong mood. `just render` is
# always safe to run. `just goldens` never is.
#
# What this adds over `nix run .#update-render-golden`:
#
#   - The environment strip (see `strip`).
#   - The census below, which catches a scenario nobody wrote rules for
#     *before* three minutes of rendering rather than never.
#   - A SKIP report. The harness refuses to record a golden for a frame
#     whose `.rules` already fail -- correctly: blessing a frame the
#     rules reject bakes the bug in as the reference. HANDOFF.md says it
#     does that "while still exiting 0", and it does not: it counts the
#     refusal as a failure and exits 1, and has since the harness was
#     written (checked with `git log -L` on that block, and again by
#     breaking a `.rules` file and running this).
#
#     Which makes the nonzero exit the *other* trap wearing this one's
#     clothes. `nix run .#update-render-golden | tail` reports `tail`'s
#     status, so a recording read through a pager or a `tail` really does
#     exit 0 with a scenario silently unrecorded -- and reads exactly
#     like the harness having swallowed it. Two documented traps, one
#     observed symptom, and fixing the wrong one of them changes nothing.
#
#     So: no pipe, and the SKIPs restated underneath after everything
#     else, because one refusal in the middle of 169 successes scrolls
#     off the top of the terminal before you have finished reading it.
#     Update the `.rules` first, then re-record. In that order, always.
#
#   - `git status` on the golden directory, because "every file rewritten"
#     and "3 files changed" are the same run and completely different
#     news, and a recording that changes nothing means you re-recorded
#     the wrong thing.
#
# Review the images before committing. A golden nobody looked at asserts
# only that the renderer agrees with itself.

# Re-record every golden (DESTRUCTIVE), then say what actually moved.
goldens:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"

    "{{ just_executable() }}" _scenario-census || exit 1

    log="$(mktemp -t burl-goldens-XXXXXXXX.log)"
    echo "recording -> $log"
    # Same no-pipe rule as `check`: status off the command, output from
    # the file.
    {{ strip }} nix run .#update-render-golden >"$log" 2>&1
    status=$?

    # The report is shared with `just box-goldens`, so a recording reads
    # the same wherever it ran.
    bash ui/spec/render/goldens-summary.sh "$log"
    exit "$status"

# Re-record the goldens on the build box (DESTRUCTIVE), every scenario or
# the NAMES given, and copy into ui/spec/render/golden only the frames
# whose bytes changed. It reports what `goldens` reports. Nothing renders
# here: a box that does not answer is refused. A subset runs the region
# sweep's presence half only, and says so. nix/boxrun/box-goldens.sh says
# more.
[doc("re-record goldens on the build box (DESTRUCTIVE): all, or the NAMES given; only changed frames are copied back")]
[positional-arguments]
box-goldens *names:
    "{{ just_executable() }}" _scenario-census
    bash "{{ justfile_directory() }}/nix/boxrun/box-goldens.sh" "$@"

# `just render` on the build box: the render harness verifies every golden
# (or the NAMES given), never writing one, so its ImageMagick calls run there
# and not here. A red render keeps its evidence: each failing scenario's
# actual image, `.diff.png`, log and manifest are copied into DIR (`--out DIR`,
# default a fresh temporary directory), with the harness's log and exit
# status, which is this recipe's too. Nothing renders here: a box that does
# not answer is refused. nix/boxrun/box-render.sh says more.
[doc("just render on the build box: verifies the goldens, never writes; a failing scenario's actual and diff PNGs are copied back; --out DIR, then NAMES")]
[positional-arguments]
box-render *args:
    "{{ just_executable() }}" _scenario-census
    bash "{{ justfile_directory() }}/nix/boxrun/box-render.sh" "$@"

# Build CHECKS on the build box with one mutant applied, a mutation site
# (`path:line:OPERATOR:token`) or `--patch FILE`, and report KILLED, with
# the examples that went red, or SURVIVED. The mutant goes into a
# temporary worktree, never this one, and this one is checked unchanged
# afterwards. Its timeouts bound a looping mutant's time, not its memory.
# nix/boxrun/box-mutant.sh says more.
[doc("CHECKS on the box with one mutant (SITE or --patch FILE, after --; --control first to confirm a kill): KILLED with red examples, or SURVIVED; this worktree untouched")]
[positional-arguments]
box-mutant +args:
    bash "{{ justfile_directory() }}/nix/boxrun/box-mutant.sh" "$@"

# The one gap in the render suite that no run of the render suite can
# surface -- and, since #205, one of three places that asks about it.
#
# The harness is loud about a scenario with no golden and about rules
# that fail. It is completely silent about the third case: `render-rules`
# only reads an expectations file `if File.exists?`, so a scenario with
# no `.rules` at all is checked against the built-in invariants and
# nothing else, forever, and reports `ok` the entire time. That gets
# surfaced here, before either entry point spends three minutes.
#
# The rules themselves -- and why every one of them is now a refusal
# rather than the warning the no-`.rules` list used to be -- live in
# `ui/spec/render/census.sh`. One script, so this recipe and
# `checks.burl-render-census` inside `just check` cannot drift into two
# ideas of the same rule; that is `nix/diagrams/flake-module.nix`'s
# argument for sharing `manifest.sh` and it applies here unchanged. A
# check that can disagree with the local loop that told you it was safe
# to commit is worse than not having the local loop.
#
# The short version of what changed: #205 walked the seventeen scenarios
# that had no expectations and none of them turned out to be the
# deliberate omissions the warning assumed. Every scenario has rules
# now, and there is deliberately no marker for one that wants none -- an
# escape hatch is a thing the next scenario inherits by copying its
# neighbour.

# Cross-check scenarios.tsv against expect/ and golden/, in milliseconds.
_scenario-census:
    @bash "{{ justfile_directory() }}/ui/spec/render/census.sh"

# ---------------------------------------------------------------------

# Seed the playground pair: playground.burl and playground-travel.burl,
# published and diverged but NOT yet drained.
#
# The two scripts are tracked and the two databases are not (see
# `.gitignore`), which is the right way round: they are output, and
# regenerating them takes seventeen seconds.
#
# Always both, always from scratch. `seed_playground.cr` deletes and
# rebuilds `playground.burl` on its own, but `play.cr -- fork` is the
# half that matters here, because the state the how-to and the
# screenshots need is a *specific* one -- diverged, unmerged -- and the
# obvious thing to do with the pair afterwards is drain it. A drained
# pair still opens, still renders, and is silently the wrong picture. The
# only way to know which one you have is to have just made it.
#
# Since #221 that last sentence is no longer the only way. `play.cr --
# fork` now *asserts* the state it just built -- not already drained, the
# copy unconsumed, one conflict left for the resolver to show -- through
# `Import.report`, which is the question the app's own merge dialog asks
# and which writes to neither file. The paragraph above was true and
# unenforceable for as long as it has existed; the recipe fails now
# instead of leaving a pair that photographs wrong.

# Seed the playground pair, published and diverged but not yet drained.
play:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"
    "{{ just_executable() }}" _vendored backend || exit 1
    nix develop .#backend -c crystal run seed_playground.cr || exit 1
    nix develop .#backend -c crystal run play.cr -- fork

# The named scenarios (#221), by hand, with their files left behind.
#
# A sibling of `play` rather than an argument to it, on the same
# reasoning that keeps `render` and `goldens` apart: `play`'s
# postcondition is load-bearing for `shots`, and a recipe whose
# postcondition depends on which argument you passed is not one `shots`
# can depend on at all. The two also share no work -- `play` builds the
# documentation's pair in the repo root, this builds a world per scenario
# under `playground-scenarios/` -- so one name would only share the
# typing.
#
# Not a substitute for `just check`, which runs the identical scenario
# bodies inside the sandbox through `backend/spec/playground_spec.cr`.
# This is the loop between edits, plus the one thing the checked suite
# cannot hand you: whole `.burl` files still on disk afterwards, which
# you can then open.
#
#     just scenarios              # all of them
#     just scenarios gen2-up      # one
#     just scenarios --list       # what there is
#     just scenarios ops-random --seed 7   # one seed of #408's sequence
#                                 # (`just check` runs only the fixed one)
#
# The exit code comes straight off `crystal run` -- no pipe, same rule as
# everywhere else in this file. A failed scenario prints the claim, what
# it expected and what it got, and leaves its files where they are.

# Run the named playground scenarios; leaves their .burl files behind.
scenarios *ARGS:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"
    "{{ just_executable() }}" _vendored backend || exit 1
    nix develop .#backend -c crystal run play.cr -- scenarios {{ ARGS }}

# The four merge-engine diagrams in the README are SVGs exported from
# the .drawio sources sitting next to them in docs/diagrams/ (#225). The
# .drawio file is the thing you edit -- in the draw.io desktop app, the
# VS Code extension, or app.diagrams.net -- and the SVG is derived
# output, which is exactly the pair that drifts silently the first time
# somebody edits the source and forgets the export. This recipe is the
# export, so "re-run just diagrams" is the whole instruction.
#
# It also rewrites docs/diagrams/manifest.tsv, a sha256 of both sides of
# every pair -- the write half of #228, the same relationship `just
# goldens` has to `just render`. `diagrams-check` below (and
# `checks.burl-diagrams-manifest` in `nix flake check`) is the read half:
# it recomputes those hashes and fails if either side moved since this
# recipe last ran, without ever starting drawio. See
# `docs/diagrams/manifest.sh` for the shared logic and
# `docs/diagrams/README.md` for why the SVG is committed at all rather
# than regenerated on demand.
#
# Three things about the invocation that look optional and are not:
#
#   - `NIXPKGS_ALLOW_UNFREE` + `--impure`, because nixpkgs marks drawio
#     unfree (it bundles Electron against draw.io's trademarked build);
#     without both, nix refuses the package and the error suggests
#     editing your global config, which nobody should do for one export.
#   - The environment strip. drawio-headless is literally "an xvfb
#     wrapper around drawio", so it is subject to the same
#     DISPLAY-plus-host-GL trap as every other recipe here that starts
#     an Xvfb; see `strip`.
#   - `--svg-theme light`. The default `auto` emits light-dark() CSS
#     that flips the *default* text color to white in a dark viewer
#     while leaving our explicit pastel fills alone -- white text on
#     pale yellow. Fixed light colors on the fixed white page background
#     read everywhere.
#
# The sed afterwards is the one genuinely opinionated step. drawio
# exports every HTML label twice: as a foreignObject (real, selectable,
# crisp text) and as an embedded ~35KB PNG fallback for renderers with
# no foreignObject support. Eighteen labels made each file ~650KB, of
# which ~97% was fallback PNGs re-rasterized on every export -- pure
# churn in git. Every browser (which is where a README renders) takes
# the foreignObject branch, so the fallbacks are stripped, and the grep
# is the gate that says so loudly: if a future drawio changes its output
# shape and the strip stops matching, this fails rather than quietly
# committing half a megabyte per diagram. If a diagram ever embeds a
# real bitmap on purpose, that grep is the line to revisit.

# LAN discovery between two network namespaces on this one machine (#397,
# plan 411 D1-1). Three harnesses, in order:
#
#   - `netns397.sh`: the bare responder and browser across a veth pair;
#   - `netns-serve.sh`: two real `burl-backend serve` processes and the
#     `Lister` the Serve panel reads, checked against D1-1's acceptance
#     criteria -- they see each other within one look, a stopped one is
#     withdrawn, a nixos-fw-shaped drop of UDP 5353 reports Filtered (with
#     an allow-5353 control), a fetch writes recent_hosts and the probe
#     lists a host on 7374, and nothing holds 5353 unless serving a LAN
#     address, and a question from off the link (a third namespace
#     routed through A) gets no answer, even when B has a WireGuard
#     interface whose subnet holds the asker. Every arm prints PASS or
#     FAIL;
#   - `netns-reap.sh`: a netns-serve.sh or netns397.sh run killed with
#     SIGKILL leaves nothing running.
#
# **`just check` runs both too, as `checks.burl-discovery-netns`, so the
# gate needs unprivileged user namespaces** -- host policy, not a flake
# input (Paul's ruling, 2026-10-16, plan 411 D1-2 review item 3). The
# sandbox has only `lo`, but `unshare(CLONE_NEWUSER|CLONE_NEWNET)`
# succeeds inside it, and in the nested namespace the build is root with
# CAP_NET_ADMIN over a stack it can build two interfaces on (ADR-0034
# §8). Without the namespaces, this recipe and the check both **refuse**
# rather than skip: a harness that goes green without running is #205 in
# a new place.
#
# The gate also needs a kernel with netfilter's nf_tables and conntrack
# available: arm 5's nixos-fw-shaped rules use nf_tables, nft_compat,
# xt_conntrack and nf_conntrack, and the host must have them loaded, or
# allow them to autoload. Without them arm 5 refuses and names the four.
#
# This recipe stays as the quick loop: it reruns the harnesses against a
# `crystal build` of the working tree's prototype without the whole
# check.
#
# The two-machine procedure, which no namespace can replace, is in the
# header of `backend/prototype/discovery397.cr`.
discovery397:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"
    tmp="$(mktemp -d -t discovery397-XXXXXX)"
    trap 'rm -rf "$tmp"' EXIT
    # The discovery tree requires nothing but Crystal's stdlib, so the
    # prototype builds with no nix and no shards; `burl-backend` is the
    # real serve verb, so it is the shipped build.
    ( cd backend && crystal build prototype/discovery397.cr -o "$tmp/discover397" ) || exit 1
    nix build --no-link --print-out-paths .#burl-backend > "$tmp/backend" || exit 1
    rc=0
    backend/spec/discovery/netns397.sh "$tmp/discover397" || rc=1
    backend/spec/discovery/netns-serve.sh "$(cat "$tmp/backend")/bin/burl-backend" "$tmp/discover397" || rc=1
    backend/spec/discovery/netns-reap.sh "$(cat "$tmp/backend")/bin/burl-backend" "$tmp/discover397" || rc=1
    exit "$rc"

# Re-export docs/diagrams/*.svg from their .drawio sources.
diagrams:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}/docs/diagrams"

    rc=0
    for src in *.drawio; do
      out="${src%.drawio}.svg"
      log="$(mktemp -t burl-diagrams-XXXXXXXX.log)"
      # No pipe; status off the command itself, same rule as everywhere
      # else in this file.
      {{ strip }} env NIXPKGS_ALLOW_UNFREE=1 \
        nix shell --impure nixpkgs#drawio-headless -c \
        drawio -x -f svg --svg-theme light -o "$out" "$src" >"$log" 2>&1
      if [ $? -ne 0 ]; then
        echo "FAIL $src -- log: $log" >&2
        rc=1
        continue
      fi
      sed -i 's|</foreignObject><image [^>]*>|</foreignObject>|g' "$out"
      if grep -q 'data:image/png' "$out"; then
        echo "FAIL $out: embedded PNGs survived the fallback strip -- drawio's" >&2
        echo "  output shape changed, or a diagram embeds a real bitmap; see the" >&2
        echo "  note above this recipe" >&2
        rc=1
        continue
      fi
      echo "$src -> $out ($(du -h "$out" | cut -f1))"
    done

    echo
    if [ "$rc" -eq 0 ]; then
      ./manifest.sh write
    else
      echo "not rewriting manifest.tsv -- at least one export above failed, and a" >&2
      echo "manifest written over a stale or missing SVG would just move the drift" >&2
      echo "diagrams-check exists to catch. Fix the failure(s) above and re-run." >&2
    fi

    echo
    echo "what moved in docs/diagrams:"
    git status --short . | sed 's/^/  /'
    if [ -z "$(git status --porcelain .)" ]; then
      echo "  (nothing -- every export byte-identical)"
    fi
    exit "$rc"

# ---------------------------------------------------------------------

# The read half of the pair above: recompute both hashes in
# manifest.tsv and fail if either side of any pair moved since the last
# `just diagrams`. Deliberately drawio-free -- sha256sum is all this
# needs -- which is what makes it cheap enough to also run inside
# `nix flake check` as `checks.burl-diagrams-manifest`; see that check's
# module for why the two are kept in step rather than one delegating to
# the other. This entry point exists for the same reason `just render`
# exists next to `checks.burl-ui-render`: a local loop in seconds,
# without waiting on a nix build.
#
# No pipe into the exit code, same rule as every other recipe here: the
# script's own status is what `just diagrams-check` reports.

# Verify docs/diagrams/manifest.tsv still agrees with the .drawio/.svg pairs. No drawio, no display.
diagrams-check:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}/docs/diagrams"
    ./manifest.sh check

# ---------------------------------------------------------------------

# Same shape as `diagrams-check`, one directory over (#234): a stale
# hand-written column reads as a fact until something reads both sides
# and fails when they disagree. docs/adr/README.md's Status column is
# kept in agreement with each ADR's own `## Status` section by
# `docs/adr/status-check.sh`, which also asserts every ADR file is
# linked from the table exactly once -- see that script's own header for
# why an ADR's "Status" section is not always one line to parse. Pure
# text, no display, which is what makes it cheap enough to also run
# inside `nix flake check` as `checks.burl-adr-status`; this entry point
# is the local loop, seconds rather than a nix build.

# Verify docs/adr/README.md's Status column agrees with every ADR's own Status line.
adr-check:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}/docs/adr"
    ./status-check.sh

# ---------------------------------------------------------------------

# The mechanics live in docs/how-to/regenerate-screenshots.sh, which is
# the right place for them; what it does not have is any of the context
# that makes it run. This adds three things:
#
#   - The same environment strip as `goldens`. The script starts an Xvfb
#     of its own and inherits every one of those variables from whatever
#     shell you are in.
#   - A freshly-seeded playground pair, via `just play`. The script
#     checks the two files *exist* and cannot check that they are still
#     in the pre-drain state its scripts assume; see the note on `play`.
#   - An exit code. The script reports a failed shot as `FAIL <name>`
#     and keeps going, and its last statement is an `echo`, so it exits
#     0 whether seven shots worked or none did. Grepping its own output
#     back for FAIL is not elegant, but it is the difference between a
#     recipe that reports failure and one that cannot.

# Regenerate the seven merge screenshots in docs/how-to/img/.
shots:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"

    # Before `just play` rather than as a `shots: play` dependency, which
    # is what this was first: just runs dependencies before the recipe
    # body, unconditionally, so the cheap check that decides whether any
    # of this can work would have run seventeen seconds after the
    # expensive one that assumes it already did.
    if [ ! -x result-ui/bin/burl-ui ]; then
      echo "no result-ui/bin/burl-ui -- run: just ui" >&2
      exit 1
    fi

    "{{ just_executable() }}" play || exit 1

    log="$(mktemp -t burl-shots-XXXXXXXX.log)"
    echo "shooting -> $log"
    {{ strip }} nix shell nixpkgs#xvfb-run -c ./docs/how-to/regenerate-screenshots.sh >"$log" 2>&1
    status=$?
    cat "$log"

    if grep -q '^FAIL' "$log"; then
      echo
      echo "at least one shot failed, and the script exits 0 regardless -- see above." >&2
      status=1
    fi

    echo
    echo "what moved in docs/how-to/img:"
    git status --short docs/how-to/img | sed 's/^/  /'
    if [ -z "$(git status --porcelain docs/how-to/img)" ]; then
      echo "  (nothing -- every shot re-rendered byte-identical)"
    fi
    exit "$status"

# ---------------------------------------------------------------------

# `git tag -a` defaults to `--cleanup=strip`, which deletes every line
# beginning with `#`. This project's release notes open paragraphs with
# a ticket number -- `#313 ...`, `#326: ...` -- so git has been quietly
# eating the first line of those paragraphs since v1.26.0. **26
# paragraphs across seven tags now begin mid-sentence**: v1.26.0 (8),
# v1.27.0 (9), v1.29.0 (2), v1.31.0 (1), v1.32.0 (1), v1.34.0 (1),
# v1.36.0 (4). v1.26.0's account of #313 now reads, in full, "eight
# reads; the two writes were left."
#
# #348 said 22 across six, starting at v1.24.0, and both halves were
# wrong. v1.24.0 and v1.25.0 are clean -- their paragraphs open `ui:` /
# `mcp:` / `todo.txt:` rather than with a ticket number -- and **v1.36.0
# was missed**, tagged 2026-09-05 19:50, six hours before this recipe
# landed, so it was in scope and counted as out of it. 26 is still a
# lower bound: an opener whose loss left a capital letter behind cannot
# be found by reading for a lowercase first word.
#
# Which is this recipe's own lesson landing on the paragraph that
# introduces it. The count came from a review, went into a ticket, and
# into this comment, and was re-derived for the first time when somebody
# was told to verify rather than transcribe.
#
# That is not cosmetic here. These tags are the richest prose in the
# project and are read as the record of why a release happened. The
# v1.27.0 paragraph that first asked for #347 lost its subject, which is
# part of why nobody picked it up for a week.
#
# Measured rather than assumed, because the ticket proposed a wider fix
# than the damage needs. With one message through both paths:
#
#   git tag -a -F msg          -> both `#` lines gone
#   git tag -a -F msg --cleanup=verbatim -> both kept
#   git commit -F msg          -> both kept
#
# **Commits were never affected.** `-F` and `-m` select
# `--cleanup=whitespace`, which strips nothing; only an interactively
# *edited* message defaults to `strip`, and nothing here writes one that
# way. So #348's other suggestion -- `core.commentChar = ;` -- is not
# needed, and would have bought a repo-local setting that no clone
# inherits and no check enforces.
#
# The flag alone is still not the fix, which is the whole lesson of the
# ticket: a default was wrong and nothing read the result back. So this
# reads the tag it just wrote and compares it to the file it was given,
# and deletes the tag and fails if they differ. A future git that
# changes another default gets caught by the comparison rather than by
# somebody rereading a tag two months later.
#
# It stops at the local tag. Pushing one is publishing, and this repo's
# rule is that the person doing it decides -- the command is printed
# rather than run. There is deliberately no check over the *existing*
# tags: `nix flake check` builds from the source tree, which does not
# contain them, and a gate that cannot run in the sandbox is a gate that
# runs nowhere. Whether to repair the six damaged tags is a forced tag
# push over published history, and stays the owner's call (#348).

# Cut an annotated tag whose body survives git's own cleanup, then verify it did.
release version notes:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"

    tag="v{{ version }}"
    notes="{{ notes }}"

    if [ ! -f "$notes" ]; then
      echo "no such release-notes file: $notes" >&2
      exit 1
    fi

    # Same gate as `check`, and for the same reason: a tag names a
    # commit, and a dirty tree means the thing you are naming is not the
    # thing you have been testing.
    if [ -n "$(git status --porcelain)" ]; then
      echo "working tree is not clean -- a tag would name a commit that is not what you have:" >&2
      git status --short | sed 's/^/  /' >&2
      exit 1
    fi

    # Plan 282, DEVVERSION (Paul, 2026-12-08): master's VERSION reads
    # `{{ version }}-dev`, and the release takes the -dev off in a commit
    # of its own, "Release v{{ version }}", which the tag names. A VERSION
    # already reading {{ version }} (bumped by hand) is taken as it is.
    # Every refusal from here until the tag is written and read back drops
    # that commit again, and only that commit (release-version.sh undo
    # checks HEAD is it and that it changed VERSION alone), so a refused
    # release leaves master as it found it. release-version-selftest.sh
    # tests all three steps.
    bumped="$(bash nix/dist/release-version.sh bump "{{ version }}" .)" || exit 1
    read -r bump_kind bump_sha <<< "$bumped"
    released=""
    drop_release_commit() {
      rc=$?
      if [ "$rc" -ne 0 ] && [ "$bump_kind" = made ] && [ -z "$released" ]; then
        bash nix/dist/release-version.sh undo "$bump_sha" . >&2 || true
      fi
    }
    trap drop_release_commit EXIT
    [ "$bump_kind" = made ] && echo "VERSION {{ version }} committed as $(git rev-parse --short HEAD) (\"Release v{{ version }}\"); it is dropped again if anything below refuses."


    # #532's gate. A tag is the moment the mutation run is supposed to
    # have happened, and it is the only moment: Paul ruled the run a
    # PRE-RELEASE check rather than a per-lane one, so there is
    # deliberately no `just` recipe to start one -- a lane-facing entry
    # point invites it into the loop it was ruled out of.
    #
    # Those two are one decision with two halves and each is why the
    # other is safe. No recipe, so it never runs on a lane's loop; a
    # refusal here, so its absence is not silence. Paul's stated risk is
    # that *the slow one stops being run and nobody notices*, and a
    # number that silently stops updating is worse than no number
    # because it keeps being quoted.
    #
    # Not in `just check`: that reds every lane for a run no lane is
    # allowed to do, and the fix everybody reaches for is bumping the
    # threshold.
    #
    # An unmeasured release is a decision the NOTES make, never a flag
    # here (Paul, 2026-11-20: v1.75.0 ships unmeasured while #532 runs
    # in parallel on its own box, and fixes go out as a patch release).
    # `ratchet.sh tag` accepts a fresh survivors file, or notes carrying
    # exactly one line `Mutation: unmeasured -- #532 run follows on <box>
    # against <full sha>` naming the commit this tree is plus VERSION and
    # the notes. So the tag's own message says it was not measured, and
    # by what run it will be. Anything else -- no file and no marker --
    # is the silent skip, and refused.
    if ! mutation/ratchet.sh tag mutation/survivors.tsv "$notes" .; then
      echo >&2
      echo "  Refusing to tag. Record a run against this commit, or declare in" >&2
      echo "  $notes that this release goes out unmeasured, on one line:" >&2
      echo "    Mutation: unmeasured -- #532 run follows on <box> against <full sha>" >&2
      exit 1
    fi
    # The notes name the models that built this release, read from
    # docs/release/models.tsv: the rows added since the previous tag.
    # Commits no longer name their model, so the ledger is the only
    # source; nix/dist/release-models.sh says what it refuses.
    bash nix/dist/release-models.sh check "$notes" . || { echo "Not tagged." >&2; exit 1; }
    if git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
      echo "$tag already exists. Moving a published tag is a forced push; delete it deliberately if that is what you mean." >&2
      exit 1
    fi

    # The tag build on builds.sr.ht substitutes from the burl cache
    # (.builds/release.yml's NIX_CONFIG) rather than compiling: built
    # from source there, crystal-1.21.0 is killed for memory (#1910803,
    # v1.64.0's first attempt). So the cache has to hold exactly what
    # that job builds, pushed BEFORE the tag that starts it. cachix
    # authenticates from its own config (~/.config/cachix); this recipe
    # never reads the token. Read back over HTTP afterwards, because a
    # push that reports success is an actor, and the narinfo is the
    # artefact the job will ask for.
    #
    # The set is nix/dist/release-cache.installables: what that job builds,
    # and what a Linux Nix install gets (default and burl-mcp, which v1.80.2
    # to v1.82.0 never pushed; plan 282, LINUXCACHE). The tag build's cache
    # step reads the same file through the same script.
    cache=burl
    command -v cachix >/dev/null || { echo "cachix is not on PATH; the tag build would compile crystal and die for memory. Not tagged." >&2; exit 1; }
    release_paths="$(bash nix/dist/release-cache.sh build)" || { echo "the release closure did not build. Not tagged." >&2; exit 1; }
    # One path per listed installable, by name. Fewer would push and read
    # back less than the list and still reach the tag.
    release_wanted="$(grep -v '^#' nix/dist/release-cache.installables | grep -c .)"
    [ "$(echo $release_paths | wc -w)" = "$release_wanted" ] || { echo "the release closure built $(echo $release_paths | wc -w) path(s) for the $release_wanted installable(s) of nix/dist/release-cache.installables ($(grep -v '^#' nix/dist/release-cache.installables | tr '\n' ' ')): '$release_paths'. Not tagged." >&2; exit 1; }
    # shellcheck disable=SC2086 # one store path per word
    cachix push "$cache" $release_paths || { echo "cachix push to $cache failed. Not tagged." >&2; exit 1; }
    for p in $release_paths; do
      h="$(basename "$p" | cut -d- -f1)"
      if ! curl -fsS -o /dev/null "https://$cache.cachix.org/$h.narinfo"; then
        echo "$p is not readable from https://$cache.cachix.org after the push; the tag build would compile it. Not tagged." >&2
        exit 1
      fi
    done
    echo "release closure in $cache: $(echo $release_paths | wc -w) path(s), each read back"

    # The darwin half: what a Nix user on an Apple Silicon Mac substitutes, built by the Mac builder (which has no
    # shell and no hook, so nothing there can push) and pushed from here. A Mac that does not answer is a message,
    # not a failed release: it prints "darwin: NOT pushed" and the tag goes on. A build, copy or push that fails
    # once the Mac answered does stop the tag. nix/dist/cache-darwin.sh says how and why.
    bash nix/dist/cache-darwin.sh . || { echo "the darwin push to $cache failed. Not tagged." >&2; exit 1; }

    git tag -a --cleanup=verbatim -F "$notes" "$tag" || exit 1

    # The point of the recipe. `--cleanup=verbatim` is a promise, and an
    # unread promise is how the 22 paragraphs went missing.
    written="$(mktemp -t burl-release-XXXXXXXX.txt)"
    git tag -l --format='%(contents)' "$tag" > "$written"

    # Compared with trailing blank lines removed from both sides, which
    # is what `"$(cat ...)"` does. That is the reader's artefact, not
    # git's: `%(contents)` appends a newline on top of the one the tag
    # object already ends with, so a byte-exact comparison fails on
    # every tag ever written and reports it as "git changed the
    # message" -- an alarm that always fires is one nobody reads. It
    # was written byte-exact first and this is what it caught, which is
    # the argument for testing the failure arm and not only the happy
    # one. Everything else is compared exactly: interior blank lines,
    # trailing spaces on a line, and every `#`.
    if [ "$(cat "$notes")" != "$(cat "$written")" ]; then
      echo "$tag does NOT match $notes -- git changed the message. Tag deleted." >&2
      echo >&2
      diff -u <(printf '%s\n' "$(cat "$notes")") <(printf '%s\n' "$(cat "$written")") | sed 's/^/  /' >&2
      git tag -d "$tag" >/dev/null
      exit 1
    fi

    lines="$(wc -l < "$written")"
    echo "$tag written and read back byte-identical to $notes ($lines lines, $(git rev-parse --short HEAD))."
    # The tag stands, so the release commit stays. Master goes back to a
    # -dev; a failure here leaves the tag as it is and says what to do.
    released=1
    if ! bash nix/dist/release-version.sh next "{{ version }}" .; then
      echo "$tag stands, but VERSION was not moved on to the next -dev: write <next>-dev to VERSION and commit it before master's next build." >&2
    fi
    # What grew since the release before (plan 3239, GROWTH-COUNT). Shown,
    # never a gate: the tag is written already, and a failure only says so.
    echo
    timeout 60 perl nix/dist/release-growth.pl . "" "$tag" \
      || echo "release-growth: the counts did not come out; the release stands." >&2
    echo
    echo "not pushed. When you mean to publish it, master first (it holds the release commit the tag names):"
    echo "  git push origin master"
    echo "  git push origin $tag"
    # Plan 282 slice B: pushing the tag runs `.builds/release.yml`, which
    # attaches the Linux tarball, its .sha256 and its .minisig to it -- no
    # installer: sr.ht artifact names are unique per repository, so a
    # per-release install.sh could upload only once (Paul, 2026-10-15,
    # plan 282). Both install lines, for the release notes' INSTALL
    # section, so neither is hand-typed: master's script installs the
    # newest release, and with BURL_VERSION it installs exactly this one.
    echo
    echo "Pushing it builds and signs the Linux release (.builds/release.yml). Install lines:"
    echo "  newest:     curl -fsSL https://git.sr.ht/~ninjapanzer/burl/blob/master/install.sh | sh"
    echo "  this one:   curl -fsSL https://git.sr.ht/~ninjapanzer/burl/blob/master/install.sh | BURL_VERSION=$tag sh"
    # Plan 282 T2: the Mac zip is not made by the tag build, so nothing
    # attaches it unless somebody is told to. Printed after the tag for
    # that reason, as the push command is: a step for the person, not
    # one this recipe can take. `just mac-dist` builds the tag through
    # the Mac builder, reads the zip back, checks it, and prints the
    # upload line without running it. The file names are
    # `burl-dist-macos`'s (nix/dist/flake-module.nix, macName). T3, the
    # script that uploads, is not written, so the upload is the bare
    # `hut` line. The on-the-Mac route stays for when the builder is down.
    echo
    echo "Then the Mac zip, which the tag build does not make. Once the tag is on origin, from this machine:"
    echo "  just mac-dist all $tag"
    echo "It builds the tag through the Mac builder (note 1603 under plan 282), arm64 then Intel, reads both zips back, checks them, and"
    echo "prints one hut line that uploads all four files, or none if either build fails. The Mac is Paul's working machine: it must be awake, and he should be"
    echo "told before a long build. If the builder is down, on the Mac at the tag instead (arm64 only: this makes no Intel zip):"
    echo "  git fetch --tags && git checkout $tag && nix run .#package-macos-app"
    echo "  hut git artifact upload -r ~ninjapanzer/burl --rev $tag burl-{{ version }}-macos-arm64.zip burl-{{ version }}-macos-arm64.zip.sha256"


# `just release-models` prints the MODELS THAT BUILT THIS RELEASE block that
# `just release` requires in the notes: one line per model in the rows
# docs/release/models.tsv gained since the previous v* tag.
# Print the models section the next release's notes must carry.
release-models:
    bash nix/dist/release-models.sh print .

# `just mac-dist all v1.79.0` builds both zips of a release, arm64 then x86_64, and
# prints ONE upload line naming all four files, or none if either fails. `just
# mac-dist arm64 v1.75.0` builds one. ARCH is all, arm64 or x86_64; REF is any ref in this
# checkout and defaults to HEAD. It builds the COMMIT REF names, so it refuses a
# dirty HEAD, and it prints an upload line only for an annotated v<VERSION> tag
# that is on origin: a zip attached to a tag has to be a build of that tag.
# nix/dist/mac-dist.sh says what else it refuses. The Mac is Paul's working
# machine: it must be awake, and he should be told before a long build. The
# builder's setup is note 1603 under plan 282.
# A Mac zip built through the Mac builder, read back and checked, with its upload line.
[positional-arguments]
mac-dist arch ref="HEAD":
    bash "{{ justfile_directory() }}/nix/dist/mac-dist.sh" "$@"

# A stub nix and a throwaway git repository stand in for the Mac and the network.
# Its fixtures need `zip`, which it fetches with nix when it is not on PATH.
# The selftest for `just mac-dist`, with no Mac and no network.
mac-dist-selftest:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"
    if command -v zip >/dev/null; then exec bash nix/dist/mac-dist-selftest.sh; fi
    exec nix shell nixpkgs#zip -c bash nix/dist/mac-dist-selftest.sh

# The #518 phase-0 layering rules, locally.
#
# **A worktree run is not a verdict, and this recipe says so rather than
# quietly producing a weaker answer.** Two measured facts make a local
# run of these particular rules untrustworthy: `backend/lib` is untracked
# (a fresh worktree has none, and `crystal tool dependencies` dies on the
# missing shard *after* printing a partial graph), and two of the three
# vendored shard symlinks are absolute into the main checkout, so a
# worktree's analysis can resolve sources from master rather than from
# the branch under test.
#
# `checks.burl-layering` has neither problem -- git's tracked set and
# `vendorShards` -- so that is the answer to quote. This one is the fast
# loop.

# The real-display pass (#428): a private Xvfb, the built binary, and a
# real pointer and real keys through xdotool.
#
# **Deliberate, never part of `just check`,** and that is decided rather
# than pending. It is timing-bound by construction -- it asserts that one
# hold lands inside burl's 0.35s key-repeat threshold and refuses the
# whole run otherwise -- and this repo runs several worktrees' checks at
# once by design (#233, #379). In `flake check` that refusal would fire
# routinely, and a gate that refuses under conditions the repo creates on
# purpose is one people learn to re-run until it passes.
#
# What it reaches that nothing else can: `BURL_UI_SCRIPT` dispatches
# straight into `App#build_actions` and never touches raylib's input
# pipeline, so every render scenario is structurally blind to bugs that
# live only there. #538's `archive-disarmed` passed against a build where
# the Escape key did nothing at all.
# Drive the built binary with a real pointer and real keys (#428).
realdisplay:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"

    if [ ! -x result-ui/bin/burl-ui ]; then
      echo "no result-ui/bin/burl-ui -- run: just ui" >&2
      exit 1
    fi
    # The burl-mcp case (mcp-second-process-gesture.sh) needs this
    # checkout's burl-mcp, never an installed one, and refuses without it.
    if [ ! -x result-mcp/bin/burl-mcp ]; then
      echo "no result-mcp/bin/burl-mcp -- run: nix build .#burl-mcp --out-link result-mcp" >&2
      exit 1
    fi

    # NOT stripped, unlike `render`/`goldens`/`shots`. Those start an
    # Xvfb from inside a nix app and must not carry a host GL stack into
    # it; this one launches the wrapped binary itself, which puts
    # `/run/opengl-driver/lib` back on the path regardless, and sets
    # DISPLAY to a display it created. The combination the table in
    # CLAUDE.md warns about needs a *real* display, and there is none
    # here.
    #
    # One `nix shell` for the whole run, never one per call: a per-call
    # shell is what #428 blames for stretching a nominal 0.3s hold past
    # the repeat threshold, turning one press into four.
    #
    # ## Every case, each with its own verdict
    #
    # A case is a `.sh` under ui/spec/realdisplay/ carrying the exact line
    # `# realdisplay: case`; its exit status is its verdict. A support
    # file carries `# realdisplay: helper` (lib.sh). **A `.sh` carrying
    # neither is refused, not skipped**: the directory also holds things
    # that are neither (#569 S0 adds frame-stall.sh, which takes
    # arguments, and collector.sh, a server), and a glob that quietly
    # dropped an undeclared file would read as "all cases passed" about a
    # case that never ran. For the same reason, an empty case list is
    # refused rather than reported green.
    dir=ui/spec/realdisplay
    cases=()
    undeclared=()
    for f in "$dir"/*.sh; do
      [ -e "$f" ] || continue
      if grep -qx '# realdisplay: case' "$f"; then
        cases+=("$f")
      elif ! grep -qx '# realdisplay: helper' "$f"; then
        undeclared+=("$f")
      fi
    done
    if [ "${#undeclared[@]}" -gt 0 ]; then
      echo "realdisplay: refusing -- these declare neither '# realdisplay: case' nor '# realdisplay: helper':" >&2
      printf '  %s\n' "${undeclared[@]}" >&2
      exit 2
    fi
    if [ "${#cases[@]}" -eq 0 ]; then
      echo "realdisplay: refusing -- no '# realdisplay: case' under $dir, and nothing run is not a pass" >&2
      exit 2
    fi

    export BURL_UI="$PWD/result-ui/bin/burl-ui" BURL_MCP="$PWD/result-mcp/bin/burl-mcp"
    nix shell nixpkgs#xdotool nixpkgs#xorg.xdpyinfo nixpkgs#imagemagick \
              nixpkgs#xorg.xorgserver nixpkgs#sqlite nixpkgs#xclip nixpkgs#xorg.xprop \
      -c bash -c '
        failed=0
        for c in "$@"; do
          echo "== realdisplay: $c"
          bash "$c"
          rc=$?
          if [ "$rc" -eq 0 ]; then
            echo "realdisplay: PASS $c"
          else
            echo "realdisplay: FAIL $c (exit $rc)"
            failed=$((failed + 1))
          fi
        done
        echo "realdisplay: $# case(s), $failed failed"
        [ "$failed" -eq 0 ]
      ' realdisplay "${cases[@]}"
    status=$?

    if [ "$status" -ne 0 ]; then
      echo "realdisplay: exit $status" >&2
      exit "$status"
    fi
    echo "realdisplay: exit 0"

# #569 S0: does the frame stall under a control? One run of the built
# binary on a private Xvfb with `BURL_UI_FRAME_LOG` on, and a verdict read
# off the log. CONTROL is resolver, save, export, fork or idle, and EXPECT is stall or
# none. See `ui/spec/realdisplay/frame-stall.sh` for what each control
# does and why the thresholds are what they are.
#
#   just frame-stall idle none
#   just frame-stall resolver stall
#   BURL_SLOW_RESOLVER_MS=0 just frame-stall resolver none
#   just frame-stall save stall /path/to/large.burl
#   just frame-stall fork none /path/to/copy-of-burl.burl
#   BURL_BACKEND=none just frame-stall fork stall /path/to/copy-of-burl.burl
#
# Deliberately never part of `just check`, for the reason `realdisplay`
# gives: it is timing-bound by construction.
# Run one #569 frame-time control on a private Xvfb (S0).
frame-stall control expect notebook="":
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"
    if [ ! -x result-ui/bin/burl-ui ]; then
      echo "no result-ui/bin/burl-ui -- run: just ui" >&2
      exit 1
    fi
    so="$(nix build --no-link --print-out-paths .#burl-slow-resolver)" || exit 1
    export BURL_UI="$PWD/result-ui/bin/burl-ui" BURL_SLOW_RESOLVER_SO="$so/lib/slow_resolver.so"
    # The fork control runs the panel's fork build in a burl-backend child
    # (BURL_BACKEND=none asks for the build in the panel's own process, the
    # `stall` expectation). Every control gets it: only `fork` reads it.
    if [ -z "${BURL_BACKEND:-}" ]; then
      backend="$(nix build --no-link --print-out-paths .#burl-backend)" || exit 1
      export BURL_BACKEND="$backend/bin/burl-backend"
    fi
    nix shell nixpkgs#xdotool nixpkgs#xorg.xdpyinfo nixpkgs#xorg.xorgserver nixpkgs#socat \
      nixpkgs#xclip nixpkgs#curl nixpkgs#iproute2 nixpkgs#imagemagick \
      -c bash ui/spec/realdisplay/frame-stall.sh "{{ control }}" "{{ expect }}" "{{ notebook }}"
    status=$?
    echo "frame-stall {{ control }} {{ expect }}: exit $status"
    exit "$status"
layering:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"

    if [ ! -e backend/lib ]; then
      echo "refusing to run: backend/lib does not exist in this worktree." >&2
      echo >&2
      echo "It is a symlink to ../ui/lib and it is NOT tracked, so a fresh" >&2
      echo "worktree has none.  Without it 'crystal tool dependencies' dies on" >&2
      echo "a missing shard -- and it dies AFTER printing a partial graph, so" >&2
      echo "the failure would reach you as a smaller population rather than as" >&2
      echo "an error.  Create it and vendor the shards:" >&2
      echo >&2
      echo "    cp -a ../burl/ui/lib ui/lib   # or 'shards install' in ui/" >&2
      echo "    ln -s ../ui/lib backend/lib" >&2
      exit 2
    fi

    bash nix/arch/layering-check.sh "$PWD"
    rc=$?
    echo
    echo "NOTE: this ran against the working tree, resolving shards through" 
    echo "symlinks that point at the main checkout.  It is the fast loop, not" 
    echo "the verdict.  Quote 'nix build .#checks.x86_64-linux.burl-layering'." 
    exit $rc

# The phase-0 checks run against inputs whose answers are known, both
# directions, no crystal and no shards -- about a second, and the one
# gate here that can fail at edit time.
arch-selftest:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"
    bash nix/arch/arch-selftest.sh

# The seam map: for every piece of App's state, how many files write it
# and how many read it, sorted by writers.
#
# Reading, not gating. `checks.burl-seams` is the gate, and it ratchets
# on the ivars more than one file writes. This prints the whole map so a
# person can see where the state actually clusters -- which is the
# measurement note 116's extraction question wants and which no count of
# type mentions would have produced.
seams:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"
    bash nix/arch/seam-check.sh "$PWD" --map

# The shape numbers: the largest files, the largest branching defs, and
# which tables the no-branch exemption is excusing.
shape:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"
    bash nix/arch/shape-check.sh "$PWD"

# What the dev loop has left behind, listed and never deleted: temp dirs a
# day old that no process of yours holds, and Crystal caches whose worktree
# is gone (plan 281, TMPLEAK and CACHEGC). nix/tmp-sweep.sh says how each
# is decided.
tmp-sweep:
    #!/usr/bin/env bash
    exec bash "{{ justfile_directory() }}/nix/tmp-sweep.sh"

# Removes a worktree and the Crystal cache this justfile made for it, which
# `git worktree remove` alone leaves behind, about 90 MB each (plan 281,
# CACHEGC). A worktree git will not remove (changes in it, or the main
# checkout) keeps its cache too.
worktree-remove path:
    #!/usr/bin/env bash
    set -euo pipefail
    p="$(cd "{{ invocation_directory() }}" && realpath -m "{{ path }}")"
    git -C "{{ justfile_directory() }}" worktree remove "$p"
    c="${XDG_CACHE_HOME:-$HOME/.cache}/burl-crystal/$(printf '%s' "$p" | tr '/' '%')"
    if [ -d "$c" ]; then rm -rf "$c"; echo "removed $p and its Crystal cache $c"; else echo "removed $p (it had no Crystal cache)"; fi

# Defs nothing reaches: not the three binaries, and not the spec suites
# either. Five whole-program type-checks, about twenty seconds cold.
#
# `checks.burl-unreachable` is the gate. This is the same script, for
# when you want the numbers without a full check -- and it refuses if
# this worktree's vendored backend is not this worktree's backend, which
# is the failure that made the dead count rise after a deletion.
unreachable:
    #!/usr/bin/env bash
    set -uo pipefail
    cd "{{ justfile_directory() }}"
    bash nix/arch/unreachable-check.sh "$PWD"

# The remote nix builder on AWS (plan 281, BUILDBOX): `just box up
# [type...]`, `down`, `status`, `plan [type...]` or `builder-line`.
# nix/buildbox/box.sh says what each does. `up` creates a box, which
# costs money until `down` destroys it. Any checkout drives the same box:
# the state lives in ~/.local/state/burl-buildbox/. The arguments reach
# box.sh as "$@", each one quoted, so `*` or `$(...)` is passed as text.
[positional-arguments]
box action *types:
    nix develop "{{ justfile_directory() }}#buildbox" -c bash "{{ justfile_directory() }}/nix/buildbox/box.sh" "$@"

# The store path of burl-boxd the AWS box fetches from the binary cache
# (plan 1352, S4c), written into nix/buildbox/boxd-path, which the box's
# user data names. Run it after any change under nix/builders, and commit
# the file with the change: checks.burl-buildbox-boxd-path fails until the
# two agree. The path still has to be pushed to the cache before a box
# can fetch it.
boxd-path:
    #!/usr/bin/env bash
    set -euo pipefail
    cd "{{ justfile_directory() }}"
    p=$(nix eval --raw .#packages.x86_64-linux.burl-route.outPath)
    printf '%s\n' "$p" >nix/buildbox/boxd-path
    echo "nix/buildbox/boxd-path: $p"

# judge.sh's verdicts for every *.puml under SRC (or LIST's subset of it),
# OLD's shard against NEW's, run on whichever build box burl-route picks
# (the desktop or the AWS box), and refused when it picks none. OLD and
# NEW are commits, or checkouts at their HEAD. Each verdict names its
# source relative to SRC, and SRC is copied into the store whole. The
# store path printed last has no GC root: copy what you need out of it.
# `just box-judge --rerun ...` runs it again rather than printing the
# stored result of the same run. `just box-judge --oracle V ...` judges
# against picture jar V instead of the pinned target (put `--rerun` first
# when giving both). nix/boxrun/box-run.sh says more.
[doc("judge.sh's verdicts, OLD's shard vs NEW's, on the box; paths relative to SRC; SRC copied whole; the printed store path has no GC root")]
[positional-arguments]
box-judge src old new *list:
    bash "{{ justfile_directory() }}/nix/boxrun/box-run.sh" judge "$@"

# control.sh, the base-against-lane control, on the build box: OLD's shard
# against NEW's on every source LIST names (by absolute path, as a laptop
# control.sh run's LIST does). Prints control.sh's own tally (SAME0,
# SAME200, SVGDIFF, RENAMED, MOVED, ERR) and exits as it does; the store
# path printed last holds `verdicts`, control.sh's OUT, byte-comparable with
# a laptop run's on the same LIST, and has no GC root. LIST is required: a
# control's meaning is its list. With no box it is refused, and the laptop
# command named (plan 281, BOXCONTROL).
[doc("control.sh's verdicts and tally, OLD's shard vs NEW's on LIST (absolute paths), on the box; the printed store path has no GC root")]
[positional-arguments]
box-control *args:
    bash "{{ justfile_directory() }}/nix/boxrun/box-run.sh" control "$@"

# One source list drawn by two PlantUML picture jars on the build box, and
# each page compared byte for byte after the jar-specific text (the
# plantuml-src line, the version) is taken off. A jar is named by its
# version ("1.2026.8", "1.2026.9", "1.2026.10"; `pictureJars` in plantuml/flake-module.nix
# lists them), never a store path. Prints "path EQ|DIFF|ERR [side]" per
# source and the counts; the store path printed last holds pages (per page,
# with each side's diagram type), diff/ and oracle.rc, and has no GC root.
# SRC is copied whole, as box-judge's is. With no box it is refused.
[doc("two PlantUML picture jars (by version) on one source list, pages byte-compared minus plantuml-src, on the box: EQ, DIFF or ERR per source")]
[positional-arguments]
box-oracle-cmp src jar_a jar_b list:
    bash "{{ justfile_directory() }}/nix/boxrun/box-run.sh" oraclecmp "$@"

# `just spec` over named spec files of TREE (a commit, or a checkout at its
# HEAD), on the build box when it is up. Files are named from the
# repository root (`backend/spec/x_spec.cr`), all in one shard. The store
# path printed last has no GC root: copy what you need out of it.
# `just box-spec --rerun ...` runs it again rather than printing the stored
# result of the same run, which is what a flaky spec needs.
[doc("just spec over named files of TREE, on the box; files named from the repo root, one shard; the printed store path has no GC root")]
[positional-arguments]
box-spec tree +files:
    bash "{{ justfile_directory() }}/nix/boxrun/box-run.sh" spec "$@"

# plantuml/tools/txt-diff/run.sh on the build box: the shard's text art
# against the oracle's, CONSTRUCT [SEED] [COUNT] or `--dir DIR`, with this
# checkout's shard and oracle. Its JVMs run there, and with no box it is
# refused. Every run runs, never read back from the store. The store
# path printed last holds classes.tsv and differences.txt.
[doc("txt-diff (shard text art vs the oracle) on the box: CONSTRUCT [SEED] [COUNT], or --dir DIR")]
[positional-arguments]
box-txt-diff +args:
    bash "{{ justfile_directory() }}/nix/boxrun/box-run.sh" txtdiff "$@"

# plantuml/tools/corpus/oracle.sh on the build box: the picture oracle's
# verdict on every corpus diagram. The manifest comes back into
# plantuml/spec/fixtures/corpus/ only when its bytes changed. With no box
# it is refused.
[doc("the corpus manifest's oracle verdicts, recorded on the box; copied back only when changed")]
box-corpus-oracle:
    bash "{{ justfile_directory() }}/nix/boxrun/box-run.sh" corpus

# ui/spec/render/pixel-diff-dirs.sh on the build box: the pixels by which
# each same-named PNG pair of A_DIR and B_DIR differ, at FUZZ (default 0),
# counted by diff-pixels.sh, so a batch of ImageMagick compares runs there
# and not here. Both directories are copied into the store whole. With no
# box it is refused.
[doc("diff-pixels.sh over every same-named PNG pair of two dirs, on the box: name, then count, ERR or only-in-a/b")]
[positional-arguments]
box-pixel-diff a b *fuzz:
    bash "{{ justfile_directory() }}/nix/boxrun/box-run.sh" pixeldiff "$@"

# The performance harness (plan 1509 slice 0) on the build box: MCP start
# and tool-call latency, the app's pickup of an agent write, startup, and
# frame times while scrolling, typing and opening notes. `synth N` runs it
# on the synthetic large notebook; `notebook FILE N SMALL_ID LARGE_ID WORD
# SCROLL_SID [OPEN_SID...]` on a snapshot of FILE, staged on the box outside
# the store and deleted after. It judges nothing: checks.burl-perf-gate is
# the gate (perf/gate.sh, perf/budgets.tsv).
# perf/box-perf.sh says what each argument is.
box-perf *args:
    bash "{{ justfile_directory() }}/perf/box-perf.sh" "$@"

# An A/B of the perf gate's own harness between two revisions, built
# alternately on whichever builder the slot routes to, each run's load
# printed beside its numbers (plan 281, PERF-QUIET-A). perf/ab.sh says how.
perf-ab *args:
    bash "{{ justfile_directory() }}/perf/ab.sh" "$@"

# Serve a notebook to the phone, by hand, until Ctrl-C (plan 1507, REVIEW
# 1586: Paul chose "By hand" and "Inside serve: --no-migrate"). It runs
# the burl-backend installed on PATH, the same build as the burl-ui beside
# it, never this checkout's: opening a notebook migrates it to the opener's
# format, and --no-migrate=true makes serve refuse, unchanged, a notebook
# in any other format. Port 7373 is the one the laptop's firewall opens;
# BIND defaults to this machine's own LAN address. Press Enter here to show
# the six-digit code the phone asks for. Needs a burl release with
# --no-migrate.
serve-phone NOTEBOOK BIND="":
    #!/usr/bin/env bash
    set -euo pipefail
    backend=$(command -v burl-backend) || { echo "serve-phone: no burl-backend on PATH; install burl first" >&2; exit 2; }
    case $(readlink -f "$backend") in
      "{{ justfile_directory() }}"/*) echo "serve-phone: refusing $backend, a build of this checkout; use the installed burl" >&2; exit 2 ;;
    esac
    bind="{{ BIND }}"
    [ -n "$bind" ] || bind=$(ip -4 route get 1.1.1.1 | sed -n 's/.* src \([0-9.]*\).*/\1/p')
    [ -n "$bind" ] || { echo "serve-phone: could not find this machine's LAN address; pass BIND" >&2; exit 2; }
    echo "serve-phone: $(readlink -f "$backend") serving {{ NOTEBOOK }} on $bind:7373; Ctrl-C stops it"
    exec "$backend" serve "{{ NOTEBOOK }}" --bind="$bind" --port=7373 \
      --receive=true --forks=true --no-migrate=true
