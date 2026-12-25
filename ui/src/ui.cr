# #569, ADR-0049 (v-a): FIRST, so the main thread is recorded before any
# File.open of ours can run. See `StickyMain`.
require "./burl_ui/sticky_main"
require "raylib-cr"
require "raylib-cr/raygui"
require "burl-backend/burl"
# #520 only, and NOT from `burl-backend/burl`: it is the one thing in
# that tree that pulls in `socket`, and `burl-mcp` performs no handoff.
# `serve` and `discovery` are kept out of the base graph for the same
# reason, asserted in their specs rather than assumed.
require "burl-backend/burl/instance"
require "./burl_ui/version"
require "./burl_ui/early_flags"
require "./burl_ui/layout"
require "./burl_ui/window_clamp"
require "./burl_ui/window_raise"
require "./burl_ui/minimized_floor"
# Beside `layout.cr` rather than beside the surfaces, and for the same
# reason: both are Clay-facing leaves that name no `App`. `layout.cr`
# asks Clay where things go, `clay_render.cr` executes what Clay emits.
# `app.cr` requires it on its own account too, since `App` includes
# `ClayRender::Target`.
require "./burl_ui/clay_render"
require "./burl_ui/external_write"
require "./burl_ui/script_schedule"
require "./burl_ui/hold_lock"
require "./burl_ui/scenario_seed"
require "./burl_ui/burl_url"
require "./burl_ui/local_address"
require "./burl_ui/note_locator"
require "./burl_ui/trace_install"
require "./burl_ui/note_link_refusal"
require "./burl_ui/mac_open"
require "./burl_ui/demo_seed"
require "./burl_ui/fonts"
require "./burl_ui/note_ref"
require "./burl_ui/clipboard"
require "./burl_ui/platform"
require "./burl_ui/frame_log"
require "./burl_ui/frame_pin"
require "./burl_ui/external_links"
require "./burl_ui/crash_report"
require "./burl_ui/app"
require "./burl_ui/app_parts"
# #394. `app_serve.cr` carries its own `require "burl-backend/burl/serve"`
# at its top -- the deliberate reversal of ADR-0034 §6, done the way that
# section's own comment in `backend/src/burl/serve.cr` asked for ("a
# clear require, not something buried"), on `cli.cr`'s own precedent of
# keeping that require beside the file that uses it rather than hoisting
# it here. See `app_serve.cr`'s header for what it means and ADR-0034
# §6's 2026-09-06 amendment for the guarantee it narrows.
require "./burl_ui/app_serve"
require "./burl_ui/app_serve_code"
require "./burl_ui/app_code_uses"
require "./burl_ui/app_serve_sign"
require "./burl_ui/app_discovery"
require "./burl_ui/app_discovery_fixtures"

# #563 S6b's Tracing panel, on `app_serve`'s terms: the settings
# popup strip is the door into it, and every `app_*.cr` is required from
# here. It lived in `app_settings.cr` while S6b and the
# span-instrumentation slice were in parallel worktrees, because this
# file was the other lane's -- moved here at the merge, which is what
# the paragraph it carried asked for.
require "./burl_ui/app_tracing"
require "./burl_ui/app_rich_text"
require "./burl_ui/app_guidance"
require "./burl_ui/app_guidance_wrap"
require "./burl_ui/app_guidance_markdown"
require "./burl_ui/app_guidance_waiting"
require "./burl_ui/app_reflow"
require "./burl_ui/app_code"
require "./burl_ui/app_todo_context"
require "./burl_ui/app_read_only"
require "./burl_ui/app_held_open"
require "./burl_ui/app_write_queue"
require "./burl_ui/app_replaced"
require "./burl_ui/app_script_other"

# The entrypoint: env vars, window setup, and the frame loop's own
# begin/end-drawing bracket. Everything else -- state, input, drawing,
# the render-harness manifest -- lives in `Burl::UI::App` and its
# reopened-class files (`burl_ui/app_actions.cr`,
# `burl_ui/app_script.cr`, `burl_ui/app_draw.cr`,
# `burl_ui/app_text_field.cr`, `burl_ui/app_body.cr`,
# `burl_ui/app_structured_view.cr`, `burl_ui/app_markdown.cr`,
# `burl_ui/app_markdown_tasks.cr`,
# `burl_ui/app_todotxt.cr`, `burl_ui/app_settings.cr`,
# `burl_ui/app_theme_editor.cr`,
# `burl_ui/app_footer.cr`, `burl_ui/app_context_pane.cr`,
# `burl_ui/app_attachments.cr`,
# `burl_ui/app_empty_state.cr`, `burl_ui/app_find.cr`,
# `burl_ui/app_manifest.cr`, `burl_ui/app_context_menu.cr`,
# `burl_ui/app_rich_text.cr`, `burl_ui/app_reflow.cr`,
# `burl_ui/app_code.cr`, `burl_ui/app_todo_context.cr`,
# `burl_ui/app_crash.cr`),
# split apart specifically because Crystal does not share
# top-level local variables across `require`d files (checked, not
# assumed) -- the ~15 loose locals this file used to hold (`mode`,
# `tree`, `body_editor`, `splitter`, the autosavers, ...) had nowhere
# else to go otherwise.

# The flags this binary takes, all handled before anything else happens
# -- before the window, before the database, before raylib is touched at
# all. `--svg-worker` and `--version` are `EarlyFlags`' (early_flags.cr);
# `--help` is here, since its text names this app's shortcuts.
#
# Deliberately hand-rolled rather than OptionParser: flags that print and
# exit are not an option *parser*, they are string comparisons, and every
# other knob here is an env var by design (see `BURL_UI_SCREENSHOT` below
# for why -- test hooks, not UI).
Burl::UI::EarlyFlags.handle!(ARGV)

if ARGV.includes?("--help") || ARGV.includes?("-h")
  puts <<-USAGE
    burl-ui #{Burl::UI::VERSION} -- a tree/outline personal knowledge base

    Usage: burl-ui [FILE.burl]

    With a FILE, burl works against it directly, creating and seeding it
    with a small demo tree if it does not exist yet. With no FILE, burl
    opens an in-memory database that is never written anywhere on its
    own: ☰ > Save as... gives it a file and carries on editing there, so
    an in-memory session can become a real one at any point.
    Pass a path to work against a real file from the start.

      -v, --version   print the version and exit
      -h, --help      print this and exit

    Keys: F10 or the footer's menu button opens the menu, #{Burl::UI::ACCEL}-F find in the note, #{Burl::UI::ACCEL}-G go to a note by title or number, Shift-#{Burl::UI::ACCEL}-F search, #{Burl::UI::ACCEL}-, settings, #{Burl::UI::ACCEL}-S save, click the body text to place a caret in it and Escape to return to the tree.
    USAGE
  exit 0
end

# The crash artifact (ticket #312). burl used to leave nothing behind
# when it died: the one diagnosable crash on record was diagnosable only
# because that machine launches burl from a `.desktop` file, so systemd
# caught stderr. From a terminal that output dies with the terminal.
#
# **`at_exit` rather than a `begin`/`rescue` around this whole file**,
# which is what the ticket's "catch, write, flush" reads as. Crystal
# hands an `at_exit` handler the unhandled exception that is ending the
# process (`Crystal::AtExitHandlers.run status, exception`), and it runs
# it *before* the runtime prints `Unhandled exception:` to stderr. So
# this gets the ticket's ordering -- artifact written before anything
# else is attempted -- for free, keeps the existing stderr dump exactly
# as it is (the journal line that made #311 diagnosable still appears),
# and does not re-indent 250 lines of this file into a `begin` block,
# where the diff would hide the change inside a whitespace pass.
#
# Registered *here*, before the database is opened, on purpose: opening
# the `.burl` is itself a place burl has crashed (#311's is a
# `SQLite3::Exception`), and a handler installed after that point could
# not report the one crash that has actually happened. `crash_app` is
# nil until there is an `App`, which is exactly what the report should
# say for a crash that early.
#
# Nothing here draws. A dialog after an unhandled exception in a raylib
# app means a GL context that may not have survived the fault, and it
# would be taking the report down with it; the file plus the two stderr
# lines `CrashReport.write!` prints is the whole announcement. See the
# note on `Platform::URL_SCHEMES` in `crash_report.cr`'s neighbours for
# why nothing tries to *open* the file either -- burl refuses `file:`
# URLs so a note body cannot make it launch things, and quietly growing
# a second launcher for burl's own files would make that restriction
# look negotiable to whoever reads it next.
crash_app = nil.as(Burl::UI::App?)
at_exit do |_status, unhandled|
  if unhandled
    # The context is best-effort and separately rescued: reading it
    # touches only ivars (see `App#crash_context`), but this runs while
    # something has already gone wrong, and a report with no state table
    # is worth far more than no report. `write!` itself never raises.
    context = begin
      crash_app.try(&.crash_context)
    rescue
      nil
    end
    Burl::UI::CrashReport.write!(unhandled, context)
  end
end

# The `.burl` this run starts against, or nil for "none yet".
#
# A path on the command line is still how a run normally begins (there is
# a picker too, File > Open database). What changed is the *absence* of
# one: burl used to fall back to a demo file in the temp directory and
# seed it, so a first-time user's very first launch showed six notes
# about burl instead of their own empty database, and the empty-state
# screen docs/design/mockups.html rev 2 frame 6 specifies -- along with
# the footer's `no file - in-memory` / `unsaved -- never written`, both
# written and specced when the footer landed -- was a state no run could
# reach. Launched with nothing, burl now opens with nothing: a real,
# usable, never-written database (`Burl::Database.in_memory`).
#
# The demo seed stays exactly where it was for a *named* path that does
# not exist yet. That is not inertia: `ui/spec/render/harness.sh` hands
# every scenario a fresh nonexistent `.burl`, and the demo tree is the
# fixture every committed golden was recorded against. `burl-ui
# /tmp/anything.burl` is still the one-liner that gets it.
# **`ARGV[0]` is a path, a `file://` URL, or a `burl://` URL (#520),**
# and the second of those is not optional once the first exists.
#
# `assets/burl.desktop` registers `x-scheme-handler/burl` as of #520,
# and a desktop entry that handles a scheme must use `%u` rather than
# `%f`. `%u` is what changes this line: with `%f` a file manager hands
# over a plain path, and with `%u` it hands over `file:///home/...`.
# So adding the scheme to the entry that already had `MimeType=`
# would have broken the file-type association v1.46.1 landed --
# double-clicking a `.burl` would arrive here as a URL and be
# `File.expand_path`ed into a directory called `file:`. Unwrapping it
# is the other half of that change, not a nicety.
#
# `burl://open/<path>` resolves to the same thing a path argument
# always did, which is the whole reason the verb is deliverable
# without any IPC: by the time this line is done, the rest of the
# program cannot tell how the path arrived.
#
# `burl://note/<id>` is a different shape -- it addresses a note
# *inside* a database and names no file -- so it cannot answer "what
# should I open" by itself. Paul's ruling (#520, 2026-09-25) is the
# order it is answered in, in the `OpenNote` arm below: a running burl
# whose notebook holds the note; else a new window on the recent
# notebook that holds it, at the note; else an empty window saying no
# recent notebook does. **An existing window is never switched to
# another file** -- "so we don't pollute the old instance".
#
# `burl://import/<host>/<token>` is a third shape, and it is not in the
# `case` below at all: it is delivered to a running burl before `.parse`
# is asked (#520 S2, the block directly under this comment says why).
argument = ARGV[0]?
path = nil.as(String?)

