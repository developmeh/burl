require "./spec_helper"
require "file_utils"
require "../src/burl_ui/settings"

private def with_temp_path(&)
  path = File.tempname("burl-ui-settings-spec", ".json")
  begin
    yield path
  ensure
    # A save also leaves its lock file beside the settings (`Settings.locked`).
    lock = File.join(File.dirname(path), ".#{File.basename(path)}.lock")
    {path, lock}.each { |f| File.delete(f) if File.exists?(f) }
  end
end

describe Burl::UI::Settings do
  it "defaults to DEFAULT_FONT_SIZE when nothing is on disk yet" do
    with_temp_path do |path|
      File.exists?(path).should be_false
      settings = Burl::UI::Settings.load(path)
      settings.font_size.should eq(Burl::UI::Settings::DEFAULT_FONT_SIZE)
    end
  end

  it "round-trips a saved font size" do
    with_temp_path do |path|
      settings = Burl::UI::Settings.new(font_size: 14)
      settings.save(path)

      reloaded = Burl::UI::Settings.load(path)
      reloaded.font_size.should eq(14)
    end
  end

  it "creates parent directories on save" do
    dir = File.tempname("burl-ui-settings-spec-dir")
    path = File.join(dir, "nested", "settings.json")
    begin
      Burl::UI::Settings.new(font_size: 16).save(path)
      Burl::UI::Settings.load(path).font_size.should eq(16)
    ensure
      FileUtils.rm_rf(dir) if Dir.exists?(dir)
    end
  end

  it "falls back to defaults rather than crash on a corrupt file" do
    with_temp_path do |path|
      File.write(path, "not json")
      settings = Burl::UI::Settings.load(path)
      settings.font_size.should eq(Burl::UI::Settings::DEFAULT_FONT_SIZE)
    end
  end

  it "clamps font size increases at MAX_FONT_SIZE" do
    settings = Burl::UI::Settings.new(font_size: Burl::UI::Settings::MAX_FONT_SIZE)
    settings.increase_font!
    settings.font_size.should eq(Burl::UI::Settings::MAX_FONT_SIZE)
  end

  it "clamps font size decreases at MIN_FONT_SIZE" do
    settings = Burl::UI::Settings.new(font_size: Burl::UI::Settings::MIN_FONT_SIZE)
    settings.decrease_font!
    settings.font_size.should eq(Burl::UI::Settings::MIN_FONT_SIZE)
  end

  it "increases and decreases within range" do
    settings = Burl::UI::Settings.new(font_size: 16)
    settings.increase_font!
    settings.font_size.should eq(17)
    settings.decrease_font!
    settings.decrease_font!
    settings.font_size.should eq(15)
  end

  # --- the three settings this item added ---------------------------

  it "defaults the new fields to the documented values" do
    with_temp_path do |path|
      settings = Burl::UI::Settings.load(path)
      settings.autosave_interval_seconds.should eq(Burl::UI::Settings::DEFAULT_AUTOSAVE_INTERVAL_SECONDS)
      settings.autosave_interval_seconds.should eq(30)
      settings.save_on_close.should be_true
      settings.wrap_at.should eq("window")
    end
  end

  it "round-trips every field through the same JSON file" do
    with_temp_path do |path|
      Burl::UI::Settings.new(font_size: 14,
        autosave_interval_seconds: 45,
        save_on_close: false,
        wrap_at: "80",
        attachment_link_threshold_mb: 25).save(path)

      reloaded = Burl::UI::Settings.load(path)
      reloaded.font_size.should eq(14)
      reloaded.autosave_interval_seconds.should eq(45)
      reloaded.save_on_close.should be_false
      reloaded.wrap_at.should eq("80")
      reloaded.attachment_link_threshold_mb.should eq(25)
    end
  end

  # --- the fill column (#158), which is not the wrap setting -----------
  #
  # These two numbers look alike and are opposites: `wrap_at` moves where
  # the pane draws its soft wrap and touches nothing, `fill_columns` is
  # what a `reflow-fill` writes into the buffer. The specs below are
  # about keeping them separate, which is the ticket's stated rule.
  describe "fill_columns" do
    it "defaults to 72 and is independent of wrap_at" do
      with_temp_path do |path|
        settings = Burl::UI::Settings.load(path)
        settings.fill_columns.should eq(Burl::UI::Settings::DEFAULT_FILL_COLUMNS)
        settings.fill_columns.should eq(72)
        # The default is a constant, not a reading of the view
        # preference: seeding it from `wrap_at` would make choosing
        # "80 columns" in Settings change what a later Apply writes.
        settings.wrap_at.should eq("window")
        settings.wrap_columns.should be_nil
      end
    end

    it "does not move when the wrap setting does" do
      settings = Burl::UI::Settings.new
      settings.set_wrap_at_index!(2)
      settings.wrap_at.should eq("80")
      settings.fill_columns.should eq(72)
    end

    it "round-trips through the JSON file" do
      with_temp_path do |path|
        Burl::UI::Settings.new(wrap_at: "100", fill_columns: 64).save(path)
        reloaded = Burl::UI::Settings.load(path)
        reloaded.fill_columns.should eq(64)
        reloaded.wrap_at.should eq("100")
      end
    end

    it "clamps rather than cycling, unlike the wrap list" do
      settings = Burl::UI::Settings.new
      settings.set_fill_columns!(Burl::UI::Settings::MIN_FILL_COLUMNS - 1)
      settings.fill_columns.should eq(Burl::UI::Settings::MIN_FILL_COLUMNS)
      settings.set_fill_columns!(Burl::UI::Settings::MAX_FILL_COLUMNS + 1)
      settings.fill_columns.should eq(Burl::UI::Settings::MAX_FILL_COLUMNS)
    end

    # Clamped on read as well, because `.load` puts JSON straight onto
    # the property: a hand-edited `"fill_columns": 0` would otherwise
    # reach `Reflow.fill` as a zero-width budget.
    it "clamps a value that arrived from a hand-edited file" do
      with_temp_path do |path|
        File.write(path, %({"font_size":14,"fill_columns":0}))
        settings = Burl::UI::Settings.load(path)
        settings.fill_columns_clamped.should eq(Burl::UI::Settings::MIN_FILL_COLUMNS)
      end
    end

    it "loads a settings file written before it existed" do
      with_temp_path do |path|
        File.write(path, %({"font_size":14,"wrap_at":"80"}))
        settings = Burl::UI::Settings.load(path)
        settings.fill_columns.should eq(Burl::UI::Settings::DEFAULT_FILL_COLUMNS)
      end
    end
  end

  # The upgrade path, which is the one that would break silently: every
  # settings.json written before this item holds `font_size` and nothing
  # else, and `JSON::Serializable` raises on a missing key unless the
  # instance variable carries a default. Reading a file rather than
  # constructing one, because that raise happens during parsing.
  it "loads a settings file written before these fields existed" do
    with_temp_path do |path|
      File.write(path, %({"font_size":14}))
      settings = Burl::UI::Settings.load(path)
      settings.font_size.should eq(14)
      settings.autosave_interval_seconds.should eq(30)
      settings.save_on_close.should be_true
      settings.wrap_at.should eq("window")
    end
  end

  it "clamps the autosave interval at both ends" do
    settings = Burl::UI::Settings.new
    settings.set_autosave_interval!(1)
    settings.autosave_interval_seconds.should eq(Burl::UI::Settings::MIN_AUTOSAVE_INTERVAL_SECONDS)
    settings.set_autosave_interval!(100_000)
    settings.autosave_interval_seconds.should eq(Burl::UI::Settings::MAX_AUTOSAVE_INTERVAL_SECONDS)
    settings.set_autosave_interval!(45)
    settings.autosave_interval_seconds.should eq(45)
  end

  it "clamps a font size set outright, not only one stepped into range" do
    settings = Burl::UI::Settings.new
    settings.set_font_size!(999)
    settings.font_size.should eq(Burl::UI::Settings::MAX_FONT_SIZE)
    settings.set_font_size!(0)
    settings.font_size.should eq(Burl::UI::Settings::MIN_FONT_SIZE)
  end

  # `wrap_columns` is what `App#recompute_layout!` reads to decide
  # `App#body_wrap`: `nil` wraps on the pane's measured pixel width
  # (ticket #209), an integer replaces that with a column count
  # outright. "80 columns" means 80 columns and deliberately does not
  # follow the window, which is the whole reason this short-circuit
  # exists.
  it "reads wrap_at as a column count, or nil for the window" do
    Burl::UI::Settings.new(wrap_at: "window").wrap_columns.should be_nil
    Burl::UI::Settings.new(wrap_at: "80").wrap_columns.should eq(80)
  end

  it "degrades an unusable wrap_at to the window rather than raising" do
    # A hand-edited file, or one from a version that grew another
    # option. Losing the setting is the right cost; refusing to draw a
    # body is not.
    Burl::UI::Settings.new(wrap_at: "sixty").wrap_columns.should be_nil
    Burl::UI::Settings.new(wrap_at: "0").wrap_columns.should be_nil
    Burl::UI::Settings.new(wrap_at: "-40").wrap_columns.should be_nil
    Burl::UI::Settings.new(wrap_at: "sixty").wrap_at_index.should eq(0)
  end

  it "cycles wrap_at through its options by index" do
    settings = Burl::UI::Settings.new
    settings.wrap_at_index.should eq(0)
    settings.set_wrap_at_index!(1)
    settings.wrap_at.should eq(Burl::UI::Settings::WRAP_AT_OPTIONS[1])
    # Past the end wraps around rather than clamping -- one verb steps
    # through the whole list (see `Settings#set_wrap_at_index!`).
    settings.set_wrap_at_index!(Burl::UI::Settings::WRAP_AT_OPTIONS.size)
    settings.wrap_at.should eq("window")
  end

  # raygui takes a dropdown's options as one `;`-separated string and an
  # index into it, so the labels and the values are two lists that must
  # stay the same length and the same order. Nothing else would catch
  # them drifting: a mismatch shows up as the dropdown quietly setting
  # the wrong value.
  it "keeps the raygui dropdown labels aligned with the option values" do
    labels = Burl::UI::Settings::WRAP_AT_LABELS.split(';')
    labels.size.should eq(Burl::UI::Settings::WRAP_AT_OPTIONS.size)
    labels[0].should eq("window")
    Burl::UI::Settings::WRAP_AT_OPTIONS.each_with_index do |value, i|
      next if value == "window"
      labels[i].should start_with(value)
    end
  end

  # --- the attachment threshold (D5) --------------------------------

  it "defaults the attachment link threshold to the mockup's own number" do
    with_temp_path do |path|
      settings = Burl::UI::Settings.load(path)
      settings.attachment_link_threshold_mb
        .should eq(Burl::UI::Settings::DEFAULT_ATTACHMENT_LINK_THRESHOLD_MB)
      settings.attachment_link_threshold_mb.should eq(50)
    end
  end

  it "round-trips the attachment link threshold through the JSON file" do
    with_temp_path do |path|
      Burl::UI::Settings.new(attachment_link_threshold_mb: 12).save(path)
      Burl::UI::Settings.load(path).attachment_link_threshold_mb.should eq(12)
    end
  end

  # Same upgrade path the three fields above already guard: every
  # settings.json written before this item has no `attachment_link_threshold_mb`
  # key, and `JSON::Serializable` raises on a missing key unless the
  # instance variable carries a default.
  it "loads a settings file written before the attachment threshold existed" do
    with_temp_path do |path|
      File.write(path, %({"font_size":14,"autosave_interval_seconds":45,) +
                       %("save_on_close":false,"wrap_at":"80"}))
      settings = Burl::UI::Settings.load(path)
      settings.font_size.should eq(14)
      settings.attachment_link_threshold_mb.should eq(50)
    end
  end

  it "clamps the attachment link threshold at both ends" do
    settings = Burl::UI::Settings.new
    settings.set_attachment_link_threshold_mb!(0)
    settings.attachment_link_threshold_mb
      .should eq(Burl::UI::Settings::MIN_ATTACHMENT_LINK_THRESHOLD_MB)
    settings.set_attachment_link_threshold_mb!(-5)
    settings.attachment_link_threshold_mb
      .should eq(Burl::UI::Settings::MIN_ATTACHMENT_LINK_THRESHOLD_MB)
    settings.set_attachment_link_threshold_mb!(10_000)
    settings.attachment_link_threshold_mb
      .should eq(Burl::UI::Settings::MAX_ATTACHMENT_LINK_THRESHOLD_MB)
    settings.set_attachment_link_threshold_mb!(20)
    settings.attachment_link_threshold_mb.should eq(20)
  end

  # The ceiling is not a taste decision: `backend/db/schema.sql`'s tier-1
  # `sqlar` table carries `CHECK (sz <= 67108864)`. A threshold above 64
  # would be the settings panel authorising an embed the schema then
  # refuses, so this asserts the relationship rather than the number --
  # under either reading of "MB", and with the default inside the range.
  it "keeps the threshold ceiling under the schema's own sqlar CHECK" do
    sqlar_check_bytes = 67_108_864
    max = Burl::UI::Settings::MAX_ATTACHMENT_LINK_THRESHOLD_MB
    (max * 1000 * 1000).should be <= sqlar_check_bytes
    (max * 1024 * 1024).should be <= sqlar_check_bytes
    Burl::UI::Settings::MIN_ATTACHMENT_LINK_THRESHOLD_MB.should be > 0
    Burl::UI::Settings::DEFAULT_ATTACHMENT_LINK_THRESHOLD_MB
      .should be <= max
    Burl::UI::Settings::DEFAULT_ATTACHMENT_LINK_THRESHOLD_MB
      .should be >= Burl::UI::Settings::MIN_ATTACHMENT_LINK_THRESHOLD_MB
  end

  # --- the tab width (#187) -------------------------------------------

  it "defaults the tab size to four spaces" do
    with_temp_path do |path|
      settings = Burl::UI::Settings.load(path)
      settings.tab_size.should eq(Burl::UI::Settings::DEFAULT_TAB_SIZE)
      settings.tab_size.should eq(4)
      settings.indent_string.should eq("    ")
    end
  end

  it "round-trips the tab size through the JSON file" do
    with_temp_path do |path|
      Burl::UI::Settings.new(tab_size: 2).save(path)
      Burl::UI::Settings.load(path).tab_size.should eq(2)
    end
  end

  # The same upgrade path every field added since `font_size` has
  # needed: no `settings.json` on disk today holds this key, and
  # `JSON::Serializable` raises on a missing key unless the instance
  # variable carries a default.
  it "loads a settings file written before the tab size existed" do
    with_temp_path do |path|
      File.write(path, %({"font_size":14,"autosave_interval_seconds":45,) +
                       %("save_on_close":false,"wrap_at":"80"}))
      settings = Burl::UI::Settings.load(path)
      settings.font_size.should eq(14)
      settings.tab_size.should eq(4)
    end
  end

  it "clamps the tab size at both ends" do
    settings = Burl::UI::Settings.new
    settings.set_tab_size!(0)
    settings.tab_size.should eq(Burl::UI::Settings::MIN_TAB_SIZE)
    settings.set_tab_size!(-3)
    settings.tab_size.should eq(Burl::UI::Settings::MIN_TAB_SIZE)
    settings.set_tab_size!(99)
    settings.tab_size.should eq(Burl::UI::Settings::MAX_TAB_SIZE)
    settings.set_tab_size!(2)
    settings.tab_size.should eq(2)
  end

  # Clamped at `.load` and again on read: the plain `tab_size=` setter takes
  # any number, and a `"tab_size": 0` reaching the editor would make an
  # empty indent string and leave Tab silently dead. The file keeps the 0.
  it "clamps a hand-edited tab size on the way out of the file" do
    with_temp_path do |path|
      File.write(path, %({"font_size":18,"tab_size":0}))
      settings = Burl::UI::Settings.load(path)
      settings.tab_size.should eq(Burl::UI::Settings::MIN_TAB_SIZE)
      settings.tab_size_clamped.should eq(Burl::UI::Settings::MIN_TAB_SIZE)
      settings.indent_string.should eq(" ")
    end
  end

  # The indent is spaces, and that is the soft-tab decision rather than
  # an implementation detail: `Fonts.load` bakes 95 glyphs from codepoint
  # 32, so a tab (codepoint 9) has no glyph, no measured width and no tab
  # stop anywhere in this app. See `App#indent_body_lines!`.
  it "builds the indent out of spaces and nothing else" do
    Burl::UI::Settings.new(tab_size: 3).indent_string.should eq("   ")
    Burl::UI::Settings.new(tab_size: 8).indent_string.should_not contain('\t')
  end

  it "does not move when the fill column or the wrap setting does" do
    # Three numbers in one panel, and the two above it are both about
    # *columns of a line*. This one is about a keypress.
    settings = Burl::UI::Settings.new
    settings.set_wrap_at_index!(2)
    settings.set_fill_columns!(64)
    settings.tab_size.should eq(Burl::UI::Settings::DEFAULT_TAB_SIZE)
  end

  # --- #261: the inline-image scale -----------------------------------

  # The default is the previous release's fixed behaviour, which is what
  # makes this field free: every committed golden was recorded at 100 and
  # none of them moves because the setting now exists.
  it "defaults the image scale to full size" do
    with_temp_path do |path|
      settings = Burl::UI::Settings.load(path)
      settings.image_scale_percent
        .should eq(Burl::UI::Settings::DEFAULT_IMAGE_SCALE_PERCENT)
      settings.image_scale_percent.should eq(100)
    end
  end

  it "round-trips the image scale through the JSON file" do
    with_temp_path do |path|
      Burl::UI::Settings.new(image_scale_percent: 40).save(path)
      Burl::UI::Settings.load(path).image_scale_percent.should eq(40)
    end
  end

  # #467: the one step the panel's spinner and the two verbs both take
  # (burl-fb's ruling, 2026-10-18).
  it "steps the image scale by ten from a value on the grid" do
    Burl::UI::Settings.image_scale_step(50, true).should eq(60)
    Burl::UI::Settings.image_scale_step(50, false).should eq(40)
  end

  it "snaps an off-grid image scale to the next ten in the direction pressed" do
    Burl::UI::Settings.image_scale_step(55, true).should eq(60)
    Burl::UI::Settings.image_scale_step(55, false).should eq(50)
    Burl::UI::Settings.image_scale_step(51, true).should eq(60)
    Burl::UI::Settings.image_scale_step(59, false).should eq(50)
  end

  it "keeps a stepped image scale inside its range" do
    Burl::UI::Settings.image_scale_step(100, true).should eq(100)
    Burl::UI::Settings.image_scale_step(95, true).should eq(100)
    Burl::UI::Settings.image_scale_step(10, false).should eq(10)
    Burl::UI::Settings.image_scale_step(15, false).should eq(10)
  end

  # The upgrade path every field added since `font_size` has needed: no
  # `settings.json` on disk holds this key, and `JSON::Serializable`
  # raises on a missing key unless the instance variable has a default.
  it "loads a settings file written before the image scale existed" do
    with_temp_path do |path|
      File.write(path, %({"font_size":14,"tab_size":2,"spellcheck":false}))
      settings = Burl::UI::Settings.load(path)
      settings.font_size.should eq(14)
      settings.image_scale_percent.should eq(100)
    end
  end

  # **The ceiling is the height cap being non-negotiable, expressed as a
  # number.** Anything above 100 would multiply `App#image_max_height`
  # up past the eight rows #87 refused to let one photograph exceed, so
  # this setting can reduce and cannot enlarge.
  it "clamps the image scale at both ends" do
    settings = Burl::UI::Settings.new
    settings.set_image_scale_percent!(0)
    settings.image_scale_percent
      .should eq(Burl::UI::Settings::MIN_IMAGE_SCALE_PERCENT)
    settings.set_image_scale_percent!(-40)
    settings.image_scale_percent
      .should eq(Burl::UI::Settings::MIN_IMAGE_SCALE_PERCENT)
    settings.set_image_scale_percent!(400)
    settings.image_scale_percent
      .should eq(Burl::UI::Settings::MAX_IMAGE_SCALE_PERCENT)
    settings.image_scale_percent.should eq(100)
    settings.set_image_scale_percent!(50)
    settings.image_scale_percent.should eq(50)
  end

  # Clamped at `.load` and again on read, and this is the field where that
  # matters most: the plain `image_scale_percent=` setter takes any number,
  # and the read clamp is what stands between it and a 704-pixel
  # photograph in the body pane. The file keeps the 400.
  it "clamps a hand-edited image scale on the way out of the file" do
    with_temp_path do |path|
      File.write(path, %({"font_size":18,"image_scale_percent":400}))
      settings = Burl::UI::Settings.load(path)
      settings.image_scale_percent.should eq(Burl::UI::Settings::MAX_IMAGE_SCALE_PERCENT)
      settings.image_scale_percent_clamped
        .should eq(Burl::UI::Settings::MAX_IMAGE_SCALE_PERCENT)
    end
  end

  # The stepping verbs move by this, and both ends of the range are
  # reachable from the default by whole steps -- otherwise the keyboard
  # could get near the floor and never onto it, which is the kind of
  # off-by-one nobody notices until they are holding the key down.
  it "steps from the default onto both ends of the range" do
    step = Burl::UI::Settings::IMAGE_SCALE_STEP_PERCENT
    span = Burl::UI::Settings::MAX_IMAGE_SCALE_PERCENT -
           Burl::UI::Settings::MIN_IMAGE_SCALE_PERCENT
    (span % step).should eq 0
    settings = Burl::UI::Settings.new
    (span // step).times do
      settings.set_image_scale_percent!(settings.image_scale_percent_clamped - step)
    end
    settings.image_scale_percent
      .should eq(Burl::UI::Settings::MIN_IMAGE_SCALE_PERCENT)
  end

  # --- the recent-databases list (ticket #11) -------------------------

  it "records recent databases most-recent-first, absolute" do
    settings = Burl::UI::Settings.new
    settings.recent_paths.should be_empty
    settings.record_recent!("/tmp/one.burl")
    settings.record_recent!("/tmp/two.burl")
    settings.recent_paths.should eq(["/tmp/two.burl", "/tmp/one.burl"])
  end

  # A relative path recorded from one working directory names a
  # different file from another, and `./notes.burl` and the absolute
  # path to the same database must be one entry, not two.
  it "expands a relative path before recording it" do
    settings = Burl::UI::Settings.new
    settings.record_recent!("relative.burl")
    settings.recent_paths.first.should eq(File.expand_path("relative.burl"))
    settings.record_recent!(File.expand_path("relative.burl"))
    settings.recent_paths.size.should eq(1)
  end

  it "deduplicates, moving a re-opened database back to the front" do
    settings = Burl::UI::Settings.new
    settings.record_recent!("/tmp/a.burl")
    settings.record_recent!("/tmp/b.burl")
    settings.record_recent!("/tmp/c.burl")
    settings.record_recent!("/tmp/a.burl")
    settings.recent_paths.should eq(["/tmp/a.burl", "/tmp/c.burl", "/tmp/b.burl"])
  end

  # Bounded on write: the file is appended to for the life of a
  # config directory, and nothing else ever trims it.
  it "bounds the list at MAX_RECENT_PATHS, dropping the oldest" do
    settings = Burl::UI::Settings.new
    max = Burl::UI::Settings::MAX_RECENT_PATHS
    (max + 3).times { |i| settings.record_recent!("/tmp/db-#{i}.burl") }
    settings.recent_paths.size.should eq(max)
    settings.recent_paths.first.should eq("/tmp/db-#{max + 2}.burl")
    settings.recent_paths.should_not contain("/tmp/db-0.burl")
  end

  # The menu is built from what is actually there, so a database that
  # has been deleted (or sits on an unmounted volume) is never offered
  # -- and is *not* forgotten, so it comes back when it does.
  it "filters missing paths out of the menu list without forgetting them" do
    with_temp_path do |path|
      File.write(path, "not really a database, but it exists")
      settings = Burl::UI::Settings.new
      settings.record_recent!("/nonexistent/gone.burl")
      settings.record_recent!(path)
      settings.existing_recent_paths.should eq([path])
      settings.recent_paths.size.should eq(2)
    end
  end

  # Bounded on read as well as on write: `app_file_menu.cr` raises on a
  # menu entry naming an action `@actions` has no key for, and only
  # `MAX_RECENT_PATHS` `open-recent:n` actions exist -- so a hand-edited
  # settings.json holding fifty paths must not be able to produce a
  # fifty-row menu.
  it "bounds the menu list even when the file on disk holds more" do
    settings = Burl::UI::Settings.new
    settings.recent_paths = (0...50).map { |i| "/tmp/hand-edited-#{i}.burl" }
    settings.existing_recent_paths.size
      .should be <= Burl::UI::Settings::MAX_RECENT_PATHS
  end

  it "forgets a path that failed to open" do
    settings = Burl::UI::Settings.new
    settings.record_recent!("/tmp/bad.burl")
    settings.record_recent!("/tmp/good.burl")
    settings.forget_recent!("/tmp/bad.burl")
    settings.recent_paths.should eq(["/tmp/good.burl"])
  end

  it "round-trips the recent list through the settings file" do
    with_temp_path do |path|
      settings = Burl::UI::Settings.new
      settings.record_recent!("/tmp/kept.burl")
      settings.save(path)
      Burl::UI::Settings.load(path).recent_paths.should eq(["/tmp/kept.burl"])
    end
  end

  # The same upgrade path every other field here guards: every
  # settings.json written before this item has no `recent_paths` key,
  # and `JSON::Serializable` raises on a missing key unless the
  # instance variable carries a default.
  it "loads a settings file written before the recent list existed" do
    with_temp_path do |path|
      File.write(path, %({"font_size":14}))
      settings = Burl::UI::Settings.load(path)
      settings.font_size.should eq(14)
      settings.recent_paths.should be_empty
    end
  end

  # The label is what a 160px menu row can hold at 16px -- see
  # `RECENT_LABEL_MAX_CHARS`. The head is kept because file names differ
  # at the front; the "..." is ASCII because the font atlas holds
  # raylib's 95 default glyphs and nothing else.
  it "labels a recent database by file name, truncated to fit the row" do
    Burl::UI::Settings.recent_label("/home/someone/notes/work.burl").should eq("work.burl")
    max = Burl::UI::Settings::RECENT_LABEL_MAX_CHARS
    long = Burl::UI::Settings.recent_label("/tmp/a-very-long-database-name-indeed.burl")
    long.size.should eq(max)
    long.should eq("a-very-long-dat...")
    long.each_char { |c| c.ord.should be < 128 }
  end

  # Ticket #22. These are the assertions the render harness structurally
  # cannot make: it runs in a fresh `mktemp` directory every time, so a
  # golden of a menu row carrying a parent directory would name a
  # different directory on every recording. The behaviour is pure string
  # work over a list, so it belongs here rather than in a picture.
  describe ".recent_labels" do
    it "leaves a list with no collisions exactly as .recent_label would" do
      paths = ["/home/someone/work/notes.burl", "/home/someone/personal/journal.burl"]
      Burl::UI::Settings.recent_labels(paths).should eq(["notes.burl", "journal.burl"])
      # The stated contract, and the reason the harness is unaffected:
      # an uncontested path gets the single-path answer, unchanged.
      paths.each_with_index do |path, i|
        Burl::UI::Settings.recent_labels(paths)[i]
          .should eq(Burl::UI::Settings.recent_label(path))
      end
    end

    it "adds one directory when two file names collide" do
      # Short directory names on purpose: `RECENT_LABEL_MAX_CHARS` is 18
      # and `personal/notes.burl` is 19, so a longer pair would be
      # asserting the truncation rule rather than the disambiguation
      # one. The truncated case has its own example below, and it is
      # not a hypothetical -- a disambiguated label is longer than a
      # bare file name by construction, so it meets the ceiling easily.
      Burl::UI::Settings.recent_labels([
        "/home/someone/work/notes.burl",
        "/home/someone/play/notes.burl",
      ]).should eq(["work/notes.burl", "play/notes.burl"])
    end

    it "deepens only the rows that are still ambiguous" do
      # `q1` under two different years needs two components; `q2` is
      # already unique at one and must not be dragged deeper with them.
      # This is the case that separates "shortest distinguishing tail"
      # from "expand the whole colliding group equally".
      Burl::UI::Settings.recent_labels([
        "/notes/2024/q1/notes.burl",
        "/notes/2025/q1/notes.burl",
        "/notes/2024/q2/notes.burl",
      ]).should eq(["2024/q1/notes.burl", "2025/q1/notes.burl", "q2/notes.burl"])
    end

    it "does not disambiguate a path from itself" do
      # Two entries for one file are one file, and no amount of extra
      # path will ever tell them apart. Without the identical-group
      # guard the loop deepens them until it runs out of components and
      # labels one file with its whole path -- which is what the first
      # version of this did, caught here.
      Burl::UI::Settings.recent_labels([
        "/home/someone/notes.burl",
        "/home/someone/notes.burl",
      ]).should eq(["notes.burl", "notes.burl"])
    end

    it "truncates a disambiguated label from the head, like any other" do
      labels = Burl::UI::Settings.recent_labels([
        "/a/an-extremely-long-directory-name/notes.burl",
        "/b/another-quite-long-directory/notes.burl",
      ])
      max = Burl::UI::Settings::RECENT_LABEL_MAX_CHARS
      labels.each do |label|
        label.size.should be <= max
        label.each_char { |c| c.ord.should be < 128 }
      end
      # The head is what survives, so the directory that does the
      # disambiguating is the part still on screen -- which is the whole
      # point of keeping the head rather than the tail here.
      labels[0].should start_with("an-extremely")
      labels[1].should start_with("another-quite")
      labels[0].should_not eq(labels[1])
    end

    it "handles an empty list" do
      Burl::UI::Settings.recent_labels([] of String).should be_empty
    end
  end

  # #331. These cover the half of the feature that is a value in a file;
  # the half that decides *which* size gets written -- the last
  # non-maximised one -- is a per-frame read of
  # `Raylib.window_maximized?`, which no spec here can reach and which
  # the live xdotool/wmctrl pass is the proof of instead.
  describe "the remembered window size" do
    it "defaults to 1440x900, which #461 chose and #331's clamp makes safe" do
      with_temp_path do |path|
        File.exists?(path).should be_false
        settings = Burl::UI::Settings.load(path)
        # The literal as well as the constants: a spec that compared the
        # constants only to themselves would pass whatever they became.
        settings.window_size.should eq({1440, 900})
        settings.window_size.should eq({Burl::UI::Settings::DEFAULT_WINDOW_WIDTH,
                                        Burl::UI::Settings::DEFAULT_WINDOW_HEIGHT})
      end
    end

    it "round-trips a size through the file" do
      with_temp_path do |path|
        settings = Burl::UI::Settings.new
        settings.set_window_state!(1280, 800, false)
        settings.save(path)

        reloaded = Burl::UI::Settings.load(path)
        reloaded.window_size.should eq({1280, 800})
      end
    end

    it "keeps a size larger than any monitor, because the ceiling is not the file's" do
      # A size saved on a 4K desk monitor is not wrong when the laptop
      # reopens it -- it is simply too big for *that* display, which is
      # `ui.cr`'s problem and is reversible when the desk comes back.
      settings = Burl::UI::Settings.new
      settings.set_window_state!(3840, 2160, false)
      settings.window_size.should eq({3840, 2160})
    end

    it "clamps up to the min-size floor on write" do
      settings = Burl::UI::Settings.new
      settings.set_window_state!(120, 40, false)
      settings.window_size.should eq({Burl::UI::Settings::MIN_WINDOW_WIDTH,
                                      Burl::UI::Settings::MIN_WINDOW_HEIGHT})
    end

    it "clamps up to the floor on read too, for a hand-edited file" do
      # `JSON::Serializable` writes the property directly and never
      # passes through `#set_window_state!`, and `set_window_min_size`
      # constrains a window manager rather than `InitWindow`. So the
      # read is the only thing between this file and a window with no
      # room for #330's settings panel above the footer.
      with_temp_path do |path|
        File.write(path, %({"font_size":18,"window_width":40,"window_height":12}))
        settings = Burl::UI::Settings.load(path)
        settings.window_size.should eq({Burl::UI::Settings::MIN_WINDOW_WIDTH,
                                        Burl::UI::Settings::MIN_WINDOW_HEIGHT})
      end
    end

    it "loads a settings.json written before this field existed" do
      # Every file on disk today. The declaration defaults are what
      # `JSON::Serializable` falls back to for a missing key; without
      # them this parse raises and the app loses every other setting too.
      with_temp_path do |path|
        File.write(path, %({"font_size":14}))
        settings = Burl::UI::Settings.load(path)
        settings.font_size.should eq(14)
        # #461's pair, not the 800x450 such a file would have opened at
        # before it: a settings.json with no window keys has no opinion
        # to preserve, so it gets whatever the current default is.
        settings.window_size.should eq({1440, 900})
      end
    end

    # Open 359, the first of its three causes: a save made for any other
    # reason -- the recents write runs on every launch -- used to write
    # the default size out as a value, and a later default could never
    # reach that file again. That is how Paul's came to say 800x450.
    it "does not write a size nobody chose when saving for another reason" do
      with_temp_path do |path|
        File.write(path, %({"font_size":14}))
        settings = Burl::UI::Settings.load(path)
        settings.record_recent!("/tmp/a.burl")
        settings.save(path)
        stored = JSON.parse(File.read(path)).as_h
        stored.has_key?("recent_paths").should be_true
        stored.has_key?("window_width").should be_false
        stored.has_key?("window_height").should be_false
        stored.has_key?("window_maximized").should be_false
      end
    end

    it "round-trips maximised beside the restored size" do
      with_temp_path do |path|
        settings = Burl::UI::Settings.new
        settings.set_window_state!(1100, 700, true)
        settings.save(path)

        reloaded = Burl::UI::Settings.load(path)
        reloaded.window_size.should eq({1100, 700})
        reloaded.window_maximized?.should be_true
      end
    end

    it "reads a file with no maximised key as not maximised" do
      with_temp_path do |path|
        File.write(path, %({"window_width":1100,"window_height":700}))
        Burl::UI::Settings.load(path).window_maximized?.should be_false
      end
    end

    it "keeps the size unwritten when a maximised session never saw one" do
      with_temp_path do |path|
        settings = Burl::UI::Settings.new
        settings.set_window_state!(nil, nil, true)
        settings.save(path)
        stored = JSON.parse(File.read(path)).as_h
        stored["window_maximized"].as_bool.should be_true
        stored.has_key?("window_width").should be_false
        Burl::UI::Settings.load(path).window_size.should eq({1440, 900})
      end
    end

    # The third cause: two burls, one file. `first` remembers its window
    # on the way out; `second` loaded the old state at launch and then
    # saves for an unrelated reason. Measured under marco before this
    # guard existed: the file went 800x450 -> 1100x700 -> 800x450.
    it "does not put a stale window state back when saving for another reason" do
      with_temp_path do |path|
        File.write(path, %({"window_width":800,"window_height":450}))
        first = Burl::UI::Settings.load(path)
        second = Burl::UI::Settings.load(path)

        first.set_window_state!(1100, 700, true)
        first.save(path)
        second.set_context_pane_width!(300)
        second.save(path)

        reloaded = Burl::UI::Settings.load(path)
        reloaded.window_size.should eq({1100, 700})
        reloaded.window_maximized?.should be_true
        reloaded.context_pane_width.should eq(300)
      end
    end

    # The control for the one above: the guard must not stop a process
    # that DID set the window state from writing it -- the last window
    # closed is the one reopened.
    it "still writes the window state of the process that set it" do
      with_temp_path do |path|
        File.write(path, %({"window_width":800,"window_height":450}))
        first = Burl::UI::Settings.load(path)
        second = Burl::UI::Settings.load(path)

        first.set_window_state!(1100, 700, true)
        first.save(path)
        second.set_window_state!(900, 600, false)
        second.save(path)

        reloaded = Burl::UI::Settings.load(path)
        reloaded.window_size.should eq({900, 600})
        reloaded.window_maximized?.should be_false
      end
    end
  end

  # #451. The same story as the window size above -- a geometry the app
  # observes somebody choosing and writes down, not a row anybody types
  # a number into -- with the drag itself, and the window clamp that can
  # override this width without changing it, living in `App` and
  # `Layout` where a display is needed to reach them.
  describe "the remembered CONTEXT column width" do
    it "defaults to 220, with 170 surviving as the minimum" do
      with_temp_path do |path|
        File.exists?(path).should be_false
        settings = Burl::UI::Settings.load(path)
        # The literal as well as the constant, for the reason the window
        # size's own default spec gives.
        #
        # **This spec is what #451's two commits were split around.** The
        # mechanism commit asserted 170 here and said in this comment
        # that the second commit would change it to 220; the second
        # commit duly failed on this line first. That is the spec doing
        # its job -- the default cannot move quietly, because a literal
        # says out loud that it moved. `MIN_CONTEXT_PANE_W` is still 170
        # and still the floor a squeezed window falls back to, which is
        # what keeps every golden recorded at that width meaningful.
        settings.context_pane_width_clamped.should eq 220
        settings.context_pane_width_clamped
          .should eq Burl::UI::Settings::DEFAULT_CONTEXT_PANE_W
      end
    end

    it "round-trips a width through the file" do
      with_temp_path do |path|
        settings = Burl::UI::Settings.new
        settings.set_context_pane_width!(320)
        settings.save(path)
        Burl::UI::Settings.load(path).context_pane_width_clamped.should eq 320
      end
    end

    it "clamps at both ends on write, unlike the window size" do
      # The asymmetry is deliberate and `#set_context_pane_width!` says
      # why: a window larger than any monitor is a size somebody
      # genuinely chose on a display they will plug back in, so the file
      # keeps it; a column wider than the drag maximum is not reachable
      # on any display at all, so there is no such choice to preserve.
      settings = Burl::UI::Settings.new
      settings.set_context_pane_width!(20)
      settings.context_pane_width.should eq Burl::UI::Settings::MIN_CONTEXT_PANE_W
      settings.set_context_pane_width!(5000)
      settings.context_pane_width.should eq Burl::UI::Settings::MAX_CONTEXT_PANE_W
    end

    it "clamps on read too, for a hand-edited file" do
      # `JSON::Serializable` writes the property directly and never
      # passes through the setter -- `#window_size`'s reason exactly.
      # A column narrower than its own padding is the failure here.
      with_temp_path do |path|
        File.write(path, %({"font_size":18,"context_pane_width":12}))
        Burl::UI::Settings.load(path)
          .context_pane_width_clamped.should eq Burl::UI::Settings::MIN_CONTEXT_PANE_W
      end
    end

    it "loads a settings.json written before this field existed" do
      # Every file on disk before #451, which is every file on disk --
      # and this is the existing-installs consequence stated as a test.
      # A `settings.json` with no `context_pane_width` key takes the
      # declaration default, so **every existing user opens with a 220
      # column on their next launch**, including everyone who has never
      # touched the splitter this ticket added. That is intended, and it
      # is #461's shape one ticket later: a default change is a change
      # to installs, not only to first runs.
      with_temp_path do |path|
        File.write(path, %({"font_size":14}))
        settings = Burl::UI::Settings.load(path)
        settings.font_size.should eq(14)
        settings.context_pane_width_clamped.should eq 220
      end
    end
  end

  it "BURL_UI_SETTINGS overrides the default path" do
    with_temp_path do |path|
      ENV["BURL_UI_SETTINGS"] = path
      begin
        Burl::UI::Settings.default_path.should eq(path)
      ensure
        ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end
end

# #563, ADR-0044 §4: the collector's address is per machine and never in
# the `.burl`, so these three follow every other per-person preference's
# rules rather than getting rules of their own.
describe "Burl::UI::Settings tracing" do
  it "defaults to off with a blank endpoint and CA file" do
    settings = Burl::UI::Settings.new
    settings.tracing_enabled.should be_false
    settings.tracing_endpoint.should eq("")
    settings.tracing_ca_file.should eq("")
  end

  it "keeps wire_gzip across a save, and defaults it off (plan 247 WIRECOMPRESS)" do
    Burl::UI::Settings.new.wire_gzip.should be_false
    on = Burl::UI::Settings.from_json(%({"wire_gzip": true}))
    on.wire_gzip.should be_true
    Burl::UI::Settings.from_json(on.to_json).wire_gzip.should be_true
  end

  it "loads a settings.json written before these three keys existed" do
    # Every file on disk before #563, which is every file on disk today.
    # `JSON::Serializable` falls back to the declaration default for a
    # missing key rather than raising, so an old file still parses and
    # still answers "off" for tracing -- the same consequence
    # `context_pane_width`'s identical test states two tickets earlier.
    with_temp_path do |path|
      File.write(path, %({"font_size":14}))
      settings = Burl::UI::Settings.load(path)
      settings.font_size.should eq(14)
      settings.tracing_enabled.should be_false
      settings.tracing_endpoint.should eq("")
      settings.tracing_ca_file.should eq("")
    end
  end

  it "round-trips a saved tracing configuration" do
    with_temp_path do |path|
      settings = Burl::UI::Settings.new(
        tracing_enabled: true,
        tracing_endpoint: "http://lenovo-server:4318",
        tracing_ca_file: "/etc/ssl/observability-ca.crt")
      settings.save(path)

      reloaded = Burl::UI::Settings.load(path)
      reloaded.tracing_enabled.should be_true
      reloaded.tracing_endpoint.should eq("http://lenovo-server:4318")
      reloaded.tracing_ca_file.should eq("/etc/ssl/observability-ca.crt")
    end
  end

  it "expands a leading ~ in tracing_ca_file, the way #record_recent! expands a path" do
    settings = Burl::UI::Settings.new(tracing_ca_file: "~/certs/ca.pem")
    settings.tracing_ca_file.should eq(File.join(Path.home.to_s, "certs", "ca.pem"))
  end

  it "expands a bare ~ to the home directory" do
    settings = Burl::UI::Settings.new(tracing_ca_file: "~")
    settings.tracing_ca_file.should eq(Path.home.to_s)
  end

  it "leaves an absolute path untouched" do
    settings = Burl::UI::Settings.new(tracing_ca_file: "/etc/ssl/ca.pem")
    settings.tracing_ca_file.should eq("/etc/ssl/ca.pem")
  end

  it "leaves a blank tracing_ca_file untouched" do
    settings = Burl::UI::Settings.new
    settings.tracing_ca_file.should eq("")
  end

  it "does not expand ~ in the stored field, only in the getter" do
    # `#to_json` writes `@tracing_ca_file` directly, never the expanded
    # getter -- so a settings.json written on this machine still reads
    # `~/...` literally, and the expansion travels with the reader
    # rather than being baked into the file.
    settings = Burl::UI::Settings.new(tracing_ca_file: "~/certs/ca.pem")
    settings.to_json.should contain(%q(~/certs/ca.pem))
  end

  it "is not in PINNABLE, and the exhaustive PORTABLE_KEYS assertion above stays green because of it" do
    Burl::UI::Settings::PINNABLE.should_not contain("tracing_enabled")
    Burl::UI::Settings::PINNABLE.should_not contain("tracing_endpoint")
    Burl::UI::Settings::PINNABLE.should_not contain("tracing_ca_file")
    Burl::FileSettings::NON_SETTINGS_KEYS.should_not contain("tracing_enabled")
    Burl::FileSettings::PORTABLE_KEYS.should_not contain("tracing_endpoint")
  end
end

# The two implementations of "where is settings.json" -- `ui/`'s own
# `Burl::UI::Settings.default_path` and the backend reader's
# `Burl::Trace::Settings.default_path`, spelled twice because
# `backend/` cannot see `ui/` (ADR-0044 §4) -- on `theme_spec.cr`'s
# terms for `THEME_OPTIONS`: a spec that CAN see both holds them
# together, because nothing else will notice if they drift.
describe "Burl::Trace::Settings.default_path agrees with Burl::UI::Settings.default_path" do
  it "agrees on the default, unset path" do
    Burl::Trace::Settings.default_path.should eq(Burl::UI::Settings.default_path)
  end

  it "agrees once BURL_UI_SETTINGS is set" do
    with_temp_path do |path|
      ENV["BURL_UI_SETTINGS"] = path
      begin
        Burl::Trace::Settings.default_path.should eq(path)
        Burl::UI::Settings.default_path.should eq(path)
        Burl::Trace::Settings.default_path.should eq(Burl::UI::Settings.default_path)
      ensure
        ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end

  it "reads the tracing keys a UI panel would have written" do
    with_temp_path do |path|
      ENV["BURL_UI_SETTINGS"] = path
      begin
        Burl::UI::Settings.new(
          tracing_enabled: true,
          tracing_endpoint: "http://lenovo-server:4318",
          tracing_ca_file: "/etc/ssl/observability-ca.crt"
        ).save

        file = Burl::Trace::Settings.read
        file.enabled.should be_true
        file.endpoint.should eq("http://lenovo-server:4318")
        file.ca_file.should eq("/etc/ssl/observability-ca.crt")
      ensure
        ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end
end

# The file's layer of the chain (ADR-0040 §4, ticket #49): what the open
# `.burl` pins wins over the person's field, never reaches the person's
# file, and degrades one step down when it cannot be read.
describe "Burl::UI::Settings pins" do
  it "spells the same pinnable keys as the backend's PORTABLE_KEYS" do
    # `PINNABLE` is the settings chain's members; `NON_SETTINGS_KEYS` is
    # the rest of what a file may pin. Their UNION is the portable set,
    # and asserting the union rather than equality is what keeps this
    # exhaustive: a new portable key must be classified deliberately
    # instead of landing in whichever list makes this pass. #525's
    # `guidance_enable` is the first key that is portable and is not a
    # `Settings` value.
    (Burl::UI::Settings::PINNABLE + Burl::FileSettings::NON_SETTINGS_KEYS)
      .should eq(Burl::FileSettings::PORTABLE_KEYS)
    Burl::UI::Settings::CUSTOM_THEME_OPTION.should eq(Burl::FileSettings::CUSTOM_THEME)
    Burl::UI::Settings::THEME_OPTIONS.last.should eq(Burl::UI::Settings::CUSTOM_THEME_OPTION)
  end

  it "answers the pin where there is one, and the person's field where there is not" do
    settings = Burl::UI::Settings.new(font_size: 18, wrap_at: "window", tab_size: 4, theme: "burl")
    settings.pins = {"font_size" => "14", "wrap_at" => "80"}
    settings.font_size.should eq(14)
    settings.wrap_at.should eq("80")
    settings.wrap_columns.should eq(80)
    settings.wrap_at_index.should eq(Burl::UI::Settings::WRAP_AT_OPTIONS.index("80"))
    settings.tab_size.should eq(4)
    settings.theme.should eq("burl")
    settings.pinned?("font_size").should be_true
    settings.pinned?("tab_size").should be_false
    settings.effective("font_size").should eq("14")
    settings.effective("tab_size").should eq("4")
    settings.effective("recent_paths").should be_nil
  end

  it "never writes a pin into settings.json" do
    with_temp_path do |path|
      settings = Burl::UI::Settings.new(font_size: 18)
      settings.pin!("font_size", "14")
      settings.font_size.should eq(14)
      settings.save(path)
      # The person's field is what lands on disk, and no key for the overlay
      # at all -- not a `pins` object, not the pinned value under its name.
      on_disk = JSON.parse(File.read(path))
      on_disk["font_size"].as_i.should eq(18)
      on_disk.as_h.has_key?("pins").should be_false
      reloaded = Burl::UI::Settings.load(path)
      reloaded.font_size.should eq(18)
      reloaded.pinned?("font_size").should be_false
    end
  end

  it "degrades an unreadable pin one step down the chain rather than failing" do
    settings = Burl::UI::Settings.new(font_size: 18, wrap_at: "60", tab_size: 4, theme: "burl")
    settings.pins = {
      "font_size" => "enormous", # not a number
      "wrap_at"   => "42",       # not one of the options
      "tab_size"  => "999",      # a number, clamped rather than dropped
      "theme"     => "custom",   # the one id a file cannot pin
    }
    settings.font_size.should eq(18)
    settings.wrap_at.should eq("60")
    settings.tab_size.should eq(Burl::UI::Settings::MAX_TAB_SIZE)
    settings.theme.should eq("burl")
    settings.pins = {"theme" => "solarized-light"}
    settings.theme.should eq("solarized-light")
    settings.theme_index.should eq(Burl::UI::Settings::THEME_OPTIONS.index("solarized-light"))
  end

  it "steps the effective font size, not the person's, while pinned" do
    settings = Burl::UI::Settings.new(font_size: 18)
    settings.pin!("font_size", "12")
    settings.increase_font!
    # The step wrote the person's field from the effective value: the
    # pin still wins on read, and unpinning reveals what was written.
    settings.font_size.should eq(12)
    settings.unpin!("font_size")
    settings.font_size.should eq(13)
  end
end

# #494's per-section CONTEXT row bound: one value, two ways in.
describe "context section rows" do
  it "answers the default for a section nobody has configured" do
    # Sparse on purpose -- an unset section has no key, so changing the
    # default later changes it for everyone who never touched it.
    settings = Burl::UI::Settings.new
    settings.context_section_rows.should be_empty
    settings.context_section_rows_for("context.backlinks")
      .should eq Burl::UI::Settings::DEFAULT_CONTEXT_SECTION_ROWS
  end

  it "keys the bound by region id, not by position" do
    # #492's reason: a key of `context.backlinks` survives a section
    # being inserted above it, and "section 2" would silently start
    # configuring something else.
    settings = Burl::UI::Settings.new
    settings.set_context_section_rows!("context.backlinks", 10)
    settings.context_section_rows_for("context.backlinks").should eq 10
    settings.context_section_rows_for("context.links_out")
      .should eq Burl::UI::Settings::DEFAULT_CONTEXT_SECTION_ROWS
  end

  it "reads `all` back as nil rather than as a number" do
    # `0` is how "unbounded" survives a round trip through JSON, and
    # this method is the only place that knows it. Everything above it
    # sees an `Int32?`, which is exactly what `ContextSection` takes for
    # its `bound` -- so `all` makes a list behave like REFLOW.
    settings = Burl::UI::Settings.new
    settings.set_context_section_rows!("context.links_out", nil)
    settings.context_section_rows["context.links_out"]
      .should eq Burl::UI::Settings::CONTEXT_SECTION_ROWS_ALL
    settings.context_section_rows_for("context.links_out").should be_nil
  end

  it "stores an explicit 5 rather than deleting the key" do
    # "I chose 5" and "I have never touched this" are different states,
    # and only the second should follow the default if it ever moves.
    settings = Burl::UI::Settings.new
    settings.set_context_section_rows!("context.backlinks",
      Burl::UI::Settings::DEFAULT_CONTEXT_SECTION_ROWS)
    settings.context_section_rows.has_key?("context.backlinks").should be_true
  end

  it "clamps a hand-edited value on read as well as on write" do
    # `.load` writes JSON straight onto the property and never passes
    # through the setter, which is `#context_pane_width_clamped`'s
    # reason exactly. A negative reads as `all` rather than as 1: it
    # cannot have been typed as an attempt to say "one row".
    settings = Burl::UI::Settings.new
    settings.context_section_rows["context.backlinks"] = -4
    settings.context_section_rows_for("context.backlinks").should be_nil
    settings.context_section_rows["context.attachments"] = 10_000
    settings.context_section_rows_for("context.attachments")
      .should eq Burl::UI::Settings::MAX_CONTEXT_SECTION_ROWS
  end

  it "clamps what the setter is handed" do
    settings = Burl::UI::Settings.new
    settings.set_context_section_rows!("context.backlinks", 0)
    # Zero through the setter is not `all` -- `all` is `nil`, and a
    # caller passing 0 meant a count. Clamped to the floor of 1.
    settings.context_section_rows_for("context.backlinks").should eq 1
  end

  it "offers 5, 10, 20 and all, in that order" do
    # Note 81 §11 item 8. Spelled out rather than read off the constant,
    # so a spec that enumerated it could not pass whatever it said.
    Burl::UI::Settings::CONTEXT_SECTION_ROW_CHOICES
      .should eq [5, 10, 20, Burl::UI::Settings::CONTEXT_SECTION_ROWS_ALL]
  end

  it "survives a round trip through JSON" do
    settings = Burl::UI::Settings.new
    settings.set_context_section_rows!("context.backlinks", 20)
    settings.set_context_section_rows!("context.links_out", nil)
    back = Burl::UI::Settings.from_json(settings.to_json)
    back.context_section_rows_for("context.backlinks").should eq 20
    back.context_section_rows_for("context.links_out").should be_nil
    back.context_section_rows_for("context.attachments")
      .should eq Burl::UI::Settings::DEFAULT_CONTEXT_SECTION_ROWS
  end

  it "reads a settings.json written before this field existed" do
    # Every file on disk today. `JSON::Serializable` falls back to the
    # declaration default, which is what makes the field additive.
    back = Burl::UI::Settings.from_json(%({"font_size": 18}))
    back.context_section_rows.should be_empty
    back.context_section_rows_for("context.backlinks")
      .should eq Burl::UI::Settings::DEFAULT_CONTEXT_SECTION_ROWS
  end
end
