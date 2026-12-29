require "./read_log"
require "./not_saved"
require "./saver"

module Burl
  module Mount
    # One file open for writing: the bytes it holds until they are a save,
    # and who opened and wrote it. Nothing reaches the notebook before
    # `#commit`.
    class Draft
      # What a server that takes saves calls. `who` names the process behind
      # a request, `read` is told what an open could read, `refused` gets the
      # bytes of a save nothing took (with no reason when the mount ended or
      # failed), and `said` one line for the person, naming a note by id. `shut`
      # says whether a note takes no save at all.
      record Hooks,
        who : Proc(UInt32, ReadLog::Caller),
        save : Proc(Saver::Save, Saver::Result),
        read : Proc(ReadLog::Caller, String, String, Bytes, Nil),
        refused : Proc(String, Bytes, Saver::Reason?, Nil),
        said : Proc(String, Nil),
        shut : Proc(String, Bool),
        kept : Proc(Array(NotSaved::Text)) = -> { [] of NotSaved::Text }

      getter note : String
      getter size : Int32 = 0
      getter? append : Bool
      getter? spoiled : Bool = false
      getter writers = [] of Given::Owner?
      getter opener : Given::Owner?
      getter program : String

      EMPTIED = "an empty file changes nothing; the note keeps its text"

      # Emptied by its open and given nothing since.
      @only_emptied : Bool

      @data = Bytes.empty
      @dirty = false
      @written = false

      # `content` and `version` are the file as it was opened. An open that
      # empties it gives no version.
      def initialize(@note : String, content : Bytes, version : String, truncated : Bool,
                     @append : Bool, @opener : Given::Owner?, @program : String)
        @only_emptied = truncated
        @at_open = truncated ? nil.as(String?) : version.as(String?)
        put(0, content) unless truncated
      end

      # Takes what `from` holds, as if it had been written here: the save a
      # rename over a note makes.
      def adopt(from : Draft) : Nil
        @data = from.content.dup
        @size = from.size
        @writers = from.writers.dup
        @spoiled = from.spoiled?
        @dirty = @written = true
        @only_emptied = false
      end

      def self.owner(caller : ReadLog::Caller) : Given::Owner?
        return nil if caller.pid == 0 || caller.start == 0
        Given::Owner.new(caller.pid, caller.start)
      end

      def content : Bytes
        @data[0, @size]
      end

      # A write by `caller` at `offset`, or at the end for a file opened to
      # append. An errno when the file would pass the limit, and from then on
      # it is never saved.
      def write(offset : UInt64, bytes : Bytes, caller : ReadLog::Caller) : Errno?
        offset = @size.to_u64 if @append
        return spoil if @spoiled || offset > Saver::LIMIT - bytes.size
        put(offset.to_i, bytes)
        by = Draft.owner(caller)
        @writers << by unless @writers.includes?(by)
        @program = caller.program unless caller.program.empty?
        @dirty = @written = true
        @only_emptied = false
        nil
      end

      def resize(size : UInt64) : Errno?
        return spoil if @spoiled || size > Saver::LIMIT
        @at_open = nil if size == 0
        extend_to(size.to_i)
        @size = size.to_i
        @dirty = true
        @only_emptied = false
        nil
      end

      # The last close: what is left is saved. A file only emptied is no save,
      # which is said, since the note still has its text.
      def close(hooks : Hooks) : Nil
        commit(hooks)
        hooks.said.call("note #{@note}: #{EMPTIED}") if @only_emptied
      end

      # Whether a close by `by` ends a save. A shell closes its copy of the
      # file before the program it starts has written.
      def due_at_flush?(by : Given::Owner?) : Bool
        @dirty && @written && !by.nil? && by == @opener
      end

      def unsaved? : Bool
        @dirty
      end

      # Saves what the file holds, if it changed since the last save. A save
      # that is refused hands over its bytes, answers an errno and is not
      # tried again until something more is written.
      def commit(hooks : Hooks) : Errno?
        return nil unless @dirty
        bytes = content.dup
        if @spoiled
          handed_over
          hooks.refused.call(@note, bytes, Saver::Reason::TooLarge)
          return Errno::EFBIG
        end
        result = begin
          hooks.save.call(Saver::Save.new(@note, bytes, @at_open, @opener, @writers.dup, @program))
        rescue ex : Saver::Refusal
          handed_over
          hooks.refused.call(@note, bytes, ex.reason)
          return errno(ex.reason)
        rescue ex
          handed_over
          hooks.refused.call(@note, bytes, nil)
          raise ex
        end
        handed_over
        # The next save starts from what the writer is now recorded to hold.
        @writers.clear
        @at_open = nil
        say(hooks, result)
        nil
      end

      # What is held has been handed over. Not before: a mount that ends during
      # a save still keeps its text.
      private def handed_over : Nil
        @dirty = @written = false
      end

      private def say(hooks : Hooks, result : Saver::Result) : Nil
        if result.outcome.kept?
          hooks.said.call("note #{@note}: the save is kept until a newer burl opens the notebook")
        end
        hooks.said.call("note #{@note}: #{EMPTIED}") if result.emptied
        if result.ticks_dropped > 0
          hooks.said.call("note #{@note}: ticks in the file were not kept")
        end
        if result.options_added > 0
          hooks.said.call("note #{@note}: an option was added to an answered question")
        end
      end

      private def errno(reason : Saver::Reason) : Errno
        case reason
        in .not_text?       then Errno::EINVAL
        in .too_large?      then Errno::EFBIG
        in .note_gone?      then Errno::ENOENT
        in .moved_out?      then Errno::ENOENT
        in .read_only_note? then Errno::EROFS
        in .busy?           then Errno::EBUSY
        in .not_writable?   then Errno::EIO
        end
      end

      # A write that did not fit: what is held is cut short and is never saved.
      def spoil : Errno
        @spoiled = true
        Errno::EFBIG
      end

      private def put(offset : Int32, bytes : Bytes) : Nil
        stop = offset + bytes.size
        if stop > @size
          extend_to(stop)
          @size = stop
        end
        bytes.copy_to(@data[offset, bytes.size])
      end

      # Room for `stop` bytes, with what lies past the end zeroed.
      private def extend_to(stop : Int32) : Nil
        return if stop <= @size
        if stop > @data.size
          grown = Bytes.new({stop, @data.size * 2, 4096}.max)
          content.copy_to(grown)
          @data = grown
        else
          @data[@size, stop - @size].fill(0_u8)
        end
      end
    end
  end
end
