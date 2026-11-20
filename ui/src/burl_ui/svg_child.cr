require "json"
require "./svg_cache"

module Burl
  module UI
    # What draws an SVG for a job (plan 418 slice 2): a child process by
    # default, or this process, which `svg_jobs_spec.cr` uses to drive the
    # job and landing logic without one.
    abstract class SvgDrawer
      # `bytes` at `width`, with each reference `table` answers: a `Landed`
      # with a size and a raster, or one that says it failed. Never raises.
      abstract def draw(key : InlineImages::Key, width : Int32, bytes : Bytes,
                        font_paths : Array(String), table : Hash(String, String?)?) : SvgWorker::Landed

      # Every tree given back: the notebook changed.
      abstract def clear : Nil

      # Nothing more will be drawn: the window is closing.
      def close : Nil
      end

      # Today's drawer, in this process: a crash in resvg ends burl, and a
      # slow picture holds the jobs thread.
      class InProcess < SvgDrawer
        def draw(key : InlineImages::Key, width : Int32, bytes : Bytes,
                 font_paths : Array(String), table : Hash(String, String?)?) : SvgWorker::Landed
          SvgWorker.work(key, width, bytes, font_paths, table, collect: false)
        end

        def clear : Nil
          SvgWorker.clear
        end
      end
    end

    # resvg in a child process (plan 418 slice 2; design A, the mechanics
    # approved by burl-coordinator on 2026-11-20). A hostile SVG that
    # crashes resvg or takes too long ends the child, never burl:
    #
    # - **One child for the session**, `burl-ui --svg-worker` (this same
    #   binary, so no bundle gains a file), started on the first picture
    #   and kept, so its trees are kept: a new width costs a render, not
    #   a parse.
    # - **Everything a picture needs goes with it**: the bytes, the font
    #   paths and every reference already answered on the frame. The
    #   child never reads the notebook and never asks back.
    # - **A picture that takes longer than `TIMEOUT`, or a child that dies
    #   drawing one**, fails that picture: the child is killed, the key is
    #   never sent again this session (it would kill every child it met),
    #   and the next picture starts a new child.
    # - **`MAX_DEATHS` deaths in a row** with nothing drawn between turns
    #   SVG drawing off for the session, so a broken build cannot spin.
    #
    # The job waits on the pipe, not on resvg, so the jobs thread's other
    # work (the bell, an export) runs meanwhile.
    module SvgChild
      # How long one picture may take. **A placeholder until Paul answers
      # on plan 418** ("how long may one SVG take to draw"): his answer
      # replaces this number and nothing else.
      TIMEOUT = 5.seconds

      MAX_DEATHS = 3

      # The child's address space. A memory bomb ends the child here
      # rather than the machine; 1b's budgets bound the bytes resvg is
      # handed, not what it allocates while drawing.
      ADDRESS_SPACE = 2_i64 * 1024 * 1024 * 1024

      FLAG = "--svg-worker"

      # The parent's half. Used only on the jobs thread.
      class Host < SvgDrawer
        getter spawned = 0
        getter deaths = 0

        def initialize(@command : String = Host.default_command, @args : Array(String) = [FLAG],
                       @timeout : Time::Span = TIMEOUT)
          @process = nil.as(Process?)
          @poisoned = Set(String).new
          @disabled = false
        end

        def self.default_command : String
          Process.executable_path || "burl-ui"
        end

        def disabled? : Bool
          @disabled
        end

        def poisoned?(key : InlineImages::Key) : Bool
          @poisoned.includes?(key.to_s)
        end

        def draw(key : InlineImages::Key, width : Int32, bytes : Bytes,
                 font_paths : Array(String), table : Hash(String, String?)?) : SvgWorker::Landed
          failed = SvgWorker::Landed.new(key, width, failure: SvgWorker::Failure::Crash)
          return failed if @disabled || poisoned?(key)
          process = child || return failed
          answer = Channel(Wire::Drawn | Wire::Refused | Nil).new(1)
          spawn do
            begin
              Wire.write_request(process.input, key.to_s, width, bytes, font_paths, table)
              answer.send(Wire.read_answer(process.output))
            rescue IO::Error | Wire::Error
              answer.send(nil)
            end
          end
          select
          when got = answer.receive
            case got
            in Wire::Drawn
              @deaths = 0
              SvgWorker::Landed.new(key, width, got.natural, got.raster, got.took)
            in Wire::Refused
              @deaths = 0
              SvgWorker::Landed.new(key, width)
            in Nil
              died!(key)
              failed
            end
          when timeout(@timeout) # rule:svgtimeout
            died!(key)
            SvgWorker::Landed.new(key, width, failure: SvgWorker::Failure::Timeout)
          end
        end

        def clear : Nil
          process = @process || return
          Wire.write_clear(process.input)
        rescue IO::Error
          kill!
        end

        def close : Nil
          kill!
        end

        private def child : Process?
          if process = @process
            return process unless process.terminated?
            kill!
          end
          @spawned += 1
          @process = Process.new(@command, @args, input: Process::Redirect::Pipe,
            output: Process::Redirect::Pipe, error: Process::Redirect::Inherit)
        rescue IO::Error | File::Error
          @disabled = true
          nil
        end

        # The picture in flight ended the child, by a crash or the clock.
        private def died!(key : InlineImages::Key) : Nil
          kill!
          @poisoned << key.to_s # rule:svgpoison
          @deaths += 1
          @disabled = true if @deaths >= MAX_DEATHS # rule:svgdeathcap
        end

        private def kill! : Nil
          process = @process || return
          @process = nil
          process.signal(Signal::KILL) rescue nil
          process.input.close rescue nil
          process.output.close rescue nil
          process.wait rescue nil
        end
      end

      # The child's half: `burl-ui --svg-worker`, read before anything else
      # in `ui.cr`, so no window, database or GPU is touched. Ends when its
      # parent goes (stdin reaches its end).
      def self.serve(input : IO = STDIN, output : IO = STDOUT) : Nil
        limit_address_space!
        loop do
          request = Wire.read_request(input) || break
          if request.clear?
            SvgWorker.clear
            next
          end
          # The parent's key, whole, as this child's cache key: it carries
          # every field `InlineImages::Key` has, now and later.
          key = InlineImages::Key.new(note_id: 0_i64, filename: request.key, size: 0_i64, created_at: "")
          landed = SvgWorker.work(key, request.width, request.bytes, request.font_paths, request.table, collect: false)
          Wire.write_answer(output, landed)
          output.flush
        end
      end

      # Called first thing by `ui.cr` and by the UI spec helper: serves and
      # exits when the flag is there, and does nothing otherwise.
      def self.serve_if_asked!(argv : Array(String)) : Nil
        return unless argv.includes?(FLAG)
        serve
        exit 0
      end

      lib LibRlimit
        struct Rlimit
          cur : UInt64
          max : UInt64
        end

        fun setrlimit(resource : Int32, rlim : Rlimit*) : Int32
      end

      private def self.limit_address_space! : Nil
        {% if flag?(:linux) %}
          limit = LibRlimit::Rlimit.new(cur: ADDRESS_SPACE.to_u64, max: ADDRESS_SPACE.to_u64)
          LibRlimit.setrlimit(9, pointerof(limit)) # RLIMIT_AS
        {% end %}
      end

      # The frames on the pipe: a byte that says what follows, then
      # length-prefixed parts. Little-endian, as both ends are this binary.
      module Wire
        class Error < Exception
        end

        WORK    = 'W'.ord.to_u8
        CLEAR   = 'C'.ord.to_u8
        DRAWN   = 'D'.ord.to_u8
        REFUSED = 'R'.ord.to_u8

        # 64 MiB: more than any raster (`SvgRaster::MAX_PIXELS` * 4) or
        # source 1b lets through, and a bound on what a bad frame can ask
        # this side to allocate.
        MAX_PART = 64_i64 * 1024 * 1024 + 16

        record Request, key : String, width : Int32, bytes : Bytes,
          font_paths : Array(String), table : Hash(String, String?)?, clear : Bool = false do
          def clear? : Bool
            clear
          end
        end

        record Drawn, natural : {Float64, Float64}, raster : SvgRaster::Raster?, took : Time::Span
        record Refused

        def self.write_request(io : IO, key : String, width : Int32, bytes : Bytes,
                               font_paths : Array(String), table : Hash(String, String?)?) : Nil
          io.write_byte(WORK)
          write_part(io, key.to_slice)
          io.write_bytes(width, IO::ByteFormat::LittleEndian)
          write_part(io, bytes)
          write_part(io, font_paths.to_json.to_slice)
          write_part(io, table.to_json.to_slice)
          io.flush
        end

        def self.write_clear(io : IO) : Nil
          io.write_byte(CLEAR)
          io.flush
        end

        # Nil at the end of the stream: the parent has gone.
        def self.read_request(io : IO) : Request?
          kind = io.read_byte || return nil
          return Request.new("", 0, Bytes.empty, [] of String, nil, clear: true) if kind == CLEAR
          raise Error.new("unknown request #{kind}") unless kind == WORK
          key = String.new(read_part(io))
          width = io.read_bytes(Int32, IO::ByteFormat::LittleEndian)
          bytes = read_part(io)
          fonts = Array(String).from_json(String.new(read_part(io)))
          table = Hash(String, String?)?.from_json(String.new(read_part(io)))
          Request.new(key, width, bytes, fonts, table)
        end

        def self.write_answer(io : IO, landed : SvgWorker::Landed) : Nil
          natural = landed.natural
          unless natural
            io.write_byte(REFUSED)
            return
          end
          io.write_byte(DRAWN)
          io.write_bytes(natural[0], IO::ByteFormat::LittleEndian)
          io.write_bytes(natural[1], IO::ByteFormat::LittleEndian)
          io.write_bytes(landed.took.total_nanoseconds.to_i64, IO::ByteFormat::LittleEndian)
          raster = landed.raster
          io.write_bytes(raster ? raster.width : -1, IO::ByteFormat::LittleEndian)
          io.write_bytes(raster ? raster.height : -1, IO::ByteFormat::LittleEndian)
          write_part(io, raster ? raster.pixels : Bytes.empty)
        end

        def self.read_answer(io : IO) : Drawn | Refused | Nil
          kind = io.read_byte || return nil
          return Refused.new if kind == REFUSED
          raise Error.new("unknown answer #{kind}") unless kind == DRAWN
          w = io.read_bytes(Float64, IO::ByteFormat::LittleEndian)
          h = io.read_bytes(Float64, IO::ByteFormat::LittleEndian)
          took = io.read_bytes(Int64, IO::ByteFormat::LittleEndian).nanoseconds
          rw = io.read_bytes(Int32, IO::ByteFormat::LittleEndian)
          rh = io.read_bytes(Int32, IO::ByteFormat::LittleEndian)
          pixels = read_part(io)
          raster = rw < 0 ? nil : SvgRaster::Raster.new(rw, rh, pixels)
          Drawn.new({w, h}, raster, took)
        end

        private def self.write_part(io : IO, bytes : Bytes) : Nil
          io.write_bytes(bytes.size.to_i64, IO::ByteFormat::LittleEndian)
          io.write(bytes)
        end

        private def self.read_part(io : IO) : Bytes
          size = io.read_bytes(Int64, IO::ByteFormat::LittleEndian)
          raise Error.new("a part of #{size} bytes") if size < 0 || size > MAX_PART
          bytes = Bytes.new(size)
          io.read_fully(bytes)
          bytes
        end
      end
    end
  end
end
