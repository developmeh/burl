# plantuml: a parser for the sequence-diagram dialect of PlantUML (see
# shard.yml and CONFORMANCE.md). Zero shard dependencies -- plain
# Crystal over plain records, with no C library behind it -- so like
# todotxt and raylib-widgets, and unlike backend/ and ui/, there is
# nothing to vendor here. One binary is built, the `plantuml` command
# line (`packages.plantuml`, below). `cd plantuml && crystal spec` needs
# no shell at all.
#
# Four things here are worth a nix check: that its specs pass, that
# CONFORMANCE.md still cites examples that exist, that the examples in
# the doc comments still produce what they claim, and that the diagrams
# this repo actually keeps still parse clean.
#
# **The oracle is in exactly one check.** PlantUML has no specification,
# so every rule in CONFORMANCE.md and every transcript in formal-spec/
# was measured against the reference implementation. Those answers are
# committed, and the five checks above `plantuml-oracle` re-derive none
# of them: they stay free of the 950 MiB `pkgs.plantuml` closure (a JRE
# and graphviz), which this repo once declined in order to render four
# text files. `plantumlChecks.plantuml-oracle` is the exception Paul ruled on
# 2026-09-26 (plan 193, decision D: "the @oracle check may depend on
# the nix plantuml binary"). It re-runs the `@oracle` scenarios against
# the binaries the flake pins (pictures on the version `picture-oracle.pin`
# names, text art on 1.2026.3: plan 318, the version switch), so drift
# between the oracle and the
# transcripts is a red check instead of a sentence in CONFORMANCE.md.
{ ... }:
{
  perSystem = { config, pkgs, lib, ... }:
    let
      # `~/.claude/burl-heavyslot.sh` in a sandbox: a pool of `slots`, as
      # it is on the laptop (plan 281, BOXCORES). judge.sh and its kin send
      # every JVM through it and start them all at once, counting on the
      # pool to queue them; the sandboxes used to stub it to `exec "$@"`,
      # so on the build box a judge started one JVM per 150 sources
      # together -- about 37 for a pop chunk, each sizing its threads and
      # heap to the box's 32 CPUs -- and three judges took the box to load
      # 3890. Each slot is a lock file under $HOME/.claude/heavyslots, the
      # HOME the call sees: judge.sh calls it as `HOME=$o/home ...` for
      # every JVM of one run, so a run has one pool. A command runs holding
      # one, by exec, so the slot frees when it exits however it exits.
      # With none free it waits and tries again.
      #
      # A call from inside a held slot is refused. Its process inherits the
      # outer's lock, and with every slot held -- its own outer's included
      # -- it would wait forever. That was measured by burl-support's break
      # pass on bd7feb5b; no caller nests today. Running it in the outer's
      # slot instead would let a pooled script's JVMs run unbounded. A slot
      # that cannot be opened fails the call, where it used to retry
      # forever.
      #
      # The pool is per BUILD, not per box: each sandbox has its own HOME,
      # so three judges at once run up to three pools' worth of JVMs.
      # 4 is the laptop's pool and was measured on the 8xlarge box
      # (2026-11-18, a 5506-source pop chunk): wall time was flat across
      # K = 4, 8 and 16 and unbounded (893-952 s), and the verdicts were
      # byte-identical at every K. At K = 4 one judge held 4 JVMs and three
      # at once held 12, the box peaking at load 31.7 where three unbounded
      # judges had reached 613 with 173 JVMs.
      heavySlotsDefault = 4;
      heavyslotPool = slots: pkgs.writeShellScript "burl-heavyslot-pool-${toString slots}" ''
        if [ -n "''${BURL_HEAVYSLOT_HELD:-}" ]; then
          echo "burl-heavyslot: refusing a pool call from inside a held slot ($*): it would wait on its own outer's slot" >&2; exit 125
        fi
        dir="$HOME/.claude/heavyslots"
        mkdir -p "$dir" || exit 1
        while :; do
          for i in $(${pkgs.coreutils}/bin/seq 1 ${toString slots}); do
            exec 9>"$dir/slot.$i" || { echo "burl-heavyslot: cannot open $dir/slot.$i" >&2; exit 1; }
            if ${pkgs.util-linux}/bin/flock -n 9; then export BURL_HEAVYSLOT_HELD=1; exec "$@"; fi # rule:heavypool
            exec 9>&-
          done
          ${pkgs.coreutils}/bin/sleep 0.2
        done
      '';
      # The pool, installed where the scripts look for it.
      installHeavyslot = slots: ''
        mkdir -p $HOME/.claude
        ln -s ${heavyslotPool slots} $HOME/.claude/burl-heavyslot.sh
      '';
      # **This shard's version comes from its own `shard.yml`, and it is
      # one of the two derivations here that does not take
      # `burlVersion`.**
      #
      # todotxt/flake-module.nix argues this at length and the argument
      # is unchanged: a library's version is a statement about *its*
      # API, and nothing about burl's release cadence is a fact about
      # PlantUML parsing. What is worth adding for this shard is that
      # its version has a second thing to say -- the dialect it tracks
      # moves under it, so a bump here can mean "the oracle moved" as
      # easily as "the API moved", and CONFORMANCE.md's Oracle row is
      # what tells the two apart.
      #
      # Read out of `shard.yml` rather than duplicated into nix, so
      # there is still exactly one place. `lib.head` on an empty list is
      # an eval error, so a `version:` key that disappears fails the
      # flake rather than defaulting to something plausible.
      shardVersion =
        let
          lines = lib.splitString "\n" (builtins.readFile ./shard.yml);
          versionLines = lib.filter (lib.hasPrefix "version:") lines;
          raw = lib.removePrefix "version:" (lib.head versionLines);
        in
        lib.trim raw;

      # The text-art oracle: the plantuml this flake's nixpkgs pins (1.2026.3,
      # build 208af3a, the build the text-art transcripts name), with fonts.
      #
      # `-tsvg` measures text with whatever font fontconfig resolves, so
      # every SVG coordinate in a transcript is a fact about the font as
      # much as about the oracle. The transcripts were taken on a host
      # that resolves `sans-serif` to Noto Sans and `monospace` to Hack
      # (the oracle draws its warning banner in monospace: 07's T22,
      # T42 and T63). This config holds those two fonts, fontconfig's
      # stock rules, and NixOS-style prefer aliases, so the sandbox
      # resolves both the same way. Measured 2026-10-04: `Alice` at 14 pt
      # is 30.7859 wide on the host and here, and T2's canvas is 117x180
      # and T22's 387 wide on both.
      #
      # Every simpler config was measured and failed:
      # - `makeFontsConf` always adds dejavu-fonts-minimal, and DejaVu
      #   then wins sans (33.667).
      # - Noto alone has no Hack, so the banner falls to a Noto face
      #   (T22: 313 wide).
      # - Noto plus Hack without the stock rules resolves sans to Hack.
      #   Bare aliases and match rules on `sans-serif` cannot stop that,
      #   because a lookup for `sans-serif` parses as family `sans` (the
      #   hyphen starts a size) and only conf.d maps `sans` onward.
      #
      # The cache dir is under XDG_CACHE_HOME, which the check points
      # into its `$TMPDIR`.
      #
      # These directories are also every fallback font the oracle has.
      # Java builds `SansSerif` as a composite of every face fontconfig
      # sorts for it, Noto Sans first, and draws each codepoint from the
      # first face that has it, so a glyph Noto Sans lacks is measured in
      # whichever face here comes next. Noto Sans CJK (Regular and Bold
      # only) and Noto Emoji are here so that CJK, Hangul and emoji draw
      # as real glyphs rather than empty boxes (Paul, 2026-11-06, plan 318
      # REVIEW 1185: "bring in the missing glyphs"). They are the static
      # CJK files because Java gives nixpkgs' variable `NotoSansCJK-VF`
      # no slot, and the monochrome emoji because the jar writes a colour
      # emoji from Noto Color Emoji 0 wide. Fontconfig puts CJK at slot 1,
      # ahead of Hack and the symbol faces, so box drawing, ★ and ✓ are
      # measured in CJK. `plantuml-oracle-composite` holds that order and
      # fails on any change to it (plan 318, note 1183).
      #
      # On the host, the JVM can ignore this config: it keeps fontconfig's
      # answer in `<user.home>/.java/fonts/<jdk>/fcinfo-*-<locale>.properties`
      # and reuses it whatever FONTCONFIG_FILE says, because nix store
      # directories never change mtime and so never invalidate it.
      # `user.home` comes from the password database, so HOME=<tmp> does not
      # move the cache; only -Duser.home does (measured 2026-11-06, note
      # 1183: this config with the person's own home gave the composite
      # without CJK, and with a fresh -Duser.home the one with it). A jar
      # run by hand therefore measures with whichever fonts first wrote
      # that locale's cache, the host's own fonts included.
      plantumlOracleCjk = pkgs.runCommand "plantuml-oracle-cjk" { } ''
        mkdir -p $out
        ln -s ${pkgs.noto-fonts-cjk-sans-static}/share/fonts/opentype/noto-cjk/NotoSansCJK-{Regular,Bold}.ttc $out/
      '';
      plantumlOracleFonts = pkgs.writeText "plantuml-oracle-fonts.conf" ''
        <?xml version="1.0"?>
        <!DOCTYPE fontconfig SYSTEM "fonts.dtd">
        <fontconfig>
          <dir>${pkgs.noto-fonts}/share/fonts/noto</dir>
          <dir>${pkgs.hack-font}/share/fonts</dir>
          <dir>${plantumlOracleCjk}</dir>
          <dir>${pkgs.noto-fonts-monochrome-emoji}/share/fonts</dir>
          <include ignore_missing="yes">${pkgs.fontconfig.out}/etc/fonts/conf.d</include>
          <alias binding="same"><family>sans-serif</family><prefer><family>Noto Sans</family></prefer></alias>
          <alias binding="same"><family>monospace</family><prefer><family>Hack</family></prefer></alias>
          <cachedir prefix="xdg">fontconfig</cachedir>
        </fontconfig>
      '';
      # The Graphviz `dot` the oracle lays description diagrams out with,
      # and the one the shard is compiled against (plan 1277, D1(a);
      # formal-spec 12 §Layout): the shard bakes this path in from
      # `BURL_PLANTUML_DOT` and never looks `dot` up on PATH, so both
      # sides run one binary and a nixpkgs bump moves them together.
      pinnedDot = "${pkgs.graphviz}/bin/dot";
      # Runs a PlantUML jar as nixpkgs' wrapper does (its JRE, its
      # graphviz, `-jar`), under the fonts above, with user.home set to a
      # directory named for this font config. The JVM's cached fontconfig
      # answer lives under user.home, so a run by hand never reads one cached
      # under other fonts, and a change of fonts gets a fresh cache.
      #
      # **java.util.prefs is each run's own** (plan 1354's backlog,
      # ORACLEPREFS). PlantUML writes preferences (`net/sourceforge/
      # plantuml`), and with them under the shared user.home, parallel
      # JVMs shared one file: in batch 22 one saw another remove it and
      # wrote "WARNING: Prefs file removed in background" ahead of its ERROR
      # report, and a step that read the report off the first line failed.
      # So `java.util.prefs.userRoot` is a fresh directory per run under
      # `$TMPDIR`, which a nix build removes with the build; `java` stays
      # `exec`'d so a signal still reaches the JVM, and a run by hand leaves
      # a few bytes in /tmp. Its `.java/.userPrefs` is made first: a JVM
      # that has to create it logs "Created user preferences directory" on
      # stderr.
      #
      # The locale is pinned to C.UTF-8, the checks' own. fontconfig sorts
      # faces by the language of LC_ALL, LC_CTYPE or LANG, and under a
      # Korean, Japanese or Chinese one it puts Noto Sans CJK ahead of Noto
      # Sans, so plain Latin moves (`Alice` at 14 pt: 30.786 -> 31.234;
      # burl-support, 2026-11-06), whether or not that locale is installed.
      # UTF-8 itself is needed: with no locale the JVM writes text art's box
      # characters as `?`. The JVM's option variables go too: any of them
      # could set user.language or user.home under the pins
      # (`_JAVA_OPTIONS` even overrides the command line; burl-support,
      # 2026-11-06).
      plantumlJarWrapper = jar: pkgs.writeShellScriptBin "plantuml" ''
        unset LC_ALL LC_CTYPE _JAVA_OPTIONS JDK_JAVA_OPTIONS JAVA_TOOL_OPTIONS
        export LANG=C.UTF-8
        export FONTCONFIG_FILE=${plantumlOracleFonts}
        export GRAPHVIZ_DOT=${pinnedDot}
        home=''${XDG_CACHE_HOME:-$HOME/.cache}/burl-plantuml-oracle/${builtins.baseNameOf "${plantumlOracleFonts}"}
        mkdir -p "$home"
        prefs=$(mktemp -d "''${TMPDIR:-/tmp}/burl-plantuml-prefs.XXXXXX") || exit 1
        mkdir -p "$prefs/.java/.userPrefs"
        exec ${pkgs.jre}/bin/java -Duser.home="$home" -Djava.util.prefs.userRoot="$prefs" -jar ${jar} "$@"
      '';
      plantumlOracle = plantumlJarWrapper "${pkgs.plantuml}/lib/plantuml.jar";

      # The picture jars, by version. SVG, PDF and PNG target the one
      # `picture-oracle.pin` names (1.2026.10 since plan 1354; Paul,
      # 2026-11-17, on REVIEW 1405: "Move to 1.2026.10"; 1.2026.8 before it,
      # plan 318), and every other stays
      # callable by name. Text art stays on 1.2026.3 above (decision K: the
      # picture jars' text art crashes on any divider, re-measured on
      # 1.2026.9 on 2026-11-17), so the flake carries both.
      # Each is the same nixpkgs derivation -- its JRE, its graphviz, its
      # wrapper -- over a release jar pinned by hash, under the same
      # fonts, so a coordinate that moves between two oracles is a fact
      # about PlantUML and not about a font. Neither release ships the
      # `plantuml-pdf-` jar nixpkgs fetches for 1.2026.3; each is the plain
      # jar.
      #
      # 1.2026.8: the jar every 1.2026.8 probe was taken with (sha256
      # 5e1ecfa8...c462).
      plantumlPicture8Jar = pkgs.plantuml.overrideAttrs (_: rec {
        version = "1.2026.8";
        src = pkgs.fetchurl {
          url = "https://github.com/plantuml/plantuml/releases/download/v${version}/plantuml-${version}.jar";
          hash = "sha256-Xh7PqOzTLJCwO787HrbwIJQ/mKsPz0AyvjGgAC7ixGI=";
        };
      });
      plantumlPicture8 = plantumlJarWrapper "${plantumlPicture8Jar}/lib/plantuml.jar";
      # 1.2026.9 (plan 1354, R1): GitHub release v1.2026.9, published
      # 2026-10-17. The asset's digest on that release is sha256
      # aa4a1d06...81de, which is this hash. Its tag is commit
      # 18d0aae311a4f1eb3723bb4b0ad939185e22f166.
      plantumlPicture9Jar = pkgs.plantuml.overrideAttrs (_: rec {
        version = "1.2026.9";
        src = pkgs.fetchurl {
          url = "https://github.com/plantuml/plantuml/releases/download/v${version}/plantuml-${version}.jar";
          hash = "sha256-qkodBviRHEuEK+/0go3ZVb5DFpK2MaMS0EwOn6uVgd4=";
        };
      });
      plantumlPicture9 = plantumlJarWrapper "${plantumlPicture9Jar}/lib/plantuml.jar";
      # PlantUML 1.2026.10 (plan 1354, R2), built the same way; the target
      # since Paul's ruling on REVIEW 1405.
      # Provenance: GitHub release v1.2026.10, published 2026-11-11; the
      # asset's digest on that release is sha256 e9bc9e6b...6686, which is
      # this hash. Its tag is commit a00eddaf700c0681a642ddd11c4f95e0ade8cdc9.
      plantumlPicture10Jar = pkgs.plantuml.overrideAttrs (_: rec {
        version = "1.2026.10";
        src = pkgs.fetchurl {
          url = "https://github.com/plantuml/plantuml/releases/download/v${version}/plantuml-${version}.jar";
          hash = "sha256-6byeay63FejAySnz3LX8GSO+E/N1mbCcKTxm01TohoY=";
        };
      });
      plantumlPicture10 = plantumlJarWrapper "${plantumlPicture10Jar}/lib/plantuml.jar";
      # The picture jars by version, for a tool that is told which one to
      # run (`plantumlJudge`'s `oracle`, and the jar-vs-jar compare).
      pictureJars = {
        "1.2026.8" = plantumlPicture8Jar;
        "1.2026.9" = plantumlPicture9Jar;
        "1.2026.10" = plantumlPicture10Jar;
      };
      pictureJar = v: pictureJars.${v} or (throw "no picture oracle ${v}; there are ${lib.concatStringsSep ", " (builtins.attrNames pictureJars)}");
      # The target, which every gate and `oracle.sh svg` run by default: the
      # version `picture-oracle.pin` names first, beside the build its jar
      # reports (the `@oracle` runner refuses any other). Moving the target
      # is that one line, once the version is in `pictureJars`. A third
      # field names the version before it, which the expected-DIFF list's
      # examples are still measured against (`spec/oracle_expected.cr`).
      # Split on any run of whitespace, as the shell and Crystal readers do.
      picturePin = builtins.filter (s: builtins.isString s && s != "") (builtins.split "[[:space:]]+" (lib.fileContents ./picture-oracle.pin));
      pictureVersion = builtins.elemAt picturePin 0;
      pictureBefore = if builtins.length picturePin > 2 then builtins.elemAt picturePin 2 else null;
      plantumlPictureJar = pictureJar pictureVersion;
      plantumlPicture = plantumlJarWrapper "${plantumlPictureJar}/lib/plantuml.jar";
      # What `plantumlJudge` runs judge.sh from: the script, its helpers,
      # and the two files its composite check reads by relative path.
      svgJudgeSrc = lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions [
          ./tools/svg-judge/judge.sh
          ./tools/svg-judge/oracle_frames.py
          ./tools/oracle-composite/Composite.java
          ./picture-oracle.pin
          ./spec/fixtures/oracle-composite.txt
        ];
      };
      svgcmp = pkgs.stdenv.mkDerivation {
        name = "svgcmp";
        src = ./tools/svg-judge/svgcmp.cr;
        dontUnpack = true;
        nativeBuildInputs = [ pkgs.crystal ];
        # An <image>'s PNG is inflated with `Compress::Zlib`.
        buildInputs = [ pkgs.zlib ];
        buildPhase = ''
          export HOME=$TMPDIR
          crystal build --release -o svgcmp $src
        '';
        installPhase = ''
          mkdir -p $out/bin
          cp svgcmp $out/bin/
        '';
      };
      # The two files of the JDK source (854 MiB unpacked) that
      # `tools/script_runs.cr` reads, so `plantuml-shape` does not carry
      # the rest.
      jdkScriptRunSources = pkgs.runCommand "jdk21-script-run-sources" { } ''
        d=$out/src/java.desktop/share/classes/sun/font
        mkdir -p $d
        cp ${pkgs.jdk21.src}/src/java.desktop/share/classes/sun/font/{ScriptRunData,ScriptRun}.java $d/
      '';
    in
    {
      devShells.plantuml = pkgs.mkShell {
        # A per-worktree CRYSTAL_CACHE_DIR, as `just` exports (plan 281, 121).
        shellHook = builtins.readFile ../nix/crystal-cache-hook.sh;
        packages = with pkgs; [ crystal shards ];
        BURL_PLANTUML_DOT = pinnedDot;
      };

      packages.plantuml-docs = pkgs.stdenv.mkDerivation {
        pname = "plantuml-docs";
        version = shardVersion;
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          crystal docs --no-color \
            --project-name=plantuml \
            --project-version=${shardVersion} \
            --output=generated-docs
        '';
        installPhase = ''
          mkdir -p $out
          cp -r generated-docs/. $out/
        '';
      };

      # PlantUML's checks are `legacyPackages.<system>.plantumlChecks`, not
      # `checks`, so `nix flake check` leaves them out: nothing burl ships
      # uses PlantUML yet. `just check` builds them when its dry run says
      # they changed, and `just check plantuml` builds them on their own
      # (plan 281, CHECKSPLIT).
      #
      # `crystal spec` includes `spec/features_spec.cr`, which runs the
      # Gherkin scenarios in `features/` against the parser. `src = ./.`
      # already carries `features/`, so nothing is widened for it -- but
      # like every source here a feature file nix can see is a TRACKED
      # one: an untracked `.feature` silently does not run.
      legacyPackages.plantumlChecks.plantuml-spec = pkgs.stdenv.mkDerivation ({
        name = "plantuml-spec";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          export BURL_PLANTUML_DOT=${pinnedDot}
          ${(import ../nix/spec-cap.nix).install}
          crystal spec --no-color
        '';
        installPhase = "touch $out";
      } // (import ../nix/spec-cap.nix).env { mb = 2048; });

      # The feature files' shape: tags, docstrings, and every step in
      # README.md's vocabulary (`features/check.sh`). The spec suite
      # runs the parser scenarios; this is what holds the renderer and
      # oracle ones, which nothing can run yet, to the same vocabulary.
      # `perl` is named because `check.sh` turns README lines into
      # patterns with `pat.pl`.
      legacyPackages.plantumlChecks.plantuml-features = pkgs.stdenv.mkDerivation {
        name = "plantuml-features";
        src = ./.;
        nativeBuildInputs = [ pkgs.bash pkgs.perl ];
        buildPhase = ''
          patchShebangs features/check.sh
          features/check.sh
        '';
        installPhase = "touch $out";
      };

      # CONFORMANCE.md's citations, checked (ticket #339).
      #
      # The table there names, for every rule in the dialect, the spec
      # example that proves this shard follows it. That is only worth
      # anything if the citations are real, and the way such a table
      # rots is not that somebody edits it wrongly -- it is that
      # somebody renames an example and the prose still reads perfectly.
      # #205's lesson, two shards over.
      #
      # This one also refuses a row that claims a behaviour and cites
      # nothing, which todotxt's does not need to: over there the last
      # column summarised a published format a reader could go and
      # check, and here it is the only evidence there is.
      #
      # `bash` is named rather than assumed: the script is `#!/usr/bin/
      # env bash` and a nix builder's PATH has only what is listed here.
      legacyPackages.plantumlChecks.plantuml-conformance = pkgs.stdenv.mkDerivation {
        name = "plantuml-conformance";
        src = ./.;
        nativeBuildInputs = [ pkgs.bash ];
        buildPhase = ''
          patchShebangs conformance-check.sh
          ./conformance-check.sh
        '';
        installPhase = "touch $out";
      };

      # The examples in the doc comments of src/**/*.cr, run.
      #
      # The same mechanism as todotxt's, lifted rather than rewritten.
      # It earns its place here for a reason that shard did not have: in
      # a library whose whole subject is what one implementation happens
      # to do, a doc comment stating a behaviour is exactly as strong a
      # claim as a row in CONFORMANCE.md, and `Diagram#participants`'
      # example asserts the `order` rule that reads backwards.
      legacyPackages.plantumlChecks.plantuml-doc-examples = pkgs.stdenv.mkDerivation {
        name = "plantuml-doc-examples";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal pkgs.bash ];
        buildPhase = ''
          export HOME=$TMPDIR
          patchShebangs doc-examples-check.sh
          ./doc-examples-check.sh
        '';
        installPhase = "touch $out";
      };

      # The repo's own diagrams, parsed.
      #
      # `docs/design/sequences/*.puml` are four diagrams somebody wrote
      # to explain ADR-0035 and ADR-0036 -- with boxes, coloured arrows,
      # coloured and multi-line notes, dividers and skinparams in them
      # because the explanation needed those, not because a parser
      # needed testing. A corpus written with no thought for this shard
      # cannot have been fitted to it, which is the one property a
      # fixture can never have.
      #
      # The corpus is outside the shard, so it is copied in rather than
      # reached for: `src = ./.` is what keeps every other check here
      # cheap, and a `src` widened to the repo root would rebuild all
      # four of them on any change anywhere.
      # `oracle.sh`'s default binary, and the way a hand probe reaches the
      # check's: `nix run .#plantuml-oracle -- -tutxt -pipe < x.puml`.
      packages.plantuml-oracle = plantumlOracle;
      # The picture oracle, the pinned target: `oracle.sh svg`'s default
      # binary, and `nix run .#plantuml-oracle-picture -- -tsvg -pipe < x.puml`.
      packages.plantuml-oracle-picture = plantumlPicture;
      # Each picture jar by its version, the target included:
      # `nix run .#plantuml-oracle-picture-1-2026-8 -- -tsvg -pipe < x.puml`,
      # or `PLANTUML_PICTURE_VERSION=1.2026.8 oracle.sh svg`.
      packages.plantuml-oracle-picture-1-2026-8 = plantumlPicture8;
      packages.plantuml-oracle-picture-1-2026-9 = plantumlPicture9;
      # 1.2026.10, the target the pin names (plan 1354).
      packages.plantuml-oracle-picture-1-2026-10 = plantumlPicture10;

      # The candidate oracles' control (plan 1354, R1 for 1.2026.9, R2 for
      # 1.2026.10): it shows that each candidate runs, that it is the jar it
      # says it is, and that a jar-vs-jar byte compare can tell it apart
      # from 1.2026.8. Each candidate is held to the same assertions,
      # against 1.2026.8; 1.2026.10 draws every fixture here as 1.2026.9
      # does (measured 2026-11-17). Pages are compared with
      # `<?plantuml-src ...?>` and `<?plantuml VERSION?>` taken off, the two
      # things that differ between any two versions whatever they draw.
      #   - same-description.puml and same-state.puml must be the same bytes
      #     on both jars (the negative control: the comparison does not
      #     invent differences).
      #   - diff-sequence.puml must differ (the positive control). 1.2026.9
      #     wraps each participant's lifeline, head and tail, and each
      #     message, in a `<g class=... data-...>` group that 1.2026.8 does
      #     not write (upstream 0862a60a). With those groups' open and close
      #     tags dropped it must be the same again, which pins the reason
      #     for the difference: if anything else moves, this check fails.
      #   - smetana-description.puml is same-description.puml with
      #     `!pragma layout smetana`. On each jar it must differ from the
      #     plain page, so the plain page was laid out by dot: a jar with no
      #     GRAPHVIZ_DOT falls back to Smetana silently, and the SAME above
      #     would then compare two Smetana pages (burl-pumlstate, 2026-11-16).
      #     This witnesses the wrappers' dot (plantumlJarWrapper), not the
      #     judge's: judge.sh starts the jar itself, and plantuml-judge's
      #     C4 page and judge.sh's refusal are what hold that one.
      legacyPackages.plantumlChecks.plantuml-oracle-candidate = pkgs.runCommand "plantuml-oracle-candidate"
        { src = ./spec/fixtures/oracle-candidate; } ''
          export HOME=$TMPDIR
          fail() { echo "plantuml-oracle-candidate: $*" >&2; exit 1; }
          v8=$(${plantumlPicture8}/bin/plantuml -version 2>&1 | head -1)
          v9=$(${plantumlPicture9}/bin/plantuml -version 2>&1 | head -1)
          v10=$(${plantumlPicture10}/bin/plantuml -version 2>&1 | head -1)
          case $v8 in "PlantUML version 1.2026.8 / 149874a "*) ;; *) fail "1.2026.8's jar says: $v8" ;; esac
          case $v9 in "PlantUML version 1.2026.9 / 18d0aae "*) ;; *) fail "1.2026.9's jar says: $v9" ;; esac
          case $v10 in "PlantUML version 1.2026.10 / a00edda "*) ;; *) fail "1.2026.10's jar says: $v10" ;; esac
          norm() { sed -E 's/<\?plantuml-src [^?]*\?>//g; s/<\?plantuml [0-9.]+\?>//g' "$1"; }
          # Each tag on its own line, then the 1.2026.9 wrapper groups and
          # every bare `<g>` and `</g>` dropped, on both sides alike.
          ungroup() {
            norm "$1" | sed 's/></>\n</g' \
              | grep -vE '^<g( class="(participant|message)[^"]*"[^>]*)?>$|^</g>$'
          }
          for f in same-description same-state diff-sequence smetana-description; do
            for v in 8 9 10; do
              case $v in
                8) p=${plantumlPicture8} ;;
                9) p=${plantumlPicture9} ;;
                10) p=${plantumlPicture10} ;;
              esac
              $p/bin/plantuml -tsvg -pipe < $src/$f.puml > $f.$v.svg || fail "$f on 1.2026.$v exited $?"
              grep -q '<svg' $f.$v.svg || fail "$f on 1.2026.$v wrote no SVG"
            done
          done
          for c in 9 10; do
            for f in same-description same-state; do
              cmp -s <(norm $f.8.svg) <(norm $f.$c.svg) || fail "$f differs between 1.2026.8 and 1.2026.$c"
              echo "$f, 1.2026.8 vs 1.2026.$c: SAME"
            done
          done
          for v in 8 9 10; do
            # data-source-line goes too: the pragma line moves every one.
            if cmp -s <(norm same-description.$v.svg | sed -E 's/ data-source-line="[0-9]+"//g') \
                      <(norm smetana-description.$v.svg | sed -E 's/ data-source-line="[0-9]+"//g'); then
              fail "on 1.2026.$v the description page is the same with and without the Smetana pragma: it was not laid out by dot"
            fi
            echo "same-description on 1.2026.$v: laid out by dot (differs from its Smetana copy)"
          done
          for c in 9 10; do
            if cmp -s <(norm diff-sequence.8.svg) <(norm diff-sequence.$c.svg); then
              fail "diff-sequence is the same on 1.2026.8 and 1.2026.$c; the compare cannot tell the oracles apart"
            fi
            grep -q '<g class="message"' diff-sequence.$c.svg || fail "1.2026.$c wrote no message group"
            cmp -s <(ungroup diff-sequence.8.svg) <(ungroup diff-sequence.$c.svg) \
              || fail "diff-sequence differs between 1.2026.8 and 1.2026.$c by more than the wrapper groups"
            echo "diff-sequence, 1.2026.8 vs 1.2026.$c: DIFF, and only by the wrapper groups"
          done
          touch $out
        '';
      # The origin column of `spec/fixtures/render/provenance.tsv`, measured
      # (plan 1354 backlog, lane-pumlbf1). Each row says whose bytes its
      # fixture is: the 1.2026.3 jar's (`oracle-1.2026.3`) or the shard's
      # (`shard`). `provenance-origin-check.sh` draws every row's source on
      # the 1.2026.3 jar (`plantumlOracle`) and byte-compares it with the
      # fixture, `<?plantuml ...?>` and `<?plantuml-src ...?>` cut. It fails
      # on an oracle row the jar draws differently and on a shard row it
      # draws the same, and its own controls flip one origin each way and
      # require red. Run on the build box:
      #   BURL_BUILD_KIND=boxbuild ~/.claude/burl-buildslot.sh \
      #     nix build .#legacyPackages.x86_64-linux.plantumlChecks.plantuml-provenance-origin
      legacyPackages.plantumlChecks.plantuml-provenance-origin = pkgs.runCommand "plantuml-provenance-origin"
        {
          src = lib.fileset.toSource {
            root = ./spec/fixtures;
            fileset = lib.fileset.unions [
              ./spec/fixtures/raster
              ./spec/fixtures/render/provenance.tsv
              ./spec/fixtures/render/provenance-src
              ./spec/fixtures/render/o3
              (lib.fileset.difference
                (lib.fileset.fileFilter (f: f.hasExt "svg") ./spec/fixtures/render)
                ./spec/fixtures/render/oracle)
            ];
          };
        } ''
          export HOME=$TMPDIR
          JOBS=4 ${pkgs.bash}/bin/bash ${./provenance-origin-check.sh} ${plantumlOracle}/bin/plantuml $src
          touch $out
        '';
      # The fontconfig file both oracles run under, for a tool that starts
      # the jar itself (`tools/svg-judge/judge.sh`) and must measure with
      # the same fonts.
      packages.plantuml-oracle-fonts = plantumlOracleFonts;
      # judge.sh's comparer, built as `plantumlJudge` runs it, for a run by
      # hand: `SVGCMP=$(nix build --print-out-paths .#plantuml-svgcmp)/bin/svgcmp`.
      packages.plantuml-svgcmp = svgcmp;

      # `tools/svg-judge/judge.sh` as a derivation, so the daemon can send
      # a judge run to the build box like any build (`just box-judge`,
      # plan 281, BUILDBOX). A function, not a package: its inputs are the
      # source set and the two shards a person names.
      #
      # judge.sh runs unchanged, with every input it reads from the
      # environment pinned here, so a box verdict and a local one come from
      # the same script. Its JVMs go through `~/.claude/burl-heavyslot.sh`,
      # the laptop's shared pool; here it is `installHeavyslot`'s pool of
      # `heavySlots` (above), this build's own.
      #
      # `src` is a directory of sources; `list`, when given, names a subset
      # of it, one path per line relative to `src`. Without it every
      # `*.puml` under `src` is judged, in `LC_ALL=C` order. The verdicts'
      # path column is relative to `src`, as those paths are. The build
      # succeeds whatever judge.sh exits, so a failed run's verdicts and
      # stderr can still be read: `$out/rc` holds its exit status.
      #
      # `oracle` names the picture jar the pages are judged against: by
      # default the target `picture-oracle.pin` names, or any version in
      # `pictureJars` (`just box-judge --oracle 1.2026.8 ...`).
      legacyPackages.plantumlJudge = { src, list ? null, old, new, oracle ? pictureVersion, heavySlots ? heavySlotsDefault }:
        pkgs.stdenv.mkDerivation {
          name = "plantuml-judge";
          src = svgJudgeSrc;
          buildPhase = ''
            export HOME=$TMPDIR XDG_CACHE_HOME=$TMPDIR/cache
            ${installHeavyslot heavySlots}
            judge=$PWD/tools/svg-judge/judge.sh
            ${if list == null then ''
              (cd ${src} && find . -name '*.puml' -type f | sed 's|^\./||' | LC_ALL=C sort) > $TMPDIR/list
            '' else ''
              cp ${list} $TMPDIR/list
            ''}
            export PLANTUML_JAR=${pictureJar oracle}/lib/plantuml.jar
            export ORACLE_VERSION=${oracle}
            # The oracle wrappers' dot (plantumlJarWrapper). With none, the
            # jar lays a description, C4 or state page out with Smetana
            # instead, silently and with exit 0 (burl-pumlstate, 2026-11-16).
            export GRAPHVIZ_DOT=${pinnedDot}
            export JAVA=${pkgs.jre}/bin/java
            export PYTHON=${pkgs.python3}/bin/python3
            export ORACLE_FONTS=${plantumlOracleFonts}
            export SVGCMP=${svgcmp}/bin/svgcmp
            rc=0
            (cd ${src} && ${pkgs.bash}/bin/bash $judge $TMPDIR/list $TMPDIR/j ${old}/bin/plantuml ${new}/bin/plantuml) 2> $TMPDIR/stderr || rc=$?
            cat $TMPDIR/stderr >&2
            echo $rc > $TMPDIR/rc
          '';
          installPhase = ''
            mkdir -p $out
            cp $TMPDIR/rc $TMPDIR/stderr $TMPDIR/list $out/
            for f in verdicts oracle.rc composite.diff dot; do
              if [ -f $TMPDIR/j/$f ]; then cp $TMPDIR/j/$f $out/; fi
            done
          '';
        };

      # `tools/svg-judge/control.sh` as a derivation: the base-against-lane
      # control, OLD's shard against NEW's on one source list, on the build
      # box (`just box-control`, plan 281, BOXCONTROL). Both sides are
      # shards, plain processes: no JVM, so no heavy pool.
      #
      # control.sh runs unchanged, but on `jobs` chunks of the list at once
      # (`split -n l/`, which keeps every line whole and in order). Their
      # OUTs are concatenated in list order and tallied by
      # `control.sh --tally`, so the verdicts, the tally and the exit status
      # are control.sh's own for the whole list. `src` is a directory and
      # `list` names sources in it, one path per line relative to it, as
      # `plantumlJudge`'s. control.sh is handed them as `${src}/PATH`, and
      # each verdict then names its source as `prefix` + PATH: `just
      # box-control` stages sources under their own absolute paths and
      # passes "/", so its verdicts read as a laptop control.sh run's on the
      # same list, byte for byte.
      # The build succeeds whatever control.sh exits: `$out/rc` holds that.
      # While the chunks run it prints `control: N of M sources judged`
      # each time another `every` verdicts are in, and a last line when
      # every chunk has finished; `$out/progress` keeps the same lines.
      # control21 (28,716 sources) was otherwise silent for 26 minutes on
      # the desk, past the stall watchdog's 20. 1000 is a line every 10 to
      # 20 s for most of it, but the last chunks are slow (27,000 came 3
      # minutes after 26,000, then nothing for 11 more), so the count is
      # also said once `quiet` seconds pass with it moved. A run that stops
      # judging still goes quiet, so the watchdog still catches it.
      legacyPackages.plantumlControl = { src, list, old, new, jobs ? 8, prefix ? "", every ? 1000, quiet ? 300 }:
        pkgs.stdenv.mkDerivation {
          name = "plantuml-control";
          src = lib.fileset.toSource {
            root = ./.;
            fileset = ./tools/svg-judge/control.sh;
          };
          buildPhase = ''
            export HOME=$TMPDIR
            control=$PWD/tools/svg-judge/control.sh
            mkdir $TMPDIR/chunks
            # A blank line stays blank, which control.sh skips; a last line
            # with no newline is read, as control.sh reads it.
            while IFS= read -r p || [ -n "$p" ]; do
              if [ -n "$p" ]; then echo "${src}/$p"; else echo; fi
            done < ${list} > $TMPDIR/list
            # `split -n l/N` exits 1 on an input of 1 to N-1 bytes (burl-support's
            # break pass on ce237806); a list that short is one chunk.
            if [ "$(wc -c < $TMPDIR/list)" -ge ${toString jobs} ]; then
              split -n l/${toString jobs} -d -a 3 $TMPDIR/list $TMPDIR/chunks/c
            else
              cp $TMPDIR/list $TMPDIR/chunks/c000
            fi
            pids=()
            for c in $TMPDIR/chunks/c[0-9][0-9][0-9]; do
              [ -s "$c" ] || continue
              (${pkgs.bash}/bin/bash $control "$c" ${old}/bin/plantuml ${new}/bin/plantuml "$c.out" > "$c.log" 2>&1) &
              pids+=($!)
            done
            # Progress: a line for each `every` verdicts in, then a last one.
            # The milestones are caught up after the wait too, so a fast run
            # prints the same lines as a slow one. Between milestones, a
            # line with the count once `quiet` seconds pass, if it moved.
            total=$(grep -c . $TMPDIR/list || true)
            judged() { cat $TMPDIR/chunks/c[0-9][0-9][0-9].out 2>/dev/null | wc -l; }
            next=${toString every}
            said=0
            said_at=$(date +%s)
            : > $TMPDIR/progress
            say() {
              echo "control: $1 of $total sources judged" | tee -a $TMPDIR/progress
              said=$1
              said_at=$(date +%s)
            }
            milestones() {
              local n; n=$(judged)
              while [ "$n" -ge "$next" ]; do
                say $next
                next=$((next + ${toString every}))
              done
              if [ "$n" -gt "$said" ] && [ $(( $(date +%s) - said_at )) -ge ${toString quiet} ]; then say $n; fi
            }
            while [ -n "$(jobs -rp)" ]; do sleep 2; milestones; done
            for p in "''${pids[@]}"; do wait "$p" || true; done
            milestones
            echo "control: $(judged) of $total sources judged, every chunk finished" | tee -a $TMPDIR/progress
            : > $TMPDIR/verdicts.src
            for c in $TMPDIR/chunks/c[0-9][0-9][0-9]; do
              if [ -f "$c.out" ]; then cat "$c.out" >> $TMPDIR/verdicts.src; fi
            done
            sed "s|${src}/|${prefix}|g" $TMPDIR/verdicts.src > $TMPDIR/verdicts
            rc=0
            ${pkgs.bash}/bin/bash $control --tally $TMPDIR/list $TMPDIR/verdicts > $TMPDIR/tally 2> $TMPDIR/stderr || rc=$?
            echo $rc > $TMPDIR/rc
          '';
          installPhase = ''
            mkdir -p $out
            cp $TMPDIR/rc $TMPDIR/tally $TMPDIR/stderr $TMPDIR/verdicts $TMPDIR/list $TMPDIR/progress $out/
          '';
        };

      # `tools/oracle-cmp/oracle-cmp.sh` as a derivation: one source list
      # drawn by two picture jars, named by version ("1.2026.8",
      # "1.2026.9", "1.2026.10"; `pictureJar` says which exist), and the pages compared
      # (`just box-oracle-cmp`, plan 281 BOXJAVA; plan 1354's jar-vs-jar
      # re-judge). The same shape as `plantumlJudge`: the script runs
      # unchanged with its inputs pinned here, the heavy pool is absent in
      # the sandbox, and the build succeeds whatever the script exits, so
      # `$out/rc` holds its status and a failed run's verdicts can be read.
      # `src` and `list` are as `plantumlJudge`'s. Four JVMs at a time, the
      # heavy pool's size, because one build has the whole box.
      legacyPackages.plantumlJarCmp = { src, list ? null, a, b }:
        pkgs.stdenv.mkDerivation {
          name = "plantuml-jar-cmp";
          src = lib.fileset.toSource {
            root = ./.;
            fileset = lib.fileset.unions [
              ./tools/oracle-cmp/oracle-cmp.sh
              ./tools/oracle-composite/Composite.java
              ./spec/fixtures/oracle-composite.txt
            ];
          };
          buildPhase = ''
            export HOME=$TMPDIR XDG_CACHE_HOME=$TMPDIR/cache
            cmp=$PWD/tools/oracle-cmp/oracle-cmp.sh
            ${if list == null then ''
              (cd ${src} && find . -name '*.puml' -type f | sed 's|^\./||' | LC_ALL=C sort) > $TMPDIR/list
            '' else ''
              cp ${list} $TMPDIR/list
            ''}
            export JAVA=${pkgs.jre}/bin/java
            export ORACLE_FONTS=${plantumlOracleFonts}
            export JOBS=4
            # The jar finds Graphviz through this and nowhere else; without it a
            # state, C4 or description diagram is laid out by Smetana and exits 0.
            # oracle-cmp.sh refuses a jar that did not use it.
            export GRAPHVIZ_DOT=${pinnedDot}
            rc=0
            (cd ${src} && ${pkgs.bash}/bin/bash $cmp $TMPDIR/list $TMPDIR/c ${pictureJar a}/lib/plantuml.jar ${pictureJar b}/lib/plantuml.jar) 2> $TMPDIR/stderr || rc=$?
            cat $TMPDIR/stderr >&2
            echo $rc > $TMPDIR/rc
          '';
          installPhase = ''
            mkdir -p $out
            cp $TMPDIR/rc $TMPDIR/stderr $TMPDIR/list $out/
            for f in verdicts pages counts oracle.rc composite.diff; do
              if [ -f $TMPDIR/c/$f ]; then cp $TMPDIR/c/$f $out/; fi
            done
            if [ -d $TMPDIR/c/diff ]; then cp -r $TMPDIR/c/diff $out/diff; fi
            for d in keep control; do
              if [ -d $TMPDIR/c/$d ]; then cp -r $TMPDIR/c/$d $out/$d; fi
            done
          '';
        };

      # The judge's self-check: two sources through `plantumlJudge`, the
      # second carrying a marker that a stand-in NEW shard answers with a
      # wrong name in its picture. OLD is the real shard on both. The
      # verdicts must be `EQ EQ` and `EQ DIFF`, byte for byte: the first
      # line says an unchanged page reads EQ, the second that a changed
      # one reads DIFF (the positive control), and a judge that read every
      # page EQ, or failed to run, cannot pass.
      #
      # e.puml is a C4 page (spec/fixtures/description/c4-birel.puml), which
      # the jar lays out with dot. It must read `EQ EQ`, and so witnesses
      # that the judge's jar ran with the pinned GRAPHVIZ_DOT: with none, the
      # jar lays it out with Smetana and the shard's dot page reads DIFF
      # (burl-pumlstate and burl-support, 2026-11-16). The wrappers' own
      # dot is witnessed separately, by plantuml-oracle-candidate.
      legacyPackages.plantumlChecks.plantuml-judge =
        let
          r = config.legacyPackages.plantumlJudge {
            src = ./tools/svg-judge/selfcheck;
            old = config.packages.plantuml;
            new = pkgs.writeShellScriptBin "plantuml" ''
              ${config.packages.plantuml}/bin/plantuml "$@"; rc=$?
              src=''${!#}
              svg=$3/$(basename "$src" .puml).svg
              # The name's `<text>`, not its `<title>`: svgcmp compares no
              # `<title>`, so a page changed only there still reads EQ. An
              # edit that finds no name exits 9, which judge.sh reads as
              # ERR, so a stand-in that drew nothing wrong cannot pass.
              if grep -q "box-judge: draw this wrong" "$src"; then
                sed -i 's|>Alice</text>|>Alicf</text>|' "$svg"
                grep -q '>Alicf</text>' "$svg" || exit 9
              fi
              exit $rc
            '';
          };
        in
        pkgs.runCommand "plantuml-judge" { } ''
          if [ "$(cat ${r}/rc)" != 0 ]; then
            echo "plantuml-judge: judge.sh exited $(cat ${r}/rc):" >&2
            cat ${r}/stderr >&2
            exit 1
          fi
          diff -u ${./tools/svg-judge/selfcheck/verdicts.want} ${r}/verdicts
          touch $out
        '';

      # svgcmp's own controls (`tools/svg-judge/controls/cases.tsv`): every
      # pair must read the verdict it names, so a comparer gone blind to
      # links, faces, paint or geometry fails here rather than in a lane's
      # EQ (lane-puml-c4props L0, 2026-11-08: until then nothing ran them,
      # and svgcmp read a missing link or underline as EQ).
      legacyPackages.plantumlChecks.plantuml-svgcmp-controls = pkgs.runCommand "plantuml-svgcmp-controls" { } ''
        ${pkgs.bash}/bin/bash ${./tools/svg-judge/controls}/run_controls.sh ${svgcmp}/bin/svgcmp
        touch $out
      '';

      # judge.sh's own controls (`tools/svg-judge/controls/judge_controls.sh`):
      # stub shards that draw, refuse, crash or cannot run, under a stub
      # jar, must read EQ, REF or ERR as each case names, so a judge that
      # reads a broken shard as REF (0 drawn-wrong) fails here. Nothing ran
      # the script before plan 1354's backlog fix, and its refusal case had
      # read ERR since f4516b6c (2026-11-07). The heavy pool is absent in
      # the sandbox, as in `plantumlJudge`.
      # The sandbox pool (`heavyslotPool`): 12 commands started at once
      # through a pool of 3, each holding its slot 1 s and marking itself
      # running in a shared directory. The most ever running together
      # must be 3 -- never more (the bound), and not fewer (a pool that
      # ran one at a time would also never exceed 3). Then a command that
      # exits non-zero passes its status through, and frees its slot.
      legacyPackages.plantumlChecks.plantuml-heavyslot-pool =
        pkgs.runCommand "plantuml-heavyslot-pool" { } ''
          export HOME=$TMPDIR
          ${installHeavyslot 3}
          mkdir run
          task() {
            touch run/$1
            echo "$(ls run | wc -l)" >> peaks
            sleep 1
            rm run/$1
          }
          export -f task
          for i in $(seq 1 12); do
            $HOME/.claude/burl-heavyslot.sh bash -c "task $i" &
          done
          wait
          max=$(sort -n peaks | tail -1); n=$(wc -l < peaks)
          echo "plantuml-heavyslot-pool: 12 commands through 3 slots ran at most $max at once ($n started)"
          [ "$n" = 12 ] || { echo "only $n of 12 ran"; exit 1; }
          [ "$max" = 3 ] || { echo "the most running at once was $max, not 3"; exit 1; }
          rc=0; $HOME/.claude/burl-heavyslot.sh bash -c 'exit 7' || rc=$?
          [ "$rc" = 7 ] || { echo "a failing command's status came back as $rc, not 7"; exit 1; }
          for i in 1 2 3; do $HOME/.claude/burl-heavyslot.sh true; done
          echo "plantuml-heavyslot-pool: exit status passed through, and the slots freed"
          # A call from inside a held slot is refused at once, not left waiting
          # on its own outer's slot (burl-support's break pass on bd7feb5b):
          # three outers hold all 3 slots, each calling the pool again
          # before its last command, which used to hang.
          for i in 1 2 3; do
            ( rc=0; timeout 20 $HOME/.claude/burl-heavyslot.sh bash -c "sleep 1; $HOME/.claude/burl-heavyslot.sh true 2> nested.$i.err; echo \$? > nested.$i; true" || rc=$?; echo $rc > outer.$i ) &
          done
          wait
          for i in 1 2 3; do
            [ "$(cat outer.$i)" = 0 ] || { echo "outer $i exited $(cat outer.$i) (124 is the old hang)"; exit 1; }
            [ "$(cat nested.$i)" = 125 ] && grep -q "inside a held slot" nested.$i.err || { echo "nested call $i: exit $(cat nested.$i), $(cat nested.$i.err)"; exit 1; }
          done
          # A slot that cannot be opened fails the call, where it retried forever.
          mkdir -p ro/.claude/heavyslots; chmod 500 ro/.claude/heavyslots
          rc=0; HOME=$PWD/ro timeout 20 $HOME/.claude/burl-heavyslot.sh true 2> ro.err || rc=$?
          [ "$rc" = 1 ] && grep -q "cannot open" ro.err || { echo "an unopenable slot gave exit $rc (124 is the old spin): $(cat ro.err)"; exit 1; }
          echo "plantuml-heavyslot-pool: a nested call is refused (125) with every slot held, and an unopenable slot fails (1)"
          touch $out
        '';

      legacyPackages.plantumlChecks.plantuml-judge-controls =
        let
          src = lib.fileset.toSource {
            root = ./.;
            fileset = lib.fileset.unions [
              ./tools/svg-judge/judge.sh
              ./tools/svg-judge/oracle_frames.py
              ./tools/svg-judge/controls/judge_controls.sh
              ./picture-oracle.pin
              ./tools/svg-judge/controls/shard-refusal.svg
            ];
          };
        in
        pkgs.runCommand "plantuml-judge-controls" { } ''
          export HOME=$TMPDIR
          ${installHeavyslot heavySlotsDefault}
          PYTHON=${pkgs.python3}/bin/python3 ${pkgs.bash}/bin/bash ${src}/tools/svg-judge/controls/judge_controls.sh ${svgcmp}/bin/svgcmp
          touch $out
        '';

      # judge.sh's and control.sh's self-tests (`tools/svg-judge/
      # judge-selftest.sh`, `control-selftest.sh`): every arm of each,
      # against stand-in jars, shards and comparers. They were run by hand
      # only, and judge.sh's guards regressed three times meanwhile
      # (judgehard, CR-4, judgepage F1; plan 318's Backlog, "No svg-judge
      # selftest runs in any flake check"). Each self-test exits non-zero
      # on any arm that misses. The heavy pool is absent in the sandbox, as
      # in `plantumlJudge`.
      legacyPackages.plantumlChecks.plantuml-judge-selftest =
        let
          src = lib.fileset.toSource {
            root = ./.;
            fileset = lib.fileset.unions [
              ./tools/svg-judge/judge.sh
              ./tools/svg-judge/oracle_frames.py
              ./tools/svg-judge/judge-selftest.sh
              ./picture-oracle.pin
              ./tools/svg-judge/controls/base.svg
              ./tools/svg-judge/controls/jar-error.svg
              ./tools/svg-judge/controls/shard-refusal.svg
            ];
          };
        in
        pkgs.runCommand "plantuml-judge-selftest" { } ''
          export HOME=$TMPDIR
          ${installHeavyslot heavySlotsDefault}
          PYTHON=${pkgs.python3}/bin/python3 SVGCMP=${svgcmp}/bin/svgcmp ${pkgs.bash}/bin/bash ${src}/tools/svg-judge/judge-selftest.sh
          touch $out
        '';
      legacyPackages.plantumlChecks.plantuml-control-selftest =
        let
          src = lib.fileset.toSource {
            root = ./.;
            fileset = lib.fileset.unions [
              ./tools/svg-judge/control.sh
              ./tools/svg-judge/control-selftest.sh
            ];
          };
        in
        pkgs.runCommand "plantuml-control-selftest" { } ''
          ${pkgs.bash}/bin/bash ${src}/tools/svg-judge/control-selftest.sh
          touch $out
        '';

      # `plantumlControl` (`just box-control`) is control.sh: on stand-in
      # shards giving every verdict, its chunked run's verdicts, tally and
      # exit status are byte for byte one control.sh run's over the same
      # list, and `prefix` changes only how each source is named (plan 281,
      # BOXCONTROL). The list has a blank line, a missing source, an empty
      # one and no final newline, and more chunks than one source each. Its
      # progress lines name every second verdict and then the whole count.
      legacyPackages.plantumlChecks.plantuml-box-control =
        let
          stand = body: pkgs.writeShellScriptBin "plantuml" ''
            in=$(${pkgs.coreutils}/bin/cat)
            refuse() { printf 'ERROR\n1\n%s (line 2)\n' "$1" >&2; exit 200; }
            ${body}
            printf '<?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg"><desc>%s</desc></svg>\n' "$in"
          '';
          old = stand ''
            case $in in *refuse*) refuse "not drawn: R" ;; *moveme*) refuse "not drawn: M" ;; *rename*) refuse "old name" ;; esac
          '';
          new = stand ''
            case $in in *refuse*) refuse "not drawn: R" ;; *rename*) refuse "new name" ;; *drift*) in="$in drifted" ;; esac
          '';
          sources = pkgs.runCommand "control-sources" { } ''
            mkdir -p $out/d
            for s in plain refuse drift moveme rename; do echo "@startuml $s" > $out/d/$s.puml; done
            for i in 1 2 3 4; do echo "@startuml plain $i" > $out/p$i.puml; done
            : > $out/empty.puml
          '';
          list = pkgs.writeText "control-list" "d/plain.puml\nd/refuse.puml\n\nd/drift.puml\np1.puml\nd/moveme.puml\nnone.puml\np2.puml\nd/rename.puml\nempty.puml\np3.puml\np4.puml";
          chunked = config.legacyPackages.plantumlControl { src = sources; inherit list old new; jobs = 5; every = 2; };
          prefixed = config.legacyPackages.plantumlControl { src = sources; inherit list old new; jobs = 5; prefix = "/p/"; };
          blanks = pkgs.writeText "control-blanks" "\n\n\n";
          blank = config.legacyPackages.plantumlControl { src = sources; list = blanks; inherit old new; jobs = 5; };
          control = ./tools/svg-judge/control.sh;
        in
        pkgs.runCommand "plantuml-box-control" { } ''
          fail() { echo "plantuml-box-control: $*" >&2; exit 1; }
          cd ${sources}
          rc=0; ${pkgs.bash}/bin/bash ${control} ${list} ${old}/bin/plantuml ${new}/bin/plantuml $TMPDIR/out > $TMPDIR/tally 2> /dev/null || rc=$?
          for w in SAME0 SAME200 SVGDIFF MOVED RENAMED ERR; do
            grep -q "^$w " $TMPDIR/out || fail "CONTROL: the stand-ins gave no $w, so this check cannot see that verdict"
          done
          [ "$rc" = 1 ] || fail "CONTROL: control.sh exited $rc on a list with ERRs, not 1"
          cmp ${chunked}/verdicts $TMPDIR/out || { diff ${chunked}/verdicts $TMPDIR/out >&2; fail "the chunked verdicts are not control.sh's"; }
          cmp ${chunked}/tally $TMPDIR/tally || { diff ${chunked}/tally $TMPDIR/tally >&2; fail "the chunked tally is not control.sh's"; }
          [ "$(cat ${chunked}/rc)" = "$rc" ] || fail "the chunked run exited $(cat ${chunked}/rc), control.sh $rc"
          sed -E 's#(^| )((d/)?[a-z0-9]+\.puml)#\1/p/\2#' $TMPDIR/out > $TMPDIR/want-prefixed
          cmp ${prefixed}/verdicts $TMPDIR/want-prefixed || { diff ${prefixed}/verdicts $TMPDIR/want-prefixed >&2; fail "prefix changed more than the names"; }
          # Progress: every second verdict, then the whole count, of the
          # sources the list names (blank lines are not sources).
          n=$(grep -c "" $TMPDIR/out); m=$(grep -c . ${list})
          [ "$n" -ge 4 ] || fail "only $n verdicts, too few for a progress line between the first and the last"
          for i in $(seq 2 2 "$n"); do echo "control: $i of $m sources judged"; done > $TMPDIR/want-progress
          echo "control: $n of $m sources judged, every chunk finished" >> $TMPDIR/want-progress
          cmp ${chunked}/progress $TMPDIR/want-progress || { diff ${chunked}/progress $TMPDIR/want-progress >&2; fail "the progress lines are not every second verdict and the count"; }
          # Fewer bytes than chunks (3 blank lines, 5 chunks): split would
          # refuse it, and control.sh judges nothing and exits 0.
          brc=0; ${pkgs.bash}/bin/bash ${control} ${blanks} ${old}/bin/plantuml ${new}/bin/plantuml $TMPDIR/bout > $TMPDIR/btally 2> /dev/null || brc=$?
          cmp ${blank}/verdicts $TMPDIR/bout && cmp ${blank}/tally $TMPDIR/btally && [ "$(cat ${blank}/rc)" = "$brc" ] || fail "a list of blank lines: chunked rc $(cat ${blank}/rc), control.sh $brc"
          [ "$(cat ${blank}/progress)" = "control: 0 of 0 sources judged, every chunk finished" ] || fail "a list of blank lines: progress $(cat ${blank}/progress)"
          echo "plantuml-box-control: $n verdicts in 5 chunks, byte for byte control.sh's, tally and exit $rc too; prefix renames only; $(grep -c "" ${chunked}/progress) progress lines"
          touch $out
        '';

      # oracle.sh under a stub `nix` (`oracle-selftest.sh`): a failed
      # oracle build stops every mode with nix's message and status, not
      # with a later exit 127 (plan 1354's backlog, burl-support S3), and
      # a positive control proves the stub is the nix it reaches.
      legacyPackages.plantumlChecks.plantuml-oracle-selftest =
        let
          src = lib.fileset.toSource {
            root = ./.;
            fileset = lib.fileset.unions [ ./oracle.sh ./oracle-selftest.sh ./picture-oracle.pin ];
          };
        in
        pkgs.runCommand "plantuml-oracle-selftest" { } ''
          ${pkgs.bash}/bin/bash ${src}/oracle-selftest.sh ${src}/oracle.sh
          touch $out
        '';

      # The `@oracle` step layer (plan 193, decision D): every scenario
      # whose `When` runs the oracle, re-run against the pinned binary,
      # with its claims and its cited transcript checked
      # (`spec/oracle_features.cr`, `spec/gherkin/oracle_steps.cr`).
      # `crystal spec` is given that one file, which is not a `_spec.cr`,
      # so `plantuml-spec` never loads it and stays free of plantuml.
      #
      # No network and no real $HOME. HOME is `$TMPDIR` because the JVM
      # keeps its font cache and its preferences under it, and
      # XDG_CACHE_HOME is too, for fontconfig's. A JVM that finds no
      # `$HOME/.java/.userPrefs` creates it and logs "Created user
      # preferences directory" on stderr. With eight runs starting at
      # once that is a race, and the notice lands in the stderr of
      # whichever scenario lost it (measured: a `-version` warm-up does
      # not touch prefs, and 03:704 went red at the verify run of
      # b72fd958). So the directory exists before any run. LANG: with no
      # locale the JVM writes utxt's box characters as `?`.
      #
      # The bare `pkgs.plantuml` is not on PATH, so a `plantuml` called by
      # name is the text-art oracle with its fonts: unwrapped, it would
      # measure a glyph Noto Sans lacks in fontconfig's default fonts.
      legacyPackages.plantumlChecks.plantuml-oracle = pkgs.stdenv.mkDerivation {
        name = "plantuml-oracle";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal pkgs.bash plantumlOracle plantumlPicture ];
        buildPhase = ''
          export HOME=$TMPDIR
          export XDG_CACHE_HOME=$TMPDIR/cache
          export LANG=C.UTF-8
          export PLANTUML=${plantumlOracle}/bin/plantuml
          export PLANTUML_PICTURE=${plantumlPicture}/bin/plantuml
          # The jar before the target, when the pin names one, for the first
          # pass of the examples the expected-DIFF list still measures
          # against it (`spec/oracle_expected.cr`).
          ${lib.optionalString (pictureBefore != null) "export PLANTUML_PICTURE_BEFORE=${plantumlJarWrapper "${pictureJar pictureBefore}/lib/plantuml.jar"}/bin/plantuml"}
          mkdir -p "$HOME/.java/.userPrefs"
          patchShebangs oracle.sh
          # The renderer's width tables (plan 318, decision E) are
          # generated from the same fonts the oracle measures with, the
          # italic face (a stereotype's line) in a file of its own;
          # regenerate them here and refuse a committed table that has
          # drifted from the pinned fonts.
          crystal run tools/font_metrics.cr -- \
            ${pkgs.noto-fonts}/share/fonts/noto/NotoSans.ttf \
            ${pkgs.hack-font}/share/fonts/truetype/Hack-Regular.ttf > $TMPDIR/font_tables.cr
          diff -u src/plantuml/render/font_tables.cr $TMPDIR/font_tables.cr
          crystal run tools/font_metrics.cr -- --italic \
            ${pkgs.noto-fonts}/share/fonts/noto/NotoSans-Italic.ttf > $TMPDIR/font_tables_italic.cr
          diff -u src/plantuml/render/font_tables_italic.cr $TMPDIR/font_tables_italic.cr
          # The PDF's embedded fonts (plan 318 slice 9) come from the same
          # two files, pruned, with their licences; refuse a committed copy
          # that has drifted from them.
          crystal run tools/font_outlines.cr -- \
            ${pkgs.noto-fonts}/share/fonts/noto/NotoSans.ttf \
            ${pkgs.noto-fonts}/share/fonts/noto/NotoSans-Italic.ttf \
            ${pkgs.hack-font}/share/fonts/truetype/Hack-Regular.ttf \
            ${pkgs.noto-fonts.src}/fonts/LICENSE $TMPDIR/pdf-fonts
          diff -r src/plantuml/pdf/fonts $TMPDIR/pdf-fonts
          # The OpenIconic icons a label or a note draws are the picture
          # jar's own, as its own path parser reads them; refuse a committed
          # table that has drifted from that jar.
          ${pkgs.jre}/bin/java -cp ${plantumlPictureJar}/lib/plantuml.jar \
            tools/openiconic/Dump.java > $TMPDIR/openiconic.cr
          diff -u src/plantuml/render/openiconic.cr $TMPDIR/openiconic.cr
          # The C4 sprites a participant's name draws (11 S15) are the
          # picture jar's own grey levels, as its own `Stdlib` reads them.
          ${pkgs.jre}/bin/java -cp ${plantumlPictureJar}/lib/plantuml.jar \
            tools/c4-sprites/Dump.java > $TMPDIR/c4_sprites.cr
          diff -u src/plantuml/render/c4_sprites.cr $TMPDIR/c4_sprites.cr
          crystal spec --no-color spec/oracle_features.cr
        '';
        installPhase = "touch $out";
      };

      # Combining marks (plan 318 slice C, formal-spec 10): the PDF and
      # PNG shape a run Java shapes, and this holds that shaping to its
      # two sources in the oracle's JVM -- the script table regenerated
      # from that JDK's source, and HarfBuzz 13.2.1 (the one its
      # libfontmanager links) agreeing on every line of
      # spec/fixtures/shape/ (`shape-check.sh`).
      legacyPackages.plantumlChecks.plantuml-shape = pkgs.stdenv.mkDerivation {
        name = "plantuml-shape";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal pkgs.bash pkgs.gawk ];
        buildPhase = ''
          export HOME=$TMPDIR
          patchShebangs shape-check.sh
          ./shape-check.sh ${pkgs.harfbuzz.dev}/bin/hb-shape ${pkgs.noto-fonts}/share/fonts/noto ${jdkScriptRunSources} $TMPDIR/shape
        '';
        installPhase = "touch $out";
      };

      # The pages judged against the picture oracle's own PNG and never an SVG
      # rasteriser (`oracle-png-check.sh`): a combining mark Java leaves
      # unshaped, which resvg and rsvg shape (formal-spec 10 S3; coordinator,
      # 2026-10-15). It runs the picture oracle, so it keeps the JVM's
      # home and preferences directory as `plantuml-oracle` does.
      legacyPackages.plantumlChecks.plantuml-oracle-png = pkgs.stdenv.mkDerivation {
        name = "plantuml-oracle-png";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal pkgs.bash pkgs.gawk pkgs.perl pkgs.imagemagick plantumlPicture ];
        buildPhase = ''
          export HOME=$TMPDIR
          export XDG_CACHE_HOME=$TMPDIR/cache
          export LANG=C.UTF-8
          mkdir -p "$HOME/.java/.userPrefs"
          patchShebangs oracle-png-check.sh
          ./oracle-png-check.sh spec/fixtures/oracle-png ${plantumlPicture}/bin/plantuml $TMPDIR/oracle-png
        '';
        installPhase = "touch $out";
      };

      # Which face the oracle draws each glyph in is decided by
      # fontconfig's sort over the fonts above, not by anything pinned in
      # this file (Paul, 2026-11-06: "Leave fontconfig's pick (KR)"). A
      # lock bump that moves a face, or a codepoint to another face, moves
      # widths in every diagram that uses it, so this asks the picture
      # oracle's JVM for its composite and fails with the difference.
      # On purpose, regenerate the expectation with the command in
      # `tools/oracle-composite/Composite.java`.
      #
      # It then holds the wrappers to their locale pin: a caller whose
      # LANG, or LC_CTYPE, is Korean or Japanese gets the same picture of
      # a Latin diagram as under C.UTF-8. The same jar run bare under the
      # Korean LANG has to differ, or the comparison could not see the
      # locale at all.
      legacyPackages.plantumlChecks.plantuml-oracle-composite = pkgs.stdenv.mkDerivation {
        name = "plantuml-oracle-composite";
        src = ./.;
        nativeBuildInputs = [ plantumlPicture pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          export XDG_CACHE_HOME=$TMPDIR/cache
          export FONTCONFIG_FILE=${plantumlOracleFonts}
          mkdir -p "$HOME/.java/.userPrefs"
          env -u LC_ALL -u LC_CTYPE LANG=C.UTF-8 \
            ${pkgs.jre}/bin/java --add-exports java.desktop/sun.font=ALL-UNNAMED -Djava.awt.headless=true \
            tools/oracle-composite/Composite.java > $TMPDIR/composite.txt
          diff -u spec/fixtures/oracle-composite.txt $TMPDIR/composite.txt

          # The renderer measures a glyph Noto Sans lacks from this
          # composite's faces (plan 318, note 1183): regenerate the table
          # from the oracle's JVM and the faces' files, and refuse a
          # committed one that has drifted from them.
          env -u LC_ALL -u LC_CTYPE LANG=C.UTF-8 \
            ${pkgs.jre}/bin/java --add-exports java.desktop/sun.font=ALL-UNNAMED -Djava.awt.headless=true \
            tools/oracle-composite/Fallback.java > $TMPDIR/fallback.txt
          crystal run tools/font_metrics.cr -- --fallback $TMPDIR/fallback.txt \
            ${plantumlOracleCjk}/NotoSansCJK-Regular.ttc ${plantumlOracleCjk}/NotoSansCJK-Bold.ttc \
            ${pkgs.noto-fonts-monochrome-emoji}/share/fonts/noto/NotoEmoji.ttf \
            ${pkgs.noto-fonts}/share/fonts/noto/NotoSansSymbols2-Regular.otf > $TMPDIR/font_tables_fallback.cr
          diff -u src/plantuml/render/font_tables_fallback.cr $TMPDIR/font_tables_fallback.cr

          printf '@startuml\nparticipant Alice\nAlice -> Bob : hello\n@enduml\n' > $TMPDIR/latin.puml
          env -u LC_ALL -u LC_CTYPE LANG=C.UTF-8 plantuml -tsvg -pipe < $TMPDIR/latin.puml > $TMPDIR/c.svg
          env -u LC_ALL -u LC_CTYPE LANG=ko_KR.UTF-8 plantuml -tsvg -pipe < $TMPDIR/latin.puml > $TMPDIR/lang.svg
          env -u LC_ALL LANG=C.UTF-8 LC_CTYPE=ja_JP.UTF-8 plantuml -tsvg -pipe < $TMPDIR/latin.puml > $TMPDIR/ctype.svg
          env -u LC_ALL -u LC_CTYPE LANG=C.UTF-8 _JAVA_OPTIONS=-Duser.language=ko plantuml -tsvg -pipe < $TMPDIR/latin.puml > $TMPDIR/opts.svg
          grep -q 'Alice' $TMPDIR/c.svg
          cmp $TMPDIR/c.svg $TMPDIR/lang.svg
          cmp $TMPDIR/c.svg $TMPDIR/ctype.svg
          cmp $TMPDIR/c.svg $TMPDIR/opts.svg
          mkdir -p $TMPDIR/bare/.java/.userPrefs $TMPDIR/bare2/.java/.userPrefs
          env -u LC_ALL -u LC_CTYPE LANG=ko_KR.UTF-8 ${pkgs.jre}/bin/java -Duser.home=$TMPDIR/bare \
            -jar ${plantumlPictureJar}/lib/plantuml.jar -tsvg -pipe < $TMPDIR/latin.puml > $TMPDIR/bare.svg
          if cmp -s $TMPDIR/c.svg $TMPDIR/bare.svg; then
            echo "plantuml-oracle-composite: the bare jar under a Korean LANG drew the C.UTF-8 picture, so this comparison cannot see the locale" >&2
            exit 1
          fi
          env -u LC_ALL -u LC_CTYPE LANG=C.UTF-8 _JAVA_OPTIONS=-Duser.language=ko ${pkgs.jre}/bin/java -Duser.home=$TMPDIR/bare2 \
            -jar ${plantumlPictureJar}/lib/plantuml.jar -tsvg -pipe < $TMPDIR/latin.puml > $TMPDIR/bare2.svg
          if cmp -s $TMPDIR/c.svg $TMPDIR/bare2.svg; then
            echo "plantuml-oracle-composite: the bare jar under _JAVA_OPTIONS=-Duser.language=ko drew the C.UTF-8 picture, so this comparison cannot see it" >&2
            exit 1
          fi
        '';
        installPhase = "touch $out";
      };

      legacyPackages.plantumlChecks.plantuml-corpus = pkgs.stdenv.mkDerivation {
        name = "plantuml-corpus";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal pkgs.bash ];
        buildPhase = ''
          export HOME=$TMPDIR
          patchShebangs corpus-check.sh
          ./corpus-check.sh ${../docs/design/sequences}
        '';
        installPhase = "touch $out";
      };

      # The `plantuml` command line (plan 318, slice 7): PlantUML's flags,
      # file naming and exit codes over this shard (`src/plantuml/cli.cr`,
      # 09 T143). Paul ruled the shard "a standalone replacement for the
      # java lib", so this is the executable a person runs in its place.
      #
      # Its closure is pcre2, boehm-gc, gcc's runtime and glibc, ~50 MiB
      # in all (measured 2026-10-05 off a binary built over this shard),
      # against the 930 MiB `nixpkgs#plantuml` this module's header
      # declines. No wrapper: it reads no font and no configuration, only
      # argv, stdin and the files it is given.
      packages.plantuml = pkgs.stdenv.mkDerivation {
        pname = "plantuml";
        version = shardVersion;
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          export BURL_PLANTUML_DOT=${pinnedDot}
          crystal build src/plantuml_cli.cr -o plantuml --release --no-debug
        '';
        installPhase = ''
          mkdir -p $out/bin
          cp plantuml $out/bin/
        '';
        meta.mainProgram = "plantuml";
      };

      # `nix run .#plantuml -- -tsvg -pipe < diagram.puml`.
      apps.plantuml = {
        type = "app";
        program = "${config.packages.plantuml}/bin/plantuml";
      };

      # The built binary, run: `plantumlChecks.plantuml-spec` holds the command
      # line's rules in-process (`spec/cli_spec.cr`), and only this
      # builds the package, so a target that fails to link or an entry
      # point that drops the exit code shows here. Three exits, one each:
      # a drawn page (0), a refused line (200, with the error SVG written
      # under the file's name), and a format it does not draw (1, Paul's
      # "Refuse by name"). Then slice 10a's AC on the binary: p02 as
      # `-tpng -pipe` is a PNG whose IHDR says 116 x 137 (the SVG's 117 x
      # 138 minus one each way), and the binary needs no C zlib (ruling L:
      # its DT_NEEDED names no libz, where they do name pcre2, the control
      # that the names are there to be read).
      legacyPackages.plantumlChecks.plantuml-cli = pkgs.runCommand "plantuml-cli" { } ''
        p=${config.packages.plantuml}/bin/plantuml
        printf '@startuml\nA -> B : one\nnewpage\nA -> B : two\n@enduml\n' > np.puml
        $p -tsvg -pipe < np.puml > np.out
        grep -q '>one<' np.out
        ! grep -q '>two<' np.out
        printf '@startuml\nA -> B : one\nfoo bar baz\n@enduml\n' > bad.puml
        rc=0; $p -tsvg bad.puml 2> bad.err || rc=$?
        [ "$rc" = 200 ] && [ -s bad.svg ] && grep -q 'Error line 3 in file: bad.puml' bad.err
        rc=0; $p -tjpg -pipe < np.puml > /dev/null 2>&1 || rc=$?
        [ "$rc" = 1 ]
        printf '@startuml\n!pragma teoz true\nAlice -> Bob : hello\n@enduml\n' > p02.puml
        $p -tpng -pipe < p02.puml > p02.png
        [ "$(od -An -tx1 -N8 p02.png | tr -d ' \n')" = 89504e470d0a1a0a ]
        [ "$(od -An -tx1 -j16 -N8 p02.png | tr -d ' \n')" = 0000007400000089 ]
        grep -q 'libpcre2' $p
        ! grep -q 'libz\.so' $p
        touch $out
      '';

      # Slice 9a's AC, run on the built binary with the tools a person
      # would reach for: one page of 117 x 138 points that qpdf finds
      # sound, whose text pdftotext reads back as `Alice`, `Bob`, `hello`,
      # with its font embedded; and a refused diagram's error PDF, exit
      # 200. None of these tools is a dependency of the package.
      # Slice 9b: the PDF the CLI ships for each source in
      # spec/fixtures/raster, rasterised, against the SVG of the same list,
      # rasterised (`pdf-raster-check.sh`), within Paul's limits of
      # 2026-10-05: 0.1% of pixels, 0.35% on a page with bold. The SVG renderers read the same pinned Noto the oracle
      # measures with; none of these tools is a dependency of the package.
      legacyPackages.plantumlChecks.plantuml-pdf-raster = pkgs.stdenv.mkDerivation {
        name = "plantuml-pdf-raster";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal pkgs.bash pkgs.perl pkgs.resvg pkgs.librsvg pkgs.poppler-utils pkgs.imagemagick ];
        buildPhase = ''
          export HOME=$TMPDIR
          patchShebangs pdf-raster-check.sh
          ./pdf-raster-check.sh spec/fixtures/raster spec/fixtures/render ${pkgs.noto-fonts}/share/fonts/noto ${pkgs.hack-font}/share/fonts/truetype $TMPDIR/raster
        '';
        installPhase = "touch $out";
      };

      # Slice 10: the PNG the CLI ships for each source in
      # spec/fixtures/raster, drawn at 8x, against the same list's PDF
      # rasterised by poppler (the self-check, every page) and against its
      # SVG rasterised at 8x (`png-raster-check.sh`; not for a bold run
      # over 12 characters, Paul: "Self-check plus rsvg"), with slice 9's
      # instrument, the limits Paul ruled for the PDF, and a 1 px shift
      # control per comparison. A refused page fails it.
      legacyPackages.plantumlChecks.plantuml-png-raster = pkgs.stdenv.mkDerivation {
        name = "plantuml-png-raster";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal pkgs.bash pkgs.perl pkgs.resvg pkgs.librsvg pkgs.poppler-utils pkgs.imagemagick ];
        buildPhase = ''
          export HOME=$TMPDIR
          patchShebangs png-raster-check.sh
          ./png-raster-check.sh spec/fixtures/raster spec/fixtures/render ${pkgs.noto-fonts}/share/fonts/noto ${pkgs.hack-font}/share/fonts/truetype $TMPDIR/raster
        '';
        installPhase = "touch $out";
      };

      legacyPackages.plantumlChecks.plantuml-pdf = pkgs.runCommand "plantuml-pdf"
        { nativeBuildInputs = [ pkgs.qpdf pkgs.poppler-utils ]; } ''
        p=${config.packages.plantuml}/bin/plantuml
        printf '@startuml\n!pragma teoz true\nAlice -> Bob : hello\n@enduml\n' > p02.puml
        $p -tpdf -pipe < p02.puml > p02.pdf
        qpdf --check p02.pdf
        pdfinfo p02.pdf | grep -q '^Pages: *1$'
        pdfinfo p02.pdf | grep -q '^Page size: *117 x 138 pts'
        pdftotext p02.pdf - | tr -s ' \n' ' ' | grep -q 'Alice Bob hello'
        pdffonts p02.pdf | grep -q 'NotoSans *CID TrueType *Identity-H *yes yes yes'
        printf '@startuml\nA -> B\nfoo bar baz\n@enduml\n' > bad.puml
        rc=0; $p -tpdf bad.puml 2> bad.err || rc=$?
        [ "$rc" = 200 ]
        qpdf --check bad.pdf
        pdftotext bad.pdf - | grep -q 'line 3: foo'
        touch $out
      '';    };
}
