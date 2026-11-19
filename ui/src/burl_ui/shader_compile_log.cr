require "raylib-cr"
require "raylib-cr/rlgl"
require "./shader_log"

module Burl
  module UI
    # The three libc calls the capture needs, bound here rather than
    # assumed from Crystal's own `LibC`, which does not promise them.
    lib LibShaderCapture
      fun dup(fd : Int32) : Int32
      fun dup2(old_fd : Int32, new_fd : Int32) : Int32
      fun fflush(stream : Void*) : Int32
    end

    # ADR-0024 §4: the shader editor shows the compiler's message, which
    # reverses ADR-0023 §2's "which kind of failure, and nothing more".
    #
    # raylib hands the driver's log to `TRACELOG` as one WARNING line,
    # `SHADER: [ID n] Compile error: <log>` or `... Link error: <log>`
    # (rlgl.h:4234 and :4386 in raylib 6.0), prints it to stdout and
    # flushes. Nothing else can read it: raylib frees the buffer on the
    # next line, and raylib-cr does not bind `SetTraceLogCallback`. So
    # the editor's compile points fd 1 at a scratch file for the length
    # of that one call, and reads the line back.
    #
    # Only the editor's compile does this (ruling m2, REVIEW 1506). The
    # icon cache compiles without it: this is global process state for
    # the length of a call, fine for a person pressing Ctrl+Enter, wrong
    # for anything that runs per frame.
    #
    # A file, not the pipe the ADR names. A pipe holds 64 KiB, and a
    # writer that fills it blocks inside the compile with nothing left
    # to drain it, so a long enough log would hang burl. A file cannot
    # fill.
    module ShaderCompileLog
      # One error the driver reported: its text as printed, and the
      # source line it names, when it names one.
      record Error, message : String, line : Int32?

      # What one compile said. `failure` is nil on success. `errors` is
      # every error in the driver's log, in its order (Paul, REVIEW 1506:
      # "every error, each line marked in the source"). When the log
      # carries no line in a wording this reads as an error, it is the
      # log's first line alone, unmarked; empty when nothing was printed.
      # raylib truncates only its own format string (rcore.c `TraceLog`,
      # 244 characters); the driver's log goes through `%s` and arrives
      # whole, every line of it.
      record Outcome, failure : ShaderFailure?, errors : Array(Error) do
        def ok? : Bool
          failure.nil?
        end

        # Every source line some error names, once each, in order.
        def marked_lines : Array(Int32)
          errors.compact_map(&.line).uniq!.sort!
        end
      end

      # Everything written to fd 1 while the block runs. fd 1 is put back
      # however the block leaves, including by raising.
      #
      # The scratch file is made before fd 1 is duplicated, so a tempfile
      # that cannot be made (no space, no descriptors, an unwritable
      # TMPDIR) raises with nothing yet to close. The other order leaked
      # one descriptor per failed compile (burl-support's break pass,
      # CL1).
      def self.capture_fd1(&) : String
        file = File.tempfile("burl-shader-compile")
        begin
          STDOUT.flush
          LibShaderCapture.fflush(Pointer(Void).null)
          saved = LibShaderCapture.dup(1)
          raise IO::Error.from_errno("dup(1)") if saved < 0
          begin
            raise IO::Error.from_errno("dup2") if LibShaderCapture.dup2(file.fd, 1) < 0
            yield
          ensure
            LibShaderCapture.fflush(Pointer(Void).null)
            if LibShaderCapture.dup2(saved, 1) < 0
              # Nothing more can be done here, and everything this process
              # prints from now on goes to a deleted file, so say so where
              # it can still be seen.
              STDERR.puts "burl: could not put stdout back after a shader compile (#{Errno.value}); " \
                          "burl's stdout is lost until it restarts"
            end
            LibC.close(saved)
          end
          File.read(file.path)
        ensure
          file.close
          file.delete
        end
      end

      # The editor's compile: the same call and the same two-part gate as
      # `ShaderCache#compile` (ADR-0023 §2), with fd 1 captured around it.
      # The program is unloaded either way. Before the flip nothing
      # previews, so a success has nothing to keep it for. On a link
      # failure `UnloadShader`'s own guard leaves raylib's default
      # program alone, as the cache's `#fail` relies on.
      def self.compile(source : String) : Outcome
        shader = uninitialized Raylib::Shader
        captured = capture_fd1 { shader = Raylib.load_shader_from_memory(Pointer(UInt8).null, source) }
        failure = if !Raylib.shader_valid?(shader)
                    ShaderFailure::Compile
                  elsif shader.id == RLGL.get_shader_id_default
                    ShaderFailure::Link
                  end
        Raylib.unload_shader(shader)
        failure ? parse(captured, failure) : Outcome.new(nil, [] of Error)
      end

      # Mesa: `0:15(23): error: ...`, file:line(column), and a kind may
      # come before the word (`0:1(5): preprocessor error: ...`, measured
      # on llvmpipe, Mesa 26.1.6). NVIDIA:
      # `0(15) : error C1008: ...`, file(line). Any other driver's
      # wording still shows; it just marks no line.
      MESA_LINE   = /\b\d+:(\d+)\(\d+\): (?:[a-z]+ )?error\b/
      NVIDIA_LINE = /\b\d+\((\d+)\) : error\b/

      # An error that names no place: how Mesa words every link error
      # (`error: fragment shader input ...`), and the odd compile one. Kept
      # as an error that marks nothing, so a link log with two mismatches
      # lists both (burl-support2's break pass).
      UNLOCATED_ERROR = /\Aerror\b/i

      # The start of every line raylib's `TraceLog` prints. A driver log
      # runs from the marker to the next of these; its own later lines
      # carry no prefix.
      TRACELOG_LINE = /\A(?:TRACE|DEBUG|INFO|WARNING|ERROR|FATAL): /

      # Reads the outcome of a failed compile out of what raylib printed.
      #
      # Every *error* in the driver's log, not every line: Mesa lists
      # warnings and errors in source order, so a warning on line 3 sits
      # among the errors that failed the compile and is not one of them
      # (burl-support's break pass, CL2). When no line reads as an error
      # in a wording this knows, the log's first line is the one error,
      # unmarked.
      def self.parse(captured : String, failure : ShaderFailure) : Outcome
        marker = failure.compile? ? "Compile error: " : "Link error: "
        log = [] of String
        found = false
        captured.each_line do |raw|
          if !found
            if at = raw.index(marker)
              found = true
              log << raw[(at + marker.size)..].strip
            end
          elsif raw.matches?(TRACELOG_LINE)
            break
          else
            log << raw.strip
          end
        end
        log.reject!(&.empty?)
        errors = log.compact_map do |l|
          if m = MESA_LINE.match(l) || NVIDIA_LINE.match(l)
            Error.new(l, m[1].to_i)
          elsif l.matches?(UNLOCATED_ERROR)
            Error.new(l, nil)
          end
        end
        if errors.empty? && (first = log.first?)
          errors << Error.new(first, nil)
        end
        Outcome.new(failure, errors)
      end
    end
  end
end