# An EMPTY argument is refused, not expanded. `File.expand_path("")` is
# the current directory, and `Database.open` on a directory died with
# `DB::ConnectionRefused` before the App existed, leaving a crash report
# that named no database. A launcher with an empty `%u` reaches this, as
# a demo script did in #520. It is refused the way an unreadable
# `burl://` link is: a sentence and exit 1. No argument at all still
# means an untitled notebook.
if argument && argument.empty?
  STDERR.puts "burl: the argument is empty, so it names no file to open."
  STDERR.puts "  Pass a .burl path, or no argument for an untitled notebook."
  exit 1
end

# #520 S2: an import link is handed to a running burl rather than opened
# here, and it is handled BEFORE `.parse` because `.parse` answers nil
# for a link naming this machine -- which, falling into the path branch
# below, used to become `Database.create("<cwd>/burl:/import/...")` and
# crash with "unable to open database file". That is what clicking the
# serve page's own link on the serving machine did.
#
# Delivered whole, as `import <url>`, to the most recently opened burl
# (`Instance.deliver_to_most_recent`, Paul's fork A -- a deliberate
# guess). The receiving burl does every refusal, same-machine included,
# in its own panel where a person can see it; a browser-launched
# process's stderr is read by nobody.
#
# When no burl answers, this one starts with no notebook and the link is
# kept for `App#arrive_cold_import_link!` once the app exists (#520 S3):
# the picker, or the same-machine refusal in the footer of an empty
# window. Paul's ruling 1 -- "launch, then let the person pick".
cold_import_link = nil.as(String?)
if argument && Burl::UI::BurlUrl.import_source(argument)
  delivered = begin
    Burl::Instance.deliver_to_most_recent("import #{argument}")
  rescue Burl::Instance::Error
    false
  end
  exit 0 if delivered
  cold_import_link = argument
  argument = nil
end

# #520: a `burl://note/` link this process opened a notebook for, followed
# once the app exists; or one no recent notebook holds, said in its footer.
note_link_to_follow = nil.as(String?)
unheld_note_link = nil.as(String?)
# Or one that names a notebook here which does not have the note yet.
missing_note_link = nil.as(String?)

if argument
  case request = Burl::UI::BurlUrl.parse(argument)
  when Burl::UI::BurlUrl::OpenDatabase
    candidate = File.expand_path(request.path.starts_with?('/') ? request.path : "/#{request.path}")
    # Both conditions are the caller's, as `burl_url.cr` says: it
    # answers what the URL asks for and never whether the answer is
    # available. Refusing loudly on stderr and exiting non-zero,
    # because a link that silently opened an empty untitled database
    # would look exactly like a link that worked.
    if !File.exists?(candidate)
      STDERR.puts "burl: #{argument.inspect}"
      STDERR.puts "  no such file: #{candidate.inspect}"
      STDERR.puts "  burl://open/ opens a database that is already there; it never creates one."
      exit 1
    elsif !Burl::Database.database_file?(candidate)
      STDERR.puts "burl: #{argument.inspect}"
      STDERR.puts "  not a burl database: #{candidate.inspect}"
      STDERR.puts "  Checked by reading its header, so the file has not been touched."
      exit 1
    end
    path = candidate
  when Burl::UI::BurlUrl::OpenNote
    # 1. A running burl whose notebook holds the note. Each listener vets
    #    `note <url>` against the file it has open and declines (`NAK`)
    #    otherwise, so the newest-first walk reaches the holder rather
    #    than the most recent. The integer form names no notebook and is
    #    accepted by any burl, so it goes to the most recent, as an
    #    import link does.
    #
    #    A burl that does not answer in time is not a burl that declined:
    #    it may be the holder, busy. `.deliver_note` retries it once and
    #    reports it in `busy`, and 2. and 3. below then refuse rather than
    #    open a window beside it (the seat's finding on N2).
    delivery = begin
      Burl::Instance.deliver_note("note #{argument}")
    rescue Burl::Instance::Error
      Burl::Instance::NoteDelivery.new(false, [] of Burl::Instance::BusySocket)
    end
    exit 0 if delivery.taken
    busy_note_holder = ->(notebook : String) do
      socket = (Burl::Instance.socket_path_for(notebook) rescue "")
      delivery.busy.any? { |b| b.path == socket }
    end
    unless stable_id = request.target.note_stable_id
      # A running burl that did not answer is "not answering", as the
      # stable-id branch below says it, never "no burl is running" (#577).
      if outcome = Burl::UI::NoteLinkRefusal.unnamed_outcome(delivery.busy)
        Burl::UI::NoteLinkRefusal.report!(argument, request.target.note_id.to_s, outcome,
          delivery.busy, nil, Burl::UI::Settings.load)
      else
        STDERR.puts "burl: #{argument.inspect}"
        STDERR.puts "  burl://note/<number> names no notebook, and no burl is running to resolve it in."
      end
      exit 1
    end
    # 2. The recent notebook that holds it, in a new window, at the note.
    # 3. Neither: an empty window, and the footer says so (the approved
    #    frame, 2026-09-25). A browser-launched process's stderr is read
    #    by nobody, so the window is the refusal.
    found = Burl::UI::NoteLocator.find(Burl::UI::Settings.load.existing_recent_paths, stable_id)
    if found && busy_note_holder.call(found)
      # The notebook that holds it is open in a burl that did not answer.
      # A second window on it is the one outcome Paul ruled out, so this
      # refuses instead -- on stderr only for now; a visible refusal is
      # an on-screen state, and Paul ruled "trace and log" (2026-09-25).
      Burl::UI::NoteLinkRefusal.report!(argument, stable_id, Burl::UI::NoteLinkRefusal::HOLDER_BUSY,
        delivery.busy, found, Burl::UI::Settings.load)
      exit 1
    elsif found
      path = found
      note_link_to_follow = argument
    elsif delivery.busy.empty? && (hint = request.target.notebook_hint) &&
          (home = Burl::UI::NoteLocator.find_notebook(Burl::UI::Settings.load.existing_recent_paths,
            hint, Burl::Serve::SyncRecord.new))
      # No notebook holds the note, and the link names one: the window that
      # has it open, or else that file in a new window.
      taken = begin
        Burl::Instance.deliver_note("note #{argument}#{Burl::UI::NoteRef::HOME_SUFFIX}").taken
      rescue Burl::Instance::Error
        false
      end
      exit 0 if taken
      path = home
      missing_note_link = argument
    elsif !delivery.busy.empty?
      # No recent notebook holds it, but a running burl did not answer and
      # may be holding it in a notebook the recents do not list. "No
      # recent notebook holds this note" would then be a claim nobody
      # checked, so this refuses the same way.
      Burl::UI::NoteLinkRefusal.report!(argument, stable_id, Burl::UI::NoteLinkRefusal::MAYBE_HELD_BUSY,
        delivery.busy, nil, Burl::UI::Settings.load)
      exit 1
    else
      # The empty window an earlier such link opened takes this one too.
      taken = begin
        Burl::Instance.deliver_note("note #{argument}#{Burl::UI::NoteRef::UNHELD_SUFFIX}").taken
      rescue Burl::Instance::Error
        false
      end
      exit 0 if taken
      unheld_note_link = argument
    end
  else
    # A `burl://` URL that did not parse is REFUSED, never taken as a
    # path (#520 S2): expanded, it named a file under a directory called
    # `burl:` that does not exist, and `Database.create` crashed on it.
    if argument.starts_with?(Burl::UI::BurlUrl::SCHEME)
      STDERR.puts "burl: #{argument.inspect}"
      STDERR.puts "  #{Burl::UI::App::PULL_UNREADABLE_LINK}"
      exit 1
    end
    # Not one of ours. A `file://` URL is what a file manager hands a
    # `%u` entry for an ordinary double-click, so it is unwrapped back
    # into the path it always was; anything else is taken verbatim,
    # exactly as before #520.
    #
    # Two arguments here name no file, and both crashed before the App
    # existed, leaving a crash report, just as the empty argument above
    # did. `file://` with no host and no path is handed back unchanged by
    # `strip_file_scheme`, then expanded to `<cwd>/file:`, which does not
    # exist. A directory -- `.`, or `file:///`, which unwraps to `/` --
    # reached `Database.open` and died with `DB::ConnectionRefused`. Both
    # are refused in the empty argument's shape. (`burl://open/<dir>` is
    # refused earlier, by its own arm, as not a burl database.)
    if argument == Burl::UI::BurlUrl::FILE_SCHEME
      STDERR.puts "burl: #{argument} has no path, so it names no file to open."
      STDERR.puts "  Pass a .burl path, or no argument for an untitled notebook."
      exit 1
    end
    path = File.expand_path(Burl::UI::BurlUrl.strip_file_scheme(argument))
    if File.directory?(path)
      STDERR.puts "burl: #{path.inspect} is a directory, so it names no file to open."
      STDERR.puts "  Pass a .burl path inside it, or no argument for an untitled notebook."
      exit 1
    end
  end
end

