# The attachment tools: adding, listing and removing a note's files.
#
# ADR-0011's three storage shapes and the `note_files_gc_delete`
# trigger are decisions that live in `Attachments` and in
# `schema.sql`, not here. A tool in this file that reached for
# `DELETE FROM files` would race the trigger or destroy a blob
# another note still references.
#
# ## Where this came from
#
# Carved out of `mcp/tools.cr` by #518, so `git log` on this file
# starts shallow and says nothing about the code in it. These were
# lines 1694-1879 of that file, in the commit the split was
# made from:
#
#     split=$(git log --diff-filter=A --format=%H \
#              -- backend/src/burl/mcp/tools/attachments.cr | tail -1)
#     git log -L 1694,1879:backend/src/burl/mcp/tools.cr "$split^"
#
# **The commit is derived rather than written down.** A sha in a
# comment is a fact about the world, and a rebase expires it
# silently with nothing red: this branch cited one, was rebased
# once before it landed, and the sha it quoted stopped being on
# any branch. Deriving it from the file's own creation commit
# cannot go stale that way.
#
# Per line, `git blame -C -C` on this file reaches those commits
# directly. Plain `blame` credits the split, and `git log --follow`
# is the wrong instrument here -- a split is not a rename, and it
# was already losing 7 of tools.cr's 60 commits before one was made.

