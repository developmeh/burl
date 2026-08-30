# burl-memory: the Hermes Agent plugin that makes burl the agent's
# cross-session memory, packaged so a second machine can install it with
# one command and no git archaeology.
#
# Not a burl component, which is why it lives under `nix/` beside
# `crystalline/`, `docs/` and the rest — nothing in the shipped software
# depends on it. The plugin itself lives outside this repo, in the
# user's `$HERMES_HOME/plugins/burl-memory/` (two Python modules, a
# plugin manifest, and a README), where it was developed ad hoc against
# the live Hermes install. That is fine for the machine that wrote it
# and useless for every other one: the sources are invisible to git,
# which means no review, no history, and a reinstall is "copy some
# files, hope you got them all". Packaging them here fixes all three —
# the flake becomes the distribution channel, and the plugin's source
# of truth is the commit that built its store path.
#
# The plugin is pure Python with no third-party imports (its own
# dependencies are Hermes' `agent.memory_provider` API and stdlib), so
# the derivation is a plain copy into `$out` plus a bin wrapper for the
# `burl-mcp` binary this same flake builds. Wrapping matters: the
# plugin's config defaults `command` to `burl-mcp` and resolves it on
# PATH, so an install that only copied the plugin would silently depend
# on the host having burl's backend built some other way. With the
# wrapper on PATH inside the plugin directory, `nix profile install
# .#burl-memory-plugin` delivers both halves atomically.
#
# The db_path half of the config is deliberately NOT defaulted here.
# Which .burl file is "memory" is a per-user decision (this machine:
# ~/memory.burl, copied from the older notes db via sqlite3 .backup),
# and baking a machine-specific absolute path into a store path makes
# the derivation non-reproducible for everyone else. The README says
# how to point it: write `$HERMES_HOME/burl-memory.json` with
# {"db_path": "..."} — exactly one field, and `command` can stay unset
# because the wrapper puts burl-mcp on PATH.
#
# Install:
#
#     nix profile install /home/paulscoder/repos/burl#burl-memory-plugin
#
# ...then symlink or point Hermes' plugin discovery at the profile
# path, and write the one-field config. What the plugin does once
# wired: prefetch recall into the system prompt, session logs,
# fail-closed pre-compression archives, and the
# burl_memory_search/store native tools.
#
# The version is pinned to the repo's single VERSION file via
# `burlVersion` — the same argument every other derivation takes — so a
# release bumps it everywhere at once, which is the whole reason that
# mechanism exists.
{ ... }:
{
  perSystem = { config, pkgs, burlVersion, ... }:
    let
      pluginSrc = ../../hermes-memory-plugin;
    in
    {
      packages.burl-memory-plugin = pkgs.stdenv.mkDerivation {
        pname = "burl-memory-plugin";
        version = burlVersion;

        src = pluginSrc;

        nativeBuildInputs = [ pkgs.makeWrapper ];

        meta.description = "Hermes Agent plugin: burl as the agent's cross-session memory provider";

        installPhase = ''
          runHook preInstall

          mkdir -p $out/share/hermes/plugins/burl-memory/bin
          cp burl_client.py __init__.py plugin.yaml README.md \
            $out/share/hermes/plugins/burl-memory/

          # The plugin launches `burl-mcp` by name from config; without
          # this wrapper the name only resolves if the host built the
          # backend some other way. Wrap against this flake's own
          # packages.burl-mcp so plugin and server can never drift.
          makeWrapper ${pkgs.lib.getExe' config.packages.burl-mcp "burl-mcp"} \
            $out/share/hermes/plugins/burl-memory/bin/burl-mcp

          runHook postInstall
        '';

        passthru.pluginPath = "${placeholder "out"}/share/hermes/plugins/burl-memory";
      };
    };
}
