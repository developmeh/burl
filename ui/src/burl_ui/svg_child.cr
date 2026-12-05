require "json"
require "digest/sha256"
require "./svg_cache"

module Burl
  module UI
    # What draws an SVG for a job (plan 418 slice 2): a child process by
    # default, or this process, which `svg_jobs_spec.cr` uses to drive the
    # job and landing logic without one.
    abstract class SvgDrawer
      # `bytes` at `width`, with each reference `table` answers: a `Landed`
      # with a size and a raster, or one that says it failed. Never raises.
      # A PlantUML fence (`puml`) comes with the scheme's skinparams apart
      # from it, as `skin` (`PumlDraw.svg` says why).
      abstract def draw(key : InlineImages::Key, width : Int32, bytes : Bytes,
                        font_paths : Array(String), table : Hash(String, String?)?, puml : Bool = false,
                        skin : String = "") : SvgWorker::Landed

      # Every tree given back: the notebook changed.
      abstract def clear : Nil

      # Nothing more will be drawn: the window is closing.
      def close : Nil
      end

      # Today's drawer, in this process: a crash in resvg ends burl, and a
      # slow picture holds the jobs thread.
      class InProcess < SvgDrawer
        def draw(key : InlineImages::Key, width : Int32, bytes : Bytes,
                 font_paths : Array(String), table : Hash(String, String?)?, puml : Bool = false,
                 skin : String = "") : SvgWorker::Landed
          return SvgWorker.work_puml(key, width, String.new(bytes), skin, font_paths) if puml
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
      #
      # A picture that ran out of time is poisoned only at that width (the
      # coordinator's ruling), so dragging the window through N width steps
      # over a hostile file costs N timeouts and N children, bounded by
      # `SvgRaster::WIDTH_STEP`; the frame and the other jobs are untouched.
      TIMEOUT = 5.seconds

      # How long a new child may take to say it is ready. Not a picture's
      # time: `TIMEOUT` starts only once the child is up (burl-coordinator's
      # ruling on support2's M2), so a slow exec on a loaded machine is not
      # charged to the first picture.
      STARTUP_TIMEOUT = 10.seconds

      # Crashes in a row, nothing drawn between, before SVG drawing is off
      # for the session: a broken build fails fast, by a crash or a child
      # that never comes up, not by the clock. **A timeout never counts**
      # (burl-coordinator's ruling): heavy real pictures on a loaded
      # machine must not switch drawing off.
      MAX_DEATHS = 3

      # The child's address space. A memory bomb ends the child here
      # rather than the machine; 1b's budgets bound the bytes resvg is
      # handed, not what it allocates while drawing.
      ADDRESS_SPACE = 2_i64 * 1024 * 1024 * 1024

      FLAG = "--svg-worker"

      # The parent's half, used on the jobs thread -- except `#close`, which
      # `App#shutdown!` calls on the frame as the window goes. A draw fiber
      # caught mid-read by it sees its pipe closed and ends as a death that
      # nothing is left to mind.
      class Host < SvgDrawer
        getter spawned = 0
        getter deaths = 0

        def initialize(@command : String = Host.default_command, @args : Array(String) = [FLAG],
                       @timeout : Time::Span = TIMEOUT, @startup : Time::Span = STARTUP_TIMEOUT)
          @process = nil.as(Process?)
          # A key that crashed a child: never sent again, at any width.
          @poisoned = Set(String).new
          # A key that ran out of time at a width: not sent again at that one.
          @timed_out = Set({String, Int32}).new
          # The same two, by the bytes themselves (plan 418's residual L1,
          # burl-support2): a key is a note, a name, a size and an arrival,
          # so one hostile file attached N times was N keys, each costing a
          # child or a `TIMEOUT`. Its content's digest is one, however many
          # times it is attached. A changed byte is new content; that is
          # inherent.
          @poisoned_content = Set(String).new
          @timed_out_content = Set({String, Int32}).new
          @disabled = false
          # A clear asked for while a picture may be on its way in: sent by
          # the next draw, from its own fiber, ahead of its request, so one
          # fiber writes the child's stdin (support2's M1: a `C` written
          # from another fiber landed inside a large request's payload).
          @clear_pending = false
        end

        def self.default_command : String
          Process.executable_path || "burl-ui"
        end

        def disabled? : Bool
          @disabled
        end

        # Never sent again: crashed a child, or (given a `width`) ran out of
        # time at that width.
        def poisoned?(key : InlineImages::Key, width : Int32? = nil) : Bool
          name = key.to_s
          @poisoned.includes?(name) || (!width.nil? && @timed_out.includes?({name, width}))
        end

        def draw(key : InlineImages::Key, width : Int32, bytes : Bytes,
                 font_paths : Array(String), table : Hash(String, String?)?, puml : Bool = false,
                 skin : String = "") : SvgWorker::Landed
          crashed = SvgWorker::Landed.new(key, width, failure: SvgWorker::Failure::Crash)
          content = Digest::SHA256.hexdigest(bytes)
          return crashed if @disabled || @poisoned.includes?(key.to_s) || @poisoned_content.includes?(content)
          if @timed_out.includes?({key.to_s, width}) || @timed_out_content.includes?({content, width})
            return SvgWorker::Landed.new(key, width, failure: SvgWorker::Failure::Timeout)
          end
          process = child || return crashed
          clear_first = @clear_pending
          @clear_pending = false
          answer = Channel(Wire::Drawn | Wire::Refused | Wire::NotDrawn | Nil).new(1)
          spawn do
            begin
              Wire.write_clear(process.input) if clear_first
              Wire.write_request(process.input, key.to_s, width, bytes, font_paths, table, puml, skin)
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
            in Wire::NotDrawn
              @deaths = 0
              SvgWorker::Landed.new(key, width, refused: PumlDraw::Refusal.new(got.reason, got.line))
            in Nil
              crashed!(key, content)
              crashed
            end
          when timeout(@timeout) # rule:svgtimeout
            timed_out!(key, content, width)
            SvgWorker::Landed.new(key, width, failure: SvgWorker::Failure::Timeout)
          end
        end

        # Queued for the next draw (`@clear_pending`), never written here.
        def clear : Nil
          @clear_pending = true # rule:clearqueued
        end

        def close : Nil
          kill!
        end

        # The child, started and up. Nil when it could not be started or did
        # not say it was ready in `@startup`, which counts as a crash.
        private def child : Process?
          if process = @process
            return process unless process.terminated?
            kill!
          end
          @spawned += 1
          process = Process.new(@command, @args, input: Process::Redirect::Pipe,
            output: Process::Redirect::Pipe, error: Process::Redirect::Inherit)
          @process = process
          return process if ready?(process)
          kill!
          death!
          nil
        rescue IO::Error | File::Error
          @disabled = true
          nil
        end

        private def ready?(process : Process) : Bool
          said = Channel(Bool).new(1)
          spawn do
            said.send(process.output.read_byte == Wire::READY)
          rescue IO::Error
            said.send(false)
          end
          select
          when ok = said.receive then ok
          when timeout(@startup) then false
          end
        end

        # The picture in flight ended the child.
        private def crashed!(key : InlineImages::Key, content : String) : Nil
          kill!
          @poisoned << key.to_s        # rule:svgpoison
          @poisoned_content << content # rule:svgpoisoncontent
          death!
        end

        # The picture in flight ran out of time: that width of it is not sent
        # again, and it is not a death.
        private def timed_out!(key : InlineImages::Key, content : String, width : Int32) : Nil
          kill!
          @timed_out << {key.to_s, width}        # rule:timeoutwidth
          @timed_out_content << {content, width} # rule:timeoutcontent
        end

        private def death! : Nil
          @deaths += 1
          @disabled = true if @deaths >= MAX_DEATHS # rule:svgdeathcap
        end

        private def kill! : Nil
          process = @process || return
          @process = nil
          # The child is its own process group (`serve`), so a `dot` it
          # started goes too. A child killed before it got that far has no
          # group yet, and the second signal still ends it.
          LibChild.kill(-process.pid.to_i32, Signal::KILL.value)
          process.signal(Signal::KILL) rescue nil
          process.input.close rescue nil
          process.output.close rescue nil
          process.wait rescue nil
        end
      end

      # The child's half: `burl-ui --svg-worker`, read before anything else
      # in `ui.cr`, so no window, database or GPU is touched. Says it is
      # ready, then serves until its parent goes: stdin reaches its end, or
      # the watcher sees another parent, so a child stuck in a render cannot
      # outlive burl.
      def self.serve(input : IO = STDIN, output : IO = STDOUT) : Nil
        limit_address_space!
        own_group!
        watch_parent!
        # resvg resolves a relative href against the working directory, and
        # refuses external images anyway; nothing here should find a file.
        Dir.cd("/") rescue nil
        output.write_byte(Wire::READY)
        output.flush
        loop do
          request = Wire.read_request(input) || break
          if request.clear?
            SvgWorker.clear
            next
          end
          # The parent's key, whole, as this child's cache key: it carries
          # every field `InlineImages::Key` has, now and later.
          key = InlineImages::Key.new(note_id: 0_i64, filename: request.key, size: 0_i64, created_at: "")
          landed = if request.puml
                     SvgWorker.work_puml(key, request.width, String.new(request.bytes), request.skin, request.font_paths)
                   else
                     SvgWorker.work(key, request.width, request.bytes, request.font_paths, request.table, collect: false)
                   end
          Wire.write_answer(output, landed)
          output.flush
        end
      end

      # Called first thing by `ui.cr` and by the UI spec helper: serves and
      # exits when the flag is the first argument, and does nothing
      # otherwise (a path spelled `--svg-worker` later is a path).
      def self.serve_if_asked!(argv : Array(String)) : Nil
        return unless argv.first? == FLAG
        serve
        exit 0
      end

      lib LibChild
        struct Rlimit
          cur : UInt64
          max : UInt64
        end

        fun setrlimit(resource : Int32, rlim : Rlimit*) : Int32
        fun setpgid(pid : Int32, pgid : Int32) : Int32
        fun kill(pid : Int32, sig : Int32) : Int32
      end

      # The child leads a process group of its own, so the parent can end
      # it and every `dot` it started with one signal (plan 1591 slice 4).
      private def self.own_group! : Nil
        @@own_group = LibChild.setpgid(0, 0) == 0
      end

      # Whether `own_group!` took. Never signal group 0 without it: that
      # would be the parent's group, burl itself.
      @@own_group = false

      private def self.limit_address_space! : Nil
        {% if flag?(:linux) %}
          limit = LibChild::Rlimit.new(cur: ADDRESS_SPACE.to_u64, max: ADDRESS_SPACE.to_u64)
          LibChild.setrlimit(9, pointerof(limit)) # RLIMIT_AS
        {% end %}
      end

      # How often the watcher looks for its parent.
      PARENT_POLL = 1.second

      # A child left mid-render by a parent that was killed (support2's L3)
      # ends within about `PARENT_POLL`: a thread of its own, which runs
      # while resvg holds the main thread, ends the process the moment the
      # parent id is another process's (the child was reparented). Not
      # PR_SET_PDEATHSIG, which fires when the *thread* that spawned the
      # child ends, and burl's jobs threads can retire while burl runs on
      # (support2, on 36f11931): a healthy child would have been killed and
      # read as a crash.
      private def self.watch_parent! : Nil
        parent = Process.ppid
        Fiber::ExecutionContext::Isolated.new("svg-parent-watch") do
          loop do
            if Process.ppid != parent # rule:watchparent
              # This child and any `dot` it started, which share its group.
              LibChild.kill(0, Signal::KILL.value) if @@own_group
              LibC._exit(0)
            end
            sleep PARENT_POLL
          end
        end
      end

      # The frames on the pipe: a byte that says what follows, then
      # length-prefixed parts. Little-endian, as both ends are this binary.
      module Wire
        class Error < Exception
        end

        WORK    = 'W'.ord.to_u8
        PUML    = 'P'.ord.to_u8
        CLEAR   = 'C'.ord.to_u8
        DRAWN   = 'D'.ord.to_u8
        REFUSED = 'R'.ord.to_u8
        # A PlantUML fence the shard would not draw: its reason and line.
        NOT_DRAWN = 'N'.ord.to_u8
        READY     = 'U'.ord.to_u8

        # 64 MiB: more than any raster (`SvgRaster::MAX_PIXELS` * 4) or
        # source 1b lets through, and a bound on what a bad frame can ask
        # this side to allocate.
        MAX_PART = 64_i64 * 1024 * 1024 + 16

        record Request, key : String, width : Int32, bytes : Bytes,
          font_paths : Array(String), table : Hash(String, String?)?, clear : Bool = false,
          puml : Bool = false, skin : String = "" do
          def clear? : Bool
            clear
          end
        end

        record Drawn, natural : {Float64, Float64}, raster : SvgRaster::Raster?, took : Time::Span
        record Refused
        # The shard's reason, at most `MAX_REASON` bytes, and its line or nil.
        record NotDrawn, reason : String, line : Int32?

        MAX_REASON = 4096

        def self.write_request(io : IO, key : String, width : Int32, bytes : Bytes,
                               font_paths : Array(String), table : Hash(String, String?)?, puml : Bool = false,
                               skin : String = "") : Nil
          io.write_byte(puml ? PUML : WORK)
          write_part(io, key.to_slice)
          io.write_bytes(width, IO::ByteFormat::LittleEndian)
          write_part(io, bytes)
          write_part(io, font_paths.to_json.to_slice)
          write_part(io, table.to_json.to_slice)
          # A fence's scheme, apart from the fence (`PumlDraw.svg`).
          write_part(io, skin.to_slice) if puml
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
          raise Error.new("unknown request #{kind}") unless kind == WORK || kind == PUML
          key = String.new(read_part(io))
          width = io.read_bytes(Int32, IO::ByteFormat::LittleEndian)
          bytes = read_part(io)
          fonts = Array(String).from_json(String.new(read_part(io)))
          table = Hash(String, String?)?.from_json(String.new(read_part(io)))
          skin = kind == PUML ? String.new(read_part(io)) : ""
          Request.new(key, width, bytes, fonts, table, puml: kind == PUML, skin: skin)
        end

        def self.write_answer(io : IO, landed : SvgWorker::Landed) : Nil
          if refused = landed.refused
            io.write_byte(NOT_DRAWN)
            io.write_bytes(refused.line || -1, IO::ByteFormat::LittleEndian)
            write_part(io, refused.reason.to_slice[0, Math.min(refused.reason.bytesize, MAX_REASON)])
            return
          end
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

        def self.read_answer(io : IO) : Drawn | Refused | NotDrawn | Nil
          kind = io.read_byte || return nil
          return Refused.new if kind == REFUSED
          return read_not_drawn(io) if kind == NOT_DRAWN
          raise Error.new("unknown answer #{kind}") unless kind == DRAWN
          w = io.read_bytes(Float64, IO::ByteFormat::LittleEndian)
          h = io.read_bytes(Float64, IO::ByteFormat::LittleEndian)
          took = io.read_bytes(Int64, IO::ByteFormat::LittleEndian).nanoseconds
          rw = io.read_bytes(Int32, IO::ByteFormat::LittleEndian)
          rh = io.read_bytes(Int32, IO::ByteFormat::LittleEndian)
          pixels = read_part(io)
          # The parent does not trust the child's numbers (support2's L2):
          # raylib reads rw * rh * 4 bytes from `pixels`, and the frame rounds
          # `natural` to integers. A frame that would over-read, or overflow
          # there, is refused, which the parent counts as a crash.
          raise Error.new("a natural size of #{w} x #{h}") unless w.finite? && h.finite? && w >= 0 && h >= 0 && w < 1e9 && h < 1e9
          raster = rw < 0 ? nil : checked_raster(rw, rh, pixels)
          Drawn.new({w, h}, raster, took)
        end

        # The child's reason is held to `MAX_REASON` here too: it is drawn
        # on the frame, and a child is not trusted (support2's L2).
        private def self.read_not_drawn(io : IO) : NotDrawn
          line = io.read_bytes(Int32, IO::ByteFormat::LittleEndian)
          size = io.read_bytes(Int64, IO::ByteFormat::LittleEndian)
          raise Error.new("a reason of #{size} bytes") if size < 0 || size > MAX_REASON
          bytes = Bytes.new(size)
          io.read_fully(bytes)
          NotDrawn.new(String.new(bytes).scrub, line < 1 ? nil : line)
        end

        private def self.checked_raster(rw : Int32, rh : Int32, pixels : Bytes) : SvgRaster::Raster
          area = rw.to_i64 * rh
          unless rw > 0 && rh > 0 && area <= SvgRaster::MAX_PIXELS && pixels.size.to_i64 == area * 4 # rule:rastersize
            raise Error.new("a #{rw} x #{rh} raster in #{pixels.size} bytes")
          end
          SvgRaster::Raster.new(rw, rh, pixels)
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
