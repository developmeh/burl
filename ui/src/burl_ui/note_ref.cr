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
        "burl://note/#{stable_id}"
      end
    end
  end
end