# #520's second slice: hand off to a burl that already has this file
# open, rather than opening a second window on it.
#
# `63209d89` enumerated the four outcomes of a click and named this the
# **only defective one** -- the data layer tolerates two windows on one
# `.burl` (the lock is off the file and `concurrency_spec.cr` specs two
# writers waiting), so it was untidy rather than dangerous. It is still
# the wrong answer to "open this", which is a request to *see* it.
#
# ## Only for a file that is already there
#
# `Burl::Instance` keys its socket on the file's device and inode
# (`Instance.identity`), so there is nothing to key on until the file
# exists. That is not a limitation worth working around: the three other
# cases all end with this process owning a window anyway. A path burl is
# about to *create* has no running holder by definition.
#
# ## A harness run must never hand off, and the guard is DERIVED
#
# A handoff exits this process. A run that was asked for a *screenshot*
# and handed off instead would leave the harness **no PNG and a green
# exit** -- #205's shape and #233's shape, and the one failure class this
# repo has decided it will not tolerate.
#
# **The first draft of this guard was an opt-out (`BURL_UI_NO_HANDOFF`)
# that `harness.sh` would have had to set, and it did not set it** --
# measured, not supposed: that invocation exports twelve `BURL_UI_*`
# variables and this was not among them, because it did not exist until
# today. So as first written, every render scenario was one path
# collision away from a silent green.
#
# An opt-out a harness must remember is the escape hatch #205 spent a
# ticket removing: the next scenario inherits it by copying its
# neighbour, and the failure mode is silence. **So the predicate reads
# what MAKES a run a harness run rather than what somebody remembered to
# add.** `BURL_UI_SCREENSHOT` and `BURL_UI_SCRIPT` are set on every
# scenario and on no real launch; a scenario author cannot omit them,
# because omitting them is not writing a scenario.
#
# `BURL_UI_NO_HANDOFF` survives as a belt for a human driving the binary
# by hand. It is not the braces.
#
# ## And the absence is loud rather than green
#
# Skipping the handoff is not enough on its own: it makes the *common*
# case right and says nothing about the case where a harness run really
# does meet a live holder. That one exits **1** with a sentence, because
# a scenario that quietly screenshotted a second window while another
# burl held the file would be a frame nobody could explain later.
#
# `.holder?` is a ping that is acked and never queued, so asking cannot
# raise the very window this is refusing to raise.
harness_run = ENV["BURL_UI_SCREENSHOT"]?.presence || ENV["BURL_UI_SCRIPT"]?.presence

if path && File.exists?(path) && !ENV["BURL_UI_NO_HANDOFF"]?.presence
  # The socket path is capped at 107 bytes by the kernel and sits under
  # a cache directory the person controls, so on a deep enough
  # `XDG_CACHE_HOME` there is nowhere to put it. Everything below then
  # degrades to burl's behaviour before the handoff existed -- correct,
  # and **not silent**.
  #
  # One line, once per launch, naming the path and the limit. A feature
  # that is quietly unavailable is how this project loses days: #205's
  # scenario with no `.rules` reported `ok` forever, #233's probe
  # announced the opposite of what it found, and this branch's own first
  # harness guard would have exited 0 with no screenshot. Each was a
  # correct state that said nothing.
  # **`addressable?` stays the one predicate.** Recomputing the length
  # test here to decide whether to print would be two notions of "can
  # this be addressed" -- the defect this file's `Instance.identity`
  # exists to have fixed, reintroduced in the message about it. The path
  # is fetched only to *name* it, and best-effort: `socket_path_for`
  # resolves the file, which can fail for the same reasons
  # `addressable?` answers false.
  unless Burl::Instance.addressable?(path)
    socket = begin
      Burl::Instance.socket_path_for(path)
    rescue File::Error
      nil
    end
    STDERR.puts "burl: no handoff for this file. A burl:// link will open a second window"
    STDERR.puts "  rather than raising this one; everything else works normally."
    if socket
      STDERR.puts "  Its socket path is #{socket.bytesize} bytes and the kernel's limit is " \
                  "#{Burl::Instance::SOCKET_PATH_MAX}:"
      STDERR.puts "    #{socket}"
      STDERR.puts "  A shorter XDG_CACHE_HOME restores it."
    end
  end

  if harness_run
    if Burl::Instance.holder?(path)
      STDERR.puts "burl: #{path}"
      STDERR.puts "  another burl is holding this file, and this is a harness run"
      STDERR.puts "  (BURL_UI_SCREENSHOT/BURL_UI_SCRIPT). Not handing off:"
      STDERR.puts "  a handoff here would exit 0 having written no screenshot."
      exit 1
    end
  else
    # A file deleted since the check above has no identity, and nobody can
    # be holding it: carry on starting, as for nobody home.
    request = begin
      "open #{Burl::Instance.identity(path)}"
    rescue File::Error
      nil
    end
    # Nothing printed on success. A link that worked should look like a
    # window coming forward, not like a command that had something to
    # say -- and stdout here is a browser's child process, which nobody
    # reads.
    exit 0 if request && Burl::Instance.deliver(path, request)
  end
end

# Headless verification hook (ADR-0013). With BURL_UI_SCREENSHOT set to a
# PNG path, render a few frames, write that PNG, and exit instead of
# waiting for a human to close the window. This is what lets the render
# path be checked automatically -- under Xvfb and llvmpipe it needs no
# display and no GPU, so `nix flake check` can assert that the tree view
# actually draws pixels rather than only that it compiles.
#
# An env var rather than a flag: ARGV[0] is already the `.burl` path, and
# this is a test hook, not part of the eventual UI.
screenshot_path = ENV["BURL_UI_SCREENSHOT"]?
# Frames to draw before capturing. More than one because the buffer swap
# in EndDrawing means the very first read-back can catch the cleared
# back buffer rather than the drawn frame; the view is static without
# input, so any later frame is identical to the one a user would see.
screenshot_frames = (ENV["BURL_UI_SCREENSHOT_FRAMES"]? || "4").to_i
# BURL_UI_SCRIPT's `frame:<n>` segments (`ScriptSchedule`), parsed here
# so a malformed one, or one the screenshot would be taken before, is
# refused before a window opens. The script itself runs further down.
script_schedule = begin
  ENV["BURL_UI_SCRIPT"]?.try { |s| Burl::UI::ScriptSchedule.parse(s) }.tap do |schedule|
    schedule.try(&.check_photographed!(screenshot_frames)) if screenshot_path
  end
rescue exception : ArgumentError
  STDERR.puts "burl: #{exception.message}"
  exit 2
end

# BURL_UI_MANIFEST -- see Burl::UI::App#write_manifest. Expanded before
# the chdir screenshot mode performs, so a relative path still resolves
# against the directory the user ran from.
manifest_path = ENV["BURL_UI_MANIFEST"]?.try { |p| File.expand_path(p) }

# Constructed here and then deliberately never referred to again: `app`
# owns the open database from this line onward, and File > Open database
# can replace it with a different one mid-run. Everything after this
# reaches it through `app.db` (or, for the end-of-run flush/save/close,
# through `app.shutdown!`).
#
# That is not a stylistic preference. A second, separate `db` local here
# was the shape of a real bug: the shutdown code below used to `save` and
# `close` *this* reference, which after an "Open database" would be the
# original file -- saving and closing a database nobody was using while
# leaking the one actually open, with the current file's last unsaved
# edits going nowhere.
#
# `OpenBusy` is a refusal, and a refusal is never an unhandled exception
# (the coordinator, 2026-09-26): another process held the file's write
# lock past `Database::BUSY_TIMEOUT_MS`. The case that found it is a
# relaunch while the previous burl is still compacting after its window
# closed (`App#close_database!`), which died on "database is locked"
# with a crash report and no window. Refused on stderr and with
# EX_TEMPFAIL, because trying again shortly is the right answer.
#
# **What a person sees instead is Paul's ruling, built** (Open 360,
# note 257): `open_or_hold` opens the file read-only at once when its lock
# is held, and the app becomes writable in place when it frees
# (`app_held_open.cr`). The refusal below is what is left: a held file
# behind this build, which cannot be read before it is migrated.
#
# `BURL_UI_HOLD_LOCK` (`HoldLock`) is the render harness's second party:
# the fixture is made and seeded first, because a lock needs a file, and
# the lock is taken before the open meets it.
hold_lock = Burl::UI::HoldLock.from_env
initial_db = begin
  if path.nil?
    Burl::Database.in_memory(Burl::UI::App.untitled_path)
  elsif hold_lock
    unless File.exists?(path)
      Burl::Database.create(path).tap { |d| seed_demo(d); Burl::UI::ScenarioSeed.apply!(d) }.close
    end
    hold_lock.hold!(path)
    Burl::Database.open_or_hold(path)
  elsif File.exists?(path)
    Burl::Database.open_or_hold(path)
  else
    Burl::Database.create(path).tap { |d| seed_demo(d) }
  end
rescue error : Burl::Database::OpenBusy
  STDERR.puts "burl: #{error.path}"
  STDERR.puts "  is busy: another burl is still finishing with it, probably"
  STDERR.puts "  compacting it on the way out. Nothing was changed; open it"
  STDERR.puts "  again in a moment."
  exit 75
end
# #538's per-scenario fixture seed, here and not one line later. It runs
# on `initial_db` -- the handle `App` is about to be built from -- and
# before `App.new` reads a single note, so the app opens onto a world
# that was already there rather than watching one arrive. That is the
# whole difference from `ExternalWrite`, which must use a *separate*
# connection at a *named frame*; `scenario_seed.cr` says why merging the
# two destroys what #543 proves, and names the two scenarios that hold
# the difference from either side.
#
# Unconditional because the variable is the gate: nothing sets
# `BURL_UI_SEED_SQL` but the render harness, and an unset one parses to
# no statements at all. Not under `HoldLock`, which seeded the file before
# taking its lock: a held pool would refuse the seed.
Burl::UI::ScenarioSeed.apply!(initial_db) unless hold_lock
# ADR-0070, WLOG-4: entries an older burl kept in the write log go into
# their notes before the first frame. A held or newer file is left alone.
Burl::WriteLog.replay!(initial_db.db)
# Plan 411, ID1-NAMES and ID1-ROOT: every body write burl-ui makes names this
# machine, and is signed once identity is on, through each `Notes` handle it
# opens. `person!` sets the writer and identity; it sits inside the first
# handle's call because this file is at its line limit (burl-shape).
app = Burl::UI::App.new(Burl::Notes.new(initial_db.db, writer: Burl::Attribution.person!("ui")), initial_db)
# A harness run: the Serve panel's list asks no network (a golden cannot
# hold one, so a scenario draws a fake), and raylib's pointer is pinned
# (plan 285 HARNESSPOINTER). See `App#harness_run=`.
app.harness_run = !harness_run.nil?
# What the `at_exit` above reports state from, from this line onward.
crash_app = app
# #520 S3: the import link no running burl took (see where it was kept).
cold_import_link.try { |link| app.arrive_cold_import_link!(link) }
# #520: a `burl://note/` link that opened this window, or that nothing held.
# Followed before the first frame, as a scripted `follow-link` is.
note_link_to_follow.try { |link| app.follow_burl_link!(link) }
unheld_note_link.try { |link| app.arrive_unheld_note_link!(link) }
missing_note_link.try { |link| app.arrive_missing_note_link!(link) }

