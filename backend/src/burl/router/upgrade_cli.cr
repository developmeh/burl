require "../upgrade_drive"
require "./control"
require "./settings"
require "./service"

module Burl
  module Router
    module CLI
      # `router upgrade NAME|all [--yes] [--no-backup]` (plan 1723 UPGRADE;
      # Paul, 2026-12-08). Brings attached notebooks OLDER than this
      # router up to its format, through the running service when there is
      # one, so it works by ssh on a headless machine whose router runs as
      # a service; the service then serves each one. With no service, it
      # upgrades the files itself and the service serves them when it
      # starts. A newer notebook is never touched, and one another program
      # holds open is skipped (`Upgrade.run`).
      private def self.upgrade(args : Array(String), stdout : IO, stderr : IO) : Int32
        flags, names = args.partition(&.starts_with?("--"))
        unknown = flags - %w[--yes --no-backup]
        unless unknown.empty?
          raise Refused.new("unknown option #{unknown.first.inspect}; upgrade takes --yes and --no-backup")
        end
        return usage(stderr) unless names.size == 1
        rows = via_service("list", {} of String => String).try do |reply|
          Array(Row).from_json(reply.to_json).map { |row| {row.name, row.path} }
        end
        running = !rows.nil?
        attached = rows || Settings.new.notebooks.map { |notebook| {notebook.name, notebook.path} }
        target = names.first
        picked = target == "all" ? attached : attached.select { |(name, _)| name == target }
        if picked.empty?
          raise Refused.new("no notebook named #{target} is attached; `burl-backend router list` shows the names") unless target == "all"
          stdout.puts "no notebook is attached"
          return OK
        end
        backup = !flags.includes?("--no-backup")
        code = Upgrade.drive(picked, flags.includes?("--yes"), stdout, stderr) do |name, path|
          upgrade_one(name, path, backup, running)
        end
        stdout.puts NOT_RUNNING_UPGRADE unless running
        code
      end

      NOT_RUNNING_UPGRADE = "the router service is not running; it serves them when it starts"

      # Through the service, which holds the list and serves the notebook
      # once it is upgraded; directly when no service answers, including
      # one that stopped part way through.
      private def self.upgrade_one(name : String, path : String, backup : Bool, running : Bool) : Upgrade::Outcome
        if running
          begin
            reply = Control::Client.new(timeout: COMPACT_TIMEOUT).call("upgrade", {"name" => name, "backup" => backup.to_s})
            return Upgrade::Outcome.from_json(reply.to_json)
          rescue Control::Down
          end
        end
        Upgrade.run(path, backup: backup)
      end
    end
  end
end
