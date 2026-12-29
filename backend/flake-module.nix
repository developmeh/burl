# Backend: Crystal service/library talking to SQLite (ADR-0011). Storage
# used to be Postgres (see git history / ADR-0004/0005/0008/0009/0010 for
# that whole arc); SQLite is a linked C library, not a server, so there is
# no postmaster to start/stop and no binaries to wrap onto PATH any more.
#
# `crystal-sqlite3` is vendored by hand, the same way
# pglite-embed/flake-module.nix vendors wasmer-crystal: `shards install`
# needs network access, which a nix build sandbox denies. That tree and
# its four pins moved to `./shards.nix` in #305, when a check outside
# this file started needing them too; the reasoning went with them.
{ ... }:
{
  perSystem = { config, pkgs, lib, burlVersion, burlStamp, ... }:
    let
      # Ticket #168, the same narrowing ui/flake-module.nix explains at
      # length: `src = ./.` hashed the whole shard, so editing anything
      # under `spec/` or a `db/*_bench.cr` rebuilt every binary here to
      # produce identical bytes.
      #
      # `lib/` is absent for the reason it is absent there --
      # `backend/.gitignore` keeps a local `shards install` out of the
      # flake source, and `vendorShards` below rebuilds it in the sandbox.
      narrowSrc = paths: lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions paths;
      };
      # `db/schema.sql` is a compile-time input, not a data file:
      # `Burl::Database` bakes it into the binary with
      # `{{ read_file(...) }}` so a packaged binary does not need it on
      # disk. The rest of `db/` is benchmarks and reference SQL that
      # nothing compiled here opens.
      backendCode = [ ./src ./shard.yml ./shard.lock ./db/schema.sql ];

      # The vendored dependency tree, and the pins behind it, live in
      # `./shards.nix` since #305 -- `checks.burl-coverage` builds the
      # backend's specs too and would otherwise have had to restate all
      # four of them. `checks.burl-backend-spec` below says why a second
      # copy of that list is the thing to avoid.
      inherit (import ./shards.nix { inherit pkgs lib; }) vendorShards;
      specBinary = import ../nix/spec-binary.nix { inherit pkgs lib; };
    in
    {
    imports = [ {
      # mkShell, not mkShellNoCC: a shell with no compiler falls through to
      # the host's /usr/bin/cc, which silently mismatches glibc versions
      # against anything here that links against a nix-built .so — the same
      # bug found and fixed in ui/flake-module.nix earlier.
      devShells.backend = pkgs.mkShell {
        # A per-worktree CRYSTAL_CACHE_DIR, as `just` exports (plan 281, 121).
        shellHook = builtins.readFile ../nix/crystal-cache-hook.sh;
        packages = with pkgs; [ crystal shards sqlite cmark-gfm ];
      };

      # The backend's specs, run hermetically — added when D8 (ticket #6)
      # gave `backend/` its first vendored dependency that a plain
      # `crystal spec` in a checkout cannot resolve on its own.
      #
      # There was no check here before that, and it had not mattered:
      # `crystal spec` in `backend/` worked outside nix (CLAUDE.md says
      # so), so the specs did run, just never automatically. The cmark
      # dependency ends that — the shard's `postinstall` git-clones and
      # cmake-builds cmark-gfm, `cmake` is not on this host, and
      # `crystal spec` in the checkout now fails at `require "cmark"`.
      # Without this derivation the backend's specs would have had no
      # home at all: unrunnable locally without hand-vendoring, and
      # invisible to `nix flake check`, which is exactly how a suite
      # quietly stops being run.
      #
      # Same `vendorShards` the package build uses, so the specs and the
      # binary see identical dependency trees rather than two
      # separately-maintained lists.
      #
      # The binary is compiled once, in `packages.backend-spec-binary`,
      # and checks.burl-coverage runs the same one under kcov
      # (nix/spec-binary.nix). This check still pulls in the compiler and
      # the vendored shards: mcp_spec builds its trace-stdout probe at run
      # time.
      packages.backend-spec-binary = specBinary.mkSpecBinary {
        dir = "backend";
        # Needs `spec/`, including `spec/fixtures/schema_v0.sql`, which
        # migrate_spec.cr bakes in with `{{ read_file(...) }}` the same
        # way database.cr does with the live schema.
        src = specBinary.suiteSrc {
          dir = "backend";
          # cli_recipe_ir_spec.cr runs every recipe the guide shows.
          files = [ "src" "spec" "shard.yml" "shard.lock" "db/schema.sql"
            "../docs/guide/recipes.md" ];
        };
        buildInputs = [ pkgs.sqlite pkgs.cmark-gfm ];
        preBuild = vendorShards;
      };
      checks.burl-backend-spec = specBinary.mkSpecCheck {
        name = "burl-backend-spec";
        dir = "backend";
        bin = config.packages.backend-spec-binary;
        # Eight processes at once, each every eighth example (plan 281
        # SPECSHARD, nix/spec-shards.sh): 79 s against 7:43 for one, on the
        # desk at start load 13 (2026-12-08).
        shards = 8;
        # A shard peaks near 1.3 GB on the desk (2026-12-23), so eight at the cap
        # stay at 32 GB of its 46.
        capMB = 4096;
        # openssh: ssh_agent_spec starts a real ssh-agent and makes its
        # keys with ssh-keygen and ssh-add. strace: identity_atomic_spec's
        # witness that AtomicReplace fsyncs a temporary before renaming it
        # (plan 186), the one property of the replace no file state shows.
        # Linux only: strace has no darwin build, and the example is
        # pending off Linux.
        nativeBuildInputs = [ pkgs.openssh ]
          ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [ pkgs.strace ];
        buildInputs = [ pkgs.sqlite pkgs.cmark-gfm ];
        preBuild = vendorShards;
      };

      # #532: the mutation runner's per-mutant build entry, written by
      # `mutation/lib.sh`'s own `mut_write_entry` exactly as `run.sh`
      # writes it, and compiled the way the runner compiles it, with
      # `--no-codegen`. That build is what scores a mutant STILLBORN, and
      # it is the one compile no other check makes: `crystal spec` writes
      # its own entry. When it broke on master (a non-spec file under
      # `ui/spec`), nothing went red -- every ui mutant would have scored
      # STILLBORN with exit 0. `ui/flake-module.nix` has the ui half.
      checks.burl-mutation-entry-backend = pkgs.stdenv.mkDerivation {
        name = "burl-mutation-entry-backend";
        src = narrowSrc (backendCode ++ [ ./spec ]);
        nativeBuildInputs = [ pkgs.crystal ];
        buildInputs = [ pkgs.sqlite pkgs.cmark-gfm ];
        buildPhase = ''
          export HOME=$TMPDIR
          ${vendorShards}
          . ${../mutation/lib.sh}
          mut_write_entry .
          echo "entry: $(grep -c '^require ' spec/__mut_entry.cr) spec file(s)"
          crystal build --no-codegen spec/__mut_entry.cr
        '';
        installPhase = "touch $out";
      };

      # The MCP server (ticket #28, ADR-0015). Its own derivation rather
      # than a second binary out of `packages.burl-backend`, because the
      # two have nothing to do with each other operationally: this one is
      # what a person points an MCP client's `.mcp.json` at, and wants a
      # store path that does not move when an unrelated CLI stub changes.
      #
      # Same `vendorShards` as below, so both binaries and the spec suite
      # see one dependency tree rather than three separately-maintained
      # ones. No wrapper and no `makeWrapper`: unlike `packages.burl-ui`
      # this links no GL, opens no window, and reads no font -- the whole
      # of its environment is a `.burl` path in argv and two pipes.
      # A function of the version it reports, so `packages.burl-mcp` is
      # the installable build (`burlStamp`) and `legacyPackages.plain-burl-mcp`
      # the one checks run (`burlVersion`): flake.nix says why.
      packages.burl-mcp = config.legacyPackages.burlMcpAt burlStamp;
      legacyPackages.plain-burl-mcp = config.legacyPackages.burlMcpAt burlVersion;
      legacyPackages.burlMcpAt = burlVersion: pkgs.stdenv.mkDerivation {
        pname = "burl-mcp";
        version = burlVersion;
        src = narrowSrc backendCode;
        nativeBuildInputs = [ pkgs.crystal pkgs.scdoc ];
        buildInputs = [ pkgs.sqlite pkgs.cmark-gfm ];
        buildPhase = ''
          ${vendorShards}
          # Read by `{{ env("BURL_VERSION") }}` in burl/version.cr, the
          # same compile-time arrangement `ui/flake-module.nix` uses --
          # so `initialize`'s `serverInfo.version` reports the build that
          # produced it rather than the hardcoded "0.1.0" it used to.
          export BURL_VERSION=${burlVersion}
          crystal build src/mcp.cr -o burl-mcp --release
        '';
        installPhase = ''
          mkdir -p $out/bin
          cp burl-mcp $out/bin/

          # #350: docs/man/ sits outside backendCode's narrowSrc, so this
          # pulls the one file it needs directly rather than widening the
          # fileset for a page that is not Crystal source -- the same
          # move `ui/flake-module.nix`'s burl-ui installPhase makes.
          mkdir -p $out/share/man/man1
          scdoc < ${../docs/man/burl-mcp.1.scd} > $out/share/man/man1/burl-mcp.1
        '';
      };

      # `crystal docs` over the storage library -- the one shard here
      # with genuine outside readers, since `burl-mcp` and `ui/` are both
      # consumers of exactly this API.
      #
      # Same `vendorShards` as the binaries and the spec suite, for the
      # reason stated on `checks.burl-backend-spec`: three separately
      # maintained dependency lists is how one of them quietly stops
      # matching. Docs need it for a duller reason than the binaries do
      # -- `crystal docs` runs real semantic analysis, so an unresolved
      # `require "cmark"` fails the build rather than producing a page
      # with a gap in it.
      #
      # No `buildInputs`: documenting links nothing. The archives
      # `vendorShards` drops into `lib/cmark/ext` are still needed,
      # because the binding's `@[Link]` names them and the compiler
      # resolves that annotation during analysis.
      packages.burl-backend-docs = pkgs.stdenv.mkDerivation {
        pname = "burl-backend-docs";
        version = burlVersion;
        src = narrowSrc backendCode;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          ${vendorShards}
          crystal docs --no-color \
            --project-name=burl-backend \
            --project-version=${burlVersion} \
            --output=generated-docs
        '';
        installPhase = ''
          mkdir -p $out
          cp -r generated-docs/. $out/
        '';
      };

      # As `burlMcpAt` above.
      packages.burl-backend = config.legacyPackages.burlBackendAt burlStamp;
      legacyPackages.plain-burl-backend = config.legacyPackages.burlBackendAt burlVersion;
      legacyPackages.burlBackendAt = burlVersion: pkgs.stdenv.mkDerivation {
        pname = "burl-backend";
        version = burlVersion;
        src = narrowSrc backendCode;
        nativeBuildInputs = [ pkgs.crystal pkgs.makeWrapper pkgs.scdoc ];
        buildInputs = [ pkgs.sqlite pkgs.cmark-gfm ];
        buildPhase = ''
          ${vendorShards}
          # Plan 282 slice A: `burl-backend --version` reads this, as
          # burl-mcp's build above does; unset, it would say `dev`.
          export BURL_VERSION=${burlVersion}
          crystal build src/backend.cr -o burl-backend --release
        '';
        installPhase = ''
          mkdir -p $out/bin
          cp burl-backend $out/bin/

          # #350: see the identical note on packages.burl-mcp above.
          mkdir -p $out/share/man/man1
          scdoc < ${../docs/man/burl-backend.1.scd} > $out/share/man/man1/burl-backend.1
        '';

        # The burl package links this package's bin/burl-backend into its own
        # bin/ (ui/flake-module.nix). `nix profile` refuses two entries that
        # provide one path even when both resolve to the same file, unless
        # their priorities differ, so this one yields to burl (whose priority
        # is the default, 5). Measured with nix 2.34.8 on 2026-12-04: without
        # it, `nix profile add` of both is a conflict; with it, both install.
        # buildEnv, which home-manager uses, compares contents and needs none
        # of this (checks.burl-package-overlap).
        meta.priority = 6;
      };

      # The phone tool of `checks.burl-router-presses` (ui/spec/router-presses/):
      # a phone from a shell, built from the backend's own `Serve::Client` so
      # it speaks what a phone speaks. Not shipped; a check's input only.
      packages.burl-router-phone = pkgs.stdenv.mkDerivation {
        pname = "burl-router-phone";
        version = burlVersion;
        src = narrowSrc backendCode;
        nativeBuildInputs = [ pkgs.crystal ];
        buildInputs = [ pkgs.sqlite pkgs.cmark-gfm ];
        buildPhase = ''
          ${vendorShards}
          cp ${../ui/spec/router-presses/phone.cr} phone.cr
          crystal build phone.cr -o phone
        '';
        installPhase = ''
          mkdir -p $out/bin
          cp phone $out/bin/
        '';
      };
    } ];

    # LAN discovery across two network namespaces (plan 411 D1-1): the
    # responder and browser on a veth pair, then two real `burl-backend
    # serve` processes checked against D1-1's acceptance criteria. The
    # sandbox has only `lo`, but `unshare --user --map-root-user --net`
    # works inside it and makes the build root over a network stack of
    # its own (ADR-0034 §8, measured 2026-09-06).
    #
    # So this check needs unprivileged user namespaces on the machine
    # running it, and refuses without them: each script exits 1 naming
    # the host policy, because a skip would go green without having run
    # (#205). Paul ruled the requirement into the gate on 2026-10-16
    # (plan 411, D1-2 review item 3).
    #
    # Linux only: namespaces are a Linux kernel feature, and util-linux
    # and iptables do not evaluate on darwin. A fixed `checks` key, so the
    # module's shape never waits on `pkgs` (that is infinite recursion).
    checks = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
      # burl-mcp started while another process holds the file's write lock
      # (plan 281, OPENBUSY): sqlite3 holds it from a process of its own,
      # and the real server is sent an `initialize`. With no lock it
      # answers (the control); with the lock held 8 s, past the busy
      # timeout that used to crash it in initialize, it waits and answers;
      # past a 1-s budget it exits 1 by name, never with an unhandled
      # exception (spec/mcp_openbusy.sh). Master's burl-mcp before this
      # fails both lock cases with a backtrace at 5 s.
      burl-mcp-openbusy = pkgs.runCommand "burl-mcp-openbusy"
        { nativeBuildInputs = [ pkgs.sqlite pkgs.coreutils pkgs.gnugrep ]; } ''
        export HOME=$TMPDIR
        bash ${./spec/mcp_openbusy.sh} ${config.legacyPackages.plain-burl-mcp}/bin/burl-mcp \
          ${config.legacyPackages.plain-burl-backend}/bin/burl-backend | tee log
        [ "''${PIPESTATUS[0]}" = 0 ] || exit 1
        # `just check` prints this line as the check's count.
        echo "burl-mcp-openbusy: $(grep -c '^PASS ' log) arm(s) passed, $(grep -c '^FAIL ' log) failed"
        [ "$(grep -c '^PASS ' log)" = 3 ] || { echo "expected 3 arms to pass"; exit 1; }
        cp log $out
      '';
      # A running burl-mcp hands its session to a newer installed build
      # (MCPSELFUPGRADE, plan 284): two builds of this source that differ
      # only in the version they report, A older, swapped between by a
      # profile-style symlink on a fixture notebook (spec/mcp_selfupgrade.sh).
      # Both versions are releases on purpose: a dev build never swaps.
      burl-mcp-selfupgrade = pkgs.runCommand "burl-mcp-selfupgrade"
        { nativeBuildInputs = [ pkgs.sqlite pkgs.coreutils pkgs.gnugrep pkgs.jq ]; } ''
        export HOME=$TMPDIR
        bash ${./spec/mcp_selfupgrade.sh} ${config.legacyPackages.burlMcpAt "1.0.0"} \
          ${config.legacyPackages.burlMcpAt "1.0.1"} \
          ${config.legacyPackages.plain-burl-backend}/bin/burl-backend | tee log
        [ "''${PIPESTATUS[0]}" = 0 ] || exit 1
        # `just check` prints this line as the check's count.
        echo "burl-mcp-selfupgrade: $(grep -c '^PASS ' log) arm(s) passed, $(grep -c '^FAIL ' log) failed"
        [ "$(grep -c '^PASS ' log)" = 5 ] || { echo "expected 5 arms to pass"; exit 1; }
        cp log $out
      '';

      burl-discovery-netns = pkgs.stdenv.mkDerivation {
        name = "burl-discovery-netns";
        # The prototype needs only the discovery tree and
        # `serve/known_hosts.cr`, both stdlib-only, so no `vendorShards`.
        src = narrowSrc (backendCode ++ [ ./prototype ./spec/discovery ]);
        nativeBuildInputs = [
          pkgs.crystal pkgs.iproute2 pkgs.util-linux pkgs.iptables pkgs.perl
        ];
        buildPhase = ''
          export HOME=$TMPDIR
          crystal build prototype/discovery397.cr -o "$TMPDIR/discover397"
          rc=0
          bash spec/discovery/netns397.sh "$TMPDIR/discover397" || rc=1
          bash spec/discovery/netns-serve.sh \
            ${config.legacyPackages.plain-burl-backend}/bin/burl-backend \
            "$TMPDIR/discover397" > "$TMPDIR/serve.log" 2>&1 || rc=1
          # A netns-serve.sh or netns397.sh run killed with SIGKILL leaves
          # nothing running (lane-netnsreap, lane-411).
          # Its four arms are counted and pinned with netns-serve.sh's.
          bash spec/discovery/netns-reap.sh \
            ${config.legacyPackages.plain-burl-backend}/bin/burl-backend \
            "$TMPDIR/discover397" >> "$TMPDIR/serve.log" 2>&1 || rc=1
          cat "$TMPDIR/serve.log"
          # Distinct arm names, so a copied arm cannot stand in for a
          # deleted one.
          passed=$( { grep '^PASS ' "$TMPDIR/serve.log" || true; } | sort -u | wc -l)
          # `just check` prints this line as the check's count.
          echo "burl-discovery-netns: $passed arm(s) passed, $(grep -c '^FAIL ' "$TMPDIR/serve.log") failed"
          # A deleted arm leaves every remaining arm green, so the count is
          # pinned: adding or removing an arm in netns-serve.sh or
          # netns-reap.sh changes it.
          if [ "$passed" != 69 ]; then
            echo "burl-discovery-netns: expected 69 arms to pass, $passed did" >&2
            rc=1
          fi
          [ "$rc" = 0 ]
        '';
        installPhase = "touch $out";
      };
    };
    };
}