# The other end of the handoff above (#520). Bound after the database is
# open, because until then this process is not yet the holder and a
# socket claiming it would be a lie a racing click could act on.
#
# `nil` when somebody bound between our `.deliver` and this line -- two
# clicks racing to open one file, which is an ordinary thing for two
# clicks to do. This process carries on with its own window; the outcome
# is the duplicate window that existed before this slice, for a race
# rather than for every click. **Not retried into a handoff**: this
# process has the file open by now, and exiting would close a database
# it has already opened.
#
# `handoff.close` runs from the shutdown below.
#
# Followed by `db.path` and `in_memory?`, not by `#db_on_disk?`: the size
# behind that is nil until the first `#update`, and the loop follows
# before updating, so it would drop this socket on frame 1 and bind it
# again on frame 2. An in-memory session's `path` is `untitled_path`,
# which names a file that may exist and is not this session's.
# #520: a `note <url>` request is taken only by a burl whose notebook
# holds that note, and declined otherwise so the sender tries the next
# burl (`NoteRef.handoff_accepts?`). Every other verb is taken as before.
note_vet = ->(line : String) do
  Burl::UI::NoteRef.handoff_accepts?(line, app.db.db, app.synced_notebook_ids, app.takes_unheld_links?)
end
# `Handoff` rather than one listener bound here for good (#520): the file
# changes under File > Open, File > New, Save as and the cold-start
# picker, and the socket has to change with it -- see `Handoff` for what
# answering for the launch file cost. Bound here for the first time and
# followed once a frame in the loop below.
handoff = Burl::Instance::Handoff.new(note_vet)
handoff.follow(app.db.in_memory? ? nil : app.db.path, app.db.holding?)

# `BURL_UI_CRASH_TEST=startup` (ticket #312's harness hook). Here rather
# than in the frame loop because this point needs no display: the
# database is open and `App` exists, `Raylib.init_window` has not been
# called, so `checks.burl-crash-artifact` can run the *real* binary in a
# plain `runCommand` and read the *real* file off disk. `frame:<n>`
# below is the same hook one layer in, for a run with a note open.
Burl::UI::CrashReport.inject_fault!("startup")

# raylib's TakeScreenshot ignores the directory part of the path it is
# given -- it takes the basename and writes it under the working
# directory raylib captured during InitWindow. So to honour an absolute
# BURL_UI_SCREENSHOT the chdir has to happen here, before the window
# opens, and the capture below passes only the basename. (`path` was
# expanded to absolute above so this chdir cannot strand the `.burl`.)
# Through `App`, so `App.untitled_path` goes on naming the launch
# directory after it, the scenario's own and not the shared OUT_DIR
# (plan 285, UNTITLEDOUT).
if screenshot_path
  Burl::UI::App.chdir_keeping_launch_dir!(File.dirname(File.expand_path(screenshot_path)))
end

# Resizable, and VSyncHint requested before the window exists (raylib's
# documented way to ask for it -- SetConfigFlags, not SetWindowState,
# which only toggles flags that are still changeable post-init).
#
# VSyncHint was added on the theory that it would fix the ~100%-of-a-core
# CPU pin, and did not -- because the spin was never about vsync. The
# actual root cause (found by strace -c: zero nanosleep calls; and gdb
# stack samples: all in EndDrawing -> WaitTime -> glfwGetTime): nixpkgs
# builds raylib with -DINCLUDE_EVERYTHING=TRUE, which enables
# SUPPORT_BUSY_WAIT_LOOP, compiling WaitTime into a pure
# `while (GetTime() < target) {}` spin -- no sleep at all, vsync
# irrelevant. Fixed by a raylib overlay in flake.nix
# (-DSUPPORT_BUSY_WAIT_LOOP=FALSE), which restores raylib's default
# partial-busy pacer (nanosleep ~95% of the wait, spin the last ~5%).
#
# That fix recorded "~2.5-6% of one core" here, and **the number is not
# reproducible** — the binary built from that very commit measures
# 6.5-6.6% today, alongside 6.4-6.9% for master, so the two builds agree
# and it is the old figure that is out. Treat it as taken under
# conditions nobody wrote down rather than as a target to chase; there
# was no regression to find between them.
#
# What the fix did leave on the table was the residual 5% spin, which
# `perf` puts at 57.2% of all samples on an idle window. The overlay now
# disables SUPPORT_PARTIALBUSY_WAIT_LOOP too, taking idle to 3.0-3.4%
# with the frame rate unchanged at 58.1 fps — flake.nix carries the
# reading. VSyncHint stays: still correct to request for tearing, does
# no harm.
#
# `WindowAlwaysRun` (#577): without it raylib parks a minimized window's
# loop in `glfwWaitEvents`, the handoff listener never runs, and a
# burl:// link to a minimized burl is refused. What keeps it from costing
# a visible window's idle CPU is `MinimizedFloor`, at the draw below.
Raylib.set_config_flags((Raylib::ConfigFlags::WindowResizable | Raylib::ConfigFlags::VSyncHint | Raylib::ConfigFlags::WindowAlwaysRun).value)

# BURL_UI_WINDOW=WIDTHxHEIGHT -- the render harness's fourth column
# (#191, #256), and a test hook exactly like `BURL_UI_SCREENSHOT` and
# `BURL_UI_CLOCK` above rather than a preference.
#
# Every scenario in `ui/spec/render/scenarios.tsv` renders at the
# harness's own 800x450 -- named by `HARNESS_WINDOW` there since #460
# rather than inherited from `DEFAULT_WINDOW_*` here -- where every
# floating panel in burl fits with room to spare. Two of them
# had outgrown the 280px a **500x300** window leaves above the footer and
# no scenario could say so, because the harness had no way to ask for a
# window that size. This is that way.
#
# Set at `InitWindow` rather than resized afterwards on purpose: a
# `SetWindowSize` is a request to X that comes back as a ConfigureNotify
# whenever the server feels like it, so a frame captured four frames
# later may or may not be at the size the scenario asked for. The
# initial size is a fact before the first frame exists.
#
# A malformed value warns and is ignored rather than raising: this is
# read on the path a person's real burl also takes, and refusing to open
# their notes over a typo in an environment variable they did not know
# they had set is not a trade this hook is worth.
#
# **When it is set at all -- even to the empty string -- the size burl
# remembers is neither read nor written for this run (#331).** The
# harness sets it on every scenario's environment -- its own
# `HARNESS_WINDOW`, 800x450, for the ones that do not pin a size of
# their own (#460) -- so this one condition is what makes it
# impossible for a stored window size to move a golden: not "the
# harness gives each scenario a fresh settings.json" (it does, and that
# is real isolation), but "no run under this variable consults the
# stored size in the first place". The write half of the same rule is
# `App#remember_window_size!`.
window_override = ENV["BURL_UI_WINDOW"]?
# The size the last session was closed at, or `DEFAULT_WINDOW_*` on a
# first run (#331). Read off `app.settings` rather than a second
# `Settings.load`, for the reason `App#settings`' own comment gives: a
# second load is a second answer, free to disagree with the panel the
# user is looking at. This is why `App.new` is above `InitWindow` --
# the app exists, and its preferences are open, before the window it
# will draw into does.
window_w, window_h = Burl::UI::Settings::DEFAULT_WINDOW_WIDTH, Burl::UI::Settings::DEFAULT_WINDOW_HEIGHT
window_w, window_h = app.settings.window_size unless window_override
if (spec = window_override) && !spec.empty?
  if m = spec.match(/\A(\d+)x(\d+)\z/)
    window_w, window_h = m[1].to_i, m[2].to_i
  else
    STDERR.puts "burl: BURL_UI_WINDOW=#{spec.inspect} is not WIDTHxHEIGHT; using #{window_w}x#{window_h}"
  end
end
# #111 under #520: on macOS a double-clicked .burl, a Dock drop or a
# clicked burl:// link arrives as an Apple Event to the app delegate,
# never in argv, and a launch-time one arrives INSIDE `init_window` --
# so the handlers are added to GLFW's delegate class here, before it.
# A no-op everywhere else. UNVERIFIED ON macOS; see `mac_open.cr`.
Burl::UI::MacOpen.install
Raylib.init_window(window_w, window_h, Burl::UI::App::DEFAULT_TITLE)
# Plan 1509 IDLECPU: an idle window does not swap, so an exposed one has
# to be told to present again. See `Exposure`.
Burl::UI::Exposure.register!
# #569 S1, ADR-0049: the thread that just made the GL context current is
# the frame's from here on. Pinned before the readiness check below, so
# even the refusal runs on the recorded thread. See `FramePin`.
Burl::UI::FramePin.pin!
# #569: and the default context still has the one scheduler every
# cooperative-safety comment in this tree rests on. See `Burl::Runtime`.
Burl::Runtime.assert_default_context_has_one_scheduler!

