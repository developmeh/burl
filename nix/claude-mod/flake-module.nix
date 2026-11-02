# checks.claude-mod: the burl mod for Claude Code (`claude-mod/`, plan 836)
# passes `claude plugin validate` and its own specs under
# `claude plugin test`.
#
# The claude that runs them comes from github:sadjow/claude-code-nix, the
# input /etc/nixos installs on this machine, pinned to the same rev so the
# check runs the claude the fleet runs. burl's nixpkgs carries 2.1.222,
# which predates function-hooks mods: its validate refuses the hooks module
# and it has no `plugin test` (measured 2026-10-29). Only `package.nix` is
# taken from the input, called against burl's nixpkgs, with unfree allowed
# for that one package.
#
# A broken copy of the mod must fail validate first. Without it, a check
# whose claude validated nothing would read as green.
{ inputs, ... }:
{
  perSystem = { pkgs, lib, system, ... }:
    let
      claudePkgs = import inputs.nixpkgs {
        inherit system;
        config.allowUnfreePredicate = p: lib.getName p == "claude-code";
      };
      claude = claudePkgs.callPackage "${inputs.claude-code-nix}/package.nix" { };
      modSrc = lib.fileset.toSource {
        root = ../../claude-mod;
        fileset = ../../claude-mod;
      };
      # The repository root as a marketplace: its manifest and the one
      # plugin it lists, nothing else.
      marketplaceSrc = lib.fileset.toSource {
        root = ../..;
        fileset = lib.fileset.unions [ ../../.claude-plugin ../../claude-mod ];
      };
      modVersion = (lib.importJSON ../../claude-mod/.claude-plugin/plugin.json).version;

      # Where the mod is installed without XDG_DATA_HOME, the way
      # Burl::Paths falls back for its other bases (backend/src/burl/paths.cr):
      # XDG_DATA_HOME wins on every platform, so a check that sets it never
      # writes a real home.
      dataFallback =
        if pkgs.stdenv.hostPlatform.isDarwin
        then ''$HOME/Library/Application Support''
        else ''$HOME/.local/share'';

      # `nix run .#publish_mod`: copies the mod out of the store into
      # <data>/burl/claude-mod. That path is a symlink to a sibling folder,
      # `.claude-mod-<version>-XXXXXX`, because a rename can replace a
      # symlink in one step and cannot replace a non-empty folder. A run
      # that dies before the rename leaves the previous copy in place.
      #
      # `afterCopy` runs between the copy and the rename. The shipped app
      # leaves it empty; the check passes a failure there.
      mkPublishMod = { afterCopy ? "" }: pkgs.writeShellApplication {
        name = "burl-publish-mod";
        runtimeInputs = [ pkgs.coreutils ];
        # A failure in afterCopy makes the rest unreachable, which is its point.
        excludeShellChecks = lib.optional (afterCopy != "") "SC2317";
        text = ''
          base="''${XDG_DATA_HOME:-}"
          if [ -z "$base" ]; then
            base="${dataFallback}"
          fi
          dir="$base/burl"
          dest="$dir/claude-mod"

          if [ -e "$dest" ] && [ ! -L "$dest" ]; then
            echo "$dest is a folder this command did not make; move it away and run again." >&2
            exit 1
          fi

          mkdir -p "$dir"
          new=$(mktemp -d "$dir/.claude-mod-${modVersion}-XXXXXX")
          link=""
          trap 'rm -rf "$new" ''${link:+"$link"}' EXIT

          cp -R ${modSrc}/. "$new/"
          chmod -R u+w "$new"
          ${afterCopy}

          link="$dir/.claude-mod-link-$$"
          ln -s "$(basename "$new")" "$link"
          mv -T "$link" "$dest"
          trap - EXIT

          # Earlier copies, and any a killed run left behind.
          for old in "$dir"/.claude-mod-*; do
            if [ -e "$old" ] && [ "$old" != "$new" ]; then
              rm -rf "$old"
            fi
          done

          # <data>/burl is also a marketplace, so Claude Code's plugin
          # manager can install the mod with no clone of the repository.
          # The repository's manifest serves unchanged: its ./claude-mod is
          # the link above. The plugin must sit inside the marketplace
          # folder, because install does not follow a symlink out of it
          # (measured 2026-11-01, Claude Code 2.1.312: the plugin installed
          # and then failed to load).
          mkdir -p "$dir/.claude-plugin"
          cp ${marketplaceSrc}/.claude-plugin/marketplace.json "$dir/.claude-plugin/.marketplace.json.$$"
          chmod u+w "$dir/.claude-plugin/.marketplace.json.$$"
          mv -T "$dir/.claude-plugin/.marketplace.json.$$" "$dir/.claude-plugin/marketplace.json"

          echo "Or install it with Claude Code's plugin manager:"
          echo "  claude plugin marketplace add $(printf '%q' "$dir")"
          echo "  claude plugin install burl@burl"
          echo "burl mod ${modVersion} is installed in $dest. Start Claude Code with: claude --plugin-dir $(printf '%q' "$dest")"
        '';
      };
      publishMod = mkPublishMod { };
    in
    {
      apps.publish_mod = {
        type = "app";
        program = lib.getExe publishMod;
        meta.description = "Install the burl mod for Claude Code into burl's data folder";
      };

      checks.claude-mod = pkgs.runCommand "claude-mod" { } ''
        export HOME=$TMPDIR/home
        mkdir -p "$HOME"
        version=$(${claude}/bin/claude --version)
        if [ -z "$version" ]; then
          echo "CONTROL FAILED claude-mod: claude --version printed nothing"
          exit 1
        fi
        echo "CONTROL claude-mod: claude $version"
        cp -r ${modSrc} mod
        chmod -R u+w mod

        # A contract may export types and nothing else, so a value export
        # is an error validate must report.
        cp -r mod broken
        echo 'export {}' >> broken/types/index.d.ts
        if ${claude}/bin/claude plugin validate broken > broken.log 2>&1; then
          echo "CONTROL FAILED claude-mod: a broken contract passed validate"
          cat broken.log
          exit 1
        fi
        echo "CONTROL claude-mod: a broken contract fails validate"

        ${claude}/bin/claude plugin validate mod
        ${claude}/bin/claude plugin test mod

        # validate passes a marketplace whose plugin source is missing
        # (measured 2026-11-01, Claude Code 2.1.312), so the source is
        # checked here as well.
        ${claude}/bin/claude plugin validate ${marketplaceSrc}
        src=$(${pkgs.jq}/bin/jq -r '.plugins[] | select(.name == "burl") | .source' ${marketplaceSrc}/.claude-plugin/marketplace.json)
        if [ ! -f "${marketplaceSrc}/$src/.claude-plugin/plugin.json" ]; then
          echo "FAILED claude-mod: marketplace.json's burl source '$src' holds no plugin.json"
          exit 1
        fi
        echo "claude-mod: marketplace.json lists burl from $src"
        touch $out
      '';

      checks.claude-mod-publish = pkgs.runCommand "claude-mod-publish" { } ''
        fail() { echo "FAILED claude-mod-publish: $*"; exit 1; }
        export HOME=$TMPDIR/home
        mkdir -p "$HOME"
        unset XDG_DATA_HOME

        # With XDG_DATA_HOME unset, the mod lands under ~/.local/share and
        # nothing else in the home changes.
        ${publishMod}/bin/burl-publish-mod > run1.log
        dest=$HOME/.local/share/burl/claude-mod
        diff -r ${modSrc} "$dest/" || fail "the installed tree differs from claude-mod"
        installed=$(${pkgs.jq}/bin/jq -r .version "$dest/.claude-plugin/plugin.json")
        [ "$installed" = "${modVersion}" ] || fail "installed version $installed, expected ${modVersion}"
        stray=$(cd "$HOME" && find . -mindepth 1 -not -path './.local/share/burl*' -not -path ./.local -not -path ./.local/share)
        [ -z "$stray" ] || fail "wrote outside the data folder: $stray"
        echo "claude-mod-publish: installed ${modVersion} under ~/.local/share, nothing else in HOME"

        # The last line's claude command, run against a stub claude, must
        # name the installed folder. The data folder has a space in it, as
        # macOS's does.
        export XDG_DATA_HOME="$TMPDIR/data home"
        ${publishMod}/bin/burl-publish-mod > run2.log
        dest="$XDG_DATA_HOME/burl/claude-mod"
        last=$(tail -n 1 run2.log)
        case "$last" in
          *"${modVersion}"*"$dest"*) ;;
          *) fail "last line names neither the version nor $dest: $last" ;;
        esac
        mkdir stub
        printf '#!${pkgs.runtimeShell}\nprintf "%%s\\n" "$2" > %s\n' "$TMPDIR/stub.out" > stub/claude
        chmod +x stub/claude
        PATH=$TMPDIR/stub:$PATH eval "''${last#*with: }"
        [ "$(cat stub.out)" = "$dest" ] || fail "the printed command passes '$(cat stub.out)', not '$dest'"
        echo "claude-mod-publish: the printed command passes the installed folder"

        # The plugin-manager lines it printed install the mod, and Claude
        # Code loads it. "failed to load" is what a plugin outside the
        # marketplace folder shows, so the status line is the evidence.
        cmp ${marketplaceSrc}/.claude-plugin/marketplace.json "$XDG_DATA_HOME/burl/.claude-plugin/marketplace.json" \
          || fail "the installed marketplace.json differs from the repository's"
        grep '^  claude plugin ' run2.log > plugin-lines
        [ "$(wc -l < plugin-lines)" = 2 ] || fail "expected 2 plugin-manager lines, got: $(cat plugin-lines)"
        while read -r line; do
          PATH=${claude}/bin:$PATH eval "$line" > plugin.log 2>&1 < /dev/null || { cat plugin.log; fail "'$line' failed"; }
        done < plugin-lines
        ${claude}/bin/claude plugin list > plugin-list.log 2>&1
        grep -A4 'burl@burl' plugin-list.log | grep -q 'enabled' || { cat plugin-list.log; fail "burl@burl is not enabled after the printed install"; }
        echo "claude-mod-publish: the printed plugin-manager lines install burl@burl, enabled"

        # A re-run replaces the copy and leaves one folder behind the link.
        echo old > "$dest/marker"
        ${publishMod}/bin/burl-publish-mod > run3.log
        [ ! -e "$dest/marker" ] || fail "a re-run kept the old copy"
        diff -r ${modSrc} "$dest/" || fail "the re-run's tree differs from claude-mod"
        count=$(find "$XDG_DATA_HOME/burl" -mindepth 1 -maxdepth 1 -name '.claude-mod-*' | wc -l)
        [ "$count" = 1 ] || fail "$count copies after a re-run, expected 1"
        echo "claude-mod-publish: a re-run replaces the copy"

        # A run killed between the copy and the rename leaves the previous
        # copy. The control is the folder it copied into: without it, a run
        # that died before copying anything would pass too.
        echo old > "$dest/marker"
        ${(mkPublishMod { afterCopy = "kill -KILL $$"; })}/bin/burl-publish-mod > run4.log 2>&1 && fail "the killed run exited 0"
        [ "$(cat "$dest/marker")" = old ] || fail "the killed run changed the previous copy"
        count=$(find "$XDG_DATA_HOME/burl" -mindepth 1 -maxdepth 1 -name '.claude-mod-*' | wc -l)
        [ "$count" = 2 ] || fail "CONTROL: the killed run left $count copies, expected the old one and its own"
        echo "claude-mod-publish: CONTROL the killed run had copied the mod"
        echo "claude-mod-publish: a killed run leaves the previous copy"

        # The next run clears what the killed one left.
        ${publishMod}/bin/burl-publish-mod > run5.log
        count=$(find "$XDG_DATA_HOME/burl" -mindepth 1 -maxdepth 1 -name '.claude-mod-*' | wc -l)
        [ "$count" = 1 ] || fail "$count copies after recovering, expected 1"
        echo "claude-mod-publish: the next run clears the killed run's copy"

        # A failure that exits cleans up its own copy.
        ${(mkPublishMod { afterCopy = "exit 3"; })}/bin/burl-publish-mod > run6.log 2>&1 && fail "the failing run exited 0"
        count=$(find "$XDG_DATA_HOME/burl" -mindepth 1 -maxdepth 1 -name '.claude-mod-*' | wc -l)
        [ "$count" = 1 ] || fail "a failed run left $count copies, expected 1"
        diff -r ${modSrc} "$dest/" || fail "a failed run changed the installed tree"
        echo "claude-mod-publish: a failed run removes its own copy"

        touch $out
      '';
    };
}
