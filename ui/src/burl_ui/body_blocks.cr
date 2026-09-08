require "burl-backend/burl"
require "raylib-widgets/text_editor"

module Burl
  module UI
    # The join between the two halves of ticket #46: `Burl::Blocks`, where
    # a note's content is rows with identities, and
    # `RaylibWidgets::TextEditor`, which carries an id per line through
    # every edit it performs.
    #
    # Two methods, and they are each other's inverse. `#editor_for` builds
    # a buffer out of a note's blocks with their ids seeded into it;
    # `#flush!` hands the buffer's lines and ids back and writes the ids it
    # gets in return. Everything the body pane does happens between them.
    #
    # ## Why this is a module and not three lines in `App`
    #
    # Because `App` requires raylib and therefore cannot be specced on this
    # host at all, and this is the part with an invariant worth proving:
    # that typing, splitting, joining and undoing leave block identity
    # where it belongs. `EditController` is here for the same reason and
    # `ui/spec/body_blocks_spec.cr` is what proves it.
    #
    # ## The staleness window, and why it does not exist here
    #
    # `TextEditor#line_ids=` raises on a size mismatch, and its comment
    # explains what it is protecting against: an owner that reads the ids,
    # goes away to save, and writes an array back after the user has
    # pressed Enter would attach every id below the split to the wrong
    # line -- silently, and permanently.
    #
    # The answer taken here is to make the window not exist rather than to
    # reconcile across it. `#flush!` reads the lines, writes them, and
    # assigns the ids back in **one synchronous pass**: no frame is drawn,
    # no input is sampled and no other method of `App` runs between the
    # read and the write, because raylib's input is polled once per frame
    # from `App#update` and every caller of this is inside that call. The
    # ids therefore describe the buffer they are being written into, by
    # construction.
    #
    # Assignment is `#set_line_id` per row rather than `#line_ids=` even
    # so. It costs nothing, it cannot misalign the rows it does not touch,
    # and it leaves the size check below as the thing that would notice if
    # the paragraph above ever stopped being true -- which is a real bug
    # and should be loud, not smoothed over.
    module BodyBlocks
      # A buffer over `note_id`'s blocks, every line carrying the id of the
      # block it came from.
      #
      # The text comes from the *blocks*, not from the caller's `body`.
      # They are equal by the materialisation's definition, and taking it
      # from the blocks is what makes the ids and the text provably
      # describe the same rows read in the same query -- a `Note` struct
      # from the tree's snapshot is a copy taken at some earlier moment,
      # and seeding ids beside text from a different moment is the exact
      # misalignment this whole file exists to avoid.
      #
      # `body` is the fallback for a note with no blocks at all. That is a
      # broken state -- `Blocks#desynchronised` reports it -- but it is a
      # state a hand-restored database can be in, and coming up empty over
      # a note that visibly has text would look like data loss and then
      # cause some. With `nil` ids throughout, the first flush stores every
      # line and the note repairs itself.
      def self.editor_for(notes : Notes, note_id : Int64?, body : String) : RaylibWidgets::TextEditor
        load(notes, note_id, body)[0]
      end

      # `#editor_for` plus the **base snapshot** the buffer was built
      # from -- the very rows the ids were seeded out of, kept whole so
      # the base-aware `#flush!` below can tell a line the user deleted
      # from a block the user never saw (ticket #270). The two travel
      # together on purpose: a base captured anywhere other than the
      # read that built the buffer would describe some other moment,
      # which is the misalignment this file's own header warns about.
      #
      # The fallback cases carry an *empty* base, and that is the right
      # emptiness: with no ids in the buffer there are no deletions to
      # prove, and an empty base marks every block in the table as
      # foreign -- untouchable -- until the first flush seeds both.
      def self.load(notes : Notes, note_id : Int64?, body : String) : {RaylibWidgets::TextEditor, Array(Blocks::Block)}
        none = [] of Blocks::Block
        return {RaylibWidgets::TextEditor.new(body), none} unless note_id
        blocks = notes.blocks.of(note_id)
        return {RaylibWidgets::TextEditor.new(body), none} if blocks.empty?
        {RaylibWidgets::TextEditor.new(
          Blocks.join(blocks.map(&.text)),
          blocks.map { |block| block.stable_id.as(String?) },
        ), blocks}
      end

      # Write the buffer back, per block, and take the ids home.
      #
      # What a one-line edit costs after this is one `UPDATE`. What
      # pressing Enter at the top of a thousand-line note costs is one
      # `INSERT` -- where the whole-buffer path rewrote and re-minted every
      # block below the caret, because index equality was the only thing it
      # had to match on. `backend/db/blocks_perf_bench.cr` measures both.
      def self.flush!(notes : Notes, note_id : Int64, editor : RaylibWidgets::TextEditor) : Nil
        lines = Array({String?, String}).new(editor.line_count)
        editor.line_count.times { |row| lines << {editor.line_id(row), editor.line(row)} }

        ids = notes.set_body_lines(note_id, lines)

        # One id per line, still, or something ran between the read and
        # the write and the ids about to be assigned describe a buffer
        # that no longer exists. Nothing can, and that is the point of
        # asking: this is the assertion that would catch the day it can.
        if ids.size != editor.line_count
          raise "flush wrote #{ids.size} blocks for a buffer that now has " \
                "#{editor.line_count} lines: the editor changed under a save"
        end
        ids.each_with_index { |id, row| editor.set_line_id(row, id) }
      end

      # The base-aware flush (#270): same read of the buffer, but the
      # write is a three-way merge against `base` -- the snapshot
      # `#load` handed over with this editor -- so a block another
      # writer created or edited while the buffer was open survives
      # instead of being flushed away as a line the buffer "deleted".
      # `Blocks#merge_buffer` carries the whole argument.
      #
      # The id write-back only happens when the merge did **not**
      # diverge: a diverged merge means the note now spells lines the
      # buffer does not hold, so the ids are not parallel to it and the
      # owner's obligation is the opposite one -- rebuild the buffer
      # (and its base) from the database, which `App#flush_body!` does
      # off the returned flag.
      #
      # The returned `BufferMerge` also carries `blocks`, the note's rows
      # as this merge left them, and on the undiverged path that is what
      # the caller advances its base to (#417). It is this file's own
      # header rule kept on the way *out* as well as on the way in: a
      # base captured anywhere other than the read that produced the
      # buffer describes some other moment, and a re-read taken once the
      # merge has committed is exactly such a moment -- one a second
      # writer can land in.
      def self.flush!(notes : Notes, note_id : Int64, editor : RaylibWidgets::TextEditor,
                      base : Array(Blocks::Block)) : Blocks::BufferMerge
        lines = Array({String?, String}).new(editor.line_count)
        editor.line_count.times { |row| lines << {editor.line_id(row), editor.line(row)} }

        # `Side::Mine`: this is the person at the screen, flushing what
        # they are typing, so a collision keeps *this* line and files
        # the other writer's for them to answer (#338). Spelled here
        # since #373, which gave `#merge_body_lines` a caller on the
        # other side of that mirror.
        merged = notes.merge_body_lines(note_id, lines, base, Blocks::Side::Mine)

        unless merged.diverged
          # The same assertion the whole-buffer flush above makes, for
          # the same reason: on the undiverged path the ids describe the
          # buffer line for line, or something ran mid-save that cannot.
          if merged.ids.size != editor.line_count
            raise "flush wrote #{merged.ids.size} blocks for a buffer that now has " \
                  "#{editor.line_count} lines: the editor changed under a save"
          end
          merged.ids.each_with_index { |id, row| editor.set_line_id(row, id) }
        end
        merged
      end
    end
  end
end