# GLFW/GLX init failure leaves raylib's window handle unset; every raylib
# call after that dereferences it and segfaults rather than raising a
# Crystal exception. Fail with a clear message instead.
#
# The message names the cause that is actually likely, because the
# obvious reading of this failure is wrong and cost a session once
# (ADR-0013): "no framebuffer config" reads as "this machine has no GPU",
# but far more often the GPU is fine and nix's libglvnd simply found no
# vendor library to dlopen, because it only looks in NixOS's
# /run/opengl-driver/lib. Running through `packages.burl-ui` or the
# devShell fixes that; running the bare binary does not.
#
# Outside nix (plan 282 slice A's distributable) none of that applies:
# the binary loads the host's own libGL.so.1, so the likely cause is a
# missing Mesa package, and the advice is the distro's package manager.
# The two are told apart by where the running binary lives.
unless Raylib.window_ready?
  STDERR.puts "burl: could not open a window -- no usable OpenGL framebuffer config."
  {% if flag?(:linux) %}
    if Burl::UI::Bundled.executable.try(&.starts_with?("/nix/store/"))
      STDERR.puts "  This is usually a missing GL vendor library, not a missing GPU."
      STDERR.puts "  Check that LD_LIBRARY_PATH contains a directory holding libGLX_mesa.so.0"
      STDERR.puts "  (currently: #{ENV["LD_LIBRARY_PATH"]? || "unset"})."
      STDERR.puts "  Run the wrapped `burl-ui` from packages.burl-ui, or use `nix develop`."
    else
      STDERR.puts "  This is usually a missing OpenGL driver package, not a missing GPU."
      STDERR.puts "  burl uses the system's libGL.so.1 and Mesa drivers. To install them:"
      STDERR.puts "    Debian/Ubuntu: sudo apt install libgl1 libgl1-mesa-dri"
      STDERR.puts "    Fedora:        sudo dnf install mesa-libGL mesa-dri-drivers"
      STDERR.puts "    Arch:          sudo pacman -S mesa"
      STDERR.puts "  burl needs X11 or XWayland (DISPLAY is #{ENV["DISPLAY"]?.presence || "unset"})."
    end
    STDERR.puts "  With no display at all, try: xvfb-run -a burl-ui"
  {% end %}
  app.db.close
  exit 1
end

# The real font, loaded exactly here and nowhere else: a font atlas is a
# GL texture, so this needs a live context (hence *after* the
# window_ready? check above) and it needs to exist before anything draws
# (hence before the frame loop). Falls back to raylib's built-in bitmap
# font, rather than failing, if no path was baked in at build time or
# the file is gone -- see `Burl::UI::Fonts`.
app.font = Burl::UI::Fonts.load
# The bold face beside it (ticket #64), and the fallback that keeps a
# build without one working: `load_bold` returns nil rather than
# guessing, and bold text then draws in the regular face -- which is
# precisely how burl rendered headings before #64, so the degraded mode
# is a known-good one rather than a new one.
app.bold_font = Burl::UI::Fonts.load_bold || app.font
# The oblique pair (ticket #96), and the fallback chain that keeps a
# build without them working. **The two fall back differently, and that
# is deliberate rather than an inconsistency:** a missing oblique face
# degrades to regular, and a missing bold-oblique degrades to whatever
# `bold_font` ended up being -- the bold atlas if there is one, and the
# regular face if there is not.
#
# So the worst case loses the slant and never loses the weight. Falling
# bold-oblique back to `app.font` would silently *un-bold* a run the
# user marked bold, which is a wrong answer rather than a degraded one.
# `Fonts::Face` is only safe because every member it declares can draw
# something sensible, and this is the line where that promise is kept.
app.oblique_font = Burl::UI::Fonts.load_oblique || app.font
app.bold_oblique_font = Burl::UI::Fonts.load_bold_oblique || app.bold_font

# The harness's screenshot, read before the swap, and a run stopped when GL made no font texture.
shot = Burl::UI::FrameShot.new(screenshot_path, screenshot_frames, app)

# Ctrl-C/X/V reach the real system clipboard from here on. Like the
# font above this needs a live window (raylib forwards both calls to
# GLFW, which owns this process's X11 selection), and like the font it
# is installed exactly once, in the one file that is allowed to know
# raylib exists at this level -- `RaylibWidgets::TextEditor` does the
# editing and never learns where the text came from.
Burl::UI::Clipboard.install!

# The icon shaders of a file this person has already trusted, compiled
# here for the same reason the font above is loaded here: `rlLoadShader`
# needs a live GL context and bails with "GPU is not ready to load data"
# without one. `App#reset_to!` already called this once, during
# `App.new` and therefore before `init_window`, where it correctly did
# nothing and cached nothing -- this is the call that actually compiles
# at launch.
#
# A no-op, and specifically a no-op that touches no driver, for an
# untrusted file and for every `.burl` that carries no shaders at all
# (ADR-0023 §5).
#
# That is not what keeps the render goldens still, which is what this
# line used to claim. `ShaderFeature::ENABLED` is `false`, so
# `ShaderInventory.by_name` answers empty for every database and there is
# never anything to warm -- trusted or not, shader-bearing or not. The
# fixtures carrying no shaders is true and is the weaker of the two
# reasons; the gate is the one that holds.
app.warm_shader_cache!

Raylib.set_target_fps(60)
# A floor the layout math in `app.cr` doesn't have to defend itself
# against -- panes/rows would start overlapping well before this, but
# nothing has tried to find the exact point they do, so this is a
# conservative rather than a measured minimum.
Raylib.set_window_min_size(Burl::UI::Settings::MIN_WINDOW_WIDTH, Burl::UI::Settings::MIN_WINDOW_HEIGHT)

# #331's clamp, and the answer to the ordering problem it comes with:
# the monitor is not knowable until a window exists, and a window
# cannot be created without a size. So the stored size opens the
# window, and the display corrects it here -- after `InitWindow`, after
# the `window_ready?` guard that makes any raylib call safe at all, and
# still before the first frame is drawn. Nothing is ever *presented* at
# a size the display cannot hold, which is the only part of this a
# person could see.
#
# `SetWindowSize` after `InitWindow` is precisely what `BURL_UI_WINDOW`'s
# note above goes out of its way to avoid, because a resize is a request
# to X that comes back as a ConfigureNotify whenever the server feels
# like it, and a scenario photographing frame 4 cannot wait for it. That
# objection is answered rather than ignored, twice over: this is skipped
# entirely when `BURL_UI_WINDOW` is present, so no scenario ever reaches
# it, and it fires only when the stored size genuinely exceeds the
# monitor, so a session reopened on the display it was saved on does not
# either. For the case it does exist for -- 2560x1440 saved at a desk,
# reopened on a 1366x768 laptop -- a ConfigureNotify a frame or two late
# is not a trade worth having a window larger than the screen to avoid.
#
# The floor beats the ceiling by ordering: `set_window_min_size` is
# already installed above, and the clamp below will not ask for less
# than it in any case. A monitor narrower than 500px does not exist, but
# the arithmetic should not be the thing depending on that.
#
# `get_monitor_width`/`_height` report the monitor, not the work area:
# maximising on this machine's 1920x1200 display gives a 1920x1170
# window, the panel's 30px removed. So this ceiling is deliberately the
# generous one -- it exists to stop a window that cannot fit on the
# screen at all, not to second-guess a window manager about its own
# furniture.
unless window_override
  monitor = Raylib.get_current_monitor
  monitor_w = Raylib.get_monitor_width(monitor)
  monitor_h = Raylib.get_monitor_height(monitor)
  # The arithmetic, and the zero-monitor guard, are `WindowClamp`'s, where
  # a spec can reach them (#463).
  if clamped = Burl::UI::WindowClamp.clamp(window_w, window_h, monitor_w, monitor_h)
    Raylib.set_window_size(*clamped)
  end
  # Open 359: reopen maximised if it closed maximised. After the clamp
  # rather than as a `WindowMaximized` config flag before `InitWindow`,
  # so the size the window was created at -- and that un-maximising
  # returns to -- has already been fitted to this display; a resize
  # sent to an already-maximised window is the window manager's to
  # interpret. Under the same `BURL_UI_WINDOW` gate as the size, so no
  # golden can open maximised.
  Raylib.maximize_window if app.settings.window_maximized?
  app.window_opened_as!(clamped || {window_w, window_h}, app.settings.window_maximized?)
end

# raylib's default exit key is Escape (`SetExitKey` is never called
# otherwise) -- silently fighting docs/design/0003-ui-patterns.md's
# "Esc always returns to the tree with the previous selection intact,"
# since every Escape press was *also* arming a real window close
# underneath whatever `App#build_actions`' own `"escape"` entry did.
# `BURL_UI_SCRIPT`'s `"escape"` step calls that action directly and
# never touches raylib's key callback at all, so no render scenario --
# and nothing short of a real keypress -- could ever have caught this.
# Found by actually driving the running app with real X11 input
# (`xdotool`), not by reading anything: pressing Escape from the body
# editor correctly closed it back to Tree mode for one frame, then the
# whole process exited before the next frame ever drew.
Raylib.set_exit_key(Raylib::KeyboardKey::Null)

# BURL_UI_NO_LAUNCH stops burl from starting other programs, and the
# render harness sets it (ticket #156).
#
# Every scenario in `spec/render/scenarios.tsv` runs the *real* binary,
# and since #156 a scripted `click:x:y` on an `http` URL in a note body
# really does reach `Platform.open_url`. In the hermetic nix check that
# is harmless -- there is no `xdg-open` in the sandbox and the rescue
# handles it -- but `nix run .#verify-render` runs on a developer's own
# machine, where it would open a browser tab per scenario. A test suite
# does not get to do that.
#
# It is set here rather than inside `App` on purpose, and it stubs the
# **launcher** rather than the gesture. Everything a scenario is
# actually asserting still runs for real: which link the click resolved
# to, whether the `http`/`https` allowlist accepted it, whether the
# click was consumed by the follow or fell through to the editor. The
# only thing that does not happen is the `execve`, which is the one part
# no headless frame could observe anyway -- exactly the line
# `expect/attachment-opened.rules` already draws about `xdg-open`, and
# the reason the live xdotool pass is that item's primary proof and this
# one's too.
#
# Not keyed on `BURL_UI_SCRIPT` being set, which would have been one
# fewer variable: a person scripting a run by hand may well want the
# launch, and a script step that silently means something different from
# the keystroke it names is the "no back door" rule this file's
# neighbours are built around. The harness opts in; nothing else does.
if ENV["BURL_UI_NO_LAUNCH"]?
  Burl::UI::Platform.launcher = ->(command : String, args : Array(String)) : Nil {
    STDERR.puts "burl: BURL_UI_NO_LAUNCH set, not running #{command} #{args.join(' ')}"
    nil
  }
