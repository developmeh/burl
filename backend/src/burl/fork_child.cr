require "json"
require "./json_whole"
require "./fork"
require "./fork_wire"
require "./trace"

module Burl
  module Fork
    # Builds a fork in another process, so the process that asked is free
    # to keep going while it runs (plan 1507, BUG syncfreeze).
    #
    # burl-ui serves a phone from its own scheduler, and the frame loop
    # shares that scheduler's one thread. A fork build is seconds of
    # SQLite and hashing with no yield in it, so building in the same
    # process held one frame for 17.3 s (measured 2026-11-22, an 81 MB
    # fork on a 409 MB notebook). `Process.run` waits on the child through
    # the scheduler, so the frame loop runs for as long as the child does.
    #
    # The child is `burl-backend fork --stamp=false`: it opens home
    # read-only and writes the fork file, and it records nothing at home.
    # The caller records the fork with `Fork.adopt!`, in its own process,
    # where home's one writer already lives, so this adds no second writer
    # to home's `wal_autocheckpoint=0` WAL and takes no `flock`.
    #
    # The child sees the notebook as the file holds it. An edit burl-ui
    # has not yet saved to the file is not in the fork, which is the same
    # as any copy of the file made a moment earlier.
    module Child
      # The child could not be started or did not answer in the shape it
      # should. The caller builds in its own process instead, so a
      # missing `burl-backend` costs the freeze and not the sync.
      class Unavailable < Exception
      end

      # Answers what the child printed, as `Fork.write!` answers. A fork
      # the child refused raises `Fork::Error` with the child's own sentence.
      def self.build(exe : String, home_path : String, stable_id : String, destination : String) : Result
        output = IO::Memory.new
        error = IO::Memory.new
        status = begin
          Process.run(exe, ["fork", home_path, stable_id, destination, "--stamp=false", "--last-accepted=true"], output: output, error: error)
        rescue ex : File::Error | IO::Error
          raise Unavailable.new("#{exe} could not be started: #{ex.message}")
        end
        unless status.success?
          # A `burl-backend` older than this burl-ui does not know a flag.
          # That is a version skew to build around, not a refusal of the fork.
          if error.to_s.includes?("unknown option")
            raise Unavailable.new("#{exe} does not take these options: #{sentence(error.to_s)}")
          end
          raise Error.new(sentence(error.to_s) || "the fork could not be written")
        end
        begin
          json = JSON.parse(output.to_s.lines.last? || "")
          Result.new(json["fork"].as_s, json["copy_id"].as_s, json["root"].as_s,
            JsonWhole.of(json["notes"]) || raise(TypeCastError.new("notes is not a count")), json["bytes"].as_i64, json["guidance"]?.try(&.as_s) || "not said")
        rescue ex : JSON::ParseException | KeyError | TypeCastError
          raise Unavailable.new("#{exe} fork answered something else: #{output.to_s[0, 200].inspect}")
        end
      end

      # The computed answer of `stable_id` (`Fork.answer`), worked out by the
      # child and read off its output as it comes. Raises when there is
      # none to be had; the caller then builds a fork file.
      def self.answer(exe : String, home_path : String, stable_id : String, peer_format : Int32) : Answer
        error = IO::Memory.new
        process = Process.new(exe, ["fork", home_path, stable_id, "-", "--stamp=false", "--last-accepted=true",
                                    "--answer=#{peer_format}"], output: Process::Redirect::Pipe, error: error)
        begin
          answer = Fork.read_answer(process.output)
        rescue ex
          process.terminate unless process.terminated?
          process.output.close
          process.wait
          raise Unavailable.new(sentence(error.to_s) || ex.message)
        end
        status = process.wait
        raise Unavailable.new(sentence(error.to_s) || "#{exe} fork failed") unless status.success?
        answer
      end

      # The refusal's sentence off the child's stderr: its last line that is
      # not one of tracing's (`Trace.line?`), without the program's name.
      def self.sentence(stderr : String) : String?
        stderr.lines.map(&.strip).reject { |line| line.empty? || Trace.line?(line) }
          .last?.try(&.sub(/\Aburl-backend: /, ""))
      end
    end
  end
end
