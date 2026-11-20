# `packages.burl-docs`: the site shards' (`siteShards`) generated API docs under one
# root, plus the check that keeps them building.
#
# ## It is named for what it PRODUCES, not for what it consumes
#
# **`burl-docs` reads nothing under `docs/`.** It is `crystal docs`
# output from `backend/`, `ui/` and `raylib-widgets/`, so it moves when
# **Crystal source** moves and for no other reason. Somebody has already
# seen it in a moved-derivation set after a code change and inferred
# that `docs/` must therefore be a directory fileset. It is not, and the
# inference is the `burl-format`/`burl-unreachable` shape one directory
# over: a name read as its input when it names its output.
#
# What actually consumes `docs/`, exhaustively (measured 2026-09-14,
# #520):
#
#     docs/adr       -> checks.burl-adr-status        (src = ../../docs/adr)
#     docs/diagrams  -> checks.burl-diagrams-manifest (src = ../../docs/diagrams)
#     docs/handoff   -> checks.burl-handoff-order     (copied, not a src=)
#
# **One subdirectory per site shard and never `docs/` itself**, and nothing anywhere
# takes the repo root -- no `src = ../..`, no `src = ./.`, no
# `inputs.self`.
#
# So a new file under `docs/release/` moves no derivation. Measured with
# `nix eval` over two revisions differing by **exactly that one file**:
# `burl-docs`, `burl-adr-status`, `burl-handoff-order`,
# `burl-diagrams-manifest`, `burl-backend-spec`, `burl-ui-render` and
# `burl-format` all identical.
#
# **The first attempt at that measurement was confounded and said the
# opposite.** It compared two commits differing in five files, four of
# them Crystal, and reported `burl-docs` MOVED -- true, and caused by the
# Crystal rather than by the doc. A derivation-identity question needs
# two revisions differing by the one thing being asked about; anything
# else answers a question nobody asked.
#
# Its own module rather than a fourth derivation inside one of the
# shards, because it is the only thing here that spans all of them and so
# belongs to none of them. The *generation* deliberately stays where the
# sources are -- `backend/`, `ui/` and `raylib-widgets/` each build their
# own docs off the same `vendorShards` their binaries and specs use. That
# is the rule `checks.burl-backend-spec` states out loud and the reason
# is worth repeating: a second dependency list is how the first one
# quietly stops matching. This module only arranges the results.
# `todotxt/` (added 2026-09-26) has no shards to vendor, so it builds its
# docs from its own directory; the rule is about sharing a list, and it
# has none to share.
#
# ## What Crystal calls a doc comment
#
# Nothing special -- ordinary `#` comments immediately above a
# definition, Markdown inside, backtick references like `Notes#set_body`
# auto-linked to the entity they name. So this repo's house style was
# already feeding the doc generator before anything here existed: when
# this module landed, `backend` had a couple of hundred documented public
# entities and `raylib-widgets` a few dozen, with **zero** undocumented
# between them. Nothing was rewritten to get that.
#
# **The exact numbers used to be written here and are not any more.**
# This module landed on two branches independently and the two copies of
# this sentence said 252 and 236, each true of its own tree and neither
# checkable — nothing reads them, `crystal docs` prints no count, and the
# merge that brought the branches together could not reproduce either
# figure by any counting rule it could think of. A number nobody can
# re-derive is not a measurement, it is a claim that ages. The property
# worth stating is the one that has stayed true through both lineages:
# zero undocumented, without anybody having written a doc comment to
# please a tool.
#
# Two consequences to be aware of rather than surprised by:
#
#   - **Only public API appears.** `private def` is excluded, which is
#     what makes `burl-ui`'s output thin -- see the note on
#     `packages.burl-ui-docs`.
#   - **The prose is rationale, not interface.** These comments explain
#     why a thing is the way it is, including strace findings and what
#     cost a session. That is right for a maintainer and unusual for
#     published API docs, and it is the one thing to weigh before
#     pointing an outside reader at this output.
#
#     nixpkgs' crystal is built without LibXML2, so every run prints
#     "documentation sanitization disabled" and HTML inside doc comments
#     passes through unsanitised. This note used to call that harmless
#     for sources this repo controls, and two of this repo's own comments
#     disproved it (`<UTC time>` and `<current>` reached the pages as
#     tags, and their words vanished). `checks.burl-docs-markup` below
#     now refuses any markup in comment text that Markdown did not make
#     (#186).
#
#     nix build .#burl-docs && xdg-open result/index.html
{ ... }:
{
  perSystem = { config, pkgs, burlVersion, ... }:
    let
      # The shards on the aggregate site, in page order. The `cp` lines and
      # the landing page's `<li>` entries are both rendered from this;
      # they were two lists. `desc` is the entry's two description lines.
      siteShards = [
        {
          dir = "burl-backend";
          attr = "burl-backend-docs";
          desc = [ "Storage over SQLite: notes, blocks, merkle objects," "migrations, exports, and the MCP server's tools." ];
        }
        {
          dir = "burl-ui";
          attr = "burl-ui-docs";
          desc = [ "The desktop app. Public surface only, which here means" "the raylib-free models rather than the app shell." ];
        }
        {
          dir = "raylib-widgets";
          attr = "raylib-widgets-docs";
          desc = [ "Zero-dependency widget toolkit: tree, text editor," "splitter, scrollbar, popup menu. Callers own drawing." ];
        }
        {
          dir = "todotxt";
          attr = "todotxt-docs";
          desc = [ "A lossless parser and writer for the todo.txt plain-text" "task format. Zero dependencies, plain Crystal over plain records." ];
        }
      ];
      # `cp` lines aligned on the destination, as they were written by hand.
      pad = name: pkgs.lib.concatStrings (pkgs.lib.genList (_: " ") (21 - builtins.stringLength name));
      cpLines = pkgs.lib.concatMapStringsSep "\n"
        (s: "cp -r ${config.packages.${s.attr}}${pad s.attr}\$out/${s.dir}") siteShards;
      liLines = pkgs.lib.concatMapStringsSep "\n"
        (s: "  <li><a href=\"${s.dir}/index.html\">${s.dir}</a>\n    <p class=\"d\">${builtins.elemAt s.desc 0}\n       ${builtins.elemAt s.desc 1}</p></li>") siteShards;
    in
    {
      packages.burl-docs = pkgs.runCommand "burl-docs-${burlVersion}"
        {
          meta.description = "Generated API documentation for burl's Crystal shards";
        }
        ''
          mkdir -p $out
          ${cpLines}

          # A landing page, because sibling directories of
          # generated HTML have no entry point of their own -- each
          # shard's `index.html` knows only about itself.
          cat > $out/index.html <<'HTML'
          <!doctype html>
          <meta charset="utf-8">
          <title>burl API documentation</title>
          <meta name="viewport" content="width=device-width,initial-scale=1">
          <style>
            :root { color-scheme: light dark; }
            body { font: 16px/1.6 system-ui, sans-serif; max-width: 42rem;
                   margin: 4rem auto; padding: 0 1.5rem; }
            h1 { font-size: 1.5rem; margin-bottom: .25rem; }
            .v { opacity: .6; font-size: .9rem; }
            ul { list-style: none; padding: 0; margin-top: 2rem; }
            li { margin: 0 0 1.25rem; }
            a { font-size: 1.1rem; }
            p.d { margin: .15rem 0 0; opacity: .75; font-size: .95rem; }
          </style>
          <h1>burl API documentation</h1>
          <p class="v">version VERSION_PLACEHOLDER</p>
          <ul>
          ${liLines}
          </ul>
          HTML
          substituteInPlace $out/index.html --replace-fail VERSION_PLACEHOLDER '${burlVersion}'
        '';

      # Docs are a build that can break on its own: `crystal docs` runs
      # full semantic analysis, so it fails on anything that would fail a
      # compile, *and* on a `require` that resolves for a binary but not
      # here. Without this it would break silently and be found by
      # whoever next ran it by hand.
      checks.burl-docs = config.packages.burl-docs;

      # #186: sanitisation is off (the note above), so what it would have
      # enforced is checked instead -- no markup in a doc comment's text
      # that Markdown did not make. See markup-check.sh.
      checks.burl-docs-markup = pkgs.runCommand "burl-docs-markup"
        { nativeBuildInputs = [ pkgs.perl pkgs.findutils ]; }
        ''
          bash ${./markup-check.sh} ${config.packages.burl-docs}
          touch $out
        '';
    };
}
