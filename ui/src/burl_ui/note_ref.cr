require "burl-backend/burl/identity_link"
require "burl-backend/burl"
require "./link_picker"

module Burl
  module UI
    # What "Copy reference" puts on the clipboard: a description of one
    # note, addressed to a person and to a model at the same time
    # (ticket #154).
    #
    # Its own raylib-free module for the reason `footer.cr` is one --
    # `checks.burl-ui-spec` runs `crystal spec` with no raylib-cr, no GPU
    # and no display, so the exact bytes this produces are asserted by an
    # ordinary spec rather than only by a photograph. That split matters
    # more here than usual: the render harness gives every scenario a
    # fresh `mktemp -d` for its `.burl`, so the `database:` line is the
    # one field in this payload no golden and no `.rules` file can ever
    # state. `note_ref_spec.cr` is where the whole payload, path
    # included, is checked.
    #
    # ## The format, and why it is this one
    #
    # The payload is meant to be pasted into a chat with an assistant
    # holding burl MCP tools, so it has two readers with different
    # needs, and the shape below is what serves both without becoming
    # JSON (which a human would not want in their message) or becoming
    # prose (which a model would have to guess at):
    #
    #     burl note id 6 "Second root note"
    #     database: /home/paul/Documents/untitled.burl
    #     stable_id: 0de00000000000000000000000000006
    #
    # **A headline, then labelled fields.** Line one is a sentence a
    # person can read at a glance and recognise as the note they just
    # right-clicked; the lines under it are `label: value`, which is the
    # least ambiguous thing a model can be handed short of a schema.
    # The first line carries no colon because it is not a field -- it
    # says what this block *is*.
    #
    # **The word `burl` leads.** Pasted into a chat it lands in a
    # message full of other text, and the first token is what tells the
    # assistant that the `burl_*` tools are the ones this is about.
    #
    # **`id` is spelled out, not implied by position.** `arg_i64(args,
    # "id")` in `backend/src/burl/mcp/tools.cr` is the parameter every
    # `burl_*` tool actually takes, so the payload names it exactly as
    # the tool does. `burl note 6` would have read more like English and
    # left the model to infer that 6 is the id rather than, say, a
    # position in the tree.
    #
    # **Three fields, in descending order of what they let a reader
    # do.** `id` is what every tool takes today. `database` is which
    # `.burl` those tools have to be bound to for the id to mean
    # anything -- the MCP server picks its database from the client's
    # config and there is deliberately no tool that opens another
    # (ADR-0015), so a payload naming only an id is ambiguous the moment
    # two `.burl` files are in play, which is the normal case. And
    # `stable_id` is last because nothing resolves it yet: it is the
    # UUIDv7 that will still mean this note after a reintegration, when
    # the rowid may not, and it is here so that a payload pasted today
    # is still readable then.
    #
    # **The full path, not the basename.** `Footer.file_details`
    # deliberately shows only `research.burl`, because the window has one
    # database open and the directory is the widest, least interesting
    # part of it. Here it is the opposite: the directory is precisely
    # what distinguishes two databases with plausible names, and this
    # text is going somewhere the window's own context does not follow
    # it.
    #
    # **No trailing newline.** The whole block is what gets pasted, and
    # a trailing newline would add a blank line to the user's message
    # for no gain. It also keeps the headline the first line for
    # `App#clipboard_single_line`, which is what a paste into a
    # one-line field takes -- the property the render scenario asserts
    # against.
    module NoteRef
      # Quoted like `Footer.drag_status`'s and `Footer.linked_notes`'
      # titles, and for the same reason: a title with a space in it is
      # otherwise indistinguishable from the words around it. Not
      # escaped beyond that -- a title containing a double quote reads
      # slightly oddly and is still unambiguous, because everything
      # after the id on that line *is* the title.
      def self.clipboard_text(db_path : String, id : Int64,
                              stable_id : String, title : String) : String
        <<-REF
        burl note id #{id} "#{title}"
        database: #{db_path}
        stable_id: #{stable_id}
        REF
      end

      # The same note as a `burl://` URL (#458, #481).
      #
      # The other half of `.clipboard_text` rather than a replacement
      # for it: that block is for a reader -- a person or an agent --
      # who wants to *know* which note this is, and carries the database
      # path and the integer id because those are what a human
      # cross-checks against. This is for something that wants to
      # *follow* it.
      #
      # **`stable_id`, never the integer `id`.** The integer is
      # per-file: it means nothing in another database and nothing after
      # a drain renumbers around it, so a link built on it breaks
      # exactly when a link becomes useful, which is when it leaves the
      # machine that made it. The 32-hex `stable_id` is the identity
      # that already travels in the merkle tree and in
      # `[[Title::stable_id]]` links, and it is what makes a reference
      # "semi perm" in Paul's words rather than semi-permanent-looking.
      #
      # No file component, deliberately, and this is the part to
      # revisit rather than to copy: the address names a note inside
      # *some* database, which is enough for a link followed inside the
      # burl that is already open on it and is not enough for one that
      # has to decide which `.burl` to open first. #482 is where that
      # decision lives; until it is made, adding a path here would be
      # inventing the answer in the one place that is hardest to change
      # later, because it is the part that gets pasted into other
      # people's notes.
      #
      # The line half of #458 extends this rather than replacing it --
      # a block `stable_id` or a line number appended -- so the
      # note-level form has to stay a valid link on its own.
      def self.link(stable_id : String) : String
        Burl::NoteLink.for(stable_id)
      end

      # `Copy reference > as embed` (plan 188 slice 4): one LINE of a
      # note as the embed form slice 1 draws as a card,
      # `![[<title>::<line id>|<label>]]`.
      #
      # `rendered` is the line as the reading view draws it -- Paul's
      # ruling of 2026-10-06 is that the label comes from the rendered
      # text, so `**bold**` arrives here as `bold`. The label is only
      # what edit mode shows and what a dangling card shows (frame T4);
      # a live card draws the source line itself.
      #
      # The title goes through `LinkPicker.link_text`, the one sanitiser
      # for a bound link's text half, for the reason it gives there: the
      # id is authoritative, so dropping `[`, `]` and `|` from the
      # presentation half costs nothing and keeps the link one link.
      #
      # The title is first stripped of `EMBED_LABEL_DROPPED` as the label
      # is, and for the same reason: it sits inside the same text node, so
      # a title holding a backtick or `*` would break the card too. The id
      # is authoritative; a title emptied by the drop falls to the
      # picker's `note`.
      def self.embed(title : String, line_id : String, rendered : String) : String
        label = embed_label(rendered)
        tail = label.empty? ? "" : "|#{label}"
        "!#{WikiLinks::OPEN}#{LinkPicker.link_text(title.gsub(EMBED_LABEL_DROPPED, "").split.join(' '))}" \
        "#{WikiLinks::ID_SEPARATOR}#{line_id}#{tail}#{WikiLinks::CLOSE}"
      end

      # How long a label may be: about 40 characters, cut at a word
      # break (Paul, 2026-10-06, frame S4-6 option B).
      EMBED_LABEL_CHARS = 40

      # `rendered`'s first words, as many as fit in `EMBED_LABEL_CHARS`.
      #
      # **Every character that can make cmark see anything but text inside
      # the embed is dropped** (`EMBED_LABEL_DROPPED`). A card is drawn only
      # when the whole `![[...]]` is ONE text node alone in its paragraph
      # (`App#embed_alone`), and the label is RENDERED text, so a source
      # escape is already undone by the time it gets here: `` a \`b\` c ``
      # arrives as `` a `b` c ``, and pasted, cmark made a code span of it
      # and the reference drew as raw text (burl-ff's F1 on 37215b23).
      # Measured through `Markdown.parse`, each of these broke the node:
      #
      #   `[` `]`       a `]]` ends the link early, a `[[` opens another
      #                 ("last opener wins"); the reading view draws a link
      #                 as `[[Getting started]]`
      #   `` ` ``       a code span
      #   `*` `_`       emphasis and strong
      #   `~`           strikethrough
      #   `<` `>`       inline HTML and `<https://...>` autolinks
      #   `@`           GFM's email autolink
      #   `&`           an entity (`&amp;`) is decoded, so the node no
      #                 longer spells the source
      #   `\`           a backslash escape is consumed the same way, and a
      #                 trailing one escapes the closing `]`
      #
      # Coordinator's ruling, 2026-10-06 (option a): the label is
      # presentation, so losing punctuation is acceptable and a reference
      # that does not parse is not. The accepted cost, pinned in
      # note_ref_spec: `snake_case` reads `snakecase`, `2 * 3` reads `2 3`.
      # A `|` may stay: the label is everything after the FIRST one.
      #
      # Whitespace is collapsed to single spaces AFTER the drop, so a
      # dropped `*` between two spaces leaves one; the label is one line of
      # source. A label that had to be cut loses a trailing `,` `;` or `:`,
      # so it never ends on punctuation that promised more. A first word
      # longer than the limit is cut inside the word -- there is no break
      # to cut at, and an empty label reads like the bare `![[Title]]`,
      # which Paul ruled is not an embed.
      EMBED_LABEL_DROPPED = /[\[\]`*_~<>@&\\]/

      def self.embed_label(rendered : String) : String
        text = rendered.gsub(EMBED_LABEL_DROPPED, "").split.join(' ')
        return text if text.size <= EMBED_LABEL_CHARS
        cut = ""
        text.split(' ').each do |word|
          longer = cut.empty? ? word : "#{cut} #{word}"
          break if longer.size > EMBED_LABEL_CHARS
          cut = longer
        end
        cut = text[0, EMBED_LABEL_CHARS] if cut.empty?
        cut.rstrip(",;:")
      end

      # ## The address, in full (#458)
      #
      #     burl://note/<note>[#<line>]
      #
      #     <note> := 32 hex characters  -- a note's stable_id
      #            |  decimal digits     -- a note's per-file integer id
      #     <line> := L<decimal>         -- a 1-based line number
      #            |  32 hex characters  -- a block's stable_id
      #
      # **Both ends take either spelling, which is what Paul asked for**
      # -- "a note and a line number or line hash and a note hash either
      # one" -- and the two spellings are not equals. The hash forms are
      # what make a link "semi perm" in his words: a note's `stable_id`
      # survives the file being drained into, copied, renumbered and
      # sent to somebody else, and a block's survives lines being
      # inserted above it, which a line number does not. The numeric
      # forms are for typing by hand and for a link that only has to
      # outlive the afternoon.
      #
      # A line number going stale is not a bug to fix here: it is the
      # property that distinguishes the two spellings, and the MCP's own
      # task tools warn about exactly it ("a task's {note_id, line}
      # address goes stale the moment a line is inserted above it,
      # silently"). What burl owes is that the durable spelling exists
      # and is the one `Copy reference > as link` writes.
      #
      # **The block half's durability has a boundary, and the useful way
      # to state it is not "burl versus everything else".** It is:
      #
      # > A line address survives any write that **carries block
      # > identities**, and is stranded by a write that replaces the
      # > body as **one opaque string**.
      #
      # Identity-carrying writes: burl's own body editor, which has held
      # each line's block id since #46 and hands them back through
      # `Notes#set_body_lines`; and an MCP `burl_note_set_body` that
      # passes `lines`, whose ids are checked against the note's real
      # blocks before the write (`check_known_block_ids!`). Opaque
      # writes: `Notes#set_body`, and `#merge_body` too -- both match a
      # line to a block **by index**, `base[i]?.try(&.stable_id)` in the
      # merge case and "by index equality... the price of not guessing"
      # in `#set_body`'s own words -- so inserting a line shifts every
      # identity below it onto different text.
      #
      # That distinction is worth stating precisely because it is
      # **actionable by the consumer this feature exists for**. An
      # assistant handing somebody a `burl://...#<block hash>` is the
      # same actor choosing between `body` and `lines` on its next
      # write; passing `lines` keeps its own links valid. The MCP's
      # server instructions already push `lines` for merge safety, and
      # this is a second, independent reason.
      #
      # `note_ref_spec.cr` asserts both halves. The first version of it
      # asserted the durable one *through the opaque path* and failed
      # with `got: nil` -- the claim in this comment had been reasoned
      # out and was wrong, and only the spec said so. A note's
      # `stable_id` has no caveat of any kind; only the line's does.
      #
      # ## The one ambiguity, and how it is resolved
      #
      # **32 decimal digits are also 32 hex characters.** A note id of
      # `11111111111111111111111111111111` is both a legal integer and a
      # legal `stable_id`, so the grammar above is ambiguous for exactly
      # that shape. Hex wins: the 32-character reading is tried first,
      # everywhere, for both ends.
      #
      # That is the right way round because the two populations are not
      # comparable. Every `stable_id` in every burl file is 32 hex
      # characters by construction (`Notes.new_stable_id`), so the hex
      # reading is *always* meaningful; a note id that large cannot
      # exist -- SQLite's `INTEGER PRIMARY KEY` tops out at 2**63-1,
      # nineteen digits -- so the integer reading of a 32-digit string
      # is never meaningful. The ambiguity is formal and has no
      # instances, and resolving it the other way would break every
      # all-digit `stable_id` to protect an id that cannot be issued.
      #
      # ## What is deliberately not here
      #
      # No database path and no host component. See `.link` above, and
      # #482 for the question that would add one: an address followed
      # inside the burl that is already open needs no file, and a cold
      # start needs a decision nobody has made. Parsing rejects anything
      # between `burl://` and `note/` rather than ignoring it, so a link
      # written against a future spelling fails visibly instead of
      # silently resolving to the wrong note.
      record Target,
        note_stable_id : String?,
        note_id : Int64?,
        line_stable_id : String?,
        line_number : Int32?,
        # The first 8 of the notebook's id, from the longer form; a hint
        # for when no notebook holds the note.
        notebook_hint : String? = nil do
        # Whether this address says anything about a line at all.
        # `burl://note/<id>` is a whole, valid link -- the note-level
        # form has to stay legal on its own, because it is what #481's
        # `as link` writes and what a person types from memory.
        def line? : Bool
          !line_stable_id.nil? || !line_number.nil?
        end
      end

      HEX32 = /\A[0-9a-f]{32}\z/
      # A note's 32, then its notebook's first 8.
      HEX40       = /\A[0-9a-f]{40}\z/
      DIGITS      = /\A[0-9]+\z/
      LINE_NUMBER = /\AL([0-9]+)\z/

      PREFIX = "burl://note/"

      # `nil` for anything that is not one of ours, which is the whole
      # contract: a caller hands this any string it found and asks "is
      # this a burl address, and if so which". It never raises and never
      # guesses -- a half-recognised link that resolved to *some* note
      # would be worse than one that did nothing, because the failure
      # would look like a successful jump to the wrong place.
      def self.parse(url : String) : Target?
        return nil unless url.starts_with?(PREFIX)
        rest = url[PREFIX.size..]
        return nil if rest.empty?

        note_part, _, line_part = rest.partition('#')
        return nil if note_part.empty?
        # No further path segments. `burl://note/<id>/line/<x>` is a
        # plausible spelling somebody will try, and it is not this one;
        # accepting it by ignoring the tail would resolve to the note
        # and silently drop the line, which is the failure mode this
        # whole module is trying to avoid.
        return nil if note_part.includes?('/')

        notebook_hint = nil.as(String?)
        if note_part.matches?(HEX40)
          notebook_hint = note_part[32..]
          note_part = note_part[0, 32]
        end
        note_stable_id = note_part.matches?(HEX32) ? note_part : nil
        note_id = if note_stable_id.nil? && note_part.matches?(DIGITS)
                    note_part.to_i64?
                  end
        return nil if note_stable_id.nil? && note_id.nil?

        line_stable_id = nil.as(String?)
        line_number = nil.as(Int32?)
        unless line_part.empty?
          if line_part.matches?(HEX32)
            line_stable_id = line_part
          elsif m = LINE_NUMBER.match(line_part)
            # A line number is 1-based on the way in, because that is
            # what a person counting lines in an editor means, and
            # `L0` is therefore not a line. Rejected rather than
            # clamped: a link that says something impossible should
            # fail, not quietly mean line 1.
            n = m[1].to_i?
            return nil if n.nil? || n < 1
            line_number = n
          else
            # A fragment we do not understand is a failure, not a
            # note-level link with something odd after it. Dropping it
            # would turn "take me to line 40" into "take me to the top
            # of the note" with nothing on screen saying so.
            return nil
          end
        end

        Target.new(note_stable_id: note_stable_id, note_id: note_id,
          line_stable_id: line_stable_id, line_number: line_number,
          notebook_hint: notebook_hint)
      end

      # Which line of a note this address names, 0-based, given that
      # note's block identities **in ordinal order**.
      #
      # Pure, and here rather than in `App`, for one reason that is
      # worth stating because it changed the design: a block
      # `stable_id` is *generated*, so no render scenario can ever
      # contain one. The demo fixture's note identities are literal
      # precisely so goldens can name them, and there is no equivalent
      # for blocks -- which would have left the hash spelling of #458's
      # line address with no execution coverage at all, only a parser
      # spec proving the string is read. Taking the resolution out of
      # `App`, which needs a window and cannot be unit-tested, is what
      # makes that half assertable against real generated identities.
      #
      # **A block is a line.** `Blocks.split` is `body.split('\n')` --
      # its own comment calls it "a body split into the lines that
      # become blocks" -- so a block's position in `Blocks#of` is its
      # line index, and the caller need only hand over the ids in that
      # order. That equivalence is what makes "a line number or line
      # hash" two spellings of one thing rather than two features.
      #
      # `nil` when the address names no line, and also when it names a
      # block this note does not have: a stale hash resolves to nothing
      # rather than to a plausible position, for `.parse`'s reason.
      def self.line_index(target : Target, block_stable_ids : Enumerable(String)) : Int32?
        if stable_id = target.line_stable_id
          block_stable_ids.each_with_index do |id, i|
            return i if id == stable_id
          end
          nil
        elsif number = target.line_number
          # 1-based on the way in (`L1` is the first line), 0-based from
          # here on, which is what `TextEditor::Pos` counts in.
          number - 1
        end
      end

      # The note `target` names in `db`, or nil when this database does not
      # hold it. `App#follow_burl_link!` resolves through this, and so does
      # the handoff vet below, so "is it here" and "go to it" cannot
      # disagree.
      #
      # An integer id is checked rather than trusted: it is a number
      # somebody may have typed.
      def self.note_id_in(target : Target, db : DB::Database) : Int64?
        if stable_id = target.note_stable_id
          Burl::Notes.new(db).resolve_stable_id(stable_id)
        elsif id = target.note_id
          db.query_one?("SELECT id FROM notes WHERE id = :id", id, as: Int64)
        end
      end

      HOME_SUFFIX   = " home"
      UNHELD_SUFFIX = " unheld"

      # Whether `url` names the notebook in `db`, by its own id or one it
      # syncs with.
      def self.home_of?(url : String, db : DB::Database, synced : Array(String)) : Bool
        return false unless hint = parse(url).try(&.notebook_hint)
        ids = synced
        if own = Burl::Identity::Link.notebook_of(db)
          ids = [own] + synced
        end
        ids.any?(&.starts_with?(hint))
      end

      # The handoff vet (#520): should a running burl with `db` open take
      # this request line? Every verb but `note` is taken, as before the
      # vet existed. A `note` link is taken only when it parses and, for
      # the `stable_id` form, when this notebook holds the note -- so the
      # sender's newest-first walk lands on the holder, not on whichever
      # burl opened last. The integer form names no notebook, so any burl
      # takes it and the most recent is asked first.
      #
      #
      # `note <url> home` is the second pass, for a note nothing holds: the
      # window with the notebook the link names takes it, and says the note
      # is not there yet. `synced` is the ids this notebook syncs with.
      #
      # `note <url> unheld` is for a note nothing holds and no notebook here
      # answers for: only the empty window such a link opened takes it.
      #
      # Raylib-free so it has a spec; `ui.cr` hands it to the listener.
      def self.handoff_accepts?(line : String, db : DB::Database,
                                synced : Array(String) = [] of String, unheld : Bool = false) : Bool
        verb, _, url = line.partition(' ')
        return true unless verb == "note"
        return unheld if url.ends_with?(UNHELD_SUFFIX)
        return home_of?(url.rchop(HOME_SUFFIX), db, synced) if url.ends_with?(HOME_SUFFIX)
        return false unless target = parse(url)
        return true unless target.note_stable_id
        !note_id_in(target, db).nil?
      end
    end
  end
end
