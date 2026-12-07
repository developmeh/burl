require "../paths"

module Burl
  module RecipeTimer
    # Runs a command and answers its exit status and output. The real one
    # runs the program; a spec passes one that records what was asked, so
    # no spec ever talks to the person's systemd or launchd.
    alias Runner = Proc(String, Array(String), {Int32, String})

    REAL_RUNNER = ->(command : String, args : Array(String)) do
      if Process.find_executable(command)
        output = IO::Memory.new
        status = Process.run(command, args, output: output, error: output)
        {status.exit_code, output.to_s.strip}
      else
        {127, "#{command} not found"}
      end
    end

    # The timer couldn't be installed. The message finishes the footer's
    # sentence "Can't run recipes when closed: ...".
    class CannotInstall < Exception
    end

    # The XDG variables the installing process has set, written into the
    # unit so the timer reads the same `device_id`, list and save locks as
    # the burl that turned it on. A systemd user service or a launchd agent
    # does not inherit a shell's environment, and a timer that minted its
    # own device id would find no recipe accepted on its machine.
    XDG_KEYS = %w[XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME XDG_DATA_HOME]

    def self.xdg_environment : Hash(String, String)
      XDG_KEYS.each_with_object({} of String => String) do |key, env|
        if value = ENV[key]?.presence
          env[key] = value
        end
      end
    end

    # The burl-backend the timer runs, found from whichever burl binary is
    # asking: burl-backend itself (`recipes timer on`) or burl-ui (its
    # Settings row). It must be the same burl as burl-ui on this computer: a
    # newer build would upgrade a notebook the burl beside it then can't
    # write (2026-11-18), and an older one refuses what this one wrote. So
    # each install is named by a path that install keeps current (plan 430
    # RECIPE-TIMERS T3), in this order:
    #
    # - `BURL_RECIPE_TIMER_PROGRAM`, when an install names it itself;
    # - a build in the nix store, through the profile that points at it,
    #   never by its store path;
    # - the Linux tarball, whose binaries sit in PREFIX/libexec/burl and run
    #   through PREFIX/bin's launchers, by the launcher: the binary alone
    #   cannot find its libraries;
    # - burl-backend itself, by its own path;
    # - the burl-backend beside the asking binary: burl.app's Contents/MacOS,
    #   or a build directory.
    #
    # Answers the path, or nil when there is none, and why (for the span
    # and for the refusal).
    def self.program(executable : String? = Process.executable_path,
                     home : String = Path.home.to_s,
                     user : String? = ENV["USER"]?) : {String?, String}
      if named = ENV["BURL_RECIPE_TIMER_PROGRAM"]?.presence
        return {named, "named by BURL_RECIPE_TIMER_PROGRAM"}
      end
      exe = executable || return {nil, "this program's own path is unknown"}
      dir = File.dirname(exe)
      if exe.starts_with?("/nix/store/")
        profiles = [File.join(home, ".nix-profile", "bin", "burl-backend")]
        profiles << "/etc/profiles/per-user/#{user}/bin/burl-backend" if user
        if found = profiles.find { |candidate| File.exists?(candidate) }
          return {found, "the nix profile's burl-backend"}
        end
        return {nil, "burl runs from the nix store, and no nix profile has burl-backend"}
      end
      if dir.ends_with?("/libexec/burl")
        launcher = File.join(File.dirname(File.dirname(dir)), "bin", "burl-backend")
        return {launcher, "the tarball's launcher"} if File.exists?(launcher)
      end
      return {exe, "this burl-backend"} if File.basename(exe) == "burl-backend"
      sibling = File.join(dir, "burl-backend")
      return {sibling, "the burl-backend beside this burl"} if File.exists?(sibling)
      {nil, "there is no burl-backend beside #{exe}"}
    end

    # The operating system's timer: install it, remove it, and say what it
    # is. One per computer, whichever notebooks are on the list.
    abstract class Service
      def initialize(@runner : Runner = REAL_RUNNER)
      end

      # How `timer status` names it.
      abstract def describe : String
      abstract def installed? : Bool
      # Writes and loads the timer for `program`. Raises `CannotInstall`
      # and leaves nothing behind when the system won't take it.
      abstract def install!(program : String, environment : Hash(String, String)) : Nil
      abstract def remove! : Nil
      # The burl-backend the installed timer runs, read back from its unit,
      # or nil when none is installed or it can't be read.
      abstract def program : String?

      def self.for_this_computer : Service
        {% if flag?(:darwin) %}
          Launchd.new
        {% else %}
          Systemd.new
        {% end %}
      end

      protected def run(command : String, *args : String) : {Int32, String}
        @runner.call(command, args.to_a)
      end
    end

    # Two systemd user units in `$XDG_CONFIG_HOME/systemd/user` (systemd's
    # own rule for where a user's units live, not burl's).
    class Systemd < Service
      SERVICE = "burl-recipes.service"
      TIMER   = "burl-recipes.timer"

      def initialize(runner : Runner = REAL_RUNNER, @dir : String = Systemd.unit_dir)
        super(runner)
      end

      def self.unit_dir : String
        base = ENV["XDG_CONFIG_HOME"]?.presence || File.join(Path.home.to_s, ".config")
        File.join(base, "systemd", "user")
      end

      def describe : String
        "systemd user timer #{TIMER}, every #{INTERVAL_MINUTES} minutes"
      end

      def installed? : Bool
        File.exists?(File.join(@dir, TIMER))
      end

      def install!(program : String, environment : Hash(String, String)) : Nil
        status, _ = run("systemctl", "--user", "show-environment")
        raise CannotInstall.new("this computer has no systemd user session") unless status.zero?
        Dir.mkdir_p(@dir)
        File.write(File.join(@dir, SERVICE), Systemd.service_unit(program, environment))
        File.write(File.join(@dir, TIMER), Systemd.timer_unit)
        status, output = run("systemctl", "--user", "daemon-reload")
        status, output = run("systemctl", "--user", "enable", "--now", TIMER) if status.zero?
        return if status.zero?
        delete_units
        run("systemctl", "--user", "daemon-reload")
        raise CannotInstall.new("systemd wouldn't start the timer (#{output})")
      end

      def remove! : Nil
        run("systemctl", "--user", "disable", "--now", TIMER)
        delete_units
        run("systemctl", "--user", "daemon-reload")
      end

      def program : String?
        unit = File.join(@dir, SERVICE)
        return nil unless File.exists?(unit)
        File.read_lines(unit).find(&.starts_with?("ConditionPathExists=")).try(&.lchop("ConditionPathExists="))
      end

      private def delete_units : Nil
        File.delete?(File.join(@dir, TIMER))
        File.delete?(File.join(@dir, SERVICE))
      end

      # `ConditionPathExists` makes systemd skip the run, without an error,
      # once burl is uninstalled: `nix profile remove` can't run burl's code
      # to remove this unit, so the unit has to cope with burl being gone.
      def self.service_unit(program : String, environment : Hash(String, String)) : String
        String.build do |io|
          io << "[Unit]\n"
          io << "Description=burl: run scheduled recipes while burl is closed\n"
          io << "ConditionPathExists=" << program << "\n\n"
          io << "[Service]\n"
          io << "Type=oneshot\n"
          io << "ExecStart=" << quote(program) << " recipes timer run\n"
          environment.keys.sort!.each do |key|
            io << "Environment=" << quote("#{key}=#{environment[key]}") << '\n'
          end
          io << "Nice=10\n"
        end
      end

      # On the clock's 5-minute marks. `Persistent=true` runs a check
      # missed while the computer slept as soon as it wakes.
      def self.timer_unit : String
        <<-UNIT
        [Unit]
        Description=burl: check for due recipes every #{INTERVAL_MINUTES} minutes

        [Timer]
        OnCalendar=*:0/#{INTERVAL_MINUTES}
        Persistent=true
        AccuracySec=1s

        [Install]
        WantedBy=timers.target

        UNIT
      end

      # systemd's quoting: double quotes, with `\` and `"` escaped and `%`
      # doubled so a specifier is not expanded.
      private def self.quote(text : String) : String
        %("#{text.gsub('\\', "\\\\").gsub('"', "\\\"").gsub('%', "%%")}")
      end
    end

    # One launchd agent, `org.burl.recipes`, in `~/Library/LaunchAgents`,
    # loaded the way the router's agent is (`router-agent.sh`): bootout a
    # stale one, then bootstrap.
    class Launchd < Service
      LABEL = "org.burl.recipes"

      def initialize(runner : Runner = REAL_RUNNER,
                     @dir : String = File.join(Path.home.to_s, "Library", "LaunchAgents"),
                     @uid : String = LibC.getuid.to_s)
        super(runner)
      end

      def describe : String
        "launchd agent #{LABEL}, every #{INTERVAL_MINUTES} minutes"
      end

      def installed? : Bool
        File.exists?(plist_path)
      end

      def install!(program : String, environment : Hash(String, String)) : Nil
        Dir.mkdir_p(@dir)
        File.write(plist_path, Launchd.plist(program, environment))
        run("launchctl", "bootout", "gui/#{@uid}/#{LABEL}")
        status, _ = run("launchctl", "bootstrap", "gui/#{@uid}", plist_path)
        return if status.zero?
        File.delete?(plist_path)
        raise CannotInstall.new("macOS wouldn't load the timer")
      end

      def remove! : Nil
        run("launchctl", "bootout", "gui/#{@uid}/#{LABEL}")
        File.delete?(plist_path)
      end

      # The plist's last ProgramArguments string: `/bin/sh -c GUARD PROGRAM`.
      def program : String?
        return nil unless File.exists?(plist_path)
        arguments = File.read(plist_path)[/<key>ProgramArguments<\/key>\s*<array>(.*?)<\/array>/m, 1]?
        last = arguments.try(&.scan(/<string>(.*?)<\/string>/m).last?.try(&.[1]))
        last.try(&.gsub("&lt;", "<").gsub("&gt;", ">").gsub("&amp;", "&"))
      end

      private def plist_path : String
        File.join(@dir, "#{LABEL}.plist")
      end

      # Started by `/bin/sh` so a removed burl leaves an agent that exits 0
      # and does nothing, as `ConditionPathExists` does on Linux. Fires on
      # the clock's 5-minute marks, which launchd also runs after a sleep.
      def self.plist(program : String, environment : Hash(String, String)) : String
        String.build do |io|
          io << %(<?xml version="1.0" encoding="UTF-8"?>\n)
          io << %(<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n)
          io << %(<plist version="1.0">\n<dict>\n)
          io << "  <key>Label</key><string>" << LABEL << "</string>\n"
          io << "  <key>ProgramArguments</key>\n  <array>\n"
          ["/bin/sh", "-c", %([ -x "$0" ] || exit 0; exec "$0" recipes timer run), program].each do |arg|
            io << "    <string>" << xml(arg) << "</string>\n"
          end
          io << "  </array>\n"
          unless environment.empty?
            io << "  <key>EnvironmentVariables</key>\n  <dict>\n"
            environment.keys.sort!.each do |key|
              io << "    <key>" << xml(key) << "</key><string>" << xml(environment[key]) << "</string>\n"
            end
            io << "  </dict>\n"
          end
          io << "  <key>StartCalendarInterval</key>\n  <array>\n"
          (0...60).step(INTERVAL_MINUTES).each do |minute|
            io << "    <dict><key>Minute</key><integer>" << minute << "</integer></dict>\n"
          end
          io << "  </array>\n"
          io << "  <key>ProcessType</key><string>Background</string>\n"
          io << "</dict>\n</plist>\n"
        end
      end

      private def self.xml(text : String) : String
        text.gsub('&', "&amp;").gsub('<', "&lt;").gsub('>', "&gt;")
      end
    end
  end
end

module Burl
  module RecipeTimer
    # A timer that is never the computer's: it installs, or refuses with
    # the reason it was given, and touches nothing. burl-ui uses it under
    # the render harness (BURL_UI_RECIPE_TIMER), so a scenario that presses
    # Turn on never reaches systemd or launchd.
    class StandIn < Service
      @installed = false

      def initialize(@refuse : String? = nil)
        super()
      end

      def describe : String
        "stand-in timer"
      end

      def installed? : Bool
        @installed
      end

      def install!(program : String, environment : Hash(String, String)) : Nil
        if why = @refuse
          raise CannotInstall.new(why)
        end
        @installed = true
      end

      def program : String?
        nil
      end

      def remove! : Nil
        @installed = false
      end
    end
  end
end
