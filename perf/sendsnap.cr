# perf/sendsnap.cr -- SENDSNAPSHOT's measurement (plan 411; Paul, 2026-11-29:
# "3 runs each of in-process and child-process snapshots"). How long the
# frame stops while Send takes its snapshot, each way.
#
#   sendsnap SRC OUTDIR RUNS
#
# A 16 ms ticker fiber stands for burl-ui's frame loop, as Send's fiber
# shares the frame's one thread. Each run records the snapshot's wall
# time and the longest gap between two ticks while it ran.
#
# - in-process: `VACUUM INTO` on this thread, the step of
#   `Database#publish_snapshot_to` that the plan measured at 0.59-1.1 s.
#   A C call does not yield, so the ticker waits for all of it.
# - child: `burl-backend snapshot SRC DST` as a child process, the
#   proposed route. The parent waits on it, so only the ticker runs here.
#
# Runs alternate, in-process first. One line per run, then the medians.

lib LibSQLite3
  type Sqlite3 = Void*
  fun open = sqlite3_open_v2(filename : UInt8*, db : Sqlite3*, flags : Int32, vfs : UInt8*) : Int32
  fun exec = sqlite3_exec(db : Sqlite3, sql : UInt8*, cb : Void*, arg : Void*, err : UInt8**) : Int32
  fun close = sqlite3_close(db : Sqlite3) : Int32
end

TICK = 16.milliseconds

# Runs `work` while ticking, and answers its wall time and the longest
# gap between ticks, in milliseconds.
def measure(& : ->) : {Float64, Float64}
  longest = 0.0
  done = false
  last = Time.instant
  ticker = Channel(Nil).new
  spawn do
    until done
      sleep TICK
      now = Time.instant
      gap = (now - last).total_milliseconds
      longest = gap if gap > longest
      last = now
    end
    ticker.send(nil)
  end
  Fiber.yield
  start = Time.instant
  last = start
  yield
  wall = (Time.instant - start).total_milliseconds
  # The ticker's first tick after the work shows the gap the work left.
  sleep TICK * 2
  done = true
  ticker.receive
  {wall, longest}
end

def in_process(src : String, dst : String) : Nil
  db = Pointer(Void).null.as(LibSQLite3::Sqlite3)
  raise "open #{src}" unless LibSQLite3.open(src, pointerof(db), 1, nil) == 0 # SQLITE_OPEN_READONLY
  err = Pointer(UInt8).null
  rc = LibSQLite3.exec(db, "VACUUM INTO '#{dst}'", nil, nil, pointerof(err))
  LibSQLite3.close(db)
  raise "VACUUM INTO: #{rc} #{err ? String.new(err) : ""}" unless rc == 0
end

def child(src : String, dst : String) : Nil
  status = Process.run("burl-backend", ["snapshot", src, dst], output: Process::Redirect::Close,
    error: Process::Redirect::Inherit)
  raise "burl-backend snapshot exited #{status.exit_code}" unless status.success?
end

def load1 : String
  File.read("/proc/loadavg").split.first
rescue
  "-"
end

src, outdir, runs = ARGV[0], ARGV[1], ARGV[2]?.try(&.to_i) || 3
Dir.mkdir_p(outdir)
results = {"in-process" => [] of {Float64, Float64}, "child" => [] of {Float64, Float64}}
puts "source #{src}: #{(File.size(src) / 1_048_576.0).round(1)} MB"
runs.times do |i|
  {"in-process", "child"}.each do |mode|
    dst = File.join(outdir, "#{mode}-#{i}.burl")
    File.delete?(dst)
    wall, gap = measure { mode == "in-process" ? in_process(src, dst) : child(src, dst) }
    results[mode] << {wall, gap}
    puts "run #{i + 1} #{mode.ljust(10)} load #{load1.ljust(6)} wall #{wall.round(1).to_s.rjust(8)} ms  longest frame gap #{gap.round(1).to_s.rjust(8)} ms  (#{(File.size(dst) / 1_048_576.0).round(1)} MB)"
    File.delete?(dst)
  end
end
results.each do |mode, rows|
  walls = rows.map(&.[0]).sort!
  gaps = rows.map(&.[1]).sort!
  puts "median #{mode.ljust(10)} wall #{walls[walls.size // 2].round(1)} ms, longest frame gap #{gaps[gaps.size // 2].round(1)} ms"
end
