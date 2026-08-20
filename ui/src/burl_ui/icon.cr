module Burl
  module UI
    # **What a `notes.icon` string means** (ADR-0023 §4, ticket #123).
    #
    # `notes.icon` has been `TEXT` since the first schema with a reader on
    # `Note`, a comparison in `Burl::MerkleDiff` and a place in
    # `notes_set_updated_at`'s column list -- and no writer anywhere. The
    # icon picker is what finally writes it, so this is the ticket that
    # has to say what it writes, and schema.sql says so in as many words:
    # "#123 ... is where that namespace gets decided".
    #
    # Its own raylib-free module, on the `link_picker.cr`/`find.cr`/
    # `footer.cr` precedent and for their reason: `checks.burl-ui-spec`
    # runs `crystal spec` with no raylib-cr, no GPU and no display, and
    # every rule below is a string question that deserves an ordinary
    # spec rather than a photograph of a window.
    #
    # ## The namespace: `scheme:value`, and why not a bare name
    #
    # An icon is one of three things, and the stored string says which:
    #
    #     NULL / ""          the default -- the text chevron, what every
    #                        note in existence has today
    #     marker:<id>        a built-in, drawn from burl's own ASCII set
    #     shader:<name>      a row of the `shaders` table, by its primary
    #                        key (ADR-0023 §1, ticket #121)
    #
    # The obvious cheaper answer -- store the shader's name bare, since
    # the name *is* the primary key -- was rejected for three reasons, in
    # the order they bind:
    #
    #   1. **The column is not a shader column.** schema.sql refuses a
    #      foreign key from `notes.icon` to `shaders.name` and its first
    #      reason is this one: ADR-0023 says an icon *can* be a shader,
    #      not that it must be. This ticket ships built-in markers on day
    #      one, so there are already two kinds of value in the column and
    #      a bare name cannot distinguish them.
    #   2. **A bare name lets burl change what an existing note draws by
    #      being upgraded.** With one flat namespace, a shader called
    #      `dot` and a built-in called `dot` are the same string, so
    #      shipping a new built-in could silently repoint every note
    #      wearing a same-named shader -- the stored bytes unchanged, the
    #      hash unchanged, the picture different. Two notebooks that
    #      compare equal would look different, which is the exact
    #      inversion of the principle this ticket exists to uphold.
    #      Separate schemes make that collision unrepresentable rather
    #      than merely unlikely.
    #   3. **An unknown scheme degrades correctly.** A newer burl writing
    #      `emoji:sparkle` into a file this build opens resolves to no
    #      built-in and no shader, and falls to the text marker -- the
    #      same fallback ADR-0023 §2 already lands compile failure,
    #      untrusted files, headless runs and a missing shader on. A flat
    #      namespace would instead have this build hunting for a *shader*
    #      called `emoji:sparkle` and, worse, offer the picker no way to
    #      tell "not in this file" from "not in this version".
    #
    # The cost is that `notes.icon` is no longer literally `shaders.name`,
    # so resolving one is a `String#lchop` rather than a bare lookup. That
    # is one function, here, and it buys a column that still reads
    # correctly at the `sqlite3` shell -- which is the same property
    # schema.sql chose a name over a rowid to protect, at the bottom of
    # ADR-0011's recovery ladder where `sqlite3` is the only tool left.
    #
    # ## Renaming and deleting a shader
    #
    # Neither is changed by this decision, and both were waiting on it.
    #
    # **Deleting** already works and keeps working: `Shaders#delete`
    # leaves every `notes.icon` naming the deleted shader exactly as it
    # was, `.shader_name` still parses it, `Shaders#find` returns nil, and
    # the row draws its text marker. Not one note is rewritten, so not one
    # note's hash moves -- and restoring the shader under its old name
    # brings every icon back. That is the whole reason there is no foreign
    # key.
    #
    # **Renaming** is still not offered (`Burl::Shaders` has no `#rename`,
    # deliberately), and this decision is what a future one would be built
    # on: a rename must rewrite every `shader:<old>` to `shader:<new>`,
    # which is an `UPDATE notes` across an unbounded set, which dirties
    # every one of those notes and syncs as an edit on each. That is a
    # real and defensible operation and it is emphatically not a
    # side effect a text field should have, so it needs its own surface
    # and its own confirmation. That is ticket #131, which this decision
    # unblocks rather than does; until it exists a rename is spelled "add
    # under the new name, repoint, delete the old" -- which is at least
    # honest about how many notes it touches.
    module Icon
      # The `scheme:value` separator. One character, and the first one --
      # a shader name may contain colons of its own, so parsing splits at
      # the first rather than the last.
      SEPARATOR = ':'

      SHADER_SCHEME = "shader"
      MARKER_SCHEME = "marker"

      # A built-in marker: what the picker lists and what a `marker:<id>`
      # resolves to.
      #
      # `glyph` is **ASCII**, and that is a hard constraint rather than a
      # style choice -- `Fonts.load` rasterises raylib's default 95-glyph
      # set and nothing else, so a U+25C6 diamond or a U+2022 bullet draws
      # as the atlas's fallback tofu box. `app_context_menu.cr` documents
      # the same limit for its `[x]`/`[ ]` markers, and it was checked by
      # rendering rather than reasoned about (HANDOFF.md).
      record Builtin,
        id : String,
        label : String,
        glyph : String

      # The built-ins, in the order the picker offers them.
      #
      # Deliberately a small, closed set of *punctuation* rather than an
      # open field the user types a character into. Two reasons: the ASCII
      # limit above means a free-text field would let somebody choose a
      # glyph that draws as a box with no way to find out but to look, and
      # a closed set is what makes `marker:` values portable -- a `.burl`
      # carrying `marker:star` means the same thing in every build, where
      # `marker:*` would mean whatever that build's font had at that
      # codepoint.
      #
      # The ids are words, not the glyphs themselves, for the same reason:
      # the id is the stored, hashed, synced half and must survive burl
      # deciding a star looks better as `+` than as `*`.
      BUILTINS = [
        Builtin.new(id: "dot", label: "Dot", glyph: "."),
        Builtin.new(id: "star", label: "Star", glyph: "*"),
        Builtin.new(id: "plus", label: "Plus", glyph: "+"),
        Builtin.new(id: "dash", label: "Dash", glyph: "-"),
        Builtin.new(id: "bang", label: "Bang", glyph: "!"),
        Builtin.new(id: "query", label: "Question", glyph: "?"),
        Builtin.new(id: "hash", label: "Hash", glyph: "#"),
        Builtin.new(id: "at", label: "At", glyph: "@"),
      ]

      # Is this the default -- no icon at all?
      #
      # NULL and `""` both answer yes, because both are reachable: NULL is
      # what every note has never having been given one, and `""` is what
      # a hand-run `UPDATE notes SET icon = ''` at the shell leaves. They
      # are *not* the same bytes to the content hash, which is why
      # `Notes#set_icon` clears to NULL rather than to `""` -- but they
      # must draw the same, because a user cannot see the difference and
      # would have no way to act on it.
      def self.default?(value : String?) : Bool
        value.nil? || value.empty?
      end

      # The stored spelling of a shader reference. The one place it is
      # constructed, so the picker's write and `.shader_name`'s read
      # cannot drift into two different formats -- the same
      # one-function rule `App.format_action` follows for its own
      # generated names.
      def self.shader_ref(name : String) : String
        "#{SHADER_SCHEME}#{SEPARATOR}#{name}"
      end

      # The stored spelling of a built-in.
      def self.marker_ref(id : String) : String
        "#{MARKER_SCHEME}#{SEPARATOR}#{id}"
      end

      # The shader this value names, or nil if it names something else.
      #
      # Nil for the default, for a `marker:`, for an unknown scheme and
      # for a scheme with nothing after it -- four different reasons that
      # all mean "do not go looking in the `shaders` table", which is the
      # only question the caller has. **Nil here does not mean the shader
      # is missing**; that is `Shaders#find` returning nil, a separate and
      # equally ordinary answer, and the picker distinguishes them because
      # one is "this note wears a built-in" and the other is "this note
      # wears an icon this file has lost".
      def self.shader_name(value : String?) : String?
        payload_of(value, SHADER_SCHEME)
      end

      # The built-in this value names, or nil. Resolved to the `Builtin`
      # rather than to its id, because every caller that wants the id
      # already has the string it parsed out of.
      def self.builtin(value : String?) : Builtin?
        return nil unless id = payload_of(value, MARKER_SCHEME)
        BUILTINS.find { |b| b.id == id }
      end

      # What the tree's slot should paint for this value *if it paints
      # text at all*, or nil to leave the row's chevron alone.
      #
      # Deliberately the only place that answers that question, and
      # deliberately **not called by anything yet**: painting the slot is
      # ticket #122's, for shaders and built-ins alike, and it is one
      # ticket rather than two because both have to answer the same
      # question first -- what happens to the expansion chevron, which is
      # *information* (this row has children, and they are hidden) where
      # an icon is decoration. ADR-0023 §3 answers it for shaders with the
      # `open` uniform; a built-in has no uniform, so the answer for a
      # built-in is a genuinely open design question and answering it here
      # would be answering it in the wrong ticket, twice, in two ways.
      #
      # It exists now because the *picker* needs it: a list of built-ins
      # that did not show what each one looks like would be asking the
      # user to choose from eight words.
      def self.glyph(value : String?) : String?
        builtin(value).try(&.glyph)
      end

      # `"marker"`/`"shader"`/whatever was written, or nil for the
      # default and for a value with no separator in it at all.
      #
      # A value with no separator is deliberately *not* read as a bare
      # shader name. That would reintroduce reason 2 above through the
      # back door, and it would make an older burl's guess at a newer
      # burl's data worse than useless -- the fallback for anything
      # unrecognised is the text marker, which is a picture the user can
      # act on, not a lookup that might accidentally hit.
      def self.scheme(value : String?) : String?
        return nil if default?(value)
        v = value.not_nil!
        i = v.index(SEPARATOR)
        return nil unless i
        v[0, i]
      end

      private def self.payload_of(value : String?, scheme : String) : String?
        return nil if default?(value)
        v = value.not_nil!
        prefix = "#{scheme}#{SEPARATOR}"
        return nil unless v.starts_with?(prefix)
        payload = v[prefix.size..]
        # A scheme with an empty payload (`"shader:"`) names nothing and
        # is answered as nothing, rather than as a shader whose name is
        # the empty string -- `shaders.name` is a TEXT primary key and
        # `""` is a legal value for one, so this is the difference
        # between "no shader" and a lookup that could actually succeed.
        payload.empty? ? nil : payload
      end
    end
  end
end
