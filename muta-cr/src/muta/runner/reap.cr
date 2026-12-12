require "./refusal"

module Muta
  module Runner
    # Ends the processes a run left behind, found by the path of their
    # executable and never by a pattern, which would match the shell
    # looking and the neighbours on a shared box.
    module Reaper
      # The pids whose executable is under one of `dirs`. A spec worker
      # runs out of the compiler cache (`crystal-run-spec.tmp`), not out
      # of the tree, so the cache is the population that matters; it is
      # this run's alone (`Cache.require_private`).
      def self.own_pids(dirs : Array(String)) : Array(Int64)
        # An empty directory or `/` is a prefix of every executable on
        # the box.
        if bad = dirs.find { |d| !d.starts_with?('/') || d.chomp("/").empty? }
          raise ArgumentError.new("refusing to reap by the directory #{bad.inspect}")
        end
        pids = [] of Int64
        Dir.each_child("/proc") do |name|
          pid = name.to_i64? || next
          # A muta-cr built inside the tree it mutates runs from under
          # one of `dirs`, and would end itself.
          next if pid == Process.pid
          exe = File.readlink("/proc/#{pid}/exe") rescue next
          pids << pid if dirs.any? { |d| exe.starts_with?(d.chomp("/") + "/") }
        end
        pids
      end

      def self.reap_or_refuse(dirs : Array(String), grace : Time::Span = 2.seconds) : Nil
        alive = own_pids(dirs)
        return if alive.empty?
        alive.each { |pid| LibC.kill(pid, Signal::TERM.value) }
        sleep grace
        alive.each { |pid| LibC.kill(pid, Signal::KILL.value) }
        sleep 1.second
        still = alive.select { |pid| File.exists?("/proc/#{pid}") && own_pids(dirs).includes?(pid) }
        return if still.empty?
        raise Refusal.new("processes still alive against #{dirs.join(" and ")} after TERM and KILL: " \
                          "#{still.join(" ")}. Restoring now would race a live reader", 4)
      end
    end
  end
end
