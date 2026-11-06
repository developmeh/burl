# The burl-fleet skill for Claude Code (`claude-skill/`, plan 836): how to
# run a fleet of sessions the way burl is built, packaged with the mod and
# a starter notebook.
#
# `claude-skill/` holds only the text and the scripts. The package adds
# two things at build time, so neither can fall behind the repository:
#
#   assets/claude-mod   this repository's claude-mod/, unbaked. A baked
#                       launcher names a /nix/store path that a .skill
#                       unpacked on another machine does not have; the
#                       skill's bootstrap puts burl-mcp on PATH instead.
#   assets/starter.burl a fresh notebook made by scripts/make-starter.sh
#                       with this flake's burl-backend and burl-mcp, so it
#                       is always at the flake's schema and no binary is
#                       kept in git. It is not bit-reproducible: notes
#                       carry wall-clock timestamps and time-based ids
#                       (two runs measured 2026-11-06 differ throughout
#                       their `.dump`). Each project copies it once, so
#                       nothing depends on its bytes.
{ inputs, ... }:
{
  perSystem = { config, pkgs, lib, system, burlVersion, ... }:
    let
      # The same claude as nix/claude-mod/flake-module.nix, which says why
      # it is not nixpkgs'.
      claudePkgs = import inputs.nixpkgs {
        inherit system;
        config.allowUnfreePredicate = p: lib.getName p == "claude-code";
      };
      claude = claudePkgs.callPackage "${inputs.claude-code-nix}/package.nix" { };

      skillSrc = lib.fileset.toSource {
        root = ../../claude-skill;
        fileset = ../../claude-skill;
      };
      modSrc = lib.fileset.toSource {
        root = ../../claude-mod;
        fileset = ../../claude-mod;
      };
      backend = config.packages.burl-backend;
      mcp = config.packages.burl-mcp;

      # The folder Claude Code reads a skill from is named for the skill,
      # and the archive's top folder is the same name.
      skillName = "burl-fleet";

      skill = pkgs.runCommand "burl-fleet-skill-${burlVersion}"
        { nativeBuildInputs = [ pkgs.jq pkgs.sqlite backend mcp ]; }
        ''
          export HOME=$TMPDIR/home
          mkdir -p "$HOME"
          cp -R ${skillSrc} $out
          chmod -R u+w $out
          cp -R ${modSrc} $out/assets/claude-mod
          # Every write records the host and device that made it, so the
          # starter records placeholders, as make-starter.sh's own default.
          BURL_HOSTNAME=starter BURL_DEVICE_ID=starter bash $out/scripts/make-starter.sh $out/assets/starter.burl
          for f in $out/assets/starter.burl-wal $out/assets/starter.burl-shm; do
            if [ -e "$f" ]; then
              echo "FAILED burl-fleet-skill: make-starter.sh left $f, so starter.burl alone is not the notebook"
              exit 1
            fi
          done
          [ "$(sqlite3 $out/assets/starter.burl 'pragma integrity_check')" = ok ]
        '';

      archive = pkgs.runCommand "burl-fleet-skill-archive-${burlVersion}"
        { nativeBuildInputs = [ pkgs.zip ]; }
        ''
          mkdir -p $out
          cp -R ${skill} ${skillName}
          chmod -R u+w ${skillName}
          zip -qrX $out/${skillName}.skill ${skillName}
        '';

      # Where the skill is installed without XDG_DATA_HOME: as publish_mod
      # does (nix/claude-mod/flake-module.nix).
      dataFallback =
        if pkgs.stdenv.hostPlatform.isDarwin
        then ''$HOME/Library/Application Support''
        else ''$HOME/.local/share'';

      # `nix run .#publish_skill`: copies the skill out of the store into
      # <data>/burl/claude-skill, the same way publish_mod copies the mod
      # (a symlink to a sibling folder, swapped by one rename), then links
      # <claude config>/skills/burl-fleet to it, which is where Claude Code
      # finds a person's own skills. Both are refused, before anything is
      # copied, when a folder this command did not make is already there.
      publishSkill = pkgs.writeShellApplication {
        name = "burl-publish-skill";
        runtimeInputs = [ pkgs.coreutils ];
        text = ''
          base="''${XDG_DATA_HOME:-}"
          if [ -z "$base" ]; then
            base="${dataFallback}"
          fi
          dir="$base/burl"
          dest="$dir/claude-skill"
          skills="''${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills"
          link="$skills/${skillName}"

          if [ -e "$dest" ] && [ ! -L "$dest" ]; then
            echo "$dest is a folder this command did not make; move it away and run again." >&2
            exit 1
          fi
          if { [ -e "$link" ] || [ -L "$link" ]; } && [ "$(readlink "$link")" != "$dest" ]; then
            echo "$link is not this command's link to $dest; move it away and run again." >&2
            exit 1
          fi

          mkdir -p "$dir"
          new=$(mktemp -d "$dir/.claude-skill-${burlVersion}-XXXXXX")
          tmp=""
          trap 'rm -rf "$new" ''${tmp:+"$tmp"}' EXIT

          cp -R ${skill}/. "$new/"
          chmod -R u+w "$new"

          tmp="$dir/.claude-skill-link-$$"
          ln -s "$(basename "$new")" "$tmp"
          mv -T "$tmp" "$dest"
          trap - EXIT

          for old in "$dir"/.claude-skill-*; do
            if [ -e "$old" ] && [ "$old" != "$new" ]; then
              rm -rf "$old"
            fi
          done

          mkdir -p "$skills"
          ln -s "$dest" "$skills/.${skillName}-link-$$"
          mv -T "$skills/.${skillName}-link-$$" "$link"

          echo "For claude.ai, upload ${archive}/${skillName}.skill"
          echo "burl-fleet skill ${burlVersion} is installed in $dest, and Claude Code finds it through $link"
        '';
      };

      # The checks' own sandbox: a HOME, data and config folders that are
      # not the builder's, and a claude config folder Claude Code is told
      # about, so nothing here can write a real ~/.claude.
      sandboxHome = ''
        export HOME=$TMPDIR/home
        export XDG_DATA_HOME=$TMPDIR/data XDG_CONFIG_HOME=$TMPDIR/config XDG_STATE_HOME=$TMPDIR/state
        export CLAUDE_CONFIG_DIR=$TMPDIR/claude-config
        mkdir -p "$HOME" "$XDG_DATA_HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$CLAUDE_CONFIG_DIR"
      '';

      # The scrub: what must never ship in the skill. The mod is exempt (its
      # comments keep their provenance, plan 836), and so is nixos.org, which
      # step 0 links; "nixos" alone is this machine's hostname.
      scrub = pkgs.writeShellScript "claude-skill-scrub" ''
        # scrub <folder>: prints every offending line and exits 1, exits 2
        # when grep itself fails, or exits 0.
        #
        # One pattern, because grep -P takes only one: given several it
        # exits 2 and prints nothing, which a test of its output reads as
        # clean. So grep's own status decides, never its output.
        set -u
        home='/home/[a-z_][a-z0-9_-]*'
        email='[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}'
        user='paulscoder'
        host='(?<![A-Za-z0-9_.-])nixos(?![A-Za-z0-9_-]|\.org)'
        ${pkgs.gnugrep}/bin/grep -rnaP --exclude-dir=claude-mod \
          "$home|$email|$user|$host" "$1" > hits
        case $? in
          0) cut -c1-200 hits; exit 1 ;;
          1) exit 0 ;;
          *) echo "the scrub's grep failed"; exit 2 ;;
        esac
      '';

      # Every part of SKILL.md's frontmatter Claude Code reads: the block
      # between the first two `---` lines parses as YAML, its name is the
      # folder's, and it has a description.
      frontmatter = pkgs.writeShellScript "claude-skill-frontmatter" ''
        # frontmatter <SKILL.md>: exits 1 with the reason, or prints the name.
        set -u
        f=$1
        [ "$(${pkgs.coreutils}/bin/head -n 1 "$f")" = --- ] || { echo "$f does not open with ---"; exit 1; }
        ${pkgs.gawk}/bin/awk 'NR > 1 && /^---$/ { done = 1; exit } NR > 1 { print } END { exit !done }' "$f" > fm.yaml \
          || { echo "$f has no closing ---"; exit 1; }
        name=$(${pkgs.yq-go}/bin/yq -e '.name' fm.yaml) || { echo "$f: no name, or the frontmatter is not YAML"; exit 1; }
        desc=$(${pkgs.yq-go}/bin/yq -e '.description' fm.yaml) || { echo "$f: no description"; exit 1; }
        [ "$name" = ${skillName} ] || { echo "$f: name is '$name', not ${skillName}"; exit 1; }
        [ -n "$desc" ] || { echo "$f: the description is empty"; exit 1; }
        echo "$name"
      '';
    in
    {
      packages.burl-fleet-skill = skill;
      packages.burl-fleet-skill-archive = archive;

      apps.publish_skill = {
        type = "app";
        program = lib.getExe publishSkill;
        meta.description = "Install the burl-fleet skill where Claude Code finds a person's skills";
      };

      # The package's own text: SKILL.md's frontmatter, every script under
      # bash -n and shellcheck, and the scrub. Each is first shown failing
      # on a copy broken for it, so a check that read nothing is not green.
      checks.claude-skill = pkgs.runCommand "claude-skill"
        { nativeBuildInputs = [ pkgs.bash pkgs.shellcheck pkgs.coreutils pkgs.unzip ]; }
        ''
          fail() { echo "FAILED claude-skill: $*"; exit 1; }
          s=${skill}

          # The archive holds the package, under one folder named for it.
          unzip -q ${archive}/${skillName}.skill -d unpacked
          [ "$(ls unpacked)" = ${skillName} ] || fail "the archive's top level is '$(ls unpacked)', not ${skillName}"
          diff -r "$s" unpacked/${skillName} || fail "the archive differs from the package"
          echo "claude-skill: the archive unpacks to ${skillName}/, the package"

          # The mod is the repository's, byte for byte.
          diff -r ${modSrc} "$s/assets/claude-mod" || fail "assets/claude-mod is not the repository's claude-mod/"
          echo "claude-skill: assets/claude-mod is the repository's claude-mod/"

          # Frontmatter.
          sed '0,/^name:/s/^name:.*/name: [unclosed/' "$s/SKILL.md" > broken-fm.md
          ${frontmatter} broken-fm.md > /dev/null && fail "CONTROL: a SKILL.md whose name is not YAML passed"
          echo "claude-skill: CONTROL a SKILL.md whose frontmatter is not YAML fails"
          name=$(${frontmatter} "$s/SKILL.md") || fail "$name"
          echo "claude-skill: SKILL.md's frontmatter parses, name $name"

          # Scripts: every one, counted, so an empty glob is not a pass.
          n=0
          for f in "$s"/scripts/*.sh; do
            bash -n "$f" || fail "bash -n $f"
            shellcheck "$f" || fail "shellcheck $f"
            n=$((n + 1))
          done
          [ "$n" -ge 1 ] || fail "no scripts under scripts/"
          printf '%s\n' 'x=$(echo' > broken.sh
          bash -n broken.sh 2> /dev/null && fail "CONTROL: bash -n passed a script that does not parse"
          printf '%s\n' '#!/usr/bin/env bash' 'rm -rf $1/x' > unquoted.sh
          shellcheck unquoted.sh > /dev/null && fail "CONTROL: shellcheck passed an unquoted rm"
          echo "claude-skill: CONTROL bash -n and shellcheck each fail a script broken for them"
          echo "claude-skill: $n scripts pass bash -n and shellcheck"

          # Scrub: the package with the mod left out. Each pattern has its
          # own planted line, and nixos.org must not trip it.
          for plant in /home/someone/x someone@example.com paulscoder 'host nixos here'; do
            mkdir -p planted
            printf 'a line with %s in it\n' "$plant" > planted/f.md
            rc=0
            ${scrub} planted > /dev/null || rc=$?
            [ "$rc" = 1 ] || fail "CONTROL: the scrub exited $rc on '$plant', not 1"
          done
          printf 'see https://nixos.org/download\n' > planted/f.md
          ${scrub} planted || fail "CONTROL: the scrub failed nixos.org"
          echo "claude-skill: CONTROL the scrub catches each planted pattern and passes nixos.org"
          ${scrub} "$s" || fail "the scrub found the lines above"
          echo "claude-skill: the scrub finds nothing outside assets/claude-mod"

          touch $out
        '';

      # bootstrap.sh --install in a sandbox HOME: the starter's guidance reads
      # complete:true afterwards, and the mod is installed through
      # publish_mod when BURL_FLAKE is set. Also fleet-launch.sh, which needs
      # BURL_MCP_SERVER and passes BURL_OWNER only when it is set.
      checks.claude-skill-bootstrap = pkgs.runCommand "claude-skill-bootstrap"
        { nativeBuildInputs = [ pkgs.bash pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.gawk pkgs.jq pkgs.sqlite pkgs.git pkgs.diffutils backend mcp claude ]; }
        ''
          fail() { echo "FAILED claude-skill-bootstrap: $*"; exit 1; }
          ${sandboxHome}
          cp -R ${skill} skill
          chmod -R u+w skill
          patchShebangs skill/scripts > /dev/null

          # Stand-ins for what the sandbox has no use for: zellij answers its
          # version, and nix records its calls, runs this flake's publish_mod
          # for `nix run <flake>#publish_mod`, and fails anything else, so a
          # bootstrap that tried to install would fail here.
          mkdir -p stubs
          printf '%s\n' "#!${pkgs.bash}/bin/bash" 'echo "zellij 0.45.1"' > stubs/zellij
          printf '%s\n' "#!${pkgs.bash}/bin/bash" \
            'echo "$*" >> "$TMPDIR/nix.calls"' \
            'case "$1 $2" in "--version "*) echo "nix (stub) 2.31"; exit 0 ;; "flake --help") exit 0 ;; esac' \
            'case "$1 $2" in "run "*"#publish_mod") shift 2; exec ${config.apps.publish_mod.program} "$@" ;; esac' \
            'echo "stub nix refuses: $*" >&2; exit 1' > stubs/nix
          chmod +x stubs/*
          export PATH="$PWD/stubs:$PATH"

          guidance() {  # guidance <notebook> <note id>: prints complete, true or false
            printf '%s\n' \
              '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"check","version":"0"}}}' \
              '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
              "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"burl_guidance_read\",\"arguments\":{\"id\":$2}}}" \
              | burl-mcp "$1" 2> /dev/null | jq -r 'select(.id == 2) | .result.content[0].text | fromjson | .complete'
          }

          # The control: the starter as packaged reads complete:false on this
          # device. Its acceptance was made by the device "starter" at build
          # time, and must not count anywhere else.
          cp skill/assets/starter.burl raw.burl
          chmod u+w raw.burl
          for id in $(cat skill/assets/starter.burl.guidance-ids); do
            [ "$(guidance raw.burl "$id")" = false ] || fail "CONTROL: note $id of the unaccepted starter reads complete:$(guidance raw.burl "$id")"
          done
          echo "claude-skill-bootstrap: CONTROL the packaged starter reads complete:false here before bootstrap"

          # Arm 1, the control: no BURL_FLAKE, so the mod is copied.
          mkdir -p proj && git -C proj init -q
          unset BURL_FLAKE
          BURL_MCP_SERVER=check-burl bash skill/scripts/bootstrap.sh --install --project proj > boot1.log 2>&1 \
            || { cat boot1.log; fail "bootstrap --install exited non-zero"; }
          mod="$XDG_DATA_HOME/burl/claude-mod"
          [ -d "$mod" ] && [ ! -L "$mod" ] || fail "with no BURL_FLAKE the mod was not copied as a folder"
          diff -r skill/assets/claude-mod "$mod" || fail "the copied mod differs from the skill's"
          [ ! -e "$TMPDIR/nix.calls" ] || ! grep -q '^run ' "$TMPDIR/nix.calls" || fail "CONTROL: nix run was called with no BURL_FLAKE"
          echo "claude-skill-bootstrap: CONTROL with no BURL_FLAKE the mod is copied, and nix run is not called"

          nb=$PWD/proj/proj.burl
          for id in $(cat skill/assets/starter.burl.guidance-ids); do
            [ "$(guidance "$nb" "$id")" = true ] || { cat boot1.log; fail "note $id reads complete:$(guidance "$nb" "$id") after bootstrap"; }
          done
          echo "claude-skill-bootstrap: after bootstrap --install, guidance on notes $(tr '\n' ' ' < skill/assets/starter.burl.guidance-ids)reads complete:true"
          [ "$(jq -r '.mcpServers["check-burl"].args[0]' proj/.mcp.json)" = "$nb" ] || fail "proj/.mcp.json does not serve $nb: $(cat proj/.mcp.json)"
          echo "claude-skill-bootstrap: proj/.mcp.json serves the notebook as check-burl"

          # A second run changes nothing and reports it all present.
          BURL_MCP_SERVER=check-burl bash skill/scripts/bootstrap.sh --check --project proj > check1.log 2>&1 \
            || { cat check1.log; fail "bootstrap --check after --install did not exit 0"; }
          grep -qx 'all present' check1.log || { cat check1.log; fail "--check after --install did not say all present"; }
          echo "claude-skill-bootstrap: --check after --install says all present"

          # Arm 2: BURL_FLAKE set, in a fresh data folder, so the mod goes in
          # through publish_mod and a later publish_mod can replace it.
          export XDG_DATA_HOME=$TMPDIR/data2
          mkdir -p "$XDG_DATA_HOME"
          : > "$TMPDIR/nix.calls"
          BURL_FLAKE=check-flake BURL_MCP_SERVER=check-burl bash skill/scripts/bootstrap.sh --install > boot2.log 2>&1 \
            || { cat boot2.log; fail "bootstrap --install with BURL_FLAKE exited non-zero"; }
          grep -qx 'run check-flake#publish_mod' "$TMPDIR/nix.calls" || { cat boot2.log; fail "nix run check-flake#publish_mod was not called: $(cat "$TMPDIR/nix.calls")"; }
          mod="$XDG_DATA_HOME/burl/claude-mod"
          [ -L "$mod" ] && [ -f "$mod/.claude-plugin/plugin.json" ] || fail "with BURL_FLAKE the mod is not publish_mod's link: $(ls -la "$XDG_DATA_HOME/burl")"
          ${config.apps.publish_mod.program} > republish.log 2>&1 || { cat republish.log; fail "publish_mod refused after bootstrap installed the mod"; }
          echo "claude-skill-bootstrap: with BURL_FLAKE the mod is installed by publish_mod, and publish_mod can run again"

          # --project as a person types it quoted, "~/proj": the ~ is expanded
          # against HOME, and the notebook and .mcp.json land there. The
          # plain relative project above is the control.
          mkdir -p "$HOME/tilde"
          unset BURL_FLAKE
          BURL_MCP_SERVER=check-burl bash skill/scripts/bootstrap.sh --install --project '~/tilde' > boot3.log 2>&1 \
            || { cat boot3.log; fail "bootstrap --install --project '~/tilde' exited non-zero"; }
          [ -f "$HOME/tilde/tilde.burl" ] || { cat boot3.log; fail "--project '~/tilde' put no notebook in $HOME/tilde"; }
          [ "$(jq -r '.mcpServers["check-burl"].args[0]' "$HOME/tilde/.mcp.json")" = "$HOME/tilde/tilde.burl" ] \
            || fail "$HOME/tilde/.mcp.json does not serve $HOME/tilde/tilde.burl: $(cat "$HOME/tilde/.mcp.json")"
          echo "claude-skill-bootstrap: --project '~/tilde' expands ~ against HOME"

          # --notebook with an absolute path stays that path, not
          # <project>//<path>.
          mkdir -p absproj notebooks
          abs=$PWD/notebooks/elsewhere.burl
          BURL_MCP_SERVER=check-burl bash skill/scripts/bootstrap.sh --install --project absproj --notebook "$abs" > boot4.log 2>&1 \
            || { cat boot4.log; fail "bootstrap --notebook $abs exited non-zero"; }
          [ -f "$abs" ] || { cat boot4.log; fail "--notebook $abs made no notebook there: $(find absproj notebooks)"; }
          [ "$(jq -r '.mcpServers["check-burl"].args[0]' absproj/.mcp.json)" = "$abs" ] \
            || fail "absproj/.mcp.json does not serve $abs: $(cat absproj/.mcp.json)"
          echo "claude-skill-bootstrap: an absolute --notebook stays absolute"

          # A project that is not there is refused before anything is
          # installed, in a home where nothing has been.
          rc=0
          HOME=$TMPDIR/home-missing XDG_DATA_HOME=$TMPDIR/data-missing BURL_MCP_SERVER=check-burl \
            bash skill/scripts/bootstrap.sh --install --project "$TMPDIR/no-such-project" > boot5.log 2>&1 || rc=$?
          [ "$rc" != 0 ] || { cat boot5.log; fail "a missing --project was not refused"; }
          grep -q "no folder $TMPDIR/no-such-project" boot5.log || { cat boot5.log; fail "the refusal does not name the missing project"; }
          [ ! -e "$TMPDIR/home-missing" ] && [ ! -e "$TMPDIR/data-missing" ] \
            || { cat boot5.log; fail "a refused --project still installed: $(find "$TMPDIR/home-missing" "$TMPDIR/data-missing" 2> /dev/null | head)"; }
          echo "claude-skill-bootstrap: a missing --project is refused before anything is installed"

          # fleet-launch.sh refuses without BURL_MCP_SERVER, and passes
          # BURL_OWNER only when it is set. zellij lists one lanes tab with
          # room and no panes, which is all a --dry-run reads.
          printf '%s\n' "#!${pkgs.bash}/bin/bash" \
            'case "$*" in' \
            '  "action list-tabs") printf "TAB_ID POSITION NAME\n3 1 lanes-1\n" ;;' \
            '  "action list-panes --tab") printf "TAB_ID POS NAME PANE_ID TYPE\n" ;;' \
            '  *) echo "zellij 0.45.1" ;;' \
            'esac' > stubs/zellij
          export ZELLIJ=0 ZELLIJ_PANE_ID=1
          # The refusal's own words: with the line gone, `set -u` still stops
          # the script with "BURL_MCP_SERVER: unbound variable", which names
          # the variable too and says nothing of what to do.
          # Empty and whitespace-only are refused too: the mod trims the value
          # and treats what is left of "   " as unset.
          for v in unset "" "   "; do
            rc=0
            if [ "$v" = unset ]; then
              env -u BURL_MCP_SERVER bash skill/scripts/fleet-launch.sh lane lane-x --dry-run > launch0.log 2>&1 || rc=$?
            else
              env BURL_MCP_SERVER="$v" bash skill/scripts/fleet-launch.sh lane lane-x --dry-run > launch0.log 2>&1 || rc=$?
            fi
            [ "$rc" = 2 ] || { cat launch0.log; fail "fleet-launch.sh with BURL_MCP_SERVER '$v' exited $rc, not 2"; }
            grep -q 'BURL_MCP_SERVER is not set: export' launch0.log || { cat launch0.log; fail "the refusal for '$v' does not say BURL_MCP_SERVER is not set"; }
          done
          echo "claude-skill-bootstrap: fleet-launch.sh refuses BURL_MCP_SERVER unset, empty and blank, and says why"
          env BURL_MCP_SERVER=burl-burl bash skill/scripts/fleet-launch.sh lane lane-x --dry-run > launch3.log 2>&1 \
            || { cat launch3.log; fail "fleet-launch.sh with BURL_MCP_SERVER=burl-burl failed"; }
          grep -q 'BURL_MCP_SERVER=burl-burl' launch3.log || { cat launch3.log; fail "BURL_MCP_SERVER=burl-burl was not passed"; }
          echo "claude-skill-bootstrap: CONTROL fleet-launch.sh launches with BURL_MCP_SERVER=burl-burl"
          env -u BURL_OWNER BURL_MCP_SERVER=check-burl bash skill/scripts/fleet-launch.sh lane lane-x --dry-run > launch1.log 2>&1 \
            || { cat launch1.log; fail "fleet-launch.sh --dry-run failed"; }
          grep -q 'BURL_MCP_SERVER=check-burl' launch1.log || { cat launch1.log; fail "the launch does not pass BURL_MCP_SERVER"; }
          if grep -q BURL_OWNER launch1.log; then cat launch1.log; fail "BURL_OWNER was passed when unset"; fi
          BURL_OWNER=Someone BURL_MCP_SERVER=check-burl bash skill/scripts/fleet-launch.sh lane lane-x --dry-run > launch2.log 2>&1 \
            || { cat launch2.log; fail "fleet-launch.sh --dry-run with BURL_OWNER failed"; }
          grep -q 'BURL_OWNER=Someone' launch2.log || { cat launch2.log; fail "BURL_OWNER was not passed when set"; }
          echo "claude-skill-bootstrap: fleet-launch.sh passes BURL_MCP_SERVER, and BURL_OWNER only when set"

          touch $out
        '';

      # publish_skill in a sandbox: the copy, the link Claude Code reads,
      # the refusals, and nothing written outside the two folders.
      checks.claude-skill-publish = pkgs.runCommand "claude-skill-publish"
        { nativeBuildInputs = [ pkgs.coreutils pkgs.findutils pkgs.diffutils ]; }
        ''
          fail() { echo "FAILED claude-skill-publish: $*"; exit 1; }
          export HOME=$TMPDIR/home
          mkdir -p "$HOME"
          unset XDG_DATA_HOME CLAUDE_CONFIG_DIR

          # With neither set: ~/.local/share/burl/claude-skill, and the link
          # in ~/.claude/skills, and nothing else in HOME.
          ${publishSkill}/bin/burl-publish-skill > run1.log || { cat run1.log; fail "the first run failed"; }
          dest=$HOME/.local/share/burl/claude-skill
          link=$HOME/.claude/skills/${skillName}
          diff -r ${skill} "$dest/" || fail "the installed tree differs from the package"
          [ "$(readlink "$link")" = "$dest" ] || fail "$link does not point at $dest: $(readlink "$link")"
          [ -f "$link/SKILL.md" ] || fail "no SKILL.md through $link"
          stray=$(cd "$HOME" && find . -mindepth 1 -not -path './.local/share/burl*' -not -path ./.local -not -path ./.local/share \
            -not -path ./.claude -not -path ./.claude/skills -not -path "./.claude/skills/${skillName}")
          [ -z "$stray" ] || fail "wrote outside its two folders: $stray"
          grep -q "${archive}/${skillName}.skill" run1.log || fail "the run does not name the archive"
          echo "claude-skill-publish: installed under ~/.local/share, linked from ~/.claude/skills, nothing else in HOME"

          # With both set, they win; a space in each, as macOS's has.
          export XDG_DATA_HOME="$TMPDIR/data home" CLAUDE_CONFIG_DIR="$TMPDIR/claude config"
          ${publishSkill}/bin/burl-publish-skill > run2.log || { cat run2.log; fail "the run with XDG_DATA_HOME and CLAUDE_CONFIG_DIR failed"; }
          dest="$XDG_DATA_HOME/burl/claude-skill"
          link="$CLAUDE_CONFIG_DIR/skills/${skillName}"
          [ "$(readlink "$link")" = "$dest" ] || fail "$link does not point at $dest"
          diff -r ${skill} "$dest/" || fail "the installed tree differs from the package"
          echo "claude-skill-publish: XDG_DATA_HOME and CLAUDE_CONFIG_DIR are honoured"

          # A re-run replaces the copy and leaves one folder behind the link.
          echo old > "$dest/marker"
          ${publishSkill}/bin/burl-publish-skill > run3.log || { cat run3.log; fail "the re-run failed"; }
          [ ! -e "$dest/marker" ] || fail "a re-run kept the old copy"
          count=$(find "$XDG_DATA_HOME/burl" -mindepth 1 -maxdepth 1 -name '.claude-skill-*' | wc -l)
          [ "$count" = 1 ] || fail "$count copies after a re-run, expected 1"
          echo "claude-skill-publish: a re-run replaces the copy"

          # A skills/burl-fleet this command did not make is refused, and
          # nothing is copied. The control is the folder's own file, still
          # there, and the installed copy, unchanged.
          rm "$link"
          mkdir "$link"
          echo mine > "$link/SKILL.md"
          before=$(readlink "$dest")
          ${publishSkill}/bin/burl-publish-skill > run4.log 2>&1 && fail "a foreign $link was not refused"
          [ "$(cat "$link/SKILL.md")" = mine ] || fail "the foreign folder was changed"
          [ "$(readlink "$dest")" = "$before" ] || fail "a refused run replaced the installed copy"
          grep -q 'move it away' run4.log || { cat run4.log; fail "the refusal does not say what to do"; }
          echo "claude-skill-publish: a foreign skills/${skillName} folder is refused, untouched, and nothing is copied"

          # So is a link to somewhere else.
          rm -rf "$link"
          ln -s "$TMPDIR" "$link"
          ${publishSkill}/bin/burl-publish-skill > run5.log 2>&1 && fail "a foreign link at $link was not refused"
          [ "$(readlink "$link")" = "$TMPDIR" ] || fail "the foreign link was changed"
          echo "claude-skill-publish: a link to another folder is refused and left as it was"

          # And a real folder at claude-skill.
          rm "$link"
          rm "$dest"
          mkdir "$dest"
          ${publishSkill}/bin/burl-publish-skill > run6.log 2>&1 && fail "a foreign $dest was not refused"
          [ ! -e "$link" ] || fail "a refused run made the link"
          echo "claude-skill-publish: a foreign claude-skill folder is refused before the link is made"

          touch $out
        '';
    };
}