end

# **Resolved BEFORE `BURL_UI_SCRIPT` runs, and that ordering is a
# correctness rule rather than tidiness (#563).** The panel says
# `On. Takes effect the next time burl starts.` because installing a
# tracer is startup's job -- so a toggle inside a session must not
# install one, and reading `app.settings` after the script has run
# means a scripted `tracing-toggle` configures the exporter of the
# very process it was supposed to have no effect on.
#
# Found by the render suite: `tracing-enabled` types an endpoint,
# toggles tracing on, and its frame then reported
# `state: Failing, status: Could not reach the collector.` -- a
# scenario performing a DNS lookup and a TCP connect for
# `collector.example`, in a suite whose whole value is being
# hermetic and byte-reproducible.

# #563/ADR-0044: tracing, resolved and installed here and nowhere else.
#
# ## Why this line is above the loop and below the window
#
# **`Socket::Addrinfo.resolve` is a blocking `getaddrinfo` on the calling
# thread** (ADR-0044's consequences, and `exporter.cr`'s own header).
# The default execution context has one scheduler (`Burl::Runtime`
# asserts it), so a lookup anywhere on the frame's path stalls the frame
# for as long as the resolver takes. On Crystal 1.21 it can do worse: a
# `getaddrinfo` in flight when the execution-context monitor ticks hands
# the frame's scheduler to another OS thread, off the GL context (#569,
# ADR-0049's 2026-09-26 amendment). And burl's whole frame loop
# yields to the scheduler exactly **once**, at the `Fiber.yield` below,
# which #394 added after a spawned listener was measured never running.
#
# **So no lookup happens on this fiber (#569 S2).** `TraceInstall` hands
# the exporter a `launch:` into the `burl-network` context
# (`burl_ui/network.cr`), and the constructor starts the export fiber
# there at once. The one resolve at enable, and the lookup `HTTP::Client`
# makes on every reconnect, both block that context's thread and never
# this one. Before S2 the resolve ran right here, and S0's resolver
# control measured a 3003 ms frame at the reconnect.
#
# Below `init_window` still, so the window exists before anything about
# tracing can go wrong.
#
# **It adds no yield and moves none.** The export fiber is not in this
# context, so it no longer needs a turn at the one `Fiber.yield` this
# loop has. `ui/spec/app_trace_spec.cr` asserts that count off this
# file's source, because nothing in a compiled binary can be asked how
# many times it yields.
#
# ## The configuration, and what a wrong one does
#
# `Burl::Trace::Resolution` is the whole of ADR-0044 §4's precedence
# chain, and it hands back a **finished URL** -- so `Transport` is given
# it as `per_signal:`, the keyword that appends nothing. One layer
# appends `/v1/traces` and it is that one.
#
# Read off `app.settings` rather than a second `Burl::Trace::Settings.read`,
# for the reason the window-size block above gives: a second load is a
# second answer, free to disagree with the panel the person is looking
# at. `burl-mcp` has no panel and so reads the file itself; this binary
# has one. `TraceInstall` carries the refusal rules.
trace_exporter = Burl::UI::TraceInstall.install(app.settings)

# BURL_UI_SCRIPT replays a comma-separated action list before the first
# frame is drawn, which is how a render scenario reaches a specific view
# without an interactive user -- see Burl::UI::App#run_script. A step
# `frame:<n>` defers the rest of it to frame n (`ScriptSchedule`), and the
# frame loop below runs that part through this same proc.
run_scripted = ->(script : String) do
  # #563: the same one-class rescue the frame loop below carries, and it
  # has to be here as well rather than only there. `#run_script`
  # dispatches the whole script **before the first `#update`**, so a
  # scripted edit on a read-only file raises outside that loop
  # entirely -- which is how the render scenario for the refusal flash
  # would have killed the binary instead of photographing it.
  #
  # Two rescues rather than one wrapper around both, because they are
  # not the same moment: this runs once before any frame exists, the
  # loop's runs per frame. Hoisting them together would give a script
  # failure and a frame failure one recovery path, and only one of them
  # has a window to flash in.
  begin
    app.run_script_guarded(script)
  rescue ex : Burl::Queued
    # A change kept in the window's queue while another process holds
    # the lock (ADR-0074): it lands once the lock is free.
    app.note_queued!(ex)
  rescue ex : Burl::KeptInLog
    # A new note or a rename kept in the write log (WLOG-8): saved there,
    # and the save zone says so. Ahead of the arm below, whose class it is.
    app.note_kept!(ex)
  rescue Burl::NewerFileRefused | Burl::UnknownSchemaRefused
    app.note_read_only_refusal!
  rescue ex : Burl::ReadOnly::Refused
    # Plan 285: an archived note, or a new note inside the Archive.
    # Unlike a held file it says so -- every refused write to an
    # archived note answers in the footer, as attach and drop do.
    app.note_archived_refusal!(ex)
  rescue Burl::HeldElsewhereRefused | Burl::ReplacedRefused
    # Open 360: an edit while another process holds the file is silently
    # ignored (Paul, note 257) -- no flash, unlike the arm above. The
    # footer's chip and its count are the whole explanation. A notebook
    # replaced on disk is ignored the same way, and its footer line
    # explains it (plan 285, A1).
    # With a queue (ADR-0074) the window is not read-only, so a change
    # the queue does not keep yet says it was not made (REVIEW 2701).
    app.note_held_refusal!
  rescue Burl::Notes::TitleFoldsEmptyError
    # Plan 285, BUG NULTITLE: every gesture that names a note folds its
    # title first and keeps the old one when the fold leaves nothing, so
    # this is the last line rather than the handling. It raises before
    # anything is written, and says so in the footer.
    app.note_title_refused!
  rescue ex : Burl::WriteRefused | Burl::PathEmptyRefused | Burl::Database::CheckpointBusy
    # Plan 285, note 400: the last line, not the handling (see the frame
    # loop's rescue below). A refused write no gesture named says
    # `could not make that change` (lane-busywrites), and the footer counts
    # `waiting N s` only while something is owed.
    app.note_refused_write!(ex)
  end
  nil
end
# What waits for an accept is read as a notebook opens (REVIEW 3101). A
# script runs before the first frame, so the read is asked for and landed
# here, as the first frames of a window somebody opened would have. A
# script that opens with `hold:` has that hold first, so its frame can
# show the window before the read lands.
script_schedule.try do |schedule|
  app.script_opening_holds!(schedule.head)
  app.accept_menu_first_ask!
  app.jobs.drain
  run_scripted.call(schedule.head)
end

# `app.quit_requested?` is File > Quit: the menu sets a flag rather than
# calling `Raylib.close_window` itself, which would tear down GLFW state
# from the middle of a frame this loop is still in the middle of running.
# Both ways out land on the same `app.shutdown!` below, so quitting from
# the menu saves exactly as much as closing the window does.
#
# **And neither leaves until what quitting keeps is in the file** (plan
# 285, note 400). `App#leave_frame_loop?` asks `#ready_to_quit?`, which
# waits out one ordinary `busy_timeout` per frame while another
# connection holds the lock. The window is frozen up to 5 s at a time and
# draws `waiting N s` in between, until the write lands. A WM's
# force-quit or a kill still ends the process, and the edit with it.
# The draw gate (#324; plan 1509 IDLECPU and NOTARGET): each pass, a new
# frame or nothing. On unless "Slow when idle" or `BURL_UI_COMPOSITE=0`
# turns it off.
composite = Burl::UI::Composite.new(app.settings)

# The frame-rate half of the same verdict (#324). This only saves
# anything because of the overlay argued for a hundred lines above:
# with `SUPPORT_BUSY_WAIT_LOOP` and `SUPPORT_PARTIALBUSY_WAIT_LOOP`
# both disabled, raylib's `WaitTime` is a real `nanosleep`, so a longer
# target frame time is time genuinely given back rather than time spent
# spinning. On a stock nixpkgs raylib this class would measure as
# nothing at all -- see `pacer.cr` for what it does measure here.
pacer = Burl::UI::Pacer.new(app.settings)

# #569 S0: `BURL_UI_FRAME_LOG`, nil unless set. See `FrameLog` for why it
# ticks first in the frame and what one line is.
frame_log = Burl::UI::FrameLog.from_env

# The title the window was last given (`App#window_title`). Compared
# each frame so `SetWindowTitle`, a call through to the window manager,
# runs only when the title changes.
shown_title = Burl::UI::App::DEFAULT_TITLE

