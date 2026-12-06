require "../trace"
require "../trace_db"

module Burl
  module RecipeTimer
    # `recipes timer run`: what the timer runs every 5 minutes. One check
    # of every listed notebook, one line each on stdout, one span each.
    # A second run while one is still going exits at once: systemd and
    # launchd never overlap their own runs, but a person can start one.
    def self.run(now : Time, stdout : IO, stderr : IO,
                 desktop : Notice::Desktop = Notice::DESKTOP) : Int32
      Dir.mkdir_p(Paths.state_dir)
      File.open(File.join(Paths.state_dir, "recipe-timer.lock"), "w") do |lock|
        begin
          lock.flock_exclusive(blocking: false)
        rescue IO::Error
          stdout.puts "another check is running"
          return 0
        end
        Trace.tracer.span("burl.recipes.timer.run", Burl::OTel::Attributes{
          "burl.recipes.timer.interval_minutes" => INTERVAL_MINUTES,
        }) do |span|
          begin
            list = List.read
          rescue ex : List::Unreadable
            span.attributes["burl.recipes.timer.list_error"] = ex.message || "" if span.recording?
            stderr.puts ex.message
            return 1
          end
          span.attributes["burl.recipes.timer.notebooks"] = list.size if span.recording?
          before = Checks.read
          after = {} of String => Checks::Entry
          list.each do |path|
            after[path] = check_one(path, now, before[path]?, span, stdout, desktop)
          end
          # Entries for notebooks no longer listed go with them.
          Checks.write(after)
        end
      end
      0
    end

    private def self.check_one(path : String, now : Time, previous : Checks::Entry?,
                               parent : Burl::OTel::Span, stdout : IO,
                               desktop : Notice::Desktop) : Checks::Entry
      Trace.tracer.span("burl.recipes.timer.check", parent: parent) do |span|
        Trace::Db.identify(span, path, false)
        result = Check.check(path, now)
        entry = Checks::Entry.new(now.to_s("%FT%H:%M"), result.outcome, result.reason)
        entry.detail = result.detail
        entry.due = result.due
        entry.ran = result.done.select { |d| d.outcome == "ran" }.map(&.title)
        entry.failed = result.failed.map { |d| "#{d.title} failed: #{d.reason}" }
        texts, held = Notice.decide(File.basename(path), result, entry, previous, Time.utc)
        shown = texts.map { |text| desktop.call(text) }
        if span.recording?
          attributes = span.attributes
          attributes["burl.recipes.timer.outcome"] = result.outcome
          attributes["burl.recipes.timer.reason"] = result.reason || ""
          attributes["burl.recipes.timer.due"] = result.due || -1
          attributes["burl.recipes.timer.ran"] = entry.ran.size
          attributes["burl.recipes.timer.failed"] = entry.failed.size
          attributes["burl.recipes.timer.skipped_runs"] = result.done.count { |d| d.outcome == "skipped" }
          attributes["burl.recipes.timer.notified"] = shown.count("shown")
          attributes["burl.recipes.timer.notify_result"] = shown.uniq.join(", ")
          attributes["burl.recipes.timer.notify_held"] = held || ""
        end
        stdout << display(path) << "  " << Notice.status_words(entry) << '\n'
        entry
      end
    end
  end
end
