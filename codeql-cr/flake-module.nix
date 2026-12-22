# codeql-cr inside burl: a CodeQL extractor for Crystal, built on the
# compiler's own parser, and the queries over what it extracts (plan 2459).
# It moves to its own repository once it is promoted (Paul, 2026-12-10).
#
#   packages.codeql-cr-extractor   the extractor binary
#   packages.codeql-cr-pack        the extractor pack the CodeQL CLI loads
#                                  with --search-path (Linux only)
#   packages.codeql-cr-dist        the pack for someone with no checkout:
#                                  the extractor pack, the QL packs, a
#                                  sample and dist/README.md (Linux only)
#   devShells.codeql-cr            burl's Crystal and the CodeQL CLI, for
#                                  `just codeql-demo`,
#                                  `just codeql-ast-query`,
#                                  `just codeql-security`,
#                                  `just codeql-dist-try`,
#                                  `just codeql-expanded` and
#                                  `just codeql-macros` (Linux only)
#   checks.codeql-cr-spec          the shard's suite, TRAP goldens included;
#                                  no example may pend
#   checks.codeql-cr-dbscheme      crystal.dbscheme, Ast.qll and AllAst.qll
#                                  are what the extractor generates, and
#                                  the tables the extractor writes agree
#                                  with the dbscheme, the macro expansion
#                                  tables included, which are filled from
#                                  two recorded runs and nothing else
#   checks.codeql-cr-ast-control   every node of every file under
#                                  backend/src and in Crystal's standard
#                                  library is extracted with a location,
#                                  and per class as many as a second,
#                                  separate walker counts
#   checks.codeql-cr-demo-app      the demo app builds and behaves as the
#                                  demo says it does
#   checks.codeql-cr-no-burl       codeql-cr/src names nothing of burl
#   checks.codeql-cr-sarif         the @kind problem queries, the query
#                                  suite and the GitHub Actions workflow
#                                  that sends their SARIF to code scanning
#                                  stay in step (no CLI)
#   checks.codeql-cr-dist          dist/README.md names the queries and
#                                  paths codeql-cr-dist holds, and no
#                                  others (Linux only)
#
# codeql-cr/expanded is not here. It is the tool that asks the compiler
# what macros expand to, so it links the compiler and LLVM, and it is a
# recipe (`just codeql-expanded`) like resolved/. The extractor and every
# check read what it printed earlier, from files, with the parser alone.
#
# The CodeQL CLI is unfree and may not be redistributed (its LICENSE.md),
# so it comes from a package set of its own that allows that one package,
# and only the dev shell uses it. A check that needed it would put it in
# what `nix flake check` builds and what a cache push could carry.
# `just codeql-cr-no-codeql` (codeql-cr/no-codeql-check.sh) proves no
# check or package here does. It is a recipe because neither way a check
# could read the closures works on this setup: pure evaluation refuses to
# read a .drv file, and a build handed the .drv files cannot be copied to
# the desktop's store, which asks for an output nobody built
# (coreutils-9.11-debug, 2026-12-11).
{ inputs, ... }:
{
  perSystem = { pkgs, lib, system, ... }:
    let
      isLinux = pkgs.stdenv.hostPlatform.isLinux;

      srcOf = paths: lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions paths;
      };
      extractorSrc = srcOf [ ./shard.yml ./src ];
      # ql/test/macros is the control program of the macro work and the two
      # runs recorded for it, which the specs and the dbscheme check load.
      specSrc = srcOf [ ./shard.yml ./src ./spec ./tools ./ql/lib/crystal.dbscheme ./ql/lib/Ast.qll ./ql/lib/AllAst.qll ./ql/test/macros ./fixtures ./demo/app/src ./demo/broken ];
      dbschemeSrc = srcOf [ ./src ./tools ./ql/lib/crystal.dbscheme ./ql/lib/Ast.qll ./ql/lib/AllAst.qll ./ql/test/macros ./fixtures ./demo/app/src ./demo/broken ];
      demoAppSrc = srcOf [ ./demo/app ./demo/app-check.sh ];
      # burl's backend is the corpus the plan names (plan 2459, slice 3).
      # Its root is the repository, so a file's path in the TRAP reads
      # backend/src/... as it does in a checkout.
      astControlSrc = lib.fileset.toSource {
        root = ../.;
        fileset = lib.fileset.unions [
          ./src
          ./tools
          (lib.fileset.fileFilter (f: f.hasExt "cr") ../backend/src)
        ];
      };

      # A Crystal program makes a pipe it inherits non-blocking and leaves it
      # so. The build log is such a pipe, and a later `cat` of a few
      # kilobytes into it then stops with "Resource temporarily unavailable"
      # (a failing spec log of 9 KB lost its summary this way, 2026-12-12).
      # `own_pipe` gives the program a pipe of its own to do that to.
      #
      # pipefail makes `own_pipe` fail when the program does. Under it a
      # pipeline must not end in `head`, which stops reading and kills the
      # writer; `sed -n 1p` reads to the end.
      crystalEnv = ''
        export HOME=$TMPDIR CRYSTAL_CACHE_DIR=$TMPDIR/crystal-cache
        set -o pipefail
        own_pipe() { "$@" 2>&1 < /dev/null | cat; }
      '';

      extractor = pkgs.stdenv.mkDerivation {
        pname = "codeql-cr-extractor";
        version = "0.1.0";
        src = extractorSrc;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = crystalEnv + ''
          own_pipe crystal build src/main.cr -o codeql-cr-extractor
        '';
        installPhase = "install -Dm755 codeql-cr-extractor $out/bin/codeql-cr-extractor";
        meta.mainProgram = "codeql-cr-extractor";
      };

      # The layout the CLI reads: codeql-extractor.yml and the dbscheme at
      # the root, the scripts under tools/, and the binary under
      # tools/<CODEQL_PLATFORM>/. The dbscheme is copied from ql/lib so the
      # database and the queries name one schema.
      pack = pkgs.runCommand "codeql-cr-pack" { } ''
        mkdir -p $out/tools/linux64
        cp ${./pack/codeql-extractor.yml} $out/codeql-extractor.yml
        cp ${./ql/lib/crystal.dbscheme} $out/crystal.dbscheme
        cp ${./ql/lib/crystal.dbscheme.stats} $out/crystal.dbscheme.stats
        install -m755 ${./pack/tools/autobuild.sh} $out/tools/autobuild.sh
        install -m755 ${./pack/tools/index-files.sh} $out/tools/index-files.sh
        install -m755 ${./pack/tools/qltest.sh} $out/tools/qltest.sh
        install -m755 ${./pack/tools/expansions.sh} $out/tools/expansions.sh
        ln -s ${extractor}/bin/codeql-cr-extractor $out/tools/linux64/codeql-cr-extractor
      '';

      # What someone with no checkout installs (plan 2459, slice 7). They
      # follow dist/README.md and nothing else, so everything it names is
      # here: the extractor pack, the three QL packs, and the demo's app
      # as a sample to try the commands on.
      #
      # ql/src goes in without the demo's three queries
      # (ShellOutInterpolation, SqlInterpolation, UncheckedPath). They
      # read the calls by name, the queries of ql/src/security replaced
      # them, and one has the name of the query that replaced it.
      distQueries = [ "AstNodeCounts" "DefNodes" "ParseErrors" "TopLevelDefs" ];
      dist = pkgs.runCommand "codeql-cr-dist" { } ''
        mkdir -p $out/ql/src
        cp ${./dist/README.md} $out/README.md
        cp ${../LICENSE} $out/LICENSE
        cp -r ${pack} $out/extractor
        cp -r ${./ql/lib} $out/ql/lib
        cp -r ${./ql/test} $out/ql/test
        cp ${./ql/src/qlpack.yml} $out/ql/src/qlpack.yml
        # The security queries, as tables. code-scanning/ (the @kind
        # problem alerts and their suites) stays out: it is driven by
        # dist/analyze.sh and CI, not by this pack's README, and its
        # queries share basenames with the table queries. Their tests,
        # the *Alert.qlref files beside each fixture, stay out with them.
        cp -r ${./ql/src/security} $out/ql/src/security
        chmod -R u+w $out/ql/src/security $out/ql/test
        rm -rf $out/ql/src/security/code-scanning $out/ql/src/security/code-scanning.qls $out/ql/src/security/measured.qls
        rm -f $out/ql/test/security/*/*Alert.qlref $out/ql/test/security/*/*Alert.expected
        # The macro queries (ql/src/macros, plan 2459 slice 9) are not in
        # this pack yet: dist/README.md has no rows for them. Their tests
        # stay out with them. Macros.qll and AllAst.qll are in ql/lib, and
        # the extractor pack has the `expansions` option, so a query the
        # reader writes can use both.
        rm -rf $out/ql/test/macros
        for q in ${lib.concatStringsSep " " distQueries}; do
          cp ${./ql/src}/$q.ql $out/ql/src/$q.ql
        done
        cp -r ${./demo/app} $out/sample
      '';

      # The README is checked against the pack it is shipped in. It runs
      # no command of the README: those need the CLI, and
      # `just codeql-dist-try` runs them.
      distCheck = pkgs.runCommand "codeql-cr-dist-check" { } ''
        bash ${./dist/readme-check.sh} ${dist}
        bash ${./dist/names-check.sh} ${dist}

        # Five planted faults, each of which must be refused by name.
        plant() {
          rm -rf planted
          cp -r ${dist} planted
          chmod -R u+w planted
        }
        refused() {
          local label="$1" name="$2"
          if bash ${./dist/readme-check.sh} planted > /dev/null 2> planted.err; then
            echo "codeql-cr-dist: the planted $label was not refused" >&2
            exit 1
          fi
          grep -qF "$name" planted.err || {
            echo "codeql-cr-dist: the planted $label was refused without saying: $name" >&2
            cat planted.err >&2
            exit 1
          }
          echo "planted $label: refused"
        }
        plant && rm planted/ql/src/security/LocalTaint.ql
        refused "query taken out of the pack" 'has a row for LocalTaint, and ql/src has no LocalTaint.ql'
        plant && cp planted/ql/src/DefNodes.ql planted/ql/src/Unlisted.ql
        refused "query the README has no row for" 'ql/src has Unlisted.ql, and "The queries" has no row for it'
        plant && cp planted/ql/src/DefNodes.ql planted/ql/src/security/DefNodes.ql
        refused "query that is in the pack twice" 'named or shipped more than once: DefNodes'
        plant && rm -r planted/sample
        refused "sample taken out of the pack" 'names $pack/sample, which the pack does not hold'
        plant && rm planted/LICENSE
        refused "license taken out of the pack" 'lists LICENSE, which the pack does not hold'

        # names-check.sh: a row planted in one of the three request-context
        # lists, and Kemal's model pack copied in, must each be refused.
        names_refused() {
          local label="$1" name="$2"
          if bash ${./dist/names-check.sh} planted > /dev/null 2> planted.err; then
            echo "codeql-cr-dist: the planted $label was not refused" >&2
            exit 1
          fi
          grep -qF "$name" planted.err || {
            echo "codeql-cr-dist: the planted $label was refused without saying: $name" >&2
            cat planted.err >&2
            exit 1
          }
          echo "planted $label: refused"
        }
        plant && sed -i '/extensible: requestBlockCall/{n;s/.*/    data:\n      - ["get", 0]/}' planted/ql/lib/ext/names.model.yml
        names_refused "row in a request-context list" 'requestBlockCall has rows in the pack for others'
        plant && mkdir planted/kemal-names && cp ${./kemal-names/qlpack.yml} planted/kemal-names/qlpack.yml
        names_refused "Kemal model pack in the pack" 'holds the model pack burl/crystal-kemal-names'
        touch $out
      '';

      # The SARIF path (plan 2459 slice 8) is spread over the @kind problem
      # queries, their suite, analyze.sh and the GitHub Actions workflow,
      # and sarif-check.sh refuses them when they drift apart. It reads
      # files only, no CodeQL CLI and no build, so it is not Linux-gated;
      # whether the SARIF is actually produced is `just codeql-sarif` and
      # the workflow, which need the CLI. It is given nixpkgs' codeql
      # version as a string, which puts nothing of the CLI in its closure,
      # so the workflow's release zip stays the CLI the dev shell runs.
      # sarif-plants.sh then plants each fault it must refuse by name.
      # analyze-check.sh runs analyze.sh itself, with a stand-in for the
      # CLI, so a script that fails after the CLI succeeds is caught here.
      sarifCheck = pkgs.runCommand "codeql-cr-sarif-check" { nativeBuildInputs = [ pkgs.git ]; } ''
        root=$(mktemp -d)
        mkdir -p $root/codeql-cr/ql/src $root/codeql-cr/dist $root/codeql-cr/burl-names $root/.github/workflows
        cp -r ${./ql/src}/. $root/codeql-cr/ql/src/
        cp ${./dist/analyze.sh} $root/codeql-cr/dist/analyze.sh
        cp ${./burl-names/qlpack.yml} $root/codeql-cr/burl-names/qlpack.yml
        mkdir -p $root/codeql-cr/truth
        cp ${./truth/cases.tsv} $root/codeql-cr/truth/cases.tsv
        cp ${../.github/workflows/codeql-cr.yml} $root/.github/workflows/codeql-cr.yml
        chmod -R u+w $root
        bash ${./dist/sarif-check.sh} $root ${codeqlPkgs.codeql.version}
        bash ${./dist/sarif-plants.sh} ${./dist/sarif-check.sh} $root ${codeqlPkgs.codeql.version}
        bash ${./dist/analyze-check.sh} ${./dist/analyze.sh}
        touch $out
      '';

      codeqlPkgs = import inputs.nixpkgs {
        inherit system;
        config.allowUnfreePredicate = p: lib.getName p == "codeql";
      };

      spec = pkgs.stdenv.mkDerivation {
        name = "codeql-cr-spec";
        src = specSrc;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = crystalEnv + ''
          own_pipe crystal --version
          set +e
          crystal spec --verbose --no-color > spec.log 2>&1 < /dev/null
          status=$?
          set -e
          cat spec.log
          [ "$status" = 0 ] || exit "$status"
          if ! grep -Eq '^[0-9]+ examples?, 0 failures?, 0 errors?, 0 pending$' spec.log; then
            echo "codeql-cr specs: the summary is not all run and all green:" >&2
            grep -E '^[0-9]+ examples?,' spec.log >&2 || echo "(no summary line)" >&2
            exit 1
          fi
        '';
        installPhase = ''
          mkdir -p $out
          crystal --version 2>&1 < /dev/null | sed -n 1p > $out/crystal-version
          grep -E '^[0-9]+ examples?,' spec.log > $out/summary
        '';
      };

      dbscheme = pkgs.stdenv.mkDerivation {
        name = "codeql-cr-dbscheme";
        src = dbschemeSrc;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = crystalEnv + ''
          own_pipe crystal build tools/dbscheme_check.cr -o dbscheme-check
          find fixtures demo/app/src demo/broken -name '*.cr' | sort > files.txt
          own_pipe ${extractor}/bin/codeql-cr-extractor extract --file-list files.txt \
            --source-archive-dir archive --output-dir trap
          # The tables of expanded code are written by the `expansions`
          # command and by nothing else, so it runs here too: on the two
          # runs recorded for ql/test/macros, and on fixtures/expansions,
          # an expansion written by hand whose text does not parse, for the
          # table that holds those. It reads files and runs no compiler.
          cp -r trap trap-written
          find "$PWD/ql/test/macros" -name '*.cr' | sort > macro-files.txt
          own_pipe ${extractor}/bin/codeql-cr-extractor expansions --source-root ql/test/macros \
            --file-list macro-files.txt --output-dir trap/expansions \
            ql/test/macros/linux.expansions.jsonl ql/test/macros/darwin.expansions.jsonl
          own_pipe ${extractor}/bin/codeql-cr-extractor expansions --source-root ql/test/macros \
            --file-list macro-files.txt --output-dir trap/by-hand fixtures/expansions/unparsed.jsonl
          own_pipe ./dbscheme-check ql/lib/crystal.dbscheme src trap

          # The file in the tree is the generator's output, byte for byte.
          generated() {
            ${extractor}/bin/codeql-cr-extractor dbscheme > generated.dbscheme 2> generated.err < /dev/null
            cmp generated.dbscheme "$1"
          }
          generated ql/lib/crystal.dbscheme || {
            echo "codeql-cr-dbscheme: ql/lib/crystal.dbscheme is not what codeql-cr-extractor dbscheme prints; just codeql-cr-generate rewrites it" >&2
            exit 1
          }
          echo "ql/lib/crystal.dbscheme: $(grep -c '^crystal_.*($' generated.dbscheme) generated tables, equal to codeql-cr-extractor dbscheme"
          sed 's/^  string name: string ref,$/  string name: string ref, int added_by_hand: int ref,/' \
            ql/lib/crystal.dbscheme > edited.dbscheme
          if generated edited.dbscheme > /dev/null 2>&1; then
            echo "codeql-cr-dbscheme: a dbscheme edited by hand compared equal to the generator's" >&2
            exit 1
          fi
          echo "planted edit by hand: refused"

          # The same for Ast.qll, the QL classes over those tables. Only
          # the bytes are compared: compiling QL takes the CodeQL CLI,
          # which no check may use (`just codeql-ast-query` does).
          generated_qll() {
            ${extractor}/bin/codeql-cr-extractor qll > generated.qll 2> generated.err < /dev/null
            cmp generated.qll "$1"
          }
          generated_qll ql/lib/Ast.qll || {
            echo "codeql-cr-dbscheme: ql/lib/Ast.qll is not what codeql-cr-extractor qll prints; just codeql-cr-generate rewrites it" >&2
            exit 1
          }
          echo "ql/lib/Ast.qll: $(grep -c '^class ' generated.qll) generated classes, equal to codeql-cr-extractor qll"
          sed 's/^  string getName() { crystal_call_def(this, result, /  string getName() { crystal_call_def(this, _, /' \
            ql/lib/Ast.qll > edited.qll
          ! cmp -s ql/lib/Ast.qll edited.qll || {
            echo "codeql-cr-dbscheme: the planted edit of Ast.qll changed nothing" >&2
            exit 1
          }
          if generated_qll edited.qll > /dev/null 2>&1; then
            echo "codeql-cr-dbscheme: an Ast.qll edited by hand compared equal to the generator's" >&2
            exit 1
          fi
          echo "planted edit of Ast.qll by hand: refused"

          # And for AllAst.qll, the same classes over written and expanded
          # code together.
          generated_all() {
            ${extractor}/bin/codeql-cr-extractor qll-all > generated-all.qll 2> generated.err < /dev/null
            cmp generated-all.qll "$1"
          }
          generated_all ql/lib/AllAst.qll || {
            echo "codeql-cr-dbscheme: ql/lib/AllAst.qll is not what codeql-cr-extractor qll-all prints; just codeql-cr-generate rewrites it" >&2
            exit 1
          }
          echo "ql/lib/AllAst.qll: $(grep -c '^class ' generated-all.qll) generated classes, equal to codeql-cr-extractor qll-all"
          sed 's/^  predicate isExpanded() { crystal_expanded_node(this, _) }$/  predicate isExpanded() { none() }/' \
            ql/lib/AllAst.qll > edited-all.qll
          ! cmp -s ql/lib/AllAst.qll edited-all.qll || {
            echo "codeql-cr-dbscheme: the planted edit of AllAst.qll changed nothing" >&2
            exit 1
          }
          if generated_all edited-all.qll > /dev/null 2>&1; then
            echo "codeql-cr-dbscheme: an AllAst.qll edited by hand compared equal to the generator's" >&2
            exit 1
          fi
          echo "planted edit of AllAst.qll by hand: refused"

          # Five planted faults, each of which must be refused by name.
          refused() {
            local label="$1" name="$2"; shift 2
            if ./dbscheme-check "$@" > /dev/null 2> planted.err < /dev/null; then
              echo "codeql-cr-dbscheme: the planted $label was not refused" >&2
              exit 1
            fi
            grep -q "$name" planted.err || {
              echo "codeql-cr-dbscheme: the planted $label was refused without naming $name:" >&2
              cat planted.err >&2
              exit 1
            }
            echo "planted $label: refused"
          }
          grep -v 'int arg_count: int ref,' ql/lib/crystal.dbscheme > short.dbscheme
          refused "column dropped from calls" calls short.dbscheme src trap
          { cat ql/lib/crystal.dbscheme; echo 'orphans(unique int id: @orphan);'; } > extra.dbscheme
          refused "table nothing writes" orphans extra.dbscheme src trap
          refused "TRAP with no expansions loaded" \
            "crystal_expanded_node is declared in crystal.dbscheme, and nothing writes it" \
            ql/lib/crystal.dbscheme src trap-written
          cp -r trap ghost && echo 'ghosts(#0)' >> "$(find ghost -name '*.trap' | sort | sed -n 1p)"
          refused "table missing from the dbscheme" ghosts ql/lib/crystal.dbscheme src ghost
          sed 's/^  int origin: int ref$/  string origin: string ref/' ql/lib/crystal.dbscheme > kind.dbscheme
          refused "column that holds another kind of value" \
            "crystal_ast_node_location is written with a number in column 3" kind.dbscheme src trap
        '';
        installPhase = "touch $out";
      };

      # Two corpora: burl's backend, which the plan names, and the standard
      # library of the Crystal that built the extractor, which has nodes of
      # 90 of the 95 classes where the backend has 76 (2026-12-12, Crystal
      # 1.21.0).
      astControl = pkgs.stdenv.mkDerivation {
        name = "codeql-cr-ast-control";
        src = astControlSrc;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = crystalEnv + ''
          own_pipe crystal build codeql-cr/tools/ast_control.cr -o ast-control

          control() {
            local label="$1" list="$2" trap="$3"
            own_pipe ${extractor}/bin/codeql-cr-extractor extract --file-list "$list" \
              --source-archive-dir "$trap-archive" --output-dir "$trap"
            if ! ./ast-control "$list" "$trap" > "$label.out" 2> "$label.err" < /dev/null; then
              cat "$label.err" >&2
              exit 1
            fi
            cat "$label.out"
            # Every file of both corpora compiles, so one that does not
            # parse here is the extractor's parser setup gone wrong.
            grep -q '^ast_control: [1-9][0-9]* files (0 did not parse), ' "$label.out" || {
              echo "codeql-cr-ast-control: a file of $label did not parse, or none was listed" >&2
              exit 1
            }
          }
          find backend/src -name '*.cr' | sort > backend.lst
          control backend backend.lst trap-backend
          stdlib="$(crystal env CRYSTAL_PATH < /dev/null 2> /dev/null | tr ':' '\n' | grep '^/' | sed -n 1p)"
          find "$stdlib" -name '*.cr' | sort > stdlib.lst
          control stdlib stdlib.lst trap-stdlib

          # Four planted faults, each of which must be refused by name.
          # Each is one line taken out of, or changed in, the TRAP of the
          # first backend file that has a Call node.
          victim="$(grep -l '^crystal_call_def(' -r trap-backend | sort | sed -n 1p)"
          refused() {
            local label="$1" name="$2" edit="$3"
            rm -rf planted && cp -r trap-backend planted
            sed -i "$edit" "planted/''${victim#trap-backend/}"
            ! cmp -s "$victim" "planted/''${victim#trap-backend/}" || {
              echo "codeql-cr-ast-control: the planted $label changed nothing" >&2
              exit 1
            }
            if ./ast-control backend.lst planted > /dev/null 2> planted.err < /dev/null; then
              echo "codeql-cr-ast-control: the planted $label was not refused" >&2
              exit 1
            fi
            grep -q "$name" planted.err || {
              echo "codeql-cr-ast-control: the planted $label was refused without naming $name:" >&2
              cat planted.err >&2
              exit 1
            }
            echo "planted $label: refused"
          }
          refused "node with no _def row" "Call: the control walker saw" '0,/^crystal_call_def(/{/^crystal_call_def(/d}'
          refused "node with no location row" "has no location row" '0,/^crystal_ast_node_location(/{/^crystal_ast_node_location(/d}'
          place="$(sed -n 's/^crystal_ast_node_location(#[0-9a-f]*,\(#[0-9a-f]*\),0)$/\1/p' "$victim" | sed -n 1p)"
          refused "node at another line" "the control walker has a node at" \
            "s/^\(locations_default($place,#[0-9a-f]*,\)/\19/"
          refused "location row with another origin" "origin 0, and the extractor wrote" \
            '0,/^crystal_ast_node_location(.*,0)$/s/^\(crystal_ast_node_location(.*\),0)$/\1,1)/'
          rm "planted/''${victim#trap-backend/}"
          if ./ast-control backend.lst planted > /dev/null 2> planted.err < /dev/null; then
            echo "codeql-cr-ast-control: a file with no TRAP was not refused" >&2
            exit 1
          fi
          grep -q "the extractor wrote no TRAP for it" planted.err || {
            echo "codeql-cr-ast-control: a file with no TRAP was refused without saying so:" >&2
            cat planted.err >&2
            exit 1
          }
          echo "planted file with no TRAP: refused"
        '';
        installPhase = ''
          mkdir -p $out
          cp backend.out stdlib.out $out/
        '';
      };

      demoApp = pkgs.stdenv.mkDerivation {
        name = "codeql-cr-demo-app";
        src = demoAppSrc;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = crystalEnv + ''
          (cd demo/app && own_pipe crystal build src/pingnote.cr -o ../../pingnote)
          own_pipe bash demo/app-check.sh ./pingnote

          # A stand-in that runs nothing must fail the same checks: an
          # app-check.sh that passed it would pass without the app.
          printf '#!/bin/sh\nexit 0\n' > inert && chmod +x inert
          if bash demo/app-check.sh ./inert > inert.log 2>&1; then
            echo "codeql-cr-demo-app: app-check.sh passed a program that does nothing" >&2
            exit 1
          fi
          echo "planted inert program: refused"
        '';
        installPhase = "touch $out";
      };

      noBurl = pkgs.runCommand "codeql-cr-no-burl" { } ''
        cp -r ${extractorSrc} shard && chmod -R u+w shard
        bash ${./no-burl-check.sh} shard

        # Two planted violations, each of which must be refused by name.
        plant() {
          local label="$1" line="$2"
          rm -rf planted && cp -r shard planted
          printf '%s\n' "$line" >> planted/src/codeql_cr.cr
          if bash ${./no-burl-check.sh} planted 2> planted.err; then
            echo "codeql-cr-no-burl: the planted $label was not refused" >&2
            exit 1
          fi
          grep -q 'planted/src/codeql_cr.cr' planted.err || {
            echo "codeql-cr-no-burl: the planted $label was refused without naming its file:" >&2
            cat planted.err >&2
            exit 1
          }
          echo "planted $label: refused"
        }
        plant "Burl:: reference" "x = Burl::Notes"
        plant "require out of codeql-cr" 'require "../../backend/src/burl"'
        touch $out
      '';
    in
    {
      packages = {
        codeql-cr-extractor = extractor;
      } // lib.optionalAttrs isLinux {
        codeql-cr-pack = pack;
        codeql-cr-dist = dist;
      };

      devShells = lib.optionalAttrs isLinux {
        codeql-cr = pkgs.mkShell {
          packages = [ pkgs.crystal codeqlPkgs.codeql ];
          shellHook = builtins.readFile ../nix/crystal-cache-hook.sh;
        };
      };

      checks = {
        codeql-cr-spec = spec;
        codeql-cr-dbscheme = dbscheme;
        codeql-cr-ast-control = astControl;
        codeql-cr-demo-app = demoApp;
        codeql-cr-no-burl = noBurl;
        codeql-cr-sarif = sarifCheck;
      } // lib.optionalAttrs isLinux {
        codeql-cr-dist = distCheck;
      };
    };
}
