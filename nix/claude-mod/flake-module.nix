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
  perSystem = { config, pkgs, lib, system, ... }:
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

      # The mod as published: the launcher, bin/burl-notebook, runs this
      # flake's burl-mcp by its store path, so a published mod serves a
      # notebook with no burl-mcp on PATH. A checkout's copy, which every
      # session started with --plugin-dir runs, finds burl-mcp on PATH.
      burlMcp = "${config.packages.burl-mcp}/bin/burl-mcp";
      bakedMod = pkgs.runCommand "claude-mod-${modVersion}" { } ''
        cp -R ${modSrc} $out
        chmod -R u+w $out
        substituteInPlace $out/bin/burl-notebook --replace-fail 'baked=""' 'baked="${burlMcp}"'
      '';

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

          cp -R ${bakedMod}/. "$new/"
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

          # The installed launcher runs burl-mcp by its store path, so a root
          # keeps a garbage collection from deleting it. nix-store comes
          # from the PATH of whoever runs this, as `nix run` does.
          if command -v nix-store > /dev/null 2>&1; then
            nix-store --add-root "$dir/burl-mcp-root" -r ${config.packages.burl-mcp} > /dev/null
          else
            echo "nix-store is not on PATH, so the burl-mcp the mod runs is not kept from garbage collection."
          fi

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

      # hooks/mcp.ts's guarantees (the burl-mcp servers a session runs, for the
      # fleet board's marker): each is removed from a copy of the mod in turn, and
      # `claude plugin test` on the copy must fail naming the test that guards it.
      checks.claude-mod-mcp-mutants = pkgs.runCommand "claude-mod-mcp-mutants"
        { nativeBuildInputs = [ pkgs.bash pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.diffutils claude ]; }
        ''
          export HOME=$TMPDIR/home
          mkdir -p "$HOME"
          cp -r ${modSrc} mod
          chmod -R u+w mod
          bash mod/tests/mcp-mutants.sh mod | tee mutants.log
          grep -q '^[0-9]* mutants killed, 0 not$' mutants.log || { echo "FAILED claude-mod-mcp-mutants: no all-killed verdict"; exit 1; }
          touch $out
        '';

      # bin/burl-notebook, the mod's own MCP server: its specs, which
      # `claude plugin test` does not run because they are a shell script,
      # and the published copy's baked burl-mcp.
      checks.claude-mod-launcher = pkgs.runCommand "claude-mod-launcher" { nativeBuildInputs = [ pkgs.coreutils pkgs.bash pkgs.gnugrep pkgs.gawk pkgs.sqlite ]; } ''
        fail() { echo "FAILED claude-mod-launcher: $*"; exit 1; }
        export HOME=$TMPDIR/home
        mkdir -p "$HOME"
        # The build sandbox has no /usr/bin/env, which the launcher's first
        # line names, so the copies run here have it pointed at bash.
        cp ${modSrc}/bin/burl-notebook launcher
        cp ${bakedMod}/bin/burl-notebook baked-launcher
        chmod u+w launcher baked-launcher
        patchShebangs launcher baked-launcher > /dev/null

        # The bake changes one line, the one that names burl-mcp.
        changed=$(diff ${modSrc}/bin/burl-notebook ${bakedMod}/bin/burl-notebook | grep -c '^>' || true)
        [ "$changed" = 1 ] || fail "the bake changed $changed lines of the launcher, expected 1"
        grep -qx 'baked="${burlMcp}"' ${bakedMod}/bin/burl-notebook || fail "the baked launcher does not name ${burlMcp}"
        echo "claude-mod-launcher: the bake names ${burlMcp} and changes nothing else"

        # The published launcher serves a notebook with no burl-mcp on PATH:
        # burl-mcp answers initialize as "burl", the stand-in as
        # "burl-notebook". The control is the checkout's copy, which with
        # the same PATH has no burl-mcp to run and answers as the stand-in.
        mkdir -p proj
        ${config.legacyPackages.plain-burl-backend}/bin/burl-backend create proj/project.burl > /dev/null 2>&1
        hello='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"check","version":"0"}}}'
        bare="${pkgs.coreutils}/bin:${pkgs.bash}/bin:${pkgs.gawk}/bin"
        baked=$(cd proj && echo "$hello" | env -i PATH="$bare" HOME="$HOME" timeout 20 ../baked-launcher 2>/dev/null)
        echo "$baked" | grep -q '"serverInfo":{"name":"burl",' || fail "the baked launcher did not serve the notebook: $baked"
        plain=$(cd proj && echo "$hello" | env -i PATH="$bare" HOME="$HOME" timeout 20 ../launcher 2>/dev/null)
        echo "$plain" | grep -q '"serverInfo":{"name":"burl-notebook",' || fail "CONTROL: the checkout's launcher served a notebook with no burl-mcp on PATH: $plain"
        echo "claude-mod-launcher: CONTROL the checkout's launcher, with the same PATH, answers as the stand-in"
        echo "claude-mod-launcher: the published launcher serves with no burl-mcp on PATH"

        # burl-support's F2 with the real burl-mcp, which writes a SQLite
        # header into a 0-byte file it is started on: the launcher never
        # starts it there, so the file stays 0 bytes and the stand-in answers.
        mkdir -p empty
        : > empty/project.burl
        zero=$(cd empty && echo "$hello" | env -i PATH="$bare" HOME="$HOME" timeout 20 ../baked-launcher 2>/dev/null) || true
        echo "$zero" | grep -q '"serverInfo":{"name":"burl-notebook",' || fail "a 0-byte project.burl was served: $zero"
        [ ! -s empty/project.burl ] || fail "the 0-byte project.burl was written to: $(wc -c < empty/project.burl) bytes"
        echo "claude-mod-launcher: a 0-byte project.burl is left at 0 bytes, and the stand-in answers"

        # A notebook restored through `sqlite3 .dump` reads user_version 0 and
        # keeps its schema; burl-mcp serves it (ADR-0025), and so must the
        # launcher. A SQLite database another app made is not refused here:
        # burl-mcp exits on it and changes the file, which the README names.
        mkdir -p restored
        sqlite3 proj/project.burl .dump | sqlite3 restored/project.burl
        [ "$(sqlite3 restored/project.burl 'pragma user_version')" = 0 ] || fail "CONTROL: the restored notebook's user_version is not 0"
        back=$(cd restored && echo "$hello" | env -i PATH="$bare" HOME="$HOME" timeout 20 ../baked-launcher 2>/dev/null) || true
        echo "$back" | grep -q '"serverInfo":{"name":"burl",' || fail "a notebook restored through .dump was not served: $back"
        echo "claude-mod-launcher: a notebook restored through sqlite3 .dump, user_version 0, is served"

        # The specs last, so the cases above run whatever the specs find:
        # under gawk, then under nawk, the BWK awk macOS's descends from.
        bash ${modSrc}/tests/launcher-spec.sh ./launcher
        mkdir -p nawk
        ln -s ${pkgs.nawk}/bin/nawk nawk/awk
        PATH="$PWD/nawk:$PATH" bash ${modSrc}/tests/launcher-spec.sh ./launcher
        echo "claude-mod-launcher: the specs pass under nawk too"
        touch $out
      '';

      checks.claude-mod-publish = pkgs.runCommand "claude-mod-publish" { } ''
        fail() { echo "FAILED claude-mod-publish: $*"; exit 1; }
        export HOME=$TMPDIR/home
        mkdir -p "$HOME"
        unset XDG_DATA_HOME

        # The sandbox has no nix-store and no store database, so a stub
        # stands in: it records the call and makes the root's symlink, as
        # `nix-store --add-root ROOT -r PATH` does for an indirect root.
        mkdir -p storestub
        printf '%s\n' "#!${pkgs.bash}/bin/bash" 'echo "$*" >> "$TMPDIR/nix-store.calls"' '[ "$1" = --add-root ] && [ "$3" = -r ] && ln -sfn "$4" "$2"' > storestub/nix-store
        chmod +x storestub/nix-store
        withStore="$PWD/storestub:$PATH"

        # With XDG_DATA_HOME unset, the mod lands under ~/.local/share and
        # nothing else in the home changes.
        PATH="$withStore" ${publishMod}/bin/burl-publish-mod > run1.log
        dest=$HOME/.local/share/burl/claude-mod

        # The burl-mcp the installed launcher names is kept from garbage
        # collection by a root beside the mod (burl-support's F3).
        root=$HOME/.local/share/burl/burl-mcp-root
        [ "$(readlink "$root")" = "${config.packages.burl-mcp}" ] || fail "no GC root for burl-mcp at $root: $(cat "$TMPDIR/nix-store.calls" 2>/dev/null)"
        echo "claude-mod-publish: $root roots ${config.packages.burl-mcp}"
        diff -r ${bakedMod} "$dest/" || fail "the installed tree differs from the baked mod"
        installed=$(${pkgs.jq}/bin/jq -r .version "$dest/.claude-plugin/plugin.json")
        [ "$installed" = "${modVersion}" ] || fail "installed version $installed, expected ${modVersion}"
        stray=$(cd "$HOME" && find . -mindepth 1 -not -path './.local/share/burl*' -not -path ./.local -not -path ./.local/share)
        [ -z "$stray" ] || fail "wrote outside the data folder: $stray"
        echo "claude-mod-publish: installed ${modVersion} under ~/.local/share, nothing else in HOME"

        # The last line's claude command, run against a stub claude, must
        # name the installed folder. The data folder has a space in it, as
        # macOS's does.
        # The control: with no nix-store on PATH, as here, no root is made,
        # and the run says so and still installs the mod.
        export XDG_DATA_HOME="$TMPDIR/data home"
        ${publishMod}/bin/burl-publish-mod > run2.log
        [ ! -e "$XDG_DATA_HOME/burl/burl-mcp-root" ] || fail "CONTROL: a root was made with no nix-store on PATH"
        grep -q "is not kept from garbage collection" run2.log || fail "CONTROL: a run with no nix-store did not say the root is missing"
        echo "claude-mod-publish: CONTROL with no nix-store, no root, and the run says so"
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
        diff -r ${bakedMod} "$dest/" || fail "the re-run's tree differs from the baked mod"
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
        diff -r ${bakedMod} "$dest/" || fail "a failed run changed the installed tree"
        echo "claude-mod-publish: a failed run removes its own copy"

        touch $out
      '';
    };
}