until app.leave_frame_loop?(Raylib.close_window?)
  # Plan 1509 IDLECPU: a quiet pass naps what is left of the frame (`Pacer#quiet_nap`).
  pass_started = Time.instant
  # Plan 186: closes the frame that just ended into the frame ring (what it
  # did, read before `begin_frame!` below resets the phase times) and times
  # it. `FrameLog` writes that same entry; see `App#frame_ring_tick!`.
  app.frame_ring_tick!(frame_log, composite)
  # Plan 285, BUG FRAMETRACE: ends the last frame, reporting it as
  # `burl.ui.slow_frame` when it ran over `FrameTrace::SLOW_MS`, and starts
  # this one. The frame number is the one `app.update` is about to count.
  app.frame_trace.begin_frame!(app.frame.to_i64 + 1)
  Burl::UI::FramePin.check!

  # `BURL_UI_CRASH_TEST=frame:<n>`, the second half of #312's hook: a
  # crash from inside a running app, after `BURL_UI_SCRIPT` has had a
  # chance to open a note and type into it, so the report has a real
  # unsaved buffer to recover. Does nothing unless that variable names
  # this point. Before `app.update` so the frame it names is the frame
  # the report says it is.
  Burl::UI::CrashReport.inject_fault!("frame", app.frame)

  # #520's handoff, acted on here rather than in the fiber that received
  # it: **raylib is not reentrant**, and raising a window from a fiber
  # mid-frame is a different bug for somebody else to find. The listener
  # queues; this drains once a frame, which is the same discipline every
  # other out-of-band input in this loop follows.
  #
  # The raise is `WindowRaise.raise!`, at most once a frame however many
  # lines arrived. On X11 it only focuses: GLFW's restore there can wait
  # forever (RAISE-SPIN, note 2346). Elsewhere it restores only a
  # minimized window, because a restore un-maximizes one that is up
  # (Open line 349). See there.
  #
  # **What `open` deliberately does NOT do is open anything.** (`import`,
  # #520 S2, is the one verb that acts, and what it does is ask: it opens
  # a panel and, after a fetch, a preview with Apply and Cancel.) The only
  # request `open` can carry is for the file this process already has
  # open -- the socket is keyed by that file -- so "open" here means
  # *show me the one you have*. A mismatched path is a key collision and
  # is ignored rather than acted on: opening a database because a hash
  # collided is the failure that would justify all of this being wrong.
  # What macOS delivered since the last frame (#111), through the same
  # dispatch a Linux argv reaches. Empty on every other platform.
  Burl::UI::MacOpen.take.each { |entry| app.receive_os_open!(entry) }

  # A string comparison until the file or `holding?` changes; see
  # `Handoff#follow`.
  handoff.follow(app.db.in_memory? ? nil : app.db.path, app.db.holding?)
  # Taken with no file too (N4): the no-file burl answers import links.
  held = handoff.identity
  raise_window = false
  begin
    # `line` rather than `request`, which shadows the parsed-URL local
    # of the same name a few hundred lines up. Two different things --
    # a `BurlUrl::Request` and a handoff line -- and ameba caught the
    # collision before a reader had to.
    handoff.take.each do |line|
      verb, _, wanted = line.partition(' ')
      case verb
      when "open"
        next unless held && wanted == held
      when "import"
        # #520 S2: an import link, delivered here because this is the
        # most recently opened burl (fork A). It names no file, so
        # `held` has nothing to be compared with. With a file open it
        # pulls into it; with none -- the cold-start picker, N4 -- it
        # asks which notebook, exactly as a cold start does.
        app.receive_import_link!(wanted)
      when "note"
        # #520: vetted by `note_vet` already, so this burl holds the note
        # -- or held it a frame ago; a note deleted in between is a
        # follow that moves nothing, like any dangling link.
        # Through the frame ring's wrapper, which marks the frame when the
        # link opened a note (plan 1509 times a hand-off from this frame).
        app.follow_handoff_link!(wanted)
      else
        next
      end
      raise_window = true
    end
  end
  # The same raise for an open of the notebook already open that arrived
  # some other way: the File menu, Open recent, or macOS's `MacOpen`
  # above (`App#open_database!`). Taken every frame, so a request never
  # outlives the frame it was seen in.
  raise_window = true if app.take_raise_request!
  if raise_window
    Burl::UI::WindowRaise.raise!(Raylib.window_minimized?,
      -> { Raylib.restore_window }, -> { Raylib.set_window_focused })
  end

  # `BURL_UI_EXTERNAL_WRITE=frame:<n>:<sql>` (#543), beside the crash
  # hook and for the same reason it sits here: before `app.update`, so
  # the frame it names is the frame that sees the write. This is the
  # only way anything in the project can make an *external* write happen
  # to a running app -- `BURL_UI_SCRIPT` dispatches the app's own verbs,
  # which refresh these surfaces themselves and so witness nothing. See
  # `external_write.cr` for why it takes SQL rather than a verb, and why
  # it must open its own connection.
  #
  # Open 360's render hook goes first: the held lock is given back at its
  # named frame, before `app.update`, for the same reason, and before the
  # write, so a write named for the release frame is the other program
  # changing the notebook the moment it lets go, before the window's
  # queue lands (plan 2623, REVIEW 2768). Until then no scenario had both.
  hold_lock.try(&.tick(app.frame))
  Burl::UI::ExternalWrite.apply_if_due!(app.db.path, app.frame)
  # A script's `frame:<n>` segment, here for the same reason: before
  # `app.update`, after n frames have drawn. After the write above, so a
  # segment and a write named for one frame run in that order.
  script_schedule.try(&.take_due(app.frame)).try { |segment| run_scripted.call(segment) }

  # What waits for an accept is asked for on a notebook's first frame
  # (REVIEW 3101), here and not in `App#update`: a frame that something
  # other than this loop drives asks for no read.
  app.accept_menu_first_ask!

  # The third gate #324 built -- an `idle` verdict taken here and passed
  # into `app.update`, so that a frame `Composite` had decided not to
  # redraw skipped its layout and its input dispatch too -- is
  # gone (#326).
  #
  # It was worth 0.1-0.2 points of one core against the ~3.4 the other
  # two gates buy, and it cost the ordering this loop now has: the
  # verdict had to be taken *before* `#update` in order to gate it, so
  # anything `#update` itself made true -- the autosave's
  # announce-then-write above all -- was decided against before it
  # existed. Worse, a frame that `#repaint_hint?` rescued afterwards was
  # drawn from layout `#update` had just been told to skip, which is
  # `composite.cr`'s own warning about two verdicts that disagree,
  # arrived at from the inside.
  #
  # Deciding after `#update` costs the cheapest of the three gates and
  # makes the other two correct by construction.
  #
  # **The one rescue in this loop, and it is deliberately narrow**
  # (#563). A file written by a newer burl is open read-only: `Migrate`
  # refuses to rewrite it and `WriteTransaction` refuses every write
  # with `NewerFileRefused`. Without this, the first edit gesture takes
  # the window, which is the crash this whole ticket is about wearing a
  # different exception.
  #
  # **It is here, and not a list of disabled controls, on purpose.**
  # Greying every edit affordance means enumerating them -- typing,
  # Enter, F2, Delete, the context menu, the file menu, the drawer, the
  # theme editor, guidance, settings, the icon picker, the matrix drag,
  # the checkbox -- into a list nothing compares to the code. This repo
  # has been bitten by that shape repeatedly, most recently by the
  # twelve lists a shard's name has to appear in. So nothing is greyed:
  # the gesture runs, the backend refuses it at the chokepoint it
  # already refuses at, and the banner flashes. An edit affordance
  # written next year is covered the day it is written, because it
  # reaches the same `WriteTransaction`.
  #
  # Narrow on purpose: `NewerFileRefused`, and since Open 360 its
  # transient sibling `HeldElsewhereRefused` (a file another process
  # holds, open read-only until it frees), and nothing else. This loop
  # still does not rescue broadly. Paul ruled the broad question on
  # 2026-10-30 (plan 285, "Rescue per action"), and the answer sits one
  # level down: every named action runs inside one rescue
  # (`app_action_rescue.cr`), which passes the classes below up to these
  # arms. An error raised outside an action still reaches `at_exit`.
  #
  # Plan 285, note 400 (coordinator, 2026-10-07) adds `WriteRefused` and
  # `CheckpointBusy` -- another connection's lock, the narrowest pair
  # that names it -- as a last line only. Every `#flush_body!` caller
  # that edits before it writes handles its own refusal, and one that
  # flushes first has changed nothing when it lands here. Other writes
  # refused here (a rename, a format change) took the window down on
  # master; this change did not enumerate them. Since the per-action
  # rescue, those that come from an action are survived and named in the
  # footer.
  begin
    app.update_guarded
  rescue ex : Burl::Queued
    # A change kept in the window's queue while another process holds
    # the lock (ADR-0074): it lands once the lock is free.
    app.note_queued!(ex)
  rescue ex : Burl::KeptInLog
    # A new note or a rename kept in the write log (WLOG-8): saved there,
    # and the save zone says so. Ahead of the arm below, whose class it is.
    app.note_kept!(ex)
  rescue Burl::NewerFileRefused | Burl::UnknownSchemaRefused
    app.note_read_only_refusal!
  rescue ex : Burl::ReadOnly::Refused
    # Plan 285: an archived note, or a new note inside the Archive.
    # Unlike a held file it says so -- every refused write to an
    # archived note answers in the footer, as attach and drop do.
    app.note_archived_refusal!(ex)
  rescue Burl::HeldElsewhereRefused | Burl::ReplacedRefused
    # Open 360: an edit while another process holds the file is silently
    # ignored (Paul, note 257) -- no flash, unlike the arm above. The
    # footer's chip and its count are the whole explanation. A notebook
    # replaced on disk is ignored the same way, and its footer line
    # explains it (plan 285, A1).
    # With a queue (ADR-0074) the window is not read-only, so a change
    # the queue does not keep yet says it was not made (REVIEW 2701).
    app.note_held_refusal!
  rescue Burl::Notes::TitleFoldsEmptyError
    # Plan 285, BUG NULTITLE: every gesture that names a note folds its
    # title first and keeps the old one when the fold leaves nothing, so
    # this is the last line rather than the handling. It raises before
    # anything is written, and says so in the footer.
    app.note_title_refused!
  rescue ex : Burl::WriteRefused | Burl::PathEmptyRefused | Burl::Database::CheckpointBusy
    # Plan 285, note 400: the last line, not the handling (see the
    # paragraph above the loop). A refused write no gesture named says
    # `could not make that change` (lane-busywrites), and the footer counts
    # `waiting N s` only while something is owed.
    # `PathEmptyRefused` is the same refusal from a notebook moved away
    # (F4 on BUG note 666), and it is over once the file is back.
    app.note_refused_write!(ex)
  end

  # #394. `App#start_serving!` is the first `spawn` this codebase has
  # ever put in `burl-ui`, and this loop is why it needed thinking about
  # rather than being free. Every frame above this line is FFI straight
  # into raylib/GLFW/OpenGL -- `Raylib.close_window?`, `app.update`'s
  # raylib input polling, and (below) `composite.frame`'s `BeginDrawing`/
  # `EndDrawing` -- and none of it is a call Crystal's own scheduler ever
  # sees. Crystal's fibers are cooperative and the default execution
  # context has exactly one scheduler (`Burl::Runtime` asserts it at
  # startup; before Crystal 1.21 this said "not built `-Dpreview_mt`",
  # which is no longer the reason), so a fiber
  # only runs when the *currently running* one yields through something
  # the scheduler is watching: `sleep`, a `Channel` op, or blocking
  # Crystal IO. A raw FFI call blocks the OS thread without ever touching
  # that scheduler, so a frame loop built entirely out of such calls
  # never yields at all -- proven live, not assumed: `Burl::Serve::Host`
  # bound and accepted a TCP handshake into the kernel's backlog (visible
  # to `ss -tln` and to a raw `/dev/tcp` connect) while the spawned
  # `host.listen` fiber never ran to `accept` it at the application level,
  # because nothing in this loop ever gave the scheduler a turn.
  #
  # One `Fiber.yield` here is the fix, and it costs nothing when nothing
  # is listening: with no other fiber ready, the scheduler hands control
  # straight back. With one, this is the one place in the frame every
  # accept and every request gets to make progress -- and it has room to:
  # an HTTP GET off loopback completes in microseconds against a 16-66ms
  # frame budget. Unconditional rather than gated on `@serve_host`, on
  # the same reasoning `draw_serve_panel`'s own gating uses for cost, not
  # correctness: a `spawn` added here later for an unrelated reason should
  # not have to remember to also add this line.
  app.frame_trace.time(:yield) { Fiber.yield }
  # ADR-0051: the one point where results from off the frame are applied
  # (plan 196 S3). Beside the yield, so a job that finished during this
  # turn is applied before this frame is drawn; in a harness run it first
  # drains every unheld job, so a scripted frame never depends on timing.
  app.frame_trace.time(:jobs) { app.apply_finished_jobs!(drain: !harness_run.nil?) }

  # After the jobs, so a title changed by a finished job (an import's
  # new note, a reload) reaches the window this frame.
  if (title = app.window_title) != shown_title
    Raylib.set_window_title(title)
    shown_title = title
  end

  # A scripted run's photographed frame is always a fresh draw
  # (`Composite::Reason::Shot`), so a golden shows its own frame's state.
  idle = composite.idle?(app, shot.due?(app.frame))
  pacer.apply(composite.input_active?, app.elapsed, composite.animating?, app.animation_gate.fps)

  # A pass that draws runs `Composite#frame`: the same `begin_drawing` /
  # `clear_background` / draw / `end_drawing` as always, straight into
  # the back buffer (plan 1509 NOTARGET). The block is `app.draw_guarded`
  # alone, and the clear stays inside `Composite`.
  #
  # Minimized (#577), a pass draws nothing: it polls window events -- the
  # half of `EndDrawing` a skipped draw would lose -- and naps, which
  # yields to the handoff listener. See `MinimizedFloor`.
  #
  # Quiet (plan 1509 IDLECPU), a visible window does the same: nothing new
  # to draw, so it neither draws nor swaps. Its nap is what is left of
  # the pacer's frame, the wait the skipped `EndDrawing` would have made
  # (`Pacer#quiet_nap`). A scripted run's photographed frame is never
  # quiet (`Composite::Reason::Shot`).
  # Plan 1857 TEXT-ADAPT: the grounds the last frame drew are read back
  # here, between frames and outside any render target, for the next
  # frame's text over them (`App#measure_grounds!`).
  app.measure_grounds!
  minimized = Raylib.window_minimized?
  unwatched = app.whole_run_unwatched?(Raylib.window_focused?) && !shot.due?(app.frame)
  quiet = !minimized && (composite.quiet?(idle) || unwatched)
  composite.quiet_pass! if quiet
  Burl::UI::MinimizedFloor.pass(minimized || quiet,
    -> { app.frame_trace.time(:composite) { composite.frame(app, shot.before_swap(app.frame)) { app.draw_guarded } } },
    -> { Raylib.poll_input_events },
    -> { sleep(app.recipe_nap(quiet ? pacer.quiet_nap(pass_started, due_in: app.animation_gate.due_in(app.elapsed, Raylib.window_focused?)) : Burl::UI::MinimizedFloor::NAP)) })
  # Plan 411, REVIEW 2247 item 4 A: a frame that drew a shader for the
  # first time has finished, so its first-draw mark is cleared.
  app.settle_first_draws!

  if shot.due?(app.frame)
    # Written from the frame read before the swap (`FrameShot`), by basename:
    # see the chdir note above.
    shot.write!
    app.record_photographed!
    break
  end
