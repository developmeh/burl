require "uuid"

module Burl
  # This machine's identity (ADR-0016 part 1, ticket #48).
  #
  # ## Why it is not in the `.burl`
  #
  # ADR-0016 draws a line between two identities and puts them in
  # different places. A **note** identity travels with the note: it is
  # document data, it is what a `[[Text::id]]` link and a content hash
  # agree on, and it lives in `notes.stable_id`. A **device** identity is
  # machine state — it answers "which machine am I", which is a different
  # question on every machine that opens the same file, so a copy of it
  # inside the document would be wrong for every reader but one. It lives
  # in system config, the same line `ui/src/burl_ui/settings.cr` already
  # draws for preferences ("a setting should follow the person").
  #
  # ## Why it is in `backend/` rather than `ui/`
  #
  # Because two processes need the *same* answer. `burl` and `burl-mcp`
  # write to one `.burl` at the same time (ADR-0015), and a sort key
  # written by one has to order deterministically against a sort key
  # written by the other. Two device ids on one machine would make the
  # tiebreaker in `Burl::SortKey` describe processes rather than devices,
  # which is not what ticket #44 needs and would be invisible until two
  # machines met.
  module DeviceId
    # The testability override, the same pattern `BURL_UI_SETTINGS` and
    # `BURL_UI_SCRIPT` already use — and the reason `Burl::SortKey` hashes
    # a device id rather than assuming it is hex: a spec sets this to
    # `device-a`/`device-b` to simulate two machines, and that has to work
    # exactly as well as a real one.
    ENV_VAR = "BURL_DEVICE_ID"

    @@cached : String? = nil

    # Whether `name` reads as a device id: exactly 32 hex characters.
    # A remark's author is a person's device id or an agent's name (plan
    # 185 slice 5, ruled 2026-11-16), and this is how a reader tells the
    # two apart. So burl-mcp's `--as` refuses a name of this shape, and an
    # agent cannot be read as a person.
    def self.shaped?(name : String) : Bool
      name.size == 32 && name.each_char.all?(&.hex?)
    end

    # This device's id: 32 lowercase hex characters, the same rendering
    # `notes.stable_id` uses.
    #
    # The env override is re-read every call rather than cached, so a spec
    # can switch devices between examples; only the file read is memoised,
    # because it is the one with a syscall in it and `Burl::Notes` asks
    # for this once per instance.
    def self.current : String
      if override = ENV[ENV_VAR]?
        trimmed = override.strip
        return trimmed unless trimmed.empty?
      end
      @@cached ||= read_or_create
    end

    # Drops the memoised file read. For specs that point `XDG_CONFIG_HOME`
    # somewhere else mid-run; nothing in the app calls it.
    def self.reset! : Nil
      @@cached = nil
    end

    # `${XDG_CONFIG_HOME:-~/.config}/burl/device_id`, matching what
    # `Burl::UI::Settings` does with `settings.json` in the same
    # directory.
    #
    # The directory is `Burl::Paths`' since #94 -- this method used to
    # spell the `XDG_CONFIG_HOME`-or-`~/.config` rule itself, one of five
    # places that did. The string is unchanged; what moved is who
    # decides it, which is what makes the macOS answer a one-line change
    # here instead of a fifth opinion.
    def self.path : String
      File.join(Paths.config_dir, "device_id")
    end

    private def self.read_or_create : String
      file = path
      if File.exists?(file)
        existing = File.read(file).strip
        return existing unless existing.empty?
      end
      generated = UUID.v7.hexstring
      begin
        Dir.mkdir_p(File.dirname(file))
        File.write(file, generated + "\n")
      rescue File::Error | IO::Error
        # An unwritable config directory is not a reason to refuse to open
        # a database. The cost of falling back is that this process's sort
        # keys carry a suffix no other process shares, which orders
        # perfectly well and merely stops converging with its neighbours —
        # strictly better than failing to start.
      end
      generated
    end
  end
end
