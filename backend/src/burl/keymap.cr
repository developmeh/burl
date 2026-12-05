module Burl
  # The keyboard bindings, as data: each row is a mode's chain, a chord,
  # the action it names, and whether a held key repeats it (plan 1501,
  # slice 2a). The `update_*` methods ask the keymap which row a frame's
  # keys match, then decide in code whether to dispatch it. A guard such
  # as "only in the body" stays in the method, and the row names the
  # action that guard decides on.
  #
  # It is raylib-free, so the table is specced headless with a scripted
  # `KeyInput`. `RaylibKeyInput` (ui/src/burl_ui/app_key_input.cr) is the
  # app's adapter, and the UI reads this module as `Burl::UI::Keys`.
  #
  # It lives in the backend because every program that drains a notebook
  # needs the build's own keys to fix its key rows, and the command line
  # and the serve host drain without loading the UI (ADR-0057, 2026-11-18
  # amendment). The layering gate keeps raylib out of it.
  module Keys
    # The key codes are raylib's (GLFW's), so the adapter converts with
    # `Raylib::KeyboardKey.new(key.value)` and no lookup table.
    enum Key
      # Every key a binding can name (plan 1501 slice 3-1): the printable
      # keys, the editing and motion keys, F1 to F12 and the keypad. The
      # modifiers, locks and menu keys are not bindable.
      Space        =  32
      Apostrophe   =  39
      Comma        =  44
      Minus        =  45
      Period       =  46
      Slash        =  47
      Zero         =  48
      One          =  49
      Two          =  50
      Three        =  51
      Four         =  52
      Five         =  53
      Six          =  54
      Seven        =  55
      Eight        =  56
      Nine         =  57
      Semicolon    =  59
      Equal        =  61
      A            =  65
      B            =  66
      C            =  67
      D            =  68
      E            =  69
      F            =  70
      G            =  71
      H            =  72
      I            =  73
      J            =  74
      K            =  75
      L            =  76
      M            =  77
      N            =  78
      O            =  79
      P            =  80
      Q            =  81
      R            =  82
      S            =  83
      T            =  84
      U            =  85
      V            =  86
      W            =  87
      X            =  88
      Y            =  89
      Z            =  90
      LeftBracket  =  91
      Backslash    =  92
      RightBracket =  93
      Grave        =  96
      Escape       = 256
      Enter        = 257
      Tab          = 258
      Backspace    = 259
      Insert       = 260
      Delete       = 261
      Right        = 262
      Left         = 263
      Down         = 264
      Up           = 265
      PageUp       = 266
      PageDown     = 267
      Home         = 268
      End          = 269
      F1           = 290
      F2           = 291
      F3           = 292
      F4           = 293
      F5           = 294
      F6           = 295
      F7           = 296
      F8           = 297
      F9           = 298
      F10          = 299
      F11          = 300
      F12          = 301
      Kp0          = 320
      Kp1          = 321
      Kp2          = 322
      Kp3          = 323
      Kp4          = 324
      Kp5          = 325
      Kp6          = 326
      Kp7          = 327
      Kp8          = 328
      Kp9          = 329
      KpDecimal    = 330
      KpDivide     = 331
      KpMultiply   = 332
      KpSubtract   = 333
      KpAdd        = 334
      KpEnter      = 335
      KpEqual      = 336
    end

    # Accel is Ctrl on Linux and Cmd on macOS (`@accel_down`, app.cr), so
    # a row stores "accel" and never "ctrl".
    @[Flags]
    enum Mods
      Accel
      Shift
      Alt
    end

    # `Press` acts on the frame the key goes down. `Repeat` also acts
    # while it is held, through the app's `KeyRepeat`.
    enum Trigger
      Press
      Repeat
    end

    # Where a key is read: the bindings view's "mode" column.
    enum Mode
      Tree
      Read
      Edit
      Rename
      Find
      Search
      SearchFilter
      Tasks
      ViewQuery
      NoteFind
      FileMenu
      FileBrowser
      Settings
      ThemeEditor
      IconPicker
      LinkPicker
      RecipeComplete
      VerbValues
      Popup
      ContextMenu
      ViewMenu
      SectionMenu
      SpellMenu
      Bell
      Composition
      KeyBindings
      MergePreview
      MergeEditor
      Conflicts
      LineConflict
      Dictionary
      ImportPick
      SvgOffer
      PumlView
      HeldForks
      Identity
      Decorate
      DecoratePanels
      DecorateBind
      ShaderEdit
      Serve
      Tracing
      Stamp
      Field
      Inline
      Everywhere
    end

    # Each chain is one polling site, in the order the frame polls it.
    # A dialog's `*Commit` chain is the keys that end its frame (Escape,
    # Enter); its `*Keys` chain is the rest.
    enum Chain
      TreeArrows
      TreeEscape
      TreeAccel
      TreePlain
      ReadCommit
      ReadMotion
      EditorMotion
      EditorChords
      EditorEscape
      RemarkCommit
      TodoPairsKeys
      RenameCommit
      FindCommit
      FindKeys
      SearchFilterCommit
      SearchFilterKeys
      SearchCommit
      SearchKeys
      TasksCommit
      TasksKeys
      ViewQueryCommit
      NoteFindCommit
      FileMenuCommit
      FileMenuKeys
      FileBrowserCommit
      FileBrowserKeys
      ExportLinksKeys
      SettingsCommit
      SettingsKeys
      ThemeEditorCommit
      ThemeEditorKeys
      IconPickerCommit
      LinkPickerCommit
      RecipeCompleteCommit
      VerbValuesCommit
      PopupCommit
      PopupKeys
      ContextMenuCommit
      ViewMenuCommit
      SectionMenuCommit
      SpellMenuCommit
      BellCommit
      CompositionCommit
      KeyBindingsCommit
      KeyBindingsKeys
      MergePreviewCommit
      MergeEditorCommit
      MergeEditorMotion
      MergeEditorChords
      ConflictsCommit
      ConflictsKeys
      LineConflictCommit
      LineConflictKeys
      DictionaryCommit
      DictionaryKeys
      ImportPickCommit
      ImportPickKeys
      SvgOfferCommit
      PumlViewCommit
      HeldForksCommit
      IdentityCommit
      IdentityKeys
      DecorateCommit
      DecoratePanelsKeys
      DecorateKeys
      DecorateBindCommit
      DecorateBindKeys
      ShaderEditCommit
      ShaderEditKeys
      ShaderEditName
      ServeCommit
      ServeKeys
      TracingCommit
      TracingKeys
      StampKeys
      TextFieldKeys
      TextFieldWord
      TextFieldClip
      InlineAccel
      InlineCommit
      InlineMotion
      SearchChip
      Everywhere

      def mode : Mode
        case self
        in TreeArrows, TreeEscape, TreeAccel, TreePlain                          then Mode::Tree
        in ReadCommit, ReadMotion                                                then Mode::Read
        in EditorMotion, EditorChords, EditorEscape, RemarkCommit, TodoPairsKeys then Mode::Edit
        in RenameCommit                                                          then Mode::Rename
        in FindCommit, FindKeys                                                  then Mode::Find
        in SearchFilterCommit, SearchFilterKeys                                  then Mode::SearchFilter
        in SearchCommit, SearchKeys                                              then Mode::Search
        in TasksCommit, TasksKeys                                                then Mode::Tasks
        in ViewQueryCommit                                                       then Mode::ViewQuery
        in NoteFindCommit                                                        then Mode::NoteFind
        in FileMenuCommit, FileMenuKeys                                          then Mode::FileMenu
        in FileBrowserCommit, FileBrowserKeys, ExportLinksKeys                   then Mode::FileBrowser
        in SettingsCommit, SettingsKeys                                          then Mode::Settings
        in ThemeEditorCommit, ThemeEditorKeys                                    then Mode::ThemeEditor
        in IconPickerCommit                                                      then Mode::IconPicker
        in LinkPickerCommit                                                      then Mode::LinkPicker
        in RecipeCompleteCommit                                                  then Mode::RecipeComplete
        in VerbValuesCommit                                                      then Mode::VerbValues
        in PopupCommit, PopupKeys                                                then Mode::Popup
        in ContextMenuCommit                                                     then Mode::ContextMenu
        in ViewMenuCommit                                                        then Mode::ViewMenu
        in SectionMenuCommit                                                     then Mode::SectionMenu
        in SpellMenuCommit                                                       then Mode::SpellMenu
        in BellCommit                                                            then Mode::Bell
        in CompositionCommit                                                     then Mode::Composition
        in KeyBindingsCommit, KeyBindingsKeys                                    then Mode::KeyBindings
        in MergePreviewCommit                                                    then Mode::MergePreview
        in MergeEditorCommit, MergeEditorMotion, MergeEditorChords               then Mode::MergeEditor
        in ConflictsCommit, ConflictsKeys                                        then Mode::Conflicts
        in LineConflictCommit, LineConflictKeys                                  then Mode::LineConflict
        in DictionaryCommit, DictionaryKeys                                      then Mode::Dictionary
        in ImportPickCommit, ImportPickKeys                                      then Mode::ImportPick
        in SvgOfferCommit                                                        then Mode::SvgOffer
        in PumlViewCommit                                                        then Mode::PumlView
        in HeldForksCommit                                                       then Mode::HeldForks
        in IdentityCommit, IdentityKeys                                          then Mode::Identity
        in DecorateCommit, DecorateKeys                                          then Mode::Decorate
        in DecoratePanelsKeys                                                    then Mode::DecoratePanels
        in DecorateBindCommit, DecorateBindKeys                                  then Mode::DecorateBind
        in ShaderEditCommit, ShaderEditKeys, ShaderEditName                      then Mode::ShaderEdit
        in ServeCommit, ServeKeys                                                then Mode::Serve
        in TracingCommit, TracingKeys                                            then Mode::Tracing
        in StampKeys                                                             then Mode::Stamp
        in TextFieldKeys, TextFieldWord, TextFieldClip                           then Mode::Field
        in InlineAccel, InlineCommit, InlineMotion                               then Mode::Inline
        in SearchChip                                                            then Mode::Search
        in Everywhere                                                            then Mode::Everywhere
        end
      end
    end

    # A chord is a key plus the modifiers it requires. Modifiers in
    # `ignore` may be held or not. Every other modifier must be up.
    #
    # An exact match would drop chords people press today: the real
    # display measured Ctrl+Shift+E editing, Ctrl+Shift+O opening, Ctrl+Up
    # moving up, Alt+Return creating a sibling and the reading caret's
    # Alt+Right moving right (keys-baseline-b435e100.tsv, on plan 1501).
    record Chord, key : Key, mods : Mods = Mods::None, ignore : Mods = Mods::None do
      def matches?(held : Mods) : Bool
        (held & ~ignore) == mods
      end

      # "accel+shift+Z", for spec failures and the bindings view.
      def to_s(io : IO) : Nil
        Mods.each { |m| io << m.to_s.downcase << '+' if mods.includes?(m) }
        io << key
      end
    end

    # `arm` groups rows that are one `if/elsif` chain: in an arm the first
    # row whose chord is pressed wins, and the rows after it are not
    # tested. Separate arms are separate `if`s, so one frame can fire
    # several, the way two arrows pressed together both move.
    record Binding, chain : Chain, arm : Int32, chord : Chord, action : String,
      trigger : Trigger = Trigger::Press do
      def mode : Mode
        chain.mode
      end
    end

    # The keys one frame holds. The app's adapter reads raylib; a spec's
    # stub reads a script.
    module KeyInput
      abstract def pressed?(key : Key) : Bool
      abstract def repeated?(key : Key) : Bool
      abstract def mods : Mods
    end

    class Keymap
      getter rows : Array(Binding)

      def initialize(@rows : Array(Binding))
        @by_chain = {} of Chain => Array(Array(Binding))
        @rows.each do |row|
          arms = @by_chain[row.chain] ||= [] of Array(Binding)
          arms << [] of Binding if arms.empty? || arms.last.first.arm != row.arm
          arms.last << row
        end
      end

      # Yields each row of `chain` that `input` triggers, arm by arm. The
      # block answers whether it took the row: `true` ends that arm, the
      # way an `elsif` arm that ran ends its chain, and `false` lets the
      # arm's next row be tried, the way an `elsif` whose guard failed
      # does. Returns whether any row was taken.
      #
      # A row's modifiers are tested before its key, and a key is never
      # tested for a row whose modifiers do not match. That matters for
      # `Repeat` rows: `KeyRepeat#repeated?` records the key it was asked
      # about, so asking about a key the chain would not have asked about
      # would move the held-key repeat to it.
      #
      # **A block that answers `false` lets a later row on the SAME key
      # fire.** An `elsif` arm whose key matched always ended its chain,
      # even when its body did nothing. So a guard that should consume
      # the key whatever it decides answers `true` (follow-link, save,
      # the read caret's swallowed rows). Answer `false` only where the
      # old code put the guard in the `elsif` condition, and only when no
      # later row in the arm shares the key: today that is TreeEscape's
      # one row and the editor's body-only note-find and brackets
      # (`keymap_dispatch_spec.cr` pins this, burl-support's break pass).
      #
      # `accept`, when given, drops a row before its key is tested, for a
      # chain several surfaces share where a row applies to only some of
      # them (the inline fields' Home, End, Up and Down). Declining such a
      # row in the block instead would ask `KeyRepeat` about a key this
      # surface never polled, for the reason above.
      def dispatch(chain : Chain, input : KeyInput, accept : Proc(Binding, Bool)? = nil,
                   & : Binding -> Bool) : Bool
        held = input.mods
        took = false
        (@by_chain[chain]? || return false).each do |arm|
          arm.each do |row|
            next if accept && !accept.call(row)
            next unless row.chord.matches?(held)
            next unless row.trigger.repeat? ? input.repeated?(row.chord.key) : input.pressed?(row.chord.key)
            if yield row
              took = true
              break
            end
          end
        end
        took
      end

      # The rows burl ships. The order inside each chain is the order the
      # `update_*` method polled its keys in before the table existed, and
      # `keymap_dispatch_spec.cr` holds it to the inventory.
      def self.default : Keymap
        Keymap.new(DefaultRows.build)
      end
    end

    # Building the default table, one chain per method.
    module DefaultRows
      A = Mods::Accel
      S = Mods::Shift
      L = Mods::Alt
      N = Mods::None

      def self.build : Array(Binding)
        rows = [] of Binding
        tree_arrows(rows)
        tree_escape(rows)
        tree_accel(rows)
        tree_plain(rows)
        read_commit(rows)
        read_motion(rows)
        editor_motion(rows)
        editor_chords(rows)
        editor_commits(rows)
        dialogs(rows)
        fields(rows)
        everywhere(rows)
        rows
      end

      # `App#update_after_layout`, before any mode's keys: Accel+Q quits from
      # every mode (#579). Shift and Alt are not read, as the old poll did
      # not read them (plan 1501 slice 3-1, burl-coordinator's ruling 4).
      private def self.everywhere(rows)
        row rows, Chain::Everywhere, 0, Key::Q, "quit", A, S | L
      end

      private def self.row(rows, chain, arm, key, action, mods = N, ignore = N, trigger = Trigger::Press)
        rows << Binding.new(chain, arm, Chord.new(key, mods, ignore), action, trigger)
      end

      # update_tree's arrows. Alt turns Up and Down into a reorder and
      # Left into `nav-back`. Accel and Shift are not checked, so Ctrl+Up
      # moves up (inventory clash 4). `nav-back` is the one arrow that
      # does not repeat: a held key would unwind the whole history.
      private def self.tree_arrows(rows)
        c = Chain::TreeArrows
        r = Trigger::Repeat
        row rows, c, 0, Key::Up, "reorder-up", L, A | S, r
        row rows, c, 0, Key::Up, "up", N, A | S, r
        row rows, c, 1, Key::Down, "reorder-down", L, A | S, r
        row rows, c, 1, Key::Down, "down", N, A | S, r
        row rows, c, 2, Key::Left, "nav-back", L, A | S
        row rows, c, 2, Key::Left, "left", N, A | S, r
        row rows, c, 3, Key::Right, "right", N, A | S | L, r
        # PgUp and PgDn page the RUN bar's accept panel while it is open
        # (plan 430 slice 4a, F3), and do nothing otherwise.
        row rows, c, 4, Key::PageUp, "recipe-accept-page-up", N, A | S | L, r
        row rows, c, 5, Key::PageDown, "recipe-accept-page-down", N, A | S | L, r
      end

      # update_tree's Escape. It dispatches only while one of the states
      # the method enumerates is up; with none, Escape stays a no-op.
      private def self.tree_escape(rows)
        row rows, Chain::TreeEscape, 0, Key::Escape, "escape", N, A | S | L
      end

      # update_tree's Accel chain: one `elsif`, so one action a frame.
      # Only Z, C and F read Shift, so Ctrl+Shift+E edits and
      # Ctrl+Shift+O opens. Alt is never read.
      #
      # Most chords here are "go to that surface", kept together so the
      # keyboard model reads in one place. A per-note verb keeps its
      # chord even with a menu row (Icon..., #130), on the rule F2 set
      # for Rename: a chord is for the person who knows the verb exists,
      # and a menu row is how anyone finds out.
      private def self.tree_accel(rows)
        c = Chain::TreeAccel
        row rows, c, 0, Key::Z, "undo", A, L
        row rows, c, 0, Key::Z, "redo", A | S, L
        row rows, c, 0, Key::Y, "redo", A, S | L
        row rows, c, 0, Key::E, "edit-body", A, S | L
        # #476: copies a reading-view selection's source, under the one
        # `"copy"` verb every mode names. With Shift, Copy reference > as
        # embed (plan 188 slice 4, Paul 2026-10-06).
        row rows, c, 0, Key::C, "copy", A, L
        row rows, c, 0, Key::C, "copy-note-ref-embed", A | S, L
        row rows, c, 0, Key::Comma, "settings", A, S | L
        # The icon picker (ADR-0023 §4, #123).
        row rows, c, 0, Key::I, "icon", A, S | L
        # Find in the open note, from the tree and the reading view alike
        # (plan 410 slice 2). Ctrl-K, which mockup rev 2 drew, is
        # deliberately not an alias (docs/design/app/tree-input.md#ctrl-f-find).
        # With Shift, the search drawer: Sublime's "Find in Files" chord,
        # ratified by Paul 2026-09-10 (#496).
        row rows, c, 0, Key::F, "note-find", A, L
        row rows, c, 0, Key::F, "search", A | S, L
        # Open a note by title or number (plan 410 slice 3). Paul chose G
        # over the recommended P on 2026-10-11, so go-to-line needs
        # another key.
        row rows, c, 0, Key::G, "find", A, S | L
        # The task list (#180); the same chord in `#update_tasks` closes
        # it (docs/design/app/tree-input.md#ctrl-t-tasks).
        row rows, c, 0, Key::T, "tasks", A, S | L
        # Note ids in the tree (#354). J because no common editor or macOS
        # chord claims it: Cmd+H hides the app, W closes, P prints, B and
        # U are bold and underline, L is go-to-line and R reloads.
        row rows, c, 0, Key::J, "note-ids-toggle", A, S | L
        # Collapse all (DESK-TREENAV, plan 285): Accel+Shift+M, M for
        # "minimize the tree". Not K: Accel+K is deliberately unbound (see
        # Find above) and the specs use it as the chord a person rebinds
        # something to, so a default row on it or its Shift form would
        # make those examples about this row instead of the rebinding.
        row rows, c, 0, Key::M, "tree-collapse-all", A | S, L
        # The file verbs the mockup's keyboard model gives a chord
        # (frame 7). The File menu calls the same actions.
        row rows, c, 0, Key::S, "save", A, S | L
        row rows, c, 0, Key::O, "open-database", A, S | L
        row rows, c, 0, Key::N, "new-database", A, S | L
        # The next open question or task in the note, and the previous
        # (plan 1501, NEXTACTION; `app_next_action.cr`).
        row rows, c, 0, Key::RightBracket, "next-action", A, S | L
        row rows, c, 0, Key::LeftBracket, "prev-action", A, S | L
      end

      # update_tree's plain chain, the `else` of the Accel chain: Accel
      # must be up. Alt is never read, so Alt+Return creates a sibling.
      private def self.tree_plain(rows)
        c = Chain::TreePlain
        # Shift+Enter is "new child" (mockup frame 7).
        row rows, c, 0, Key::Enter, "create-sibling", N, L
        row rows, c, 0, Key::Enter, "create-child", S, L
        row rows, c, 0, Key::Delete, "delete", N, S | L
        row rows, c, 0, Key::Backspace, "delete", N, S | L
        row rows, c, 0, Key::Tab, "indent", N, L
        row rows, c, 0, Key::Tab, "outdent", S, L
        row rows, c, 0, Key::F2, "rename", N, S | L
        # `app_file_menu.cr` says why F10 opens the File menu rather than
        # a clickable "File" label in the tree pane.
        row rows, c, 0, Key::F10, "file-menu", N, S | L
      end

      # update_read_keys' first arm: Escape and Enter, whatever the
      # modifiers, taken before the matrix check.
      private def self.read_commit(rows)
        c = Chain::ReadCommit
        any = A | S | L
        row rows, c, 0, Key::Escape, "escape", N, any
        row rows, c, 0, Key::Enter, "read-edit", N, any
        row rows, c, 0, Key::KpEnter, "read-edit", N, any
      end

      # update_read_keys' motions. Shift extends and Accel moves a word,
      # on Left and Right only. Alt is never read, so Alt+Right moves right.
      private def self.read_motion(rows)
        c = Chain::ReadMotion
        r = Trigger::Repeat
        p = Trigger::Press
        row rows, c, 0, Key::Left, "read-word-left", A, L, r
        row rows, c, 0, Key::Left, "read-extend-word-left", A | S, L, r
        row rows, c, 0, Key::Left, "read-left", N, L, r
        row rows, c, 0, Key::Left, "read-extend-left", S, L, r
        row rows, c, 1, Key::Right, "read-word-right", A, L, r
        row rows, c, 1, Key::Right, "read-extend-word-right", A | S, L, r
        row rows, c, 1, Key::Right, "read-right", N, L, r
        row rows, c, 1, Key::Right, "read-extend-right", S, L, r
        row rows, c, 2, Key::Up, "read-up", N, A | L, r
        row rows, c, 2, Key::Up, "read-extend-up", S, A | L, r
        row rows, c, 3, Key::Down, "read-down", N, A | L, r
        row rows, c, 3, Key::Down, "read-extend-down", S, A | L, r
        row rows, c, 4, Key::Home, "read-home", N, A | L, p
        row rows, c, 4, Key::Home, "read-extend-home", S, A | L, p
        row rows, c, 5, Key::End, "read-end", N, A | L, p
        row rows, c, 5, Key::End, "read-extend-end", S, A | L, p
        # The accept panel pages from the reading caret too, as from the
        # tree (`tree_arrows` says why): the panel can be open in any mode.
        row rows, c, 6, Key::PageUp, "recipe-accept-page-up", N, A | S | L, r
        row rows, c, 7, Key::PageDown, "recipe-accept-page-down", N, A | S | L, r
      end

      # update_editor_motion: independent `if`s, one arm per key. The
      # `editor-*` actions act on whichever editor has the keys: the body,
      # the guidance box or a remark (`App#input_editor`).
      #
      # - Alt+Left is `nav-back` in the editor too (D7, ticket #1): after
      #   following a link from the editor, back is the common case. It
      #   is tried before the Left motion and ends that arm on the frame
      #   it goes down, so the two never both fire. A held Alt+Left then
      #   moves the caret, as it always has.
      # - Accel+Left and Accel+Right move a word (#258), and come before
      #   the plain motion so a word move is not also a character move.
      #   They are named actions because `word-left`'s router
      #   (`app_text_field.cr`) needs a name to reach.
      # - Up, Down, Home and End are wrap-aware (tickets #9 and #42).
      # - Enter needs Accel up: Accel+Enter is follow-link, and would
      #   otherwise split the line and jump.
      # - Tab and Shift+Tab indent lines (#187). Tab is bound in the tree,
      #   Find, Tasks and a table cell too, each only in its own mode;
      #   `table_cell_spec.cr` holds the cell's case.
      # - The motions and both deletions repeat while held (#32). Enter
      #   and Tab do not: a held key inserting 25 a second is nobody's
      #   gesture.
      private def self.editor_motion(rows)
        c = Chain::EditorMotion
        r = Trigger::Repeat
        p = Trigger::Press
        row rows, c, 0, Key::Left, "nav-back", L, A | S
        row rows, c, 0, Key::Left, "word-left", A, L, r
        row rows, c, 0, Key::Left, "select-word-left", A | S, L, r
        row rows, c, 0, Key::Left, "editor-left", N, L, r
        row rows, c, 0, Key::Left, "editor-extend-left", S, L, r
        row rows, c, 1, Key::Right, "word-right", A, L, r
        row rows, c, 1, Key::Right, "select-word-right", A | S, L, r
        row rows, c, 1, Key::Right, "editor-right", N, L, r
        row rows, c, 1, Key::Right, "editor-extend-right", S, L, r
        row rows, c, 2, Key::Up, "editor-up", N, A | L, r
        row rows, c, 2, Key::Up, "editor-extend-up", S, A | L, r
        row rows, c, 3, Key::Down, "editor-down", N, A | L, r
        row rows, c, 3, Key::Down, "editor-extend-down", S, A | L, r
        row rows, c, 4, Key::Home, "editor-home", N, A | L, p
        row rows, c, 4, Key::Home, "editor-extend-home", S, A | L, p
        row rows, c, 5, Key::End, "editor-end", N, A | L, p
        row rows, c, 5, Key::End, "editor-extend-end", S, A | L, p
        row rows, c, 6, Key::Enter, "newline", N, S | L
        row rows, c, 7, Key::Tab, "indent-lines", N, A | L
        row rows, c, 7, Key::Tab, "outdent-lines", S, A | L
        row rows, c, 8, Key::Backspace, "editor-delete-backward", N, A | S | L, r
        row rows, c, 9, Key::Delete, "editor-delete-forward", N, A | S | L, r
        # PgUp and PgDn page the RUN bar's accept panel while it is open,
        # as in the tree and the reading caret; the editor has no paging
        # of its own for them to take from.
        row rows, c, 10, Key::PageUp, "recipe-accept-page-up", N, A | S | L, r
        row rows, c, 11, Key::PageDown, "recipe-accept-page-down", N, A | S | L, r
      end

      # update_editor_chords' Accel chain: one `elsif`. Only Z and F read
      # Shift; Accel+Shift+F falls through to nothing.
      private def self.editor_chords(rows)
        c = Chain::EditorChords
        row rows, c, 0, Key::Z, "editor-undo", A, L
        row rows, c, 0, Key::Z, "editor-redo", A | S, L
        row rows, c, 0, Key::F, "note-find", A, L
        row rows, c, 0, Key::Y, "editor-redo", A, S | L
        row rows, c, 0, Key::A, "select-all", A, S | L
        row rows, c, 0, Key::C, "copy", A, S | L
        row rows, c, 0, Key::X, "cut", A, S | L
        row rows, c, 0, Key::V, "paste", A, S | L
        row rows, c, 0, Key::Enter, "follow-link", A, S | L
        row rows, c, 0, Key::D, "editor-select-next", A, S | L
        row rows, c, 0, Key::S, "save", A, S | L
        row rows, c, 0, Key::RightBracket, "next-action", A, S | L
        row rows, c, 0, Key::LeftBracket, "prev-action", A, S | L
      end

      # The editors' other keys, each polled before the motions and chords.
      # Escape unwinds one layer: the body's pairs panel, then extra
      # carets, then the editor itself (`App#editor_escape!`). The remark
      # box commits on Accel+Enter, and the todo.txt pairs field commits
      # on Enter.
      private def self.editor_commits(rows)
        row rows, Chain::EditorEscape, 0, Key::Escape, "editor-escape", N, A | S | L
        row rows, Chain::RemarkCommit, 0, Key::Enter, "remark-commit", A, S | L
        row rows, Chain::TodoPairsKeys, 0, Key::Enter, "todo-pairs-commit", N, S | L
      end
    end
  end
end

require "./keymap_dialogs"
require "./keymap_text"
require "./keymap_fields"
require "./keymap_layer"
