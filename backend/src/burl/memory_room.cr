require "./terminal_text"

{% if flag?(:darwin) %}
  lib LibBurlSysctl
    fun sysctlbyname(name : LibC::Char*, oldp : Void*, oldlenp : LibC::SizeT*, newp : Void*, newlen : LibC::SizeT) : LibC::Int
  end
{% end %}

module Burl
  # Whether the computer has the memory for a recipe to go on through a list
  # (plan 430, burl-coordinator, 2026-12-22; `BurlRecipe::Run#room`). One is
  # made for each run and asked at each item.
  #
  # It says no when what is free falls under `.floor`, but only once this
  # run has grown by `GROWN`: a small recipe still runs on a computer that
  # is full already. Memory burl's own heap has free counts as free, since
  # the heap seldom gives any back.
  class MemoryRoom
    # What is free for this process, what the computer has, and what burl's
    # heap holds, in bytes.
    record Sample, free : Int64, total : Int64, used : Int64

    GROWN = 256_i64 * 1024 * 1024

    # Where a sample comes from, and how long one answer stands: a spec
    # gives its own, so that none fills a real computer.
    class_property sampler : Proc(Sample?) = -> { MemoryRoom.now }
    class_property every : Time::Span = 50.milliseconds

    @looked : Time::Instant? = nil
    @start : Int64? = nil
    @collected = false

    # A sixteenth of the memory, at least 512 MB and at most 2 GB: what is
    # left to the rest of the computer.
    def self.floor(total : Int64) : Int64
      (total // 16).clamp(512_i64 * 1024 * 1024, 2_i64 * 1024 * 1024 * 1024)
    end

    def left? : Bool
      now = Time.instant
      looked = @looked
      return true if looked && now - looked < MemoryRoom.every
      @looked = now
      return true unless short?
      # What nothing holds any more is given back once before it is a no.
      return false if @collected
      @collected = true
      GC.collect
      !short?
    end

    # A computer that does not say what it has free is never short, and
    # stderr says once that there is no guard.
    private def short? : Bool
      sample = MemoryRoom.sampler.call || return MemoryRoom.unguarded
      start = @start ||= sample.used
      sample.used - start >= GROWN && sample.free < MemoryRoom.floor(sample.total)
    end

    @@unguarded = false

    protected def self.unguarded : Bool
      unless @@unguarded
        @@unguarded = true
        TerminalText::ERROR.puts "burl: this computer does not say how much memory is free, so a recipe is not stopped when it runs out"
      end
      false
    end

    # What a run asks (`BurlRecipe::Run#room`), one for each run.
    def self.asked : Proc(Bool)
      room = new
      -> { room.left? }
    end

    def self.now : Sample?
      free, total = computer || return nil
      heap = GC.stats
      Sample.new(free + heap.free_bytes.to_i64, total, heap.heap_size.to_i64 - heap.free_bytes.to_i64)
    end

    # What the computer has free and has in all, or nil when it does not say.
    # Swap is not free memory here: a run stops before the computer swaps.
    def self.computer : {Int64, Int64}?
      {% if flag?(:darwin) %}
        total = sysctl("hw.memsize", 0_i64) || return nil
        # The share the kernel counts as free, in percent.
        level = sysctl("kern.memorystatus_level", 0_i32) || return nil
        {total // 100 * level, total}
      {% else %}
        found = meminfo(File.read("/proc/meminfo")) || return nil
        limits.reduce(found) { |least, one| one[0] < least[0] ? one : least }
      {% end %}
    rescue IO::Error
      nil
    end

    # What is free under each memory limit this process runs under, and that
    # limit: a container's or a systemd unit's, which `/proc/meminfo` does
    # not know of. Every group above its own may have one.
    def self.limits(groups : String = "/sys/fs/cgroup", own : String = File.read("/proc/self/cgroup")) : Array({Int64, Int64})
      path = own[/^0::\/([^\n]*)/m, 1]?.try(&.split('/', remove_empty: true)) || return [] of {Int64, Int64}
      (0..path.size).compact_map do |k|
        dir = File.join([groups] + path[0, k])
        most = number(File.join(dir, "memory.max")) || next
        held = number(File.join(dir, "memory.current")) || next
        # Files read earlier, which the kernel drops when it needs the room.
        cached = File.read(File.join(dir, "memory.stat"))[/^inactive_file (\d+)$/m, 1]?.try(&.to_i64?) || 0_i64
        {most - held + cached, most}
      rescue IO::Error
        nil
      end
    rescue IO::Error
      [] of {Int64, Int64}
    end

    # The number file `path` holds; nil for `max`, which is no limit.
    private def self.number(path : String) : Int64?
      File.read(path).strip.to_i64?
    rescue IO::Error
      nil
    end

    # `/proc/meminfo`'s MemAvailable and MemTotal, which it gives in kB.
    def self.meminfo(text : String) : {Int64, Int64}?
      free = text[/^MemAvailable:\s+(\d+) kB/m, 1]?.try(&.to_i64?) || return nil
      total = text[/^MemTotal:\s+(\d+) kB/m, 1]?.try(&.to_i64?) || return nil
      {free * 1024, total * 1024}
    end

    {% if flag?(:darwin) %}
      private def self.sysctl(name : String, value : T) : T? forall T
        size = LibC::SizeT.new(sizeof(T))
        LibBurlSysctl.sysctlbyname(name, pointerof(value), pointerof(size), nil, 0) == 0 ? value : nil
      end
    {% end %}
  end
end
