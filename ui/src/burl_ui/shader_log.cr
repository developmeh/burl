require "./platform"

module Burl
  module UI
    # Which of the two ways a GLSL icon can fail to become a program
    # (ADR-0023 §2, ticket #121).
    #
    # The distinction is free to compute — it falls out of the two
    # conditions the validity gate already has to check — and it is the
    # more useful half of what a compiler would have told the author
    # anyway, because the two have completely different causes.
    enum ShaderFailure
      # The driver rejected the GLSL. `rlLoadShader` saw
      # `GL_COMPILE_STATUS == GL_FALSE` and returned 0, so
      # `LoadShaderFromMemory` handed back a shader whose `id` is 0 and
      # `IsShaderValid` says no. A syntax error, an undeclared
      # identifier, a missing `#version 330` first line.
      Compile
      # The GLSL compiled and then would not link against raylib's
      # *default vertex shader*, which a fragment-only icon has no say
      # over. `rlLoadShaderProgram` substitutes raylib's own default
      # program id on a link failure, so `IsShaderValid` says yes on a
      # shader that is not yours — see `ShaderCache#compile` for the
      # second half of the gate that catches it.
      #
      # The vertex stage offers exactly `fragTexCoord : vec2` and
      # `fragColor : vec4`, and **the reliable way to break it is to
      # redeclare one of those two with the wrong type** — measured, not
      # reasoned: `in vec3 fragTexCoord` is a link error on Mesa 25.2.6
      # ("declared as type `vec2', but fragment shader input declared as
      # type `vec3'"). ADR-0023 §2 and the raylib notes both give
      # "declaring an `in` the vertex stage does not emit" as the
      # example, and that one **links cleanly** on this driver: an
      # unmatched fragment input is left undefined rather than rejected.
      # It may well be rejected elsewhere, which is the whole reason this
      # classification exists — the file that opens on your machine is
      # not the file that opens on the author's.
      Link

      # What the logfile and the icon UI call it. Lower case and
      # hyphenated because it is read in a log line, not in Crystal.
      def label : String
        compile? ? "compile-failure" : "link-failure"
      end
    end

    # Where a session's shader failures go, and the reason this file
    # exists at all (ADR-0023 §2).
    #
    # ## Why a file, when the icon UI is going to show the failure anyway
    #
    # Because the icon UI shows *one shader at a time*, and the question
    # an author actually has after changing a theme or opening a notebook
    # on a different machine is "did three of my icons break, or one".
    # That question has no answer in a surface that has to be navigated
    # to per shader. It has an obvious answer in a file with three lines
    # in it.
    #
    # ## What is deliberately not in here
    #
    # **The driver's own message.** ADR-0023 §2 originally required it
    # and it cannot be had: raylib reads the log with
    # `glGetShaderInfoLog`, hands it to `TRACELOG`, and `RL_FREE`s the
    # buffer on the next line, with no accessor anywhere. The one
    # interception point, `SetTraceLogCallback`, is not bound by
    # `raylib-cr` — and would not be worth binding, because `TraceLog`
    # truncates every message to 256 bytes minus its level prefix and a
    # GLSL compile log routinely runs past that and would arrive clipped
    # mid-line. raylib does still print it on *stdout*, so a session run
    # from a terminal sees the real message; it is simply not something
    # this process can capture and file.
    #
    # So each line here is name, kind and content hash — the three facts
    # that are knowable — and the header says where the driver's own
    # words went.
    #
    # ## One file per process
    #
    # Named with the date *and* the pid, so that two burl sessions open
    # at once cannot interleave their lines into one file and leave the
    # author reading a shuffled deck. The path is resolved once, when the
    # session's `ShaderCache` is built, for the same reason
    # `App`'s `@shader_trust_path` is: a date that rolls over at midnight
    # (or an env var edited mid-session) must not split one session's
    # failures across two files.
    class ShaderLog
      # `${XDG_STATE_HOME:-~/.local/state}/burl/`, and the override that
      # keeps a test run out of it.
      #
      # A third base directory alongside `Settings`' `XDG_CONFIG_HOME`
      # and `Database`'s lock in `XDG_CACHE_HOME`, and the right one: the
      # XDG spec names state for logs. It does **not** contradict
      # ADR-0023 §1's "the config directory gets nothing" — that is about
      # shader *sources* and compiled artifacts, and a regenerable
      # diagnostic log is neither.
      #
      # The override is not politeness: without it every spec that
      # compiles a broken shader, and every render scenario that ever
      # trusts one, writes into the developer's real `~/.local/state`.
      # `BURL_UI_SETTINGS` and `BURL_UI_SHADER_TRUST` exist for exactly
      # this and this is the third of them.
      ENV_VAR = "BURL_UI_SHADER_LOG"

      getter path : String

      def initialize(@path : String = ShaderLog.default_path)
      end

      def self.default_path : String
        ENV[ENV_VAR]?.presence || File.join(state_dir, filename)
      end

      # `shader-failures-<date>-<pid>.log`. Date first so a directory
      # listing sorts chronologically, pid last so two sessions started
      # on one day are two files.
      def self.filename(time : Time = Time.local, pid : Int = Process.pid) : String
        "shader-failures-#{time.to_s("%Y-%m-%d")}-#{pid}.log"
      end

      # `Platform`'s since #94 -- see `Burl::Paths`, and in particular
      # its note that the macOS mapping for state (`~/Library/Logs`) was
      # chosen because both of today's callers write logs. This is one
      # of the two.
      private def self.state_dir : String
        Platform.state_dir
      end

      # Whether this session has written its header yet. Not "does the
      # file exist" — the file may well exist from a previous session
      # that shared the date and had its pid recycled, and appending a
      # second header is cheaper to read than silently continuing
      # somebody else's list.
      @header_written = false

      # One failure, appended.
      #
      # **Never fatal, and that is the whole contract.** Failing to write
      # a diagnostic about a shader that already failed must not be the
      # thing that stops somebody opening their notes — the same stance
      # ADR-0023 §2 takes on the compile itself, and the same one the
      # frame-effects prototype took on an unknown shader name ("a
      # display preference, and a typo in it should not stop someone
      # opening their notes"). Every filesystem error is reported once on
      # stderr and swallowed.
      def record(name : String, content_hash : String, failure : ShaderFailure,
                 origin : String? = nil) : Nil
        dir = File.dirname(@path)
        Dir.mkdir_p(dir) unless Dir.exists?(dir)
        File.open(@path, "a") do |io|
          io.puts header unless @header_written
          io.puts line(name, content_hash, failure, origin)
        end
        @header_written = true
      rescue ex : File::Error | IO::Error
        # Once per failing write rather than once per session: the paths
        # that reach here are already rare (a compile that failed), and a
        # caller that silently stopped logging after the first bad write
        # would be the more confusing of the two.
        STDERR.puts "burl: could not append to the shader log at #{@path} (#{ex.message})"
      end

      # Tab-separated, because a shader name is user-supplied text and
      # the two fields after it are not. `grep link-failure` is the
      # expected reader.
      private def line(name : String, content_hash : String, failure : ShaderFailure,
                       origin : String?) : String
        String.build do |io|
          io << Time.local.to_s("%Y-%m-%dT%H:%M:%S") << '\t'
          io << failure.label << '\t'
          io << name << '\t'
          # Enough of the hash to tell two revisions of one icon apart in
          # a log, not so much that the line wraps. The full value is
          # `Burl::Shader#content_hash` and nothing here is keyed on this
          # prefix.
          io << content_hash[0, 12]
          io << '\t' << origin if origin
        end
      end

      private def header : String
        <<-HEADER
        # burl shader failures -- pid #{Process.pid}, session started #{Time.local.to_s("%Y-%m-%dT%H:%M:%S")}
        # <time>\t<kind>\t<shader name>\t<content hash>\t<file>
        #
        # compile-failure: the driver rejected the GLSL.
        # link-failure:    it compiled, then would not link against raylib's default
        #                  vertex shader, which emits exactly fragTexCoord : vec2 and
        #                  fragColor : vec4 -- usually one of those two redeclared here
        #                  with a different type.
        #
        # The driver's own message is not here and cannot be: raylib logs it and frees
        # it with no accessor (ADR-0023 SS2). It is printed on stdout, so a session run
        # from a terminal has it there.
        HEADER
      end
    end
  end
end
