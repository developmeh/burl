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
        "burl.recipes.timer.program"        => executable || "",
        "burl.recipes.timer.program_choice" => chose,
        "burl.recipes.timer.service"        => service.describe,
      }) do |span|
        Trace::Db.identify(span, path, false)
        if List.declared?
          span.attributes["burl.recipes.timer.installed"] = false if span.recording?
          span.attributes["burl.recipes.timer.declared"] = true if span.recording?
          raise List::Declared.new
        end
        begin
          raise CannotInstall.new(chose) unless executable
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
      timer = if List.declared?
                "set in your home-manager configuration, #{service.describe}"
              elsif service.installed?
                service.describe
              else
                "not installed"
              end
      stdout.puts "timer: #{timer}"
      0
    end
  end
end

module Burl
  module RecipeTimer
    # `recipes timer remove [--only-for=PATH]`: take the timer off this
    # computer, with its list of notebooks, whatever is on the list. What an
    # uninstall runs before it removes burl (plan 430 RECIPE-TIMERS T3):
    # `install.sh --uninstall` and burl.app's `uninstall` pass their own
    # burl-backend as PATH, so a timer that runs another install's burl
    # (someone with both a tarball and a nix profile) is left to that one.
    def self.remove(service : Service, only_for : String?, stdout : IO) : Int32
      if List.declared?
        stdout.puts "The recipe timer is set in your home-manager configuration, so it was left as it is."
        return 0
      end
      if only_for && service.installed? && (runs = service.program) && runs != only_for
        stdout.puts "The recipe timer runs #{runs}, not #{only_for}, so it was left as it is."
        return 0
      end
      had = service.installed?
      service.remove! if had
      File.delete?(List.path)
      stdout.puts had ? "Removed the recipe timer and its list of notebooks." : "No recipe timer on this computer, so nothing was removed."
      0
    end
  end
end

module Burl
  module RecipeTimer
    # Points the installed timer at `current` when the burl-backend it runs
    # is gone and this burl can name one (plan 430 RECIPE-TIMERS T3): a
    # burl.app moved to another folder, or a tarball reinstalled under
    # another PREFIX. A program that is still there is left alone, even if
    # it is not this burl's, so two installs on one computer don't take the
    # timer back and forth. Answers the new program, or nil when nothing
    # changed. Raises `CannotInstall` when the system won't take it.
    def self.repoint(service : Service, current : String?) : String?
      runs = service.installed? ? service.program : nil
      decision = if List.declared?
                   "set in home-manager"
                 elsif runs.nil?
                   "no timer installed"
                 elsif File.exists?(runs)
                   "its burl-backend is still there"
                 elsif current.nil? || current == runs
                   "no burl-backend here to point it at"
                 else
                   "re-pointed"
                 end
      Trace.tracer.span("burl.recipes.timer.repoint", Burl::OTel::Attributes{
        "burl.recipes.timer.decision" => decision,
        "burl.recipes.timer.was"      => runs || "",
        "burl.recipes.timer.program"  => current || "",
      }) do
        return nil unless decision == "re-pointed" && current
        service.install!(current, xdg_environment)
        current
      end
    end

    # How burl names where it now runs from, for the footer: the app for a
    # burl.app, otherwise the folder.
    def self.place(program : String) : String
      if at = program.index(".app/Contents/MacOS/")
        return display(program[0, at + 4])
      end
      display(File.dirname(program))
    end
  end
end
