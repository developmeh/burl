# perf/sendspeed.cr -- SENDSPEED's measurement (plan 411): where a whole-
# file Send's time goes over localhost. SENDSNAPSHOT's real-display run
# moved 401 MB in about 4 minutes, about 1.8 MB/s.
#
#   sendspeed SRC BACKEND RUNS
#
# A `burl-backend serve --receive=true` host serves a copy of SRC on
# localhost, over burl's encrypted connection. Each run sends SRC whole with
# `Serve::Client.send`, the call Send makes, and times the upload (to the
# last byte the hook sees) apart from the answer (the host's read of the
# body's end and its drain). Hooks:
#
# - none:       no progress hook, what `burl-backend send` passes.
# - count:      a hook that counts and returns.
# - frame:      the hook burl-ui passes (`app_send.cr`): count, then
#               `Fiber.yield`, with a "frame" fiber that blocks the thread
#               16 ms a turn, as burl-ui's frame wait does.
# - frame-4mb:  the same frame, the hook yielding once per 4 MB.
# - frame-budget: the same frame, the hook yielding through
#               `Burl::YieldBudget` (8 ms), the fix.

require "../backend/src/burl"
require "../backend/src/burl/cli"

# A blocking sleep, as raylib's frame wait blocks the thread.
lib LibC
  fun usleep(usec : UInt32) : Int32
end

def fresh_code(log : String, seen : Int32) : String
  700.times do
    lines = File.read(log).lines.select(&.starts_with?("code "))
    return lines.last.split[1] if lines.size > seen
    sleep 50.milliseconds
  end
  raise "the host printed no fresh code"
end

def codes(log : String) : Int32
  File.read(log).lines.count(&.starts_with?("code "))
end

src, backend, runs = ARGV[0], ARGV[1], (ARGV[2]? || "2").to_i
dir = File.dirname(src)
host_copy = File.join(dir, "host.burl")
File.copy(src, host_copy)
log = File.join(dir, "host.log")
host_log = File.open(log, "w")
host = Process.new(backend, ["serve", host_copy, "--print-code", "--receive=true", "--port=7379"],
  output: host_log, error: host_log)
url = "http://127.0.0.1:7379"
size = File.size(src)
puts "source #{(size / 1_048_576.0).round(1)} MB, chunk #{IO::DEFAULT_BUFFER_SIZE} bytes, encrypted, on localhost"

begin
  {"none", "count", "frame", "frame-4mb", "frame-budget"}.each do |mode|
    runs.times do |i|
      # A serve shows a code only when asked, for 5 minutes: ask again
      # before each run.
      until Process.run(backend, ["code", host_copy]).success?
        sleep 100.milliseconds
      end
      code = fresh_code(log, codes(log))
      last_byte = nil.as(Time::Instant?)
      calls = 0
      next_yield = 0_i64
      budget = Burl::YieldBudget.new
      framing = mode.starts_with?("frame")
      stop = false
      if framing
        spawn do
          until stop
            LibC.usleep(16_000_u32)
            Fiber.yield
          end
        end
      end
      hook = case mode
             when "none" then nil
             else
               ->(so_far : Int64, total : Int64) do
                 calls += 1
                 last_byte = Time.instant if so_far == total
                 if mode == "frame"
                   Fiber.yield
                 elsif mode == "frame-4mb" && so_far >= next_yield
                   next_yield = so_far + 4_194_304
                   Fiber.yield
                 elsif mode == "frame-budget"
                   budget.tick
                 end
                 nil
               end
             end
      start = Time.instant
      sent = Burl::Serve::Client.send(url, code, src, progress: hook)
      done = Time.instant
      stop = true
      total_s = (done - start).total_seconds
      upload_s = last_byte.try { |t| (t - start).total_seconds }
      answer_s = last_byte.try { |t| (done - t).total_seconds }
      rate = size / 1_048_576.0 / (upload_s || total_s)
      puts "#{mode.ljust(10)} run #{i + 1}: total #{total_s.round(2)} s, upload #{upload_s.try(&.round(2)) || "-"} s, " \
           "answer after the last byte #{answer_s.try(&.round(2)) || "-"} s, #{rate.round(1)} MB/s, hook calls #{calls}, " \
           "load #{File.read("/proc/loadavg").split.first} (#{sent.line})"
    end
  end
ensure
  host.terminate rescue nil
end
