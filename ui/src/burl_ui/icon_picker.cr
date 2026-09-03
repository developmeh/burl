require "burl-backend/burl"
require "./shader_feature"
require "./shader_log"
require "./icon"
require "./icon_shaders"

module Burl
  module UI
    # **What the icon picker offers, and in what order** (ADR-0023 §4,
    # ticket #123). Drawing it and wiring it to the keyboard is
    # `app_icon_picker.cr`'s job; deciding it is here.
    #
    # Its own raylib-free module on the `link_picker.cr` precedent, and
    # for the identical reason that module states: `checks.burl-ui-spec`
    # runs `crystal spec` with no raylib-cr vendored, no GPU and no
    # display, so everything below is covered by ordinary specs against a
    # real `.burl`. That matters here because the interesting half of this
    # surface is not its pixels -- it is *which rows exist*, which is a
    # question about a database and a `notes.icon` string, and a golden
    # could only ever show that some rows appeared.
    #
    # ## The compile-failure seam #121 wires up
    #
    # ADR-0023 §2 asks this list to show a shader's compile failure beside
    # it, and is careful about what that means: raylib frees the GLSL
    # compile log before anything can read it, so what is shown is *which
    # shader failed and whether it failed to compile or to link* -- never
    # a compiler message. Link failure is the one worth naming separately,
    # because `IsShaderValid` alone passes a shader that failed to link
    # (raylib substitutes its own default program id) and the icon then
    # paints a default quad with no error state at all.
    #
    # **`Status` below is that seam, and `App#shader_status(name)` is
    # where it meets #121's compile cache** -- wired once both tickets had
    # landed. Nothing here compiles anything, nothing here calls
    # `LoadShaderFromMemory`, and this module never asks a database for a
    # shader's *source*: it takes a status from its caller. #121 owns
    # `shader_inventory.cr` and the cache; this owns the display, and the
    # two meet at one enum.
    module IconPicker
      # A shader's compile state, as far as this list is concerned.
      #
      # Four values rather than a `Bool?`, because "not compiled yet" and
      # "compiled fine" are genuinely different things to show -- the
      # first draws no badge at all (there is nothing to report) and the
      # second is the ordinary case. Collapsing them would make an
      # untrusted file's every shader look freshly verified.
      enum Status
        # Nothing has tried to compile this yet, or shader icons are off
        # for this file so nothing ever will. **Not the same as a
        # failure**, which is the distinction `App#shader_status` exists
        # to preserve: an untrusted file's shaders have not broken, they
        # have not been attempted, and a badge saying otherwise would
        # accuse the author of a bug that is really a permission.
        Unknown
        # Compiled and linked, and it is really this shader's program
        # rather than raylib's default (ADR-0023 §2's two-part gate).
        Ok
        # The GLSL did not compile. `shader.id` stayed 0.
        CompileFailed
        # The GLSL compiled and the program did not link -- the case a
        # fragment-only icon reaches by declaring an `in` the default
        # vertex shader does not emit, and the case a naive
        # `IsShaderValid` check silently passes.
        LinkFailed

        # #121's `ShaderFailure` in this enum's vocabulary.
        #
        # Here rather than beside its one caller in `app_icon_picker.cr`
        # so that it is reachable without a GL context: every other path
        # into `App#shader_status` needs a window, and a two-line
        # translation between two enums is exactly the kind of thing that
        # stays silently wrong in the arm no spec can run. `shader_log.cr`
        # is raylib-free for the same reason this file is.
        #
        # Takes a `ShaderFailure` and not a `ShaderFailure?`, because nil
        # is genuinely ambiguous at the call site -- it is both "compiled
        # fine" and "nothing ever tried" -- and resolving that needs the
        # cache, not this mapping.
        def self.for_failure(failure : ShaderFailure) : Status
          case failure
          in ShaderFailure::Compile then CompileFailed
          in ShaderFailure::Link    then LinkFailed
          end
        end

        # The `detail` text a failing shader's row carries, or `nil` for
        # a row with nothing to report.
        #
        # ASCII, like every other string this app draws (`Fonts.load`
        # rasterises raylib's default 95-glyph set and nothing else), and
        # phrased as what happened rather than as an instruction -- there
        # is no action the picker can offer, since the source is edited
        # elsewhere and the log is unreachable by design.
        def detail : String?
          case self
          in .compile_failed? then "did not compile"
          in .link_failed?    then "did not link"
          in .ok?, .unknown?  then nil
          end
        end

        # Should this row be offered at all?
        #
        # Yes, always, including for a shader that will not compile. A
        # list that hid broken icons would be hiding exactly the state
        # the user needs to see to fix it -- and picking one is not an
        # error: `notes.icon` records the choice, the row falls back to
        # its text marker, and a corrected source makes it appear with no
        # further edit to the note. That fallback is the same one
        # ADR-0023 §2 lands every other failure on, so a broken pick
        # costs nothing that a missing shader does not already cost.
        def selectable? : Bool
          true
        end
      end

      # What kind of thing a row offers. Carried explicitly rather than
      # re-derived from `value` by the drawing code, so the picker's
      # layout and the picker's semantics cannot disagree about a row.
      enum Kind
        # "no icon" -- writes NULL, the state every note is in today.
        Default
        # One of `Icon::BUILTINS`.
        Builtin
        # A row of the `shaders` table.
        Shader
        # A shader burl ships (`IconShaders::LIBRARY`) that this file
        # does **not** carry -- so picking it copies the GLSL into the
        # file first and then writes the icon (ticket #133).
        #
        # Its own kind rather than a `Shader` row with a source attached,
        # because it is the one row in this list whose acceptance writes
        # to a second table, changes the trust digest (#124) and makes
        # burl ask the user whether to run the code it has just put
        # there. `Kind` is what the drawing and the accepting agree on,
        # and a row that quietly did all of that under `Shader` would be
        # the kind of surprise a picker should not contain.
        Library
        # The note's current icon, which resolves to nothing in this
        # file: a `shader:` naming a shader that was deleted or that
        # never travelled with the note (`shaders` is not in the Merkle
        # tree -- ticket #127), or a scheme this build has never heard
        # of.
        #
        # Listed rather than silently omitted, and this is the case that
        # justifies `Kind` existing. Without a row for it the picker
        # would show the note's icon as `Default` with the `[x]` on
        # "None", which is a straight lie: the column is not empty, the
        # note is genuinely different from a note with no icon, it
        # syncs as different, and the user would have no way to see that
        # or to deliberately clear it.
        Unresolved
      end

      # One row of the list.
      record Entry,
        kind : Kind,
        # What `Notes#set_icon` is handed when this row is accepted.
        # `nil` only for `Kind::Default`.
        value : String?,
        label : String,
        # The glyph shown in the row's own little preview column, or
        # `nil` for a row with nothing to preview -- every shader, since
        # this ticket paints no shaders (#122), and the unresolved row.
        preview : String?,
        # The right-hand annotation: a compile failure, or the reason an
        # unresolved icon resolves to nothing. Empty for an ordinary row.
        detail : String,
        # Is this what the note wears right now? Exactly one entry in a
        # list is ever true, by construction in `.build`.
        current : Bool,
        # The GLSL to copy into the file before writing the icon, or
        # `nil` for every row that installs nothing -- which is every
        # row but a `Kind::Library` one (ticket #133).
        #
        # Carried on the entry rather than looked back up from the name
        # at accept time, for the reason `value` is: the row *is* the
        # decision, and a second lookup against a library that had moved
        # underneath it would be a second definition of what this row
        # does. Last in the record, and so the only field with a
        # default, which is what keeps every existing construction of an
        # `Entry` spelled the way it already was.
        install : String? = nil do
        def default? : Bool
          kind.default?
        end
      end

      # What a library row says about itself.
      #
      # An action rather than a state, unlike every other `detail` in
      # this list ("did not compile", "not in this file"), because it is
      # the only row whose acceptance writes something the user would
      # want warned about: it copies GLSL into their document, which
      # dirties the file, travels with it, and -- by design, #124 -- puts
      # the trust strip back up asking whether to run the code they just
      # added. "add to this file" is the whole of that in four words a
      # person can act on. ASCII, like everything `Fonts.load` can draw.
      LIBRARY_DETAIL = "add to this file"

      # The list, for a note whose icon is `icon`, against the shaders
      # `db` carries.
      #
      # Order: None, then the built-ins, then the shaders by name, then
      # burl's own library for the names the file does not already have,
      # then -- only when it exists -- the unresolved row for whatever
      # the note actually wears. That last position is deliberate: it is
      # the row nobody is choosing, it appears only in a broken state,
      # and putting it first would push the eight ordinary choices down
      # the list on exactly the files where the user most needs to find
      # one.
      #
      # `Shaders#all` is `ORDER BY name`, the primary key's own order, so
      # the shader rows are stable across rebuilds of the file -- which
      # matters more than it sounds: the picker addresses rows by index
      # (see `app_icon_picker.cr`), and a list that reshuffled would make
      # a remembered position mean a different icon.
      #
      # `status` is the seam. It is a block rather than a hash so the
      # caller decides how much work answering costs -- #121's compile
      # cache is a lookup, and this ticket's stub is a constant.
      #
      # `offer_shaders` defaults to `ShaderFeature::ENABLED`, which is
      # `false` -- see the two paragraphs beside the shader sections
      # below, and `shader_feature.cr` for why the whole feature is
      # dormant. It is a parameter rather than a bare read of the
      # constant so that the sections it hides stay under spec: what is
      # switched off later has to be switched back on by somebody who
      # can see it still works, and a spec suite that only ever
      # exercised the dormant answer would be one that had stopped
      # testing the feature at the moment it was turned off. Every
      # caller in `ui/src` takes the default, and
      # `icon_picker_spec.cr` asserts that the default is the dormant
      # one rather than assuming it.
      def self.build(db : Burl::Database, icon : String?,
                     offer_shaders : Bool = ShaderFeature::ENABLED,
                     & : String -> Status) : Array(Entry)
        entries = [] of Entry
        current_shader = Icon.shader_name(icon)
        current_builtin = Icon.builtin(icon)

        entries << Entry.new(
          kind: Kind::Default, value: nil,
          # Named for what it does, not for what it is. "Default" would
          # be accurate and would tell somebody looking for "how do I
          # take this off again" nothing at all.
          label: "None", preview: nil, detail: "",
          current: Icon.default?(icon))

        Icon::BUILTINS.each do |builtin|
          entries << Entry.new(
            kind: Kind::Builtin, value: Icon.marker_ref(builtin.id),
            label: builtin.label, preview: builtin.glyph, detail: "",
            current: current_builtin.try(&.id) == builtin.id)
        end

        # **Dormant, and this is the second of `ShaderFeature`'s three
        # seams** (`shader_feature.cr`). The two sections below are the
        # picker's whole shader surface: what this file carries, and
        # what burl would install into it.
        #
        # The first would be empty anyway with the feature off, since
        # nothing in a dormant build writes a shader into a `.burl`.
        # The second would not: `IconShaders::LIBRARY` is burl's own
        # diamond, it is compiled into the binary, and its rows offer
        # to *install* themselves. An offer to install a shader is a
        # shader surface whether or not anything would then run it, and
        # accepting one would write `shader:diamond` into a
        # `notes.icon` that resolves to nothing on every subsequent
        # open -- the `Unresolved` row below, forever.
        #
        # Both are skipped together rather than the second alone,
        # because "the shaders this file has" and "the shaders on
        # offer" are one surface to whoever is reading the list, and a
        # version of this that showed one and not the other would be a
        # bug report rather than a dormant feature.
        shaders = offer_shaders ? shader_names(db) : [] of String
        shaders.each do |name|
          entries << Entry.new(
            kind: Kind::Shader, value: Icon.shader_ref(name),
            label: name, preview: nil,
            detail: (yield name).detail || "",
            current: current_shader == name)
        end

        # ...and then burl's own library, for the names this file does
        # not already carry.
        #
        # After the file's shaders rather than among them, because these
        # are the rows that are not in the document yet: what a `.burl`
        # carries is the answer to "what icons does this notebook have",
        # and a list that mixed the two would make the picker the place
        # you find out what is in your file *and* an advert, in one
        # column, with no way to tell which was which but a badge.
        #
        # **Skipped where the name is taken**, which is what makes
        # accepting one an `INSERT` that cannot collide -- and, more to
        # the point, what stops the picker offering to overwrite
        # somebody's own `diamond` with burl's. A file that carries a
        # shader under a library name has already answered this
        # question.
        IconShaders::LIBRARY.each do |shipped|
          next unless offer_shaders
          next if shaders.includes?(shipped.name)
          entries << Entry.new(
            kind: Kind::Library, value: Icon.shader_ref(shipped.name),
            label: shipped.label, preview: nil,
            detail: LIBRARY_DETAIL, install: shipped.source,
            # Never. A library row is by definition one this file does
            # not have, so a note cannot be wearing it -- and a note
            # wearing `shader:diamond` in a file that lost the diamond
            # gets the `Unresolved` row below *and* this one, which is
            # exactly the pair of facts it needs: what it is wearing,
            # and the thing that would put it back.
            current: false)
        end

        # The note wears something, and nothing above claimed it.
        unless entries.any?(&.current)
          entries << Entry.new(
            kind: Kind::Unresolved, value: icon,
            label: unresolved_label(icon), preview: nil,
            detail: unresolved_detail(icon), current: true)
        end

        entries
      end

      # How an unresolved icon is named in its row. The stored string
      # itself, because it is the only true thing available -- there is
      # no shader to take a name from and no built-in to take a label
      # from, and inventing "Unknown icon" would leave somebody unable to
      # tell two different broken icons apart or to go find the shader
      # they meant to ship with the file.
      def self.unresolved_label(icon : String?) : String
        icon || ""
      end

      # Why it resolves to nothing -- the one distinction the user can
      # act on. A `shader:` naming something absent is a file that lost
      # (or never had) the GLSL, and putting a shader back under that
      # exact name brings the icon back with no edit to the note. Any
      # other scheme is this build not understanding the value at all,
      # which is what a `.burl` from a newer burl looks like, and where
      # the remedy is a newer burl rather than a shader.
      def self.unresolved_detail(icon : String?) : String
        Icon.shader_name(icon) ? "not in this file" : "unknown icon"
      end

      # Every shader name in the file, or none.
      #
      # Fails closed like `ShaderInventory.from_database` does and for a
      # weaker version of its reason: an unreadable `shaders` table must
      # not stop somebody opening the picker to *clear* an icon. Not
      # shared with that module deliberately -- it is `shader_inventory.cr`'s
      # stated contract that it has exactly one public method and answers
      # exactly one question ("what GLSL would this file run"), because a
      # second reader of that table would be a second definition of what
      # the trust digest covers. This asks a different question (what are
      # the icons *called*) and gets no source back at all.
      def self.shader_names(db : Burl::Database) : Array(String)
        Burl::Shaders.new(db.db).all.map(&.name)
      rescue ex : Exception
        STDERR.puts "burl: could not list this file's shaders (#{ex.message}); " \
                    "the icon picker offers built-ins only"
        [] of String
      end
    end
  end
end
