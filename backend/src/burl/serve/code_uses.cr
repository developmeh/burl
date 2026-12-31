require "http/server"
require "mutex"
require "./log_line"
require "./nonces"

module Burl
  module Serve
    # What was done here with a code (Paul, REVIEW 3026 item 4): one line for
    # each address and each thing done, with how often and when last. The
    # Serve panel, the footer and the router's page draw it until a person
    # answers.
    #
    # A code carries no name and no key, so a line says an address and never
    # who. What a browser does with a sign-in made from a code counts, and so
    # does the one fetch of a link that sign-in made. A signed request does not.
    #
    # In memory only: the notebook file travels in every copy, and this is
    # about one computer. It ends with the program that serves.
    class CodeUses
      # What was done, the most telling first. The ones before `AskedToLink`
      # moved what is in the notebook, or can go on to, and are told: they are
      # drawn before the others, and never folded away for one (`#view`).
      # The names go over the router's control socket.
      enum Kind
        Fetched
        Sent
        SignedIn
        FetchedPart
        AskedToLink
        AskedToSignIn
        # Let in, and nothing more. Kept only while the address has no other
        # line, because every pull asks a question or two before it fetches.
        Connected

        def told? : Bool
          self < AskedToLink
        end

        # It took something out of the notebook, or put something in.
        def moved? : Bool
          fetched? || sent? || fetched_part?
        end

        # 0 for `moved?`, 1 for the rest that is `told?`, 2 for the rest.
        def rank : Int32
          moved? ? 0 : (told? ? 1 : 2)
        end
      end

      # A line as it is now. `id` is its own and is not used again.
      record Line, id : Int64, kind : Kind, address : String, count : Int32, at : Time

      # What a panel draws: the lines, oldest first, how many are left out,
      # and how many of those fetched or sent something.
      record View, lines : Array(Line), more : Int32, more_moved : Int32 do
        # What "It was me" answers: these lines, as often as they say here.
        def seen : Array({Int64, Int32})
          lines.map { |line| {line.id, line.count} }
        end
      end

      # What End access would end now: a code that shows, browsers' sign-ins
      # (one that waits for Allow too), links not fetched yet, and requests
      # still being answered.
      record Access, showing : Bool = false, browsers : Int32 = 0, links : Int32 = 0, sending : Int32 = 0,
        requests : Int32 = 0

      # The same as text, for the router's control socket: `12:3,15:1`.
      def self.seen_text(seen : Array({Int64, Int32})) : String
        seen.join(',') { |id, count| "#{id}:#{count}" }
      end

      # Nil for text that is not that.
      def self.seen_from(text : String) : Array({Int64, Int32})?
        return [] of {Int64, Int32} if text.empty?
        text.split(',').map do |each|
          id, _, count = each.partition(':')
          line = id.to_i64? || return
          times = count.to_i? || return
          {line, times}
        end
      end

      # The most lines drawn, and the most of them that are not `told?`.
      DRAWN       = 4
      SMALL_DRAWN = 3
      # The most lines kept. Past it a line makes room for one that ranks
      # before it, and what finds none is only counted.
      MAX_LINES = 200
      # The longest address drawn. An IPv6 one with its zone is shorter.
      MAX_ADDRESS = 64

      # Goes up with every use, so a window that draws them knows to.
      getter version : Int64 = 0_i64

      def initialize(@clock : Proc(Time) = -> { Time.utc }, @max_lines : Int32 = MAX_LINES)
        @lines = {} of {String, Kind} => Line
        @next_id = 0_i64
        # Lines that found no room, or gave it up, and how many were `moved?`.
        @unkept = 0
        @unkept_moved = 0
        # Requests let in and not over yet, from every host that had this.
        @answering = Set(CodeUse).new
        @mutex = Mutex.new
      end

      # `use` was let in, and `#over!` is called once it is answered or fails.
      def answering!(use : CodeUse) : Nil
        @mutex.synchronize { @answering << use }
      end

      def over!(use : CodeUse) : Nil
        @mutex.synchronize { @version += 1 if @answering.delete(use) } # rule:usesover
      end

      # How many requests are still being answered, or merged, and were not
      # ended.
      def sending : Int32
        @mutex.synchronize { @answering.to_a }.count { |use| !use.ended? }
      end

      # Ends them, a host's that was stopped since included.
      def end_answering! : Nil
        @mutex.synchronize { @answering.to_a }.each(&.end!)
      end

      # An address as it is drawn: on one line, with nothing in it but what
      # shows, and cut after that, since what does not show is spelled out.
      def self.clean(address : String) : String
        line = LogLine.of(address, MAX_ADDRESS)
        line.size > MAX_ADDRESS ? "#{line[0, MAX_ADDRESS - 3]}..." : line
      end

      # One more use of `kind` from `address`, as the connection gives it.
      def note!(kind : Kind, address : String) : Nil
        whose = CodeUses.clean(Nonces.bucket(address))
        shown = address.includes?(':') && whose.includes?(':') ? CodeUses.clean(address) : whose # rule:useaddress
        now = @clock.call
        @mutex.synchronize do
          @version += 1
          next if kind.connected? && @lines.any? { |key, _| key[0] == whose && !key[1].connected? }
          @lines.delete({whose, Kind::Connected}) unless kind.connected?
          if held = @lines[{whose, kind}]?
            count = held.count == Int32::MAX ? held.count : held.count + 1
            @lines[{whose, kind}] = held.copy_with(count: count, at: now)
          elsif room_for?(kind)
            @lines[{whose, kind}] = Line.new(@next_id += 1, kind, shown, 1, now)
          else
            unkept!(kind)
          end
        end
      end

      # What to draw now: the latest `DRAWN` lines that are `told?`, the ones
      # that are `moved?` first, and in the room they leave the latest of the rest, at most `SMALL_DRAWN`, a
      # request to link or sign in before a mere connection.
      def view : View
        @mutex.synchronize do
          told, small = @lines.values.partition(&.kind.told?)
          told.sort_by! { |line| {line.kind.rank, -line.at.to_unix_ns, -line.id} }
          small.sort_by! { |line| {line.kind.connected? ? 1 : 0, -line.at.to_unix_ns, -line.id} }
          first = told.first(DRAWN)
          rest = small.first({SMALL_DRAWN, DRAWN - first.size}.min) # rule:usestold
          drawn = (first + rest).sort_by! { |line| {line.at, line.id} }
          moved = told.skip(DRAWN).count(&.kind.moved?) + @unkept_moved
          View.new(drawn, small.size - rest.size + told.size - first.size + @unkept, moved)
        end
      end

      # The line a footer has room for: the latest that is `moved?`, or
      # the latest sign-in, or the latest of the rest. Nil when there is nothing to say.
      def foremost : Line?
        @mutex.synchronize { @lines.values.min_by? { |line| {line.kind.rank, -line.at.to_unix_ns, -line.id} } }
      end

      def empty? : Bool
        @mutex.synchronize { @lines.empty? && @unkept == 0 }
      end

      # A person saw these lines, each used this often, and answered. A use
      # since then stays, as does a line that is not named.
      def clear!(seen : Array({Int64, Int32})) : Nil
        @mutex.synchronize do
          @version += 1
          seen.each do |id, count|
            key, line = @lines.find { |_, held| held.id == id } || next
            left = line.count - count # rule:usesseen
            left > 0 ? (@lines[key] = line.copy_with(count: left)) : @lines.delete(key)
          end
          # With no line left, nothing says where the others were from.
          @unkept = @unkept_moved = 0 if @lines.empty?
        end
      end

      # Called under the lock. A line takes the place of the oldest one that
      # ranks after it, never of one that ranks with it or before.
      private def room_for?(kind : Kind) : Bool
        return true if @lines.size < @max_lines
        below = @lines.select { |held, _| held[1].rank > kind.rank } # rule:usesroom
        key, _ = below.min_by? { |held, line| {-held[1].rank, line.at} } || return false
        @lines.delete(key)
        unkept!(key[1])
        true
      end

      private def unkept!(kind : Kind) : Nil
        return if @unkept == Int32::MAX
        @unkept += 1
        @unkept_moved += 1 if kind.moved?
      end
    end

    # One request a code let in: where it came from, and whether End access
    # was pressed since. The host hangs it on the request's context.
    class CodeUse
      # Raised to a request that was let in before End access and has more
      # to do.
      class Ended < IO::Error
        def initialize
          super("access by code was ended here")
        end
      end

      @told = false

      # `@cut_off` is called once, when this request's reply is dropped because
      # access ended. Under no lock: a reply is written under none.
      def initialize(@uses : CodeUses, @address : String, @ended : Proc(Bool), @cut_off : Proc(Nil) = -> { })
        @uses.note!(CodeUses::Kind::Connected, @address)
        @uses.answering!(self)
      end

      # It did `kind`. Said as it begins, since a part of it is a use too.
      def did!(kind : CodeUses::Kind) : Nil
        @uses.note!(kind, @address)
      end

      def ended? : Bool
        @told || @ended.call
      end

      def end! : Nil
        @told = true
      end

      # It was answered, or it failed.
      def over! : Nil
        @uses.over!(self)
      end

      def cut_off! : Nil
        @cut_off.call
      end

      def still_open! : Nil
        raise Ended.new if ended?
      end

      # A reply's output that stops, and drops the connection, once access is
      # ended. The asker gets fewer bytes than it was told to expect, or a
      # body with no end, so it cannot take what it has for the whole.
      class Output < IO
        PART = 64 * 1024

        @cut = false

        def initialize(@response : HTTP::Server::Response, @inner : IO, @use : CodeUse)
        end

        def read(slice : Bytes) : NoReturn
          raise IO::Error.new("a reply is not read")
        end

        # A part at a time: an attachment can come as one slice, and access
        # can be ended while it is sent.
        def write(slice : Bytes) : Nil
          until slice.empty?
            cut! if @use.ended? # rule:usecut
            part = slice[0, {slice.size, PART}.min]
            @inner.write(part)
            slice += part.size
          end
        end

        def flush : Nil
          cut! if @use.ended?
          @inner.flush
        end

        def close : Nil
          return if closed?
          return drop if @use.ended?
          @inner.close
        end

        def closed? : Bool
          @cut || @inner.closed?
        end

        private def drop : Nil
          return if @cut
          @cut = true
          @use.cut_off!
          @response.burl_raw_io.close
        end

        private def cut! : NoReturn
          drop
          raise Ended.new
        end
      end
    end
  end
end

class HTTP::Server::Context
  # The code this request was let in by, when it was one.
  property burl_code_use : Burl::Serve::CodeUse? = nil
end
