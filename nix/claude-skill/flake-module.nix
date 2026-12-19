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
      backend = config.legacyPackages.plain-burl-backend;
      mcp = config.legacyPackages.plain-burl-mcp;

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

          # A link is this command's only when it names a .claude-skill-*
          # sibling; anything else there is someone else's.
          foreign=0
          if [ -L "$dest" ]; then
            case $(readlink "$dest") in */*) foreign=1 ;; .claude-skill-*) ;; *) foreign=1 ;; esac
          elif [ -e "$dest" ]; then
            foreign=1
          fi
          if [ "$foreign" = 1 ]; then
            echo "$dest was not made by this command; move it away and run again." >&2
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
        #
        # Text files only (-I): the package holds a binary, starter.burl,
        # whose random bytes can spell an address ("8R@Z.qa"), and one random
        # draw sticks for a tree, so -a failed trees at random. A NUL byte
        # is what makes grep call a file binary; the CONTROLs in the check
        # plant such a file and a text file with a real address.
        ${pkgs.gnugrep}/bin/grep -rnIP --exclude-dir=claude-mod \
          "$home|$email|$user|$host" "$1" > hits
        case $? in
          0) cut -c1-200 hits; exit 1 ;;
          1) exit 0 ;;
          *) echo "the scrub's grep failed"; exit 2 ;;
        esac
      '';

      # bash 3.2, macOS's /bin/bash, which the skill's scripts must run on.
      # nixpkgs has no bash 3, so this builds GNU's last 3.2 release; a
      # 2014 source needs gnu89 and the format hardening off to compile
      # with today's gcc. The hash is the tarball's as first downloaded
      # (2026-11-06); GNU's .sig was not checked against it.
      bash32 = pkgs.stdenv.mkDerivation {
        pname = "bash";
        version = "3.2.57";
        src = pkgs.fetchurl {
          url = "mirror://gnu/bash/bash-3.2.57.tar.gz";
          hash = "sha256-P6na+F6/NQaPCQzlEoPd7rPHXrW8cLGkp8sFhov+BqQ=";
        };
        nativeBuildInputs = [ pkgs.bison ];
        hardeningDisable = [ "format" "fortify" ];
        env.NIX_CFLAGS_COMPILE = "-std=gnu89 -Wno-error=implicit-function-declaration -Wno-error=implicit-int -Wno-error=incompatible-pointer-types -Wno-error=int-conversion";
        configureFlags = [ "--without-bash-malloc" "--disable-nls" ];
        enableParallelBuilding = false;
      };

      # A clone of this repository, as far as the skill can see one: the
      # skill's source with no assets/, the mod beside it, and VERSION.
      cloneTree = pkgs.runCommand "claude-skill-clone-tree" { } ''
        mkdir -p $out
        cp -R ${skillSrc} $out/claude-skill
        cp -R ${modSrc} $out/claude-mod
        echo ${burlVersion} > $out/VERSION
      '';

      # A PATH folder holding only the named commands, each a link: what a
      # machine without nix has. No nix is linked, and bash is 3.2.
      toolFarm = pkgs.runCommand "claude-skill-tool-farm" { } ''
        mkdir -p $out/bin
        for p in ${lib.concatMapStringsSep " " (p: "${lib.getBin p}/bin") [ pkgs.coreutils pkgs.gnused pkgs.gawk pkgs.gnugrep pkgs.findutils pkgs.diffutils pkgs.git pkgs.jq pkgs.sqlite backend mcp claude ]}; do
          for f in "$p"/*; do ln -sf "$f" $out/bin/; done
        done
        ln -sf ${pkgs.util-linux}/bin/flock $out/bin/flock
        ln -sf ${bash32}/bin/bash $out/bin/bash
        rm -f $out/bin/nix*
      '';

      # The MCP read every check of the starter's guidance makes:
      # guidance <notebook> <note id> prints complete, true or false.
      guidanceFn = ''
        guidance() {
          printf '%s\n' \
            '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"check","version":"0"}}}' \
            '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
            "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"burl_guidance_read\",\"arguments\":{\"id\":$2}}}" \
            | ${mcp}/bin/burl-mcp "$1" 2> /dev/null | ${pkgs.jq}/bin/jq -r 'select(.id == 2) | .result.content[0].text | fromjson | .complete'
        }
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
          # A binary (it has a NUL) whose bytes spell an address is not a leak.
          rm -rf bin; mkdir bin
          printf 'SQLite\000\001xx 8R@Z.qa yy\000\377' > bin/starter.burl
          ${scrub} bin || fail "CONTROL: the scrub failed a binary whose random bytes spell an address"
          # And the same address in a text file still fails.
          printf 'mail 8R@Z.qa here\n' > bin/notes.md
          rc=0; ${scrub} bin > /dev/null || rc=$?
          [ "$rc" = 1 ] || fail "CONTROL: the scrub exited $rc on a text file holding the address, not 1"
          echo "claude-skill: CONTROL the scrub catches each planted pattern and passes nixos.org"
          ${scrub} "$s" || fail "the scrub found the lines above"
          echo "claude-skill: the scrub finds nothing outside assets/claude-mod"

          touch $out
        '';

      # bootstrap.sh --install in a sandbox HOME: the starter's guidance is in
      # the project's notebook and not accepted, since only a person accepts
      # it, and the mod is installed through
      # publish_mod when BURL_FLAKE is set. Also fleet-launch.sh, which needs
      # BURL_MCP_SERVER and passes BURL_OWNER only when it is set.
      checks.claude-skill-bootstrap = pkgs.runCommand "claude-skill-bootstrap"
        { nativeBuildInputs = [ pkgs.bash pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.gawk pkgs.jq pkgs.sqlite pkgs.git pkgs.diffutils pkgs.util-linux backend mcp claude ]; }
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

          # The control: the starter as packaged reads complete:false. Nothing
          # accepts its guidance when it is built.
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
            [ "$(guidance "$nb" "$id")" = false ] || { cat boot1.log; fail "note $id reads complete:$(guidance "$nb" "$id") after bootstrap, which accepts nothing"; }
            [ "$(sqlite3 "$nb" "select count(*) from guidance_blocks where note_id = $id")" -gt 0 ] || fail "note $id of the project's notebook holds no guidance"
          done
          [ "$(sqlite3 "$nb" "select count(*) from guidance_acceptance")" = 0 ] || fail "bootstrap accepted guidance: $(sqlite3 "$nb" "select count(*) from guidance_acceptance") row(s)"
          grep -q "waits for you: open $nb in burl and press Accept guidance" boot1.log || { cat boot1.log; fail "bootstrap did not say where the guidance is accepted"; }
          echo "claude-skill-bootstrap: after bootstrap --install, guidance on notes $(tr '\n' ' ' < skill/assets/starter.burl.guidance-ids)is in the notebook, reads complete:false, and bootstrap says where to accept it"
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

          # A FLEET_MOD_DIR set on purpose but mistyped is refused by name,
          # even when the skill's own mod or bootstrap's copy would load:
          # falling through would launch the lane on a mod nobody chose.
          # The skill's assets/claude-mod is always there, so "another mod
          # exists" holds for every run below.
          [ -f skill/assets/claude-mod/.claude-plugin/plugin.json ] \
            || fail "the packaged skill has no mod for the fleet-launch.sh refusal case to fall through to"
          mkdir -p "$TMPDIR/no-mod-here"
          rc=0
          FLEET_MOD_DIR="$TMPDIR/no-mod-here" BURL_MCP_SERVER=check-burl \
            bash skill/scripts/fleet-launch.sh lane lane-x --dry-run > launch4.log 2>&1 || rc=$?
          [ "$rc" = 2 ] || { cat launch4.log; fail "fleet-launch.sh with an empty FLEET_MOD_DIR exited $rc, not 2"; }
          grep -q "FLEET_MOD_DIR $TMPDIR/no-mod-here holds no .claude-plugin/plugin.json" launch4.log \
            || { cat launch4.log; fail "the refusal does not name the FLEET_MOD_DIR folder"; }
          if grep -q 'would run' launch4.log; then cat launch4.log; fail "a mistyped FLEET_MOD_DIR still launched"; fi
          echo "claude-skill-bootstrap: fleet-launch.sh refuses a FLEET_MOD_DIR with no mod in it, and names the folder"
          # Controls: a FLEET_MOD_DIR that holds a mod is the one used, and
          # with FLEET_MOD_DIR unset the skill's own mod still loads.
          mkdir -p "$TMPDIR/chosen-mod/.claude-plugin"
          cp skill/assets/claude-mod/.claude-plugin/plugin.json "$TMPDIR/chosen-mod/.claude-plugin/plugin.json"
          FLEET_MOD_DIR="$TMPDIR/chosen-mod" BURL_MCP_SERVER=check-burl \
            bash skill/scripts/fleet-launch.sh lane lane-x --dry-run > launch5.log 2>&1 \
            || { cat launch5.log; fail "fleet-launch.sh with a valid FLEET_MOD_DIR failed"; }
          grep -q -e "--plugin-dir $TMPDIR/chosen-mod" launch5.log \
            || { cat launch5.log; fail "a valid FLEET_MOD_DIR was not the mod used"; }
          env -u FLEET_MOD_DIR BURL_MCP_SERVER=check-burl bash skill/scripts/fleet-launch.sh lane lane-x --dry-run > launch6.log 2>&1 \
            || { cat launch6.log; fail "fleet-launch.sh with FLEET_MOD_DIR unset failed"; }
          grep -q -e "--plugin-dir .*/assets/claude-mod" launch6.log \
            || { cat launch6.log; fail "with FLEET_MOD_DIR unset the skill's own mod was not used"; }
          echo "claude-skill-bootstrap: CONTROL fleet-launch.sh uses a valid FLEET_MOD_DIR, and the skill's mod when it is unset"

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

          # And a link at claude-skill to anything but a .claude-skill-*
          # sibling; the re-run above replaced its own link (the control).
          rm -rf "$dest"
          mkdir -p "$HOME/dev-skill"
          ln -s "$HOME/dev-skill" "$dest"
          ${publishSkill}/bin/burl-publish-skill > run7.log 2>&1 && fail "a link at $dest to $HOME/dev-skill was not refused"
          grep -q 'move it away' run7.log || { cat run7.log; fail "the refusal of a foreign link does not say what to do"; }
          [ "$(readlink "$dest")" = "$HOME/dev-skill" ] && [ ! -e "$link" ] || fail "a refused run changed the foreign link or made skills/${skillName}"
          echo "claude-skill-publish: a claude-skill link to another folder is refused and left as it was"

          touch $out
        '';

      # bootstrap.sh run from a clone on a machine without nix: PATH is a
      # folder of single tools with no nix in it, bash is 3.2, and the
      # skill has no assets/, so the mod comes from the clone and the
      # starter is built. Then the refusals: nothing is installed while a
      # piece only the person can install is missing, each platform gets
      # its own install line, and the skill's two places are guarded as
      # publish_skill guards them.
      checks.claude-skill-nonix = pkgs.runCommand "claude-skill-nonix"
        { nativeBuildInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.findutils pkgs.diffutils pkgs.jq pkgs.sqlite pkgs.git ]; }
        ''
          fail() { echo "FAILED claude-skill-nonix: $*"; exit 1; }
          ${sandboxHome}
          ${guidanceFn}
          farm=${toolFarm}/bin
          cp -R ${cloneTree} clone
          chmod -R u+w clone
          mkdir -p stubs
          printf '%s\n' '#!${bash32}/bin/bash' 'echo "zellij 0.45.1"' > stubs/zellij
          chmod +x stubs/zellij

          # boot <log> <args...>: bootstrap.sh from <tree> (default the
          # clone), with only the farm and the stubs on PATH. HOME and the
          # data and config folders are the caller's; OSR, when set, is the
          # os-release file it reads, and STUBS the stub folder.
          boot() {
            local log=$1; shift
            local e=(HOME="$HOME" TMPDIR="$TMPDIR" CLAUDE_CONFIG_DIR="$CLAUDE_CONFIG_DIR" PATH="''${STUBS:-$PWD/stubs}:''${FARM:-$farm}" BURL_MCP_SERVER=check-burl)
            [ -n "''${XDG_DATA_HOME:-}" ] && e+=(XDG_DATA_HOME="$XDG_DATA_HOME")
            e+=(XDG_CONFIG_HOME="$XDG_CONFIG_HOME" XDG_STATE_HOME="$XDG_STATE_HOME")
            [ -n "''${OSR:-}" ] && e+=(BURL_OS_RELEASE="$OSR")
            env -i "''${e[@]}" bash "''${TREE:-clone}/claude-skill/scripts/bootstrap.sh" "$@" > "$log" 2>&1
          }

          # The controls: the farm has no nix, and its bash is 3.2.
          env -i PATH="$farm" bash -c 'command -v nix' > /dev/null && fail "CONTROL: nix is on the farm's PATH"
          [ "$(env -i PATH="$farm" bash -c 'echo $BASH_VERSION')" = "3.2.57(1)-release" ] || fail "CONTROL: the farm's bash is not 3.2"
          [ ! -e clone/claude-skill/assets/claude-mod ] && [ ! -e clone/claude-skill/assets/starter.burl ] || fail "CONTROL: the clone already has the built assets"
          echo "claude-skill-nonix: CONTROL the farm has no nix and bash 3.2, and the clone has no built assets"

          # Arm 1: --install-skill --project from the clone installs it all.
          mkdir -p proj && git -C proj init -q
          boot boot1.log --install-skill --project proj || { cat boot1.log; fail "--install-skill --project exited non-zero"; }
          grep -q 'nix not installed, and not needed' boot1.log || { cat boot1.log; fail "a missing nix was not reported as not needed"; }
          dest=$XDG_DATA_HOME/burl/claude-skill
          diff -r clone/claude-mod "$XDG_DATA_HOME/burl/claude-mod" || fail "the mod was not copied from the clone's claude-mod/"
          [ "$(readlink "$CLAUDE_CONFIG_DIR/skills/burl-fleet")" = "$dest" ] || fail "skills/burl-fleet does not link to $dest"
          [ -L "$dest" ] && [ -f "$dest/SKILL.md" ] || fail "$dest is not a link to the skill"
          diff -r clone/claude-mod "$dest/assets/claude-mod" || fail "the installed skill's assets/claude-mod is not the clone's mod"
          [ "$(sqlite3 "$dest/assets/starter.burl" 'pragma integrity_check')" = ok ] || fail "the installed skill's starter is not a sound notebook"
          nb=$PWD/proj/proj.burl
          n=0
          while read -r id; do
            [ "$(guidance "$nb" "$id")" = false ] || { cat boot1.log; fail "note $id reads complete:$(guidance "$nb" "$id") after bootstrap, which accepts nothing"; }
            [ "$(sqlite3 "$nb" "select count(*) from guidance_blocks where note_id = $id")" -gt 0 ] || fail "note $id of the project's notebook holds no guidance"
            n=$((n + 1))
          done < "$dest/assets/starter.burl.guidance-ids"
          [ "$n" -ge 3 ] || fail "only $n guidance ids in the built starter"
          [ "$(sqlite3 "$nb" "select count(*) from guidance_acceptance")" = 0 ] || fail "bootstrap accepted guidance: $(sqlite3 "$nb" "select count(*) from guidance_acceptance") row(s)"
          grep -q "waits for you: open $nb in burl and press Accept guidance" boot1.log || { cat boot1.log; fail "bootstrap did not say where the guidance is accepted"; }
          [ "$(jq -r '.mcpServers["check-burl"].args[0]' proj/.mcp.json)" = "$nb" ] || fail "proj/.mcp.json does not serve $nb"
          if grep -q 'note     this clone' boot1.log; then cat boot1.log; fail "CONTROL: a clone at the installed burl's version was warned about"; fi
          echo "claude-skill-nonix: --install-skill --project from a clone, without nix: mod, skill, link, starter, guidance present and not accepted, .mcp.json"

          # nix being absent is not missing: the next --check is all present.
          boot check1.log --check --project proj || { cat check1.log; fail "--check after the install exited non-zero"; }
          grep -qx 'all present' check1.log || { cat check1.log; fail "--check after the install did not say all present"; }
          echo "claude-skill-nonix: --check afterwards says all present, with no nix"

          # fleet-launch.sh finds a mod from a clone and from bootstrap's
          # copy in ~/.claude, both of which have no assets/, by taking
          # bootstrap's installed mod; inside the packaged skill it takes its
          # own (the control). With none, it refuses and names all three.
          mkdir -p lstubs
          printf '%s\n' '#!${bash32}/bin/bash' 'case "$*" in' \
            '  "action list-tabs") printf "TAB_ID POSITION NAME\n3 1 lanes-1\n" ;;' \
            '  "action list-panes --tab") printf "TAB_ID POS NAME PANE_ID TYPE\n" ;;' \
            '  *) echo "zellij 0.45.1" ;;' 'esac' > lstubs/zellij
          chmod +x lstubs/zellij
          launch() {  # launch <log> <fleet-launch.sh> [NAME=value...]
            local log=$1 s=$2; shift 2
            env -i HOME="$HOME" XDG_DATA_HOME="''${XDG_DATA_HOME:-}" PATH="$PWD/lstubs:$farm" ZELLIJ=0 ZELLIJ_PANE_ID=1 BURL_MCP_SERVER=x "$@" \
              bash "$s" lane lane-x --dry-run > "$log" 2>&1
          }
          for s in clone/claude-skill/scripts/fleet-launch.sh "$HOME/.claude/fleet-launch.sh"; do
            launch fl.log "$s" || { cat fl.log; fail "fleet-launch from $s failed"; }
            grep -qF -- "--plugin-dir $XDG_DATA_HOME/burl/claude-mod" fl.log || { cat fl.log; fail "fleet-launch from $s does not load bootstrap's mod"; }
          done
          launch fl.log "$dest/scripts/fleet-launch.sh" || { cat fl.log; fail "fleet-launch from the installed skill failed"; }
          grep -qF -- "--plugin-dir $dest/assets/claude-mod" fl.log || { cat fl.log; fail "CONTROL: the packaged skill does not load its own assets/claude-mod"; }
          rc=0; launch fl.log clone/claude-skill/scripts/fleet-launch.sh XDG_DATA_HOME=$TMPDIR/nomod || rc=$?
          [ "$rc" = 2 ] && grep -qF "$TMPDIR/nomod/burl/claude-mod" fl.log && grep -q 'FLEET_MOD_DIR' fl.log && grep -qF "$PWD/clone/claude-skill/assets/claude-mod" fl.log \
            || { cat fl.log; fail "with no mod anywhere, fleet-launch exited $rc and did not name the three places"; }
          echo "claude-skill-nonix: fleet-launch loads bootstrap's mod from a clone and from ~/.claude, its own inside the skill, and refuses with none"

          # Arm 2: a piece only the person can install is missing, so
          # nothing is installed. zellij is absent (no stub), on Debian.
          printf 'ID=debian\n' > debian.osr
          export HOME=$TMPDIR/h2 XDG_DATA_HOME=$TMPDIR/d2 CLAUDE_CONFIG_DIR=$TMPDIR/c2
          mkdir -p "$HOME" proj2 && git -C proj2 init -q
          rc=0; OSR=debian.osr STUBS=/nonexistent boot boot2.log --install-skill --project proj2 || rc=$?
          [ "$rc" = 1 ] || { cat boot2.log; fail "a missing zellij exited $rc, not 1"; }
          grep -q 'Nothing was installed' boot2.log || { cat boot2.log; fail "the refusal does not say nothing was installed"; }
          grep -qF 'curl -fsSL https://github.com/zellij-org/zellij/releases/latest/download/zellij-x86_64-unknown-linux-musl.tar.gz | tar -xz -C ~/.local/bin' boot2.log \
            || { cat boot2.log; fail "the refusal does not give Debian's zellij line"; }
          [ -z "$(find "$HOME" -mindepth 1)" ] && [ ! -e "$XDG_DATA_HOME" ] && [ ! -e "$CLAUDE_CONFIG_DIR" ] && [ -z "$(ls proj2)" ] \
            || fail "a refused install wrote: $(find "$HOME" "$XDG_DATA_HOME" "$CLAUDE_CONFIG_DIR" proj2 -mindepth 1 2> /dev/null | head)"
          echo "claude-skill-nonix: with zellij missing nothing is installed, and Debian's zellij line is printed"

          # And a skill with no mod to copy: no assets/, no claude-mod/ beside it.
          mkdir -p lone && cp -R clone/claude-skill lone/claude-skill
          rc=0; TREE=lone boot boot3.log --install --project proj2 || rc=$?
          [ "$rc" = 1 ] && grep -q 'a mod to copy' boot3.log || { cat boot3.log; fail "a skill with no mod to copy was not refused (exit $rc)"; }
          [ -z "$(find "$HOME" -mindepth 1)" ] && [ ! -e "$XDG_DATA_HOME" ] && [ -z "$(ls proj2)" ] || fail "the refusal for no mod still wrote"
          echo "claude-skill-nonix: a skill with no mod beside it or in assets/ is refused, and nothing is written"

          # Arm 3: each platform's zellij line, from --check.
          printf 'ID=ubuntu\nID_LIKE=debian\n' > ubuntu.osr
          printf 'ID=fedora\n' > fedora.osr
          printf 'ID=arch\n' > arch.osr
          printf 'ID=gentoo\n' > gentoo.osr
          for p in debian:releases/latest/download ubuntu:releases/latest/download fedora:releases/latest/download gentoo:releases/latest/download 'arch:sudo pacman -S zellij'; do
            OSR=''${p%%:*}.osr STUBS=/nonexistent boot "plat-''${p%%:*}.log" --check || true
            grep -qF "''${p#*:}" "plat-''${p%%:*}.log" || { cat "plat-''${p%%:*}.log"; fail "''${p%%:*} does not get the zellij line: ''${p#*:}"; }
          done
          grep -q 'sudo dnf install sqlite\|sudo apt install sqlite3' plat-fedora.log plat-debian.log && fail "CONTROL: sqlite3 is on the farm, but a line for it was printed"
          echo "claude-skill-nonix: Debian, Ubuntu, Fedora and others get zellij's download line, and Arch gets pacman's"

          # macOS: uname says Darwin, so brew's lines, and with no
          # XDG_DATA_HOME the data folder is ~/Library/Application Support,
          # where publish_mod puts the mod. The printed --plugin-dir is quoted.
          mkdir -p darwin && cp stubs/zellij darwin/
          printf '%s\n' '#!${bash32}/bin/bash' 'case $1 in -m) echo arm64 ;; *) echo Darwin ;; esac' > darwin/uname
          chmod +x darwin/uname
          mkdir -p darwin-nozellij && cp darwin/uname darwin-nozellij/
          export HOME=$TMPDIR/h4 CLAUDE_CONFIG_DIR=$TMPDIR/c4
          unset XDG_DATA_HOME
          mkdir -p "$HOME"
          STUBS=$PWD/darwin-nozellij boot mac0.log --check || true
          grep -q 'brew install zellij' mac0.log || { cat mac0.log; fail "macOS does not get brew install zellij"; }
          STUBS=$PWD/darwin boot mac1.log --install || { cat mac1.log; fail "--install on macOS exited non-zero"; }
          macmod="$HOME/Library/Application Support/burl/claude-mod"
          diff -r clone/claude-mod "$macmod" || { cat mac1.log; fail "on macOS the mod is not in $macmod"; }
          grep -qF -- "--plugin-dir \"$macmod\"" mac1.log || { cat mac1.log; fail "the printed --plugin-dir is not quoted"; }
          [ ! -e "$HOME/.local/share" ] || fail "on macOS something went to ~/.local/share"
          launch flmac.log clone/claude-skill/scripts/fleet-launch.sh PATH="$PWD/darwin-nozellij:$PWD/lstubs:$farm" || { cat flmac.log; fail "fleet-launch on macOS failed"; }
          grep -qF -- '--plugin-dir '"$HOME"'/Library/Application\ Support/burl/claude-mod' flmac.log || { cat flmac.log; fail "fleet-launch on macOS does not load the mod from ~/Library/Application Support"; }
          echo "claude-skill-nonix: on macOS, brew's lines, the mod in ~/Library/Application Support (for fleet-launch too), and the printed path quoted"

          # The burl line where burl ships no binary: Linux on ARM and an
          # Intel Mac get nix's line; x86_64 Linux and an ARM Mac (the
          # controls) get install.sh and the zip. No burl on PATH.
          mkdir -p nob
          for f in $farm/*; do case ''${f##*/} in burl-*) ;; *) ln -s "$f" nob/ ;; esac; done
          mkdir -p linux-arm intel-mac
          printf '%s\n' '#!${bash32}/bin/bash' 'case $1 in -m) echo aarch64 ;; *) echo Linux ;; esac' > linux-arm/uname
          printf '%s\n' '#!${bash32}/bin/bash' 'case $1 in -m) echo x86_64 ;; *) echo Darwin ;; esac' > intel-mac/uname
          chmod +x linux-arm/uname intel-mac/uname
          nixline="nix profile install 'git+https://git.sr.ht/~ninjapanzer/burl#burl-mcp' 'git+https://git.sr.ht/~ninjapanzer/burl#burl-backend'"
          for p in linux-arm:debian.osr intel-mac:debian.osr; do
            FARM=$PWD/nob STUBS=$PWD/''${p%%:*} OSR=''${p#*:} boot "burl-''${p%%:*}.log" --check || true
            grep -qF "$nixline" "burl-''${p%%:*}.log" && grep -q 'ships no binary' "burl-''${p%%:*}.log" \
              || { cat "burl-''${p%%:*}.log"; fail "''${p%%:*} is not told burl ships no binary there, with nix's line"; }
            if grep -q 'install.sh\|install-cli' "burl-''${p%%:*}.log"; then cat "burl-''${p%%:*}.log"; fail "''${p%%:*} is given an installer that refuses it"; fi
          done
          FARM=$PWD/nob STUBS=/nonexistent OSR=debian.osr boot burl-x86.log --check || true
          grep -qF 'curl -fsSL https://git.sr.ht/~ninjapanzer/burl/blob/master/install.sh | sh' burl-x86.log || { cat burl-x86.log; fail "CONTROL: x86_64 Linux does not get install.sh"; }
          FARM=$PWD/nob STUBS=$PWD/darwin-nozellij boot burl-armmac.log --check || true
          grep -qF '/Applications/burl.app/Contents/MacOS/install-cli' burl-armmac.log || { cat burl-armmac.log; fail "CONTROL: an ARM Mac does not get install-cli"; }
          echo "claude-skill-nonix: Linux on ARM and an Intel Mac get nix's burl line; x86_64 Linux and an ARM Mac get burl's installers"

          # Arm 4: the installed skill does not install itself over itself.
          export HOME=$TMPDIR/home XDG_DATA_HOME=$TMPDIR/data CLAUDE_CONFIG_DIR=$TMPDIR/claude-config
          before=$(readlink "$dest")
          rc=0; env -i HOME="$HOME" TMPDIR="$TMPDIR" XDG_DATA_HOME="$XDG_DATA_HOME" CLAUDE_CONFIG_DIR="$CLAUDE_CONFIG_DIR" PATH="$PWD/stubs:$farm" \
            bash "$dest/scripts/bootstrap.sh" --install-skill > self.log 2>&1 || rc=$?
          [ "$rc" = 1 ] && grep -q 'this is the installed skill' self.log || { cat self.log; fail "--install-skill from the installed skill was not refused (exit $rc)"; }
          [ "$(readlink "$dest")" = "$before" ] || fail "a refused --install-skill replaced the installed copy"
          echo "claude-skill-nonix: --install-skill from the installed skill is refused, and the copy is left"

          # And from the clone again it replaces its own link (the control
          # for arm 5), leaving one copy behind it.
          boot reinst.log --install-skill || { cat reinst.log; fail "a second --install-skill from the clone failed"; }
          [ "$(readlink "$dest")" != "$before" ] && [ -f "$dest/SKILL.md" ] || fail "a second --install-skill did not replace its own link"
          [ "$(find "$XDG_DATA_HOME/burl" -maxdepth 1 -name '.claude-skill-*' | wc -l)" = 1 ] || fail "a second --install-skill left more than one copy"
          echo "claude-skill-nonix: --install-skill from the clone replaces its own link"

          # Arm 5: a claude-skill folder, or a link to anything but a
          # .claude-skill-* sibling, that this layout did not make is refused.
          export XDG_DATA_HOME=$TMPDIR/d5 CLAUDE_CONFIG_DIR=$TMPDIR/c5
          mkdir -p "$XDG_DATA_HOME/burl/claude-skill"
          echo mine > "$XDG_DATA_HOME/burl/claude-skill/SKILL.md"
          rc=0; boot foreign.log --install-skill || rc=$?
          [ "$rc" = 1 ] && grep -q 'was not made by this layout' foreign.log || { cat foreign.log; fail "a foreign claude-skill folder was not refused (exit $rc)"; }
          [ "$(cat "$XDG_DATA_HOME/burl/claude-skill/SKILL.md")" = mine ] && [ ! -e "$CLAUDE_CONFIG_DIR/skills" ] || fail "the refused run touched the foreign folder or made the link"
          export XDG_DATA_HOME=$TMPDIR/d7 CLAUDE_CONFIG_DIR=$TMPDIR/c7
          mkdir -p "$XDG_DATA_HOME/burl" "$HOME/dev-skill"
          ln -s "$HOME/dev-skill" "$XDG_DATA_HOME/burl/claude-skill"
          rc=0; boot foreignlink.log --install-skill || rc=$?
          [ "$rc" = 1 ] && grep -q 'was not made by this layout' foreignlink.log || { cat foreignlink.log; fail "a claude-skill link to ~/dev-skill was not refused (exit $rc)"; }
          [ "$(readlink "$XDG_DATA_HOME/burl/claude-skill")" = "$HOME/dev-skill" ] && [ ! -e "$CLAUDE_CONFIG_DIR/skills" ] || fail "the refused run changed the foreign link or made skills/burl-fleet"
          echo "claude-skill-nonix: a foreign claude-skill folder, and a link to ~/dev-skill, are refused and left as they were"

          # Arm 6: a clone at another version than the installed burl says so.
          cp -R clone old && chmod -R u+w old && echo 0.0.1 > old/VERSION
          export XDG_DATA_HOME=$TMPDIR/d6 CLAUDE_CONFIG_DIR=$TMPDIR/c6
          TREE=old boot old.log --check || true
          grep -q 'note     this clone is burl 0.0.1' old.log || { cat old.log; fail "a clone at 0.0.1 was not noted against burl ${burlVersion}"; }
          echo "claude-skill-nonix: a clone at another version than the installed burl is noted"

          touch $out
        '';

      # The scripts under bash 3.2 (macOS's /bin/bash), each where it used
      # to break or where a GNU-only form was replaced: fleet-launch's
      # empty arrays, diskwatch's lookups and free space, buildslot's line
      # and holder report, the flock refusals, fleet-end without /proc,
      # usage-watch's BSD fallbacks and zpane's prompt read. Then a sweep
      # for GNU-only forms left in any script.
      checks.claude-skill-bash32 = pkgs.runCommand "claude-skill-bash32"
        { nativeBuildInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.gawk pkgs.util-linux pkgs.jq pkgs.sqlite ]; }
        ''
          fail() { echo "FAILED claude-skill-bash32: $*"; exit 1; }
          ${sandboxHome}
          B=${bash32}/bin/bash
          S=${skill}/scripts
          farm=${toolFarm}/bin

          [ "$($B -c 'echo $BASH_VERSION')" = "3.2.57(1)-release" ] || fail "CONTROL: $B is not bash 3.2.57"
          $B -c 'declare -A a' 2> /dev/null && fail "CONTROL: bash 3.2 accepted declare -A"
          $B -c 'set -u; a=(); : "''${a[@]}"' 2> /dev/null && fail "CONTROL: bash 3.2 accepted an empty array under set -u"
          echo "claude-skill-bash32: CONTROL it is bash 3.2.57, and it refuses declare -A and an empty array under set -u"

          # fleet-launch.sh --dry-run, with BURL_OWNER unset, with no CLAUDE*
          # at all, and with BURL_OWNER set.
          mkdir -p stubs
          printf '%s\n' "#!$B" 'case "$*" in' \
            '  "action list-tabs") printf "TAB_ID POSITION NAME\n3 1 lanes-1\n" ;;' \
            '  "action list-panes --tab") printf "TAB_ID POS NAME PANE_ID TYPE\n" ;;' \
            '  *) echo "zellij 0.45.1" ;;' 'esac' > stubs/zellij
          chmod +x stubs/zellij
          launch() { env -i PATH="$PWD/stubs:$farm" ZELLIJ=0 ZELLIJ_PANE_ID=1 BURL_MCP_SERVER=x "$@" $B $S/fleet-launch.sh lane lane-x --dry-run; }
          launch CLAUDE_X=1 > l1.log 2>&1 || { cat l1.log; fail "fleet-launch with BURL_OWNER unset failed under 3.2"; }
          grep -q -- '-- env -u CLAUDE_X BURL_MCP_SERVER=x claude -n lane-x' l1.log || { cat l1.log; fail "with BURL_OWNER unset the launch line is wrong"; }
          launch > l2.log 2>&1 || { cat l2.log; fail "fleet-launch with no CLAUDE* failed under 3.2"; }
          grep -q -- '-- env BURL_MCP_SERVER=x claude -n lane-x' l2.log || { cat l2.log; fail "with no CLAUDE* the launch line is wrong"; }
          launch CLAUDE_X=1 BURL_OWNER=o FLEET_CLAUDE_ARGS=' ' > l3.log 2>&1 || { cat l3.log; fail "fleet-launch with BURL_OWNER and no claude args failed under 3.2"; }
          grep -q -- 'BURL_MCP_SERVER=x BURL_OWNER=o claude -n lane-x --plugin-dir' l3.log || { cat l3.log; fail "BURL_OWNER=o, with no extra args, is not on the launch line"; }
          echo "claude-skill-bash32: fleet-launch launches with BURL_OWNER unset, with no CLAUDE*, and with no extra args"

          # burl-diskwatch.sh: a tree owned by a live session is named after
          # it, and one whose session is gone is "-"; the free space is a
          # number within GNU df -BG's rounding.
          mkdir -p trees/t1 socks rt
          env TMPDIR=$PWD/trees/t1 CLAUDE_SESSION_NAME=sess sleep 60 &
          sp=$!
          touch socks/$sp.sock
          dw() { env BURL_DISK_TREES="$PWD/trees/t1" CC_SOCKS_DIR=$PWD/socks XDG_RUNTIME_DIR=$PWD/rt BURL_DISK_LOG=$PWD/dw.log \
            BURL_DISK_GROWTH_GB=0 BURL_DISK_LOW_GB=1000000000 $B $S/burl-diskwatch.sh; }
          dw > dw1.out 2>&1 || { cat dw1.out; fail "diskwatch sample 1 exited non-zero under 3.2"; }
          grep -q GROWTH dw1.out && { cat dw1.out; fail "GROWTH with no previous sample"; }
          grep -qE '^LOW .* free=[0-9]+G' dw1.out || { cat dw1.out; fail "no LOW line with a number in it under 3.2"; }
          dw > dw2.out 2>&1 || { cat dw2.out; fail "diskwatch sample 2 exited non-zero under 3.2"; }
          grep -qF "$PWD/trees/t1 (sess) +0G" dw2.out || { cat dw2.out; fail "the second sample does not name the tree's session"; }
          kill $sp; wait $sp 2> /dev/null || true
          dw > dw3.out 2>&1 || { cat dw3.out; fail "diskwatch sample 3 exited non-zero under 3.2"; }
          grep -qF "$PWD/trees/t1 (-) +0G" dw3.out || { cat dw3.out; fail "a tree whose session is gone is not '-'"; }
          n=$(sed -n 's/^LOW .* free=\([0-9]*\)G .*/\1/p' dw1.out)
          gnu=$(df -BG --output=avail / | tail -1 | tr -dc 0-9)
          [ "$n" -le "$gnu" ] && [ "$n" -ge $((gnu - 1)) ] || fail "free_gb read $n G, GNU df -BG $gnu G"
          echo "claude-skill-bash32: diskwatch names a live session's tree, '-' for a gone one, and reads free space as GNU df does"

          # burl-buildslot.sh: its line has the time as the mod reads it,
          # offset with a colon.
          for tz in UTC0=+00:00 IST-5:30=+05:30; do
            mkdir -p slots
            off=''${tz#*=}
            env TZ=''${tz%%=*} BURL_SLOT_DIR=$PWD/slots $B $S/burl-buildslot.sh cat $PWD/slots/slot1 > bs.out 2>&1 || { cat bs.out; fail "buildslot failed under 3.2"; }
            grep -qE "^[0-9]+ build in .* at [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\\''${off}: cat .* start=[0-9]+$" bs.out \
              || { cat bs.out; fail "the slot line's time is not the mod's form with offset $off"; }
          done
          echo "claude-skill-bash32: buildslot's line carries the time as date -Is prints it, at +00:00 and +05:30"

          # Its holder report: a live holder is never called gone, and a
          # dead one is. The waiter is stopped by timeout once it has
          # printed the holders.
          mkdir -p hs
          ( exec 9>> hs/slot1; flock -n 9 || exit 3; sleep 30 ) &
          hp=$!
          sleep 0.5
          echo "$hp build in /x at 2026-01-01T00:00:00+00:00: held" > hs/slot1
          rc=0; env BURL_SLOT_DIR=$PWD/hs BURL_BUILD_SLOTS=1 timeout 3 $B $S/burl-buildslot.sh true 2> w1.log || rc=$?
          [ "$rc" = 124 ] || { cat w1.log; fail "the waiter exited $rc, not 124 from timeout"; }
          grep -qF "slot1: $hp build in /x" w1.log || { cat w1.log; fail "the holder line was not printed"; }
          grep -q 'pid gone' w1.log && { cat w1.log; fail "a live holder was reported gone"; }
          true & dp=$!; wait $dp
          echo "$dp build in /x at 2026-01-01T00:00:00+00:00: held" > hs/slot1
          env BURL_SLOT_DIR=$PWD/hs BURL_BUILD_SLOTS=1 timeout 3 $B $S/burl-buildslot.sh true 2> w2.log || true
          grep -qF "$dp build in /x at 2026-01-01T00:00:00+00:00: held (pid gone; a child still holds the fd)" w2.log || { cat w2.log; fail "a dead holder was not reported gone"; }
          kill $hp; wait $hp 2> /dev/null || true
          echo "claude-skill-bash32: buildslot reports a live holder as it stands and a dead one as gone"

          # Both slot scripts, where flock is not on PATH, refuse and say how
          # to get it, and run nothing.
          for s in burl-buildslot.sh burl-heavyslot.sh; do
            rc=0; env -i HOME=$HOME PATH=${pkgs.coreutils}/bin XDG_RUNTIME_DIR=$PWD/rt BURL_SLOT_DIR=$PWD/nofl ${pkgs.coreutils}/bin/timeout 10 $B $S/$s touch ran-$s > nofl.log 2>&1 || rc=$?
            [ "$rc" = 127 ] && grep -q 'brew install flock' nofl.log && [ ! -e ran-$s ] || { cat nofl.log; fail "$s without flock exited $rc, ran the command, or did not say how"; }
          done
          env XDG_RUNTIME_DIR=$PWD/rt $B $S/burl-heavyslot.sh touch ran-heavy || fail "heavyslot failed under 3.2"
          [ -e ran-heavy ] || fail "CONTROL: heavyslot with flock did not run its command"
          echo "claude-skill-bash32: both slot scripts refuse without flock, and heavyslot runs its command with it"

          # make-starter.sh under 3.2.
          env -i HOME=$HOME PATH="$farm" $B $S/make-starter.sh st.burl > ms.log 2>&1 || { cat ms.log; fail "make-starter failed under 3.2"; }
          [ "$(sqlite3 st.burl 'pragma integrity_check')" = ok ] && [ "$(wc -l < st.burl.guidance-ids)" = 3 ] || fail "make-starter under 3.2 made no sound starter with 3 guidance ids"
          echo "claude-skill-bash32: make-starter builds a starter under 3.2"

          # fleet-end.sh with no /proc refuses, saying why; with /proc it
          # reaches the pane check (the control).
          rc=0; env BURL_PROC_DIR=$PWD/noproc $B $S/fleet-end.sh 1 > fe1.log 2>&1 || rc=$?
          [ "$rc" = 1 ] && grep -q 'which this system does not have' fe1.log || { cat fe1.log; fail "fleet-end with no /proc exited $rc or did not say why"; }
          env -u ZELLIJ_PANE_ID sleep 30 & zp=$!
          $B $S/fleet-end.sh $zp > fe2.log 2>&1 && fail "CONTROL: fleet-end ended a process with no pane"
          grep -q 'has no ZELLIJ_PANE_ID' fe2.log || { cat fe2.log; fail "CONTROL: with /proc, fleet-end did not reach the pane check"; }
          kill $zp; wait $zp 2> /dev/null || true
          echo "claude-skill-bash32: fleet-end refuses with no /proc, and with /proc reads the pane"

          # claude-usage-watch.sh's file time and clock, on GNU and on BSD.
          # The BSD stand-ins refuse GNU's flags and answer BSD's.
          mkdir -p bsd
          printf '%s\n' "#!$B" 'case $1 in -c) echo "stat: illegal option -- c" >&2; exit 1 ;; -f) exec ${pkgs.coreutils}/bin/stat -c %Y "$3" ;; esac; exit 1' > bsd/stat
          printf '%s\n' "#!$B" 'case $1 in -d) echo "date: illegal option -- d" >&2; exit 1 ;; -r) exec ${pkgs.coreutils}/bin/date -d "@$2" "$3" ;; esac; exec ${pkgs.coreutils}/bin/date "$@"' > bsd/date
          chmod +x bsd/*
          sed -n '/^mtime_of() /p; /^clock_of() /p' $S/claude-usage-watch.sh > fns.sh
          [ "$(wc -l < fns.sh)" = 2 ] || fail "mtime_of and clock_of are not one line each in claude-usage-watch.sh"
          touch -d @1000000000 f
          for p in "$farm" "$PWD/bsd:$farm"; do
            [ "$(env -i TZ=UTC0 PATH="$p" $B -c '. ./fns.sh; mtime_of f')" = 1000000000 ] || fail "mtime_of is wrong with PATH $p"
            [ "$(env -i TZ=UTC0 PATH="$p" $B -c '. ./fns.sh; clock_of 3661')" = 01:01:01 ] || fail "clock_of is wrong with PATH $p"
          done
          env PATH="$PWD/bsd:$PATH" stat -c %Y f 2> /dev/null && fail "CONTROL: the BSD stat took -c"
          env PATH="$PWD/bsd:$PATH" date -d @0 2> /dev/null && fail "CONTROL: the BSD date took -d"
          mkdir -p cache && echo '{"limits":[]}' > cache/claude-usage-watch.json
          rc=0; env -i HOME=$HOME XDG_CACHE_HOME=$PWD/cache CLAUDE_CREDENTIALS=$PWD/none PATH="$PWD/bsd:$farm" COLUMNS=60 $B $S/claude-usage-watch.sh --once > uw.log 2>&1 || rc=$?
          [ "$rc" = 1 ] && grep -q 'stale [0-9]' uw.log || { cat uw.log; fail "usage-watch --once on BSD tools did not show the cached reading as stale"; }
          echo "claude-skill-bash32: usage-watch reads file times and clocks with GNU's tools and with BSD's"

          # zpane.sh: an empty prompt, whose glyph is followed by a no-break
          # space, takes the text; one holding a draft refuses.
          for draft in "" x; do
            mkdir -p zs
            printf '%s\n' "#!$B" "d='$draft'" 'case "$*" in' \
              '  *write-chars*) for a; do l=$a; done; printf %s "$l" >> '"$PWD"'/typed ;;' \
              '  *dump-screen*) printf "top\n\342\235\257\302\240%s%s\n" "$d" "$(cat '"$PWD"'/typed 2>/dev/null)" ;;' \
              'esac' > zs/zellij
            chmod +x zs/zellij
            rm -f typed
            rc=0; env -i PATH="$PWD/zs:$farm" $B $S/zpane.sh 5 --type abc > zp.log 2>&1 || rc=$?
            if [ -z "$draft" ]; then
              [ "$rc" = 0 ] && grep -q 'typed into terminal_5' zp.log || { cat zp.log; fail "zpane refused an empty prompt"; }
            else
              [ "$rc" = 1 ] && grep -q REFUSED zp.log || { cat zp.log; fail "zpane typed into a prompt holding a draft"; }
            fi
          done
          echo "claude-skill-bash32: zpane types into an empty prompt and refuses one holding a draft"

          # The sweep: no GNU-only form is left in a script, outside a
          # comment, except the GNU half of a GNU-then-BSD fallback. Each
          # pattern has a planted line.
          gnu='(df -B|--output=|stat -c|date -d|date -I|sed -i|readlink -f|mv -T|\\x[0-9a-fA-F]{2}|declare -A|mapfile|readarray)'
          sweep() { grep -HnE "$gnu" "$@" | grep -vE '^[^:]*:[0-9]+:[[:space:]]*#' | grep -vF 'stat -c %Y "$1" 2>/dev/null || stat -f %m' | grep -vF 'date -d "@$1" '"'"'+%H:%M:%S'"'"' 2>/dev/null || date -r'; }
          for plant in 'df -BG /' 'stat -c %Y f' 'date -d @1' 'date -Is' 'sed -i s/a/b/ f' 'readlink -f x' 'mv -T a b' "sed 's/\\xc2//'" 'declare -A x' 'mapfile -t x'; do
            printf 'x=1\n%s\n' "$plant" > planted.sh
            [ -n "$(sweep planted.sh)" ] || fail "CONTROL: the sweep missed '$plant'"
          done
          printf '# date -d in a comment\n' > planted.sh
          [ -z "$(sweep planted.sh)" ] || fail "CONTROL: the sweep flagged a comment"
          hits=$(sweep $S/*.sh || true)
          [ -z "$hits" ] || fail "GNU-only forms left in the scripts: $hits"
          echo "claude-skill-bash32: CONTROL the sweep catches each planted GNU-only form; the scripts have none"

          touch $out
        '';

      # The fleet-*.sh helpers' guarantees (claude-skill/selftest/). Each
      # selftest runs in a stub world: a zellij on PATH that logs every call
      # and does nothing, a fake /proc, real sockets in a scratch folder, so
      # nothing here can reach a real pane. It checks the safety guarantees
      # (a read-only script makes no zellij call but the listing, signals no
      # process, runs no burl-mcp, opens notebooks read-only; a name matching
      # nothing or several types nothing) before the reading, and with
      # --mutants removes each guarantee from a copy of the scripts and
      # requires the named check to fail. Under bash 4+ and under bash 3.2,
      # macOS's /bin/bash.
      checks.claude-skill-fleet-helpers = pkgs.runCommand "claude-skill-fleet-helpers"
        { nativeBuildInputs = [ pkgs.bash pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.gawk pkgs.sqlite pkgs.perl pkgs.jq ]; }
        ''
          fail() { echo "FAILED claude-skill-fleet-helpers: $*"; exit 1; }
          cp -R ${skillSrc} skill
          chmod -R u+w skill
          export FLEET_MCP_ROWS=${modSrc}/tests/fixtures/mcp-rows.ts
          [ "$(ls skill/selftest/*.selftest.sh | wc -l)" -ge 2 ] || fail "fewer than two selftests under selftest/"
          for B in bash ${bash32}/bin/bash; do
            for t in skill/selftest/*.selftest.sh; do
              n=$(basename "$t" .selftest.sh)
              # Each run gets a TMPDIR of its own, which must be empty when
              # it ends: a selftest that leaves its world behind fills the
              # /tmp of whoever runs it by hand (plan 281, TMPLEAK).
              tmp=$TMPDIR/t-$n; mkdir -p "$tmp"
              TMPDIR=$tmp TBASH=$B $B "$t" > "$n.log" 2>&1 || { cat "$n.log"; fail "$n's guarantees under $B"; }
              grep -q '^all guarantees hold$' "$n.log" || { cat "$n.log"; fail "$n printed no verdict under $B"; }
              [ -z "$(ls -A "$tmp")" ] || fail "$n left $(ls -A "$tmp" | wc -l) path(s) in its TMPDIR under $B"
              TMPDIR=$tmp TBASH=$B $B "$t" --mutants > "$n.mut.log" 2>&1 || { cat "$n.mut.log"; fail "$n's mutants under $B"; }
              grep -q '^all [0-9]* mutants killed$' "$n.mut.log" || { cat "$n.mut.log"; fail "$n's mutants printed no verdict under $B"; }
              [ -z "$(ls -A "$tmp")" ] || fail "$n --mutants left $(ls -A "$tmp" | wc -l) path(s) in its TMPDIR under $B"
              echo "claude-skill-fleet-helpers: $n under $B: $(grep -c '^ok   ' "$n.log") guarantees hold, $(tail -1 "$n.mut.log")"
            done
          done
          touch $out
        '';

      # Every command a person copies, pasted into zsh, macOS's shell: the
      # code blocks of README.md and steps/*.md, and the install lines
      # bootstrap.sh prints on each platform. Each runs in an interactive
      # zsh with no commands on PATH, so nothing executes, and with a
      # handler that answers every missing command with success, so each
      # part of an `a && b` line is still expanded (without it, a missing
      # `a` ended the line before zsh read `b`'s words: measured, a ? in b
      # went unseen). It runs once with zsh's
      # defaults and once with extendedglob, and fails on a glob that
      # matches nothing, a bad pattern, an open quote or a parse error.
      # A line holding a <placeholder> is a template and is not pasted,
      # but no copyable line may carry a # comment, which interactive zsh
      # does not treat as one.
      checks.claude-skill-zsh = pkgs.runCommand "claude-skill-zsh"
        { nativeBuildInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.gawk ]; }
        ''
          fail() { echo "FAILED claude-skill-zsh: $*"; exit 1; }
          ${sandboxHome}
          Z=${pkgs.zsh}/bin/zsh

          # blocks <file...>: every copyable line, as <file>:<line>: <text>.
          # Fenced blocks with no language or a shell one, and indented
          # blocks; a line ending in \ is joined to the next.
          blocks() {
            awk '
              FNR == 1 { inb = 0; prevblank = 1 }
              /^ *```/ {
                if (inb) { inb = 0; next }
                lang = $0; sub(/^ *```/, "", lang)
                inb = (lang == "" || lang == "sh" || lang == "bash" || lang == "shell" || lang == "console") ? 1 : 2
                next
              }
              inb == 2 { next }
              inb == 1 || (prevblank && /^    [^ ]/) || (incode && /^    /) {
                t = $0; sub(/^ +/, "", t)
                incode = !inb
                if (held != "") { t = held " " t; at = heldat } else at = FILENAME ":" FNR
                if (t ~ /\\$/) { held = substr(t, 1, length(t) - 1); heldat = at; next }
                held = ""
                if (t != "") print at ": " t
                next
              }
              { incode = 0; prevblank = ($0 ~ /^[[:space:]]*$/) }
            ' "$@"
          }

          # paste <label> <text> [strict]: fails on zsh's errors, or a #
          # comment. strict also refuses an unquoted <, which zsh reads as a
          # redirection: what a script prints as a command has to paste as
          # it stands, so a <placeholder> there is a fault. Without it,
          # a <placeholder> line is a template and is not pasted.
          paste() {
            local stripped out opt
            stripped=$(printf '%s' "$2" | sed "s/'[^']*'//g; s/\"[^\"]*\"//g")
            if printf '%s' "$stripped" | grep -qE '(^|[[:space:]])#'; then echo "$1: a # comment in a copyable line: $2"; return 1; fi
            if [ "''${3:-}" = strict ]; then
              if printf '%s' "$stripped" | grep -q '<'; then echo "$1: a < that zsh would read as a redirection: $2"; return 1; fi
            else
              case $2 in *'<'[A-Za-z]*) return 0 ;; esac
            fi
            for opt in "" "setopt extendedglob"; do
              out=$(printf '%s\n%s\n%s\n' 'command_not_found_handler() { return 0; }' "$opt" "$2" | env -i HOME=$HOME PATH=/nonexistent $Z -f -i 2>&1)
              if printf '%s' "$out" | grep -qE 'no matches found|bad pattern|unmatched|parse error'; then
                echo "$1 (''${opt:-defaults}): $2"; printf '%s\n' "$out" | grep -E 'no matches found|bad pattern|unmatched|parse error' | head -2
                return 1
              fi
            done
            pasted=$((pasted + 1))
          }

          # The controls: each zsh hazard, planted, fails; a clean line passes.
          printf '%s\n' '```' 'nix run .#x' '```' > p1.md
          printf '%s\n' '```' "git rev-parse HEAD^{tree}" '```' > p2.md
          printf '%s\n' '```' "zellij action list-tabs   # the tab's id" '```' > p3.md
          printf '%s\n' '```' 'nix run git+https://x/y?ref=z' '```' > p4.md
          printf '%s\n' '```' 'mkdir -p x && nix run git+https://x/y?ref=z' '```' > p6.md
          printf '%s\n' 'text' "" "    nix run .#x" > p5.md
          for p in p1 p2 p3 p4 p5 p6; do
            l=$(blocks $p.md); [ -n "$l" ] || fail "CONTROL: no copyable line found in $p.md"
            pasted=0; paste "$p" "''${l#*: }" > /dev/null && fail "CONTROL: $p.md ($l) passed"
          done
          printf '%s\n' '```text' '| a | b |' '```' '```' "nix run 'git+https://x/y#z'" '```' > ok.md
          [ "$(blocks ok.md | wc -l)" = 1 ] || fail "CONTROL: a text block was read as copyable: $(blocks ok.md)"
          pasted=0; paste ok "$(blocks ok.md | sed 's/^[^ ]* //')" || fail "CONTROL: a clean quoted line failed"
          [ "$pasted" = 1 ] || fail "CONTROL: the clean line was not pasted"
          echo "claude-skill-zsh: CONTROL .#, ^{}, a # comment, ?, a ? after &&, and an indented block each fail; a quoted line passes; text blocks are skipped"

          # The skill's own lines.
          s=${skillSrc}
          pasted=0; n=0; bad=0
          while IFS= read -r l; do
            n=$((n + 1))
            paste "''${l%%: *}" "''${l#*: }" || bad=$((bad + 1))
          done < <(blocks $s/README.md $s/steps/*.md)
          [ "$bad" = 0 ] || fail "$bad lines above fail in zsh"
          [ "$n" -ge 15 ] && [ "$pasted" -ge 3 ] || fail "only $n copyable lines found and $pasted pasted: the reader found nothing"
          echo "claude-skill-zsh: $n copyable lines in README.md and steps/, $pasted pasted into zsh with no error"

          # bootstrap.sh's install lines, on each platform, with nothing
          # installed: every line under a MISSING, placeholders included.
          # uname stands in for a Mac (ARM and Intel) and for ARM Linux.
          for u in darwin:arm64:Darwin intel-mac:x86_64:Darwin linux-arm:aarch64:Linux; do
            mkdir -p ''${u%%:*}
            printf '%s\n' '#!${pkgs.bash}/bin/bash' "case \$1 in -m) echo $(echo $u | cut -d: -f2) ;; *) echo ''${u##*:} ;; esac" > ''${u%%:*}/uname
            chmod +x ''${u%%:*}/uname
          done
          pasted=0; n=0; bad=0
          for p in debian fedora arch gentoo darwin intel-mac linux-arm; do
            printf 'ID=%s\n' $p > $p.osr
            stubs=/nonexistent; [ -d $p ] && stubs=$PWD/$p
            env -i HOME=$HOME PATH="$stubs:${lib.makeBinPath [ pkgs.coreutils pkgs.gnused pkgs.gawk pkgs.gnugrep pkgs.diffutils ]}" BURL_OS_RELEASE=$p.osr \
              ${pkgs.bash}/bin/bash ${skillSrc}/scripts/bootstrap.sh --check > boot-$p.log 2>&1 || true
            while IFS= read -r l; do
              n=$((n + 1))
              paste "bootstrap ($p)" "$l" strict || bad=$((bad + 1))
            done < <(sed -n 's/^             //p' boot-$p.log)
          done
          [ "$bad" = 0 ] || fail "$bad install lines above fail in zsh"
          [ "$n" -ge 35 ] || fail "only $n install lines across seven platforms: $(cat boot-debian.log)"
          echo "claude-skill-zsh: $n install lines bootstrap.sh prints across seven platforms, $pasted pasted into zsh with no error"

          touch $out
        '';
    };
}
