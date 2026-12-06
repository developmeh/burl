require "../trace"
require "../trace_db"

module Burl
  module RecipeTimer
    # How a path is shown to a person: under the home folder as `~/...`.
    def self.display(path : String, home : String = Path.home.to_s) : String
      home.empty? || !path.starts_with?(home + "/") ? path : "~" + path[home.size..]
    end

    # `recipes timer on PATH`: install this computer's timer (again, so it
    # follows the current burl-backend and environment) and add PATH to the
    # list. Nothing is added when the timer can't be installed.
    def self.turn_on(path : String, service : Service, stdout : IO, stderr : IO) : Int32
      executable, chose = RecipeTimer.program
      Trace.tracer.span("burl.recipes.timer.install", Burl::OTel::Attributes{
        "burl.recipes.timer.program"        => executable,
        "burl.recipes.timer.program_choice" => chose,
        "burl.recipes.timer.service"        => service.describe,
      }) do |span|
        Trace::Db.identify(span, path, false)
        begin
          service.install!(executable, xdg_environment)
        rescue ex : CannotInstall
          span.attributes["burl.recipes.timer.installed"] = false if span.recording?
          stderr.puts "Can't run recipes when closed: #{ex.message}."
          return 1
        end
        span.attributes["burl.recipes.timer.installed"] = true if span.recording?
      end
      List.add(path)
      stdout.puts "Recipes in #{File.basename(path)} now run while burl is closed."
      0
    end

    # `recipes timer off PATH`: take PATH off the list, and remove the
    # timer with the last notebook.
    def self.turn_off(path : String, service : Service, stdout : IO) : Int32
      unless List.remove(path)
        stdout.puts "#{File.basename(path)} wasn't on this computer's list, so nothing changed."
        return 0
      end
      service.remove! if List.read.empty?
      stdout.puts "Recipes in #{File.basename(path)} run only while burl is open."
      0
    end

    # `recipes timer status [PATH]`: each listed notebook and its last
    # check, then the timer itself.
    #
    #     ~/notes.burl    on    last check 07:05: ran Tidy the inbox
    #     timer: systemd user timer burl-recipes.timer, every 5 minutes
    def self.status(only : String?, service : Service, stdout : IO, today : String = Time.local.to_s("%F")) : Int32
      list = List.read
      list = list.select { |each| each == File.expand_path(only) } if only
      checks = Checks.read
      shown = list.map { |each| display(each) }
      width = shown.max_of?(&.size) || 0
      list.each_with_index do |each, i|
        stdout << shown[i].ljust(width) << "    on    "
        if entry = checks[each]?
          at = entry.at.starts_with?(today) ? entry.at[11, 5] : entry.at.sub('T', ' ')
          stdout << "last check " << at << ": " << Notice.status_words(entry)
        else
          stdout << "not checked yet"
        end
        stdout << '\n'
      end
      stdout.puts "#{display(File.expand_path(only))} is not on this computer's list" if only && list.empty?
      stdout.puts service.installed? ? "timer: #{service.describe}" : "timer: not installed"
      0
    end
  end
end