end

# #569 S0: the frame log is flushed line by line, so this only releases the
# descriptor. burl-unreachable found `#close` called by nothing.
frame_log.try(&.close)

# THE EXIT ORDER, whole, because every line below is pinned by a
# neighbour:
#
#   1. `app.shutdown!`           prefs, the body flush, textures  -- needs GL
#   2. `app.unload_shader_cache!` (needs GL), `composite.shutdown!`
#   3. `Raylib.close_window`     the window goes; the person is done
#   4. `handoff.close`           the #520 socket, as soon as there is no
#                                window for it to raise
#   5. `app.close_database!`     the gate's full garbage walk, then
#                                compaction if it fires or a save if
#                                dirty (both under save_on_close),
#                                then `@db.close` -- headless
#   6. the trace exporter's flush -- last, since 1 and 5 both mint spans
#
# 5 is below 3 by Paul's ruling on the first-edit stall (2026-09-26):
# "the chrome can go away immediatly and the process can cleanup". It is
# the only walking ask of the compaction gate in a session (the autosave
# passes `walk: false`), 841 ms on a copy of burl.burl before any
# compaction it fires, and nobody should watch a frozen window through
# it.
#
# 4 is ABOVE 5 since Open 360, and this used to argue the opposite. A
# relaunch during the tail connects to this socket, gets no answer --
# this process's only thread is in SQLite -- and waits out `Instance`'s
# 2 s `EXCHANGE_TIMEOUT` before it opens anything (strace, 2026-09-26).
# That 2 s was kept as headroom against the relaunch's open then dying on
# the tail's write lock. It no longer dies there: `open_or_hold` opens the
# file read-only at once and becomes writable when the tail ends (note
# 257, R1c and R2). So the headroom bought nothing but a window 2 s late,
# which is the opposite of "a window at once". With the socket gone, the
# relaunch's `.deliver` finds nobody and goes straight to its open.
#
# Final flush on window close -- whatever the debounce timers hadn't
# gotten to yet still has to land before the process exits. This used to
# be spelled out here, against this file's own `db` local; it now lives in
# `App#shutdown!` so that it acts on whichever database the app currently
# holds (File > Open database can have replaced it).
#
# Still called before `close_window` rather than after, and that ordering
# is load-bearing again. It was, while a toolkit context held GL textures
# allocated against this window; ADR-0018 removed the last such context
# and for a while this was only a database flush, i.e. a habit worth
# keeping rather than a constraint. #87 gave burl its own textures with
# their own lifetime, `App#shutdown!` ends by unloading them, and
# `UnloadTexture` after the window is gone is a call into a GL context
# that no longer exists. Moving this line below `close_window` would not
# fail loudly; it would corrupt or crash on the way out, occasionally.
app.shutdown!
# This one *is* a constraint again, which is what ticket #121 put back.
# The compile cache holds GL programs, and a program belongs to the
# context that created it: `UnloadShader` after `CloseWindow` is
# undefined behaviour rather than a late free. Kept as its own line
# rather than folded into `#shutdown!` so the ordering is visible at the
# only place that could get it wrong.
app.unload_shader_cache!
# Prints what the gate bought, and frees the floor log's last frame when
# `BURL_UI_FLOOR_LOG` kept one. It holds no GL resource since plan 1509
# NOTARGET; it stays above `close_window` with the other shutdowns.
composite.shutdown!
Raylib.close_window

# #520. Unlinks the socket so the next start binds rather than clearing
# debris first -- and, since Open 360, so a relaunch during the tail
# below is not kept waiting on a socket nobody will answer (see the exit
# order above).
#
# **Best-effort on purpose, and the code does not depend on it running.**
# A kill -9 never reaches this line, so `Instance.deliver` treats a
# refused connect as debris and replaces it -- which means an orderly
# close is a tidiness, not a correctness requirement. A seam that needed
# its own cleanup to have run would be broken by the first crash.
handoff.close

# The render hook's lock, if it is still held (`never`), goes before the
# app's own close, so the close is never the one left waiting on it.
hold_lock.try(&.release!)
app.close_database!

# #563: drain and stop the export fiber, and **the ordering above it is
# what decides this line's position rather than anything about tracing.**
#
# `app.close_database!` is the last thing in this process that emits a
# span -- it saves or compacts and closes, so `burl.db.save`,
# `burl.db.compact` and `burl.db.close` can all be minted inside it, as
# `burl.ui.flush_body` can inside `app.shutdown!` before it. The flush
# cannot move up past either without losing those spans.
#
# Below `close_window` rather than between the two, which is a choice and
# not a consequence. `Exporter#shutdown` waits up to five seconds against
# a collector that may not answer, and it does that by polling with
# `sleep` -- real Crystal IO, on this fiber, with the frame loop over.
# Holding a window on screen for five seconds after the person closed it
# would be tracing changing what it measures; holding a process with no
# window is what every other program does on the way out.
#
# **Since #569 S2 that includes a quit during the enable-time resolve.**
# The export fiber starts at construction and resolves first, in
# `burl-network`; a person who quits while that `getaddrinfo` is still
# blocked (a collector behind a VPN that is not up) gets their window
# closed at once, and the process then waits out the flush -- up to the
# whole `Exporter::DEFAULT_FLUSH_TIMEOUT`, five seconds -- because the
# fiber cannot answer a flush until the lookup returns. Before S2 that
# lookup froze the window instead, so this is the better of the two.
#
# It touches no GL and no database, so nothing above it depends on it,
# and nothing below it does either: the manifest write is the render
# harness's and has never known about this.
#
# A `false` return means the deadline expired with a POST still in
# flight, which loses those spans because this process is about to
# leave. It is not reported: this is the exit path, the person has
# closed their notebook, and ADR-0044 §7's answer to a non-export is the
# panel and the health record rather than a line on the way out.
trace_exporter.try(&.shutdown)

# Written after the loop, from the records captured on the frame that was
# actually photographed, so the manifest and the PNG describe the same
# frame rather than two adjacent ones.
app.write_manifest(manifest_path) if manifest_path

if screenshot_path
  written = File.join(Dir.current, File.basename(screenshot_path))
  # raylib logs its own export failures but does not report them to the
  # caller, so confirm the file is really there before claiming success —
  # a check that trusts raylib's word here would pass on a no-op.
  if File.exists?(written) && File.size(written) > 0
    puts "burl: wrote screenshot #{written} (#{File.size(written)} bytes)"
  else
    STDERR.puts "burl: screenshot was requested but #{written} was not written"
    exit 1
  end
end