module Burl
  module MCP
    class Tools
      # Included, rather than shipping add and delete alone, because
      # delete resolves its target by (note_id, filename) — and an
      # assistant cannot name a file it has no way to see. Nothing else
      # in the tool surface reveals that a note has attachments at all:
      # they are not in a body, not in `burl_note_read`, and not in
      # `burl_tree`. Without this, the delete tool would be reachable
      # only by guessing.
      private def attachment_list(args : JSON::Any) : String
        note_id = arg_i64(args, "note_id")
        fetch(note_id)
        attachments = @attachments.list(note_id)

        JSON.build do |json|
          json.object do
            json.field "note_id", note_id
            json.field "count", attachments.size
            json.field "attachments" do
              json.array { attachments.each { |a| write_attachment(json, a) } }
            end
          end
        end
      end

      # Attaching by path, through `Attachments#add_file` — deliberately
      # the settings-driven entry point rather than `#add`, so that a
      # file an assistant attaches lands in the same tier it would have
      # landed in had the owner dragged it into burl's own file browser
      # (`App#attach_file!` makes this identical call). Above the
      # threshold it stats the file and records the path without ever
      # reading it, which is the whole point of that tier.
      private def attachment_add(args : JSON::Any) : String
        note_id = arg_i64(args, "note_id")
        fetch(note_id)
        path = arg_s(args, "path")
        mime = arg_s?(args, "mime")
        threshold = arg_i32?(args, "link_threshold_mb") || DEFAULT_LINK_THRESHOLD_MB

        unless MIN_LINK_THRESHOLD_MB <= threshold <= MAX_LINK_THRESHOLD_MB
          raise ToolFailure.new("link_threshold_mb must be between #{MIN_LINK_THRESHOLD_MB} " \
                                "and #{MAX_LINK_THRESHOLD_MB}, got #{threshold}")
        end

        # Both checked here rather than left to raise out of `File.size`.
        # The model is the only party that can fix either, and
        # "No such file or directory" — Crystal's message, with no path
        # in it — is not something it can act on. The wording names
        # *whose* filesystem because that is the question a model working
        # from a conversation cannot answer for itself: MCP's stdio
        # transport means the client launched this process, so the path
        # resolves on the machine holding the `.burl`.
        #
        # Any folder will do (Paul, 2026-12-21); `PathRoots` is for the
        # other two tools that take a path. `path` is replaced by its
        # resolved form, and the answer names it, so a link is shown as
        # the file it leads to.
        path = PathRoots.resolve(path) ||
               raise ToolFailure.new("No file at #{path} on the machine running burl-mcp, " \
                                     "which is the machine holding this database")
        if File.directory?(path)
          raise ToolFailure.new("#{path} is a directory; attach its files one at a time")
        end

        filename = arg_s?(args, "filename") || File.basename(path)

        # Checked before the insert, even though the schema already
        # refuses a duplicate embedded attachment on its own primary key.
        # `Attachments#add` is right to leave that to SQLite and the UI
        # is right to let it — a person who trips the constraint is
        # looking at a panel listing what is already attached.
        #
        # A model is not, and two things follow. The message: "UNIQUE
        # constraint failed: sqlar.name" names a table nothing in this
        # tool surface mentions, when the actionable sentence is "that
        # note already has one of those". And the coverage: `shortcuts`
        # carries no such constraint at all, so an unchecked attach could
        # put two rows named `report.pdf` on one note — which is
        # `#attachment_delete`'s one unresolvable state, created by this
        # server's own hand.
        if existing = @attachments.list(note_id).find { |a| a.filename == filename }
          raise ToolFailure.new("Note #{note_id} already has an attachment named " \
                                "#{filename.inspect} (#{kind_name(existing)}); delete that one " \
                                "first, or pass a different filename")
        end

        attachment = begin
          @attachments.add_file(note_id, path,
            link_threshold_mb: threshold, mime: mime, filename: filename)
        rescue ex : Attachments::Refused
          # A filename that is not one (plan 430 backlog (f)): `filename`
          # is an argument a model writes freely. Or a path that names a
          # device or a pipe.
          raise ToolFailure.new(ex.message || "#{filename.inspect} is not a filename")
        rescue ex : File::Error
          raise ToolFailure.new("burl-mcp cannot read #{path}: #{ex.os_error.try(&.message) || ex.message}")
        end
        JSON.build { |json| write_attachment(json, attachment, source_path: path) }
      end

      # Detaching — the one tool here with no undo behind it, which is a
      # decision rather than an omission.
      #
      # ## Why the bytes do not come back, when a deleted note's do
      #
      # `burl_note_delete` returns its rows because a note is text: a
      # deep subtree is kilobytes, it survives a JSON round trip
      # unchanged, and `burl_note_restore` puts it back exactly. None of
      # those three hold for an attachment.
      #
      # Size first. An embedded attachment is up to 64 MiB in tier 1 and
      # unbounded in tier 2; base64 inflates it by 4/3; and the transport
      # rule here is one JSON object per *line*. So the undo payload for
      # one middling PDF is a single multi-megabyte line, and for a video
      # it is a line no client will buffer and no model can hold. A tool
      # result is read into the conversation whether anyone wants it or
      # not — there is no "return this but do not look at it".
      #
      # Returning bytes only when they are small was considered and
      # rejected, and it deserves the paragraph because it looks strictly
      # better than this. It makes undo a property the caller cannot
      # predict *before* calling: the same tool is reversible for a
      # 200 KB image and irreversible for the 80 MB one beside it, and
      # the model learns which afterwards. A rule it can plan around
      # ("this does not come back") is worth more than a capability it
      # cannot rely on — and the honest form of that compromise, reading
      # the attachment out first and then deleting, is the caller's call
      # to make rather than this tool's to fake.
      #
      # There is deliberately no `burl_attachment_read` for it to make
      # that call *with*, and the reason is not only size. `#attachment_add`
      # can pull any file its owner can read into the database; a tool
      # that read embedded bytes back out would compose the two into an
      # arbitrary-file-read for a client holding nothing but burl tools.
      # Attaching is the capability the owner asked for; attaching plus
      # extracting is a different one, and it should be granted on
      # purpose rather than arrive as a side effect of an undo feature.
      #
      # What is left is making the delete hard to get wrong: an exact
      # filename rather than an index, a refusal rather than a guess when
      # the name is ambiguous, and a description that says the word
      # irreversible where a model reads it before calling.
      private def attachment_delete(args : JSON::Any) : String
        note_id = arg_i64(args, "note_id")
        fetch(note_id)
        filename = arg_s(args, "filename")
        kind = arg_s?(args, "kind")
        check_kind(kind) if kind

        all = @attachments.list(note_id)
        matches = all.select { |a| a.filename == filename }
        matches = matches.select { |a| kind_name(a) == kind } if kind

        if matches.empty?
          # The available names go in the failure itself. The model
          # reached for this filename from somewhere — an earlier
          # listing, a body, a guess — and the recovery is always the
          # same list `burl_attachment_list` would return, so making it
          # spend a round trip asking for what is already in hand here
          # would be a worse error for no reason.
          raise ToolFailure.new(
            if all.empty?
              "Note #{note_id} has no attachments"
            else
              "Note #{note_id} has no attachment named #{filename.inspect}" +
              (kind ? " of kind #{kind}" : "") +
              "; it has: #{all.map(&.filename).join(", ")}"
            end)
        end

        if matches.size > 1
          # Reachable, and only from outside this server: `#attachment_add`
          # refuses a name the note already carries, but `shortcuts` has
          # no uniqueness constraint of its own, so a `.burl` where the
          # same path was linked twice from burl's UI can hold two rows
          # under one filename. Refusing beats deleting whichever
          # `LIST_SQL`'s `ORDER BY filename` happened to sort first —
          # what is being destroyed does not come back, so an arbitrary
          # choice among candidates is the one outcome that cannot be
          # corrected afterwards.
          raise ToolFailure.new("Note #{note_id} has #{matches.size} attachments named " \
                                "#{filename.inspect} (#{matches.map { |a| kind_name(a) }.join(", ")})" +
                                (kind ? "" : " — pass kind to say which"))
        end

        attachment = matches.first
        @attachments.remove(attachment)

        # The removed row, echoed back. Not an undo payload and not
        # pretending to be one (see above): it is what lets the caller
        # report *what* went, and for a `shortcut` it carries the
        # `external_path` that is still sitting on disk untouched.
        JSON.build do |json|
          json.object do
            json.field("removed") { write_attachment(json, attachment) }
            json.field "remaining", all.size - 1
          end
        end
      end
    end
  end
end
