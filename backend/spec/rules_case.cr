# One case of one rule of the recipe language's spec (plan note 3173,
# slice 1): a small notebook, and what the recipe in it must do there.
#
# A case file is sections, each begun by a line starting `--- `:
#
#     --- recipe Tidy                    the note under test (the first note)
#     --- todo.txt Inbox                 another note; formats: recipe, todo.txt,
#     --- markdown Jan under Journal     markdown; `under` names a note above it
#     --- attachment a.png on Inbox      a file on a note above
#     --- mark 3                         a mark on line 3 of the note under test
#     --- gray 3                         a gray note there
#     --- fails 4                        the run stops at line 4, saying this
#     --- after Inbox                    a note's whole text after the run
#     --- archived Old                   a note the run archives
#     --- under Box                      the titles of a note's children after the run
#     --- changes nothing
#
# Every mark and gray note must be listed, and every note the run writes or
# makes must have an `after` or an `archived` section. A case with none of
# these sections runs the note's own `Example:` blocks, which must pass.
module RulesCase
  DAY = Time.utc(2026, 12, 29)

  record Section, head : String, name : String, text : String

  EXPECTING = %w[mark gray fails after archived under changes]

  def self.sections(source : String) : Array(Section)
    made = [] of {String, Array(String)}
    source.chomp.split('\n').each do |line|
      if line.starts_with?("--- ")
        made << {line[4..], [] of String}
      elsif last = made.last?
        last[1] << line
      end
    end
    made.map do |(header, lines)|
      head, _, name = header.partition(' ')
      Section.new(head, name, lines.join('\n').rstrip)
    end
  end

  # What the case said and did not happen, or happened and was not said.
  # Empty when it holds.
  def self.check(source : String) : Array(String)
    all = sections(source)
    wrong = [] of String
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      given, expected = all.partition { |s| !EXPECTING.includes?(s.head) }
      made = {} of String => Burl::Note
      given.each do |s|
        if s.head == "attachment"
          file, _, owner = s.name.partition(" on ")
          Burl::Attachments.new(db.db).add(made[owner].id, file, s.text.to_slice, ("image/png" if file.ends_with?(".png")))
          next
        end
        title, _, parent = s.name.partition(" under ")
        format = s.head == "todo.txt" ? "todotxt" : s.head
        above = parent.empty? ? nil : made[parent].id
        made[title] = notes.create(above, title, s.text, format: format)
      end
      under_test = made.first_value
      if expected.empty?
        wrong = examples(notes, under_test)
      else
        wrong = expectations(notes, under_test, expected)
      end
    end
    wrong
  end

  private def self.expectations(notes, note, expected) : Array(String)
    wrong = [] of String
    vocabulary = Burl::Recipe::Vocabulary.of(notes)
    marks = Burl::Recipe.marks(note.body, note.format, vocabulary, note.id)
    found = marks.map { |i| "#{i.info ? "gray" : "mark"} #{i.line}: #{i.message}" }.sort!
    said = expected.select { |s| s.head.in?("mark", "gray") }.map { |s| "#{s.head} #{s.name}: #{s.text}" }.sort!
    wrong << "marks: said #{said}, found #{found}" unless found == said

    runs = expected.reject { |s| s.head.in?("mark", "gray") }
    return wrong if runs.empty?
    plan = Burl::Recipe::Run.plan(note.body, note.format, vocabulary, note.id)
    return wrong << "did not plan: #{plan}" if plan.is_a?(String)
    before = notes.all.to_h { |n| {n.id, n} }
    run = Burl::Recipe::Run.new(notes, plan, vocabulary, DAY)
    run.run!

    failed = run.records.find(&.outcome.failed?)
    if stop = runs.find { |s| s.head == "fails" }
      got = failed ? "#{failed.step.line}: #{failed.reason}" : "no failure"
      wrong << "fails: said #{stop.name}: #{stop.text}, got #{got}" unless got == "#{stop.name}: #{stop.text}"
    elsif failed
      wrong << "the run failed at line #{failed.step.line}: #{failed.reason}"
    end
    wrong.concat(written(notes, before, runs))
  end

  # A body as the case writes it: without the line ids a run puts in links.
  private def self.unmarked(body : String) : String
    body.rstrip.gsub(/::[0-9a-f-]{32,36}\]\]/, "]]")
  end

  private def self.written(notes, before, runs) : Array(String)
    wrong = [] of String
    now = notes.all
    named = runs.select { |s| s.head.in?("after", "archived") }
    listed = runs.select { |s| s.head == "under" }.flat_map { |s| s.text.lines }
    now.each do |n|
      was = before[n.id]?
      same = was && was.body == n.body && was.title == n.title && was.archived? == n.archived? && was.parent_id == n.parent_id
      next if same || named.any? { |s| s.name == n.title } || n.title.in?(listed)
      wrong << "#{n.title} was written and the case does not say so: #{n.body.inspect}"
    end
    runs.select { |s| s.head == "under" }.each do |s|
      parent = now.find { |n| n.title == s.name }
      has = parent ? notes.children(parent.id).map(&.title) : [] of String
      wrong << "under #{s.name} are #{has}, not #{s.text.lines}" unless has == s.text.lines
    end
    named.each do |s|
      note = now.find { |n| n.title == s.name }
      next wrong << "there is no note #{s.name}" unless note
      if s.head == "archived"
        wrong << "#{s.name} was not archived" unless note.archived?
      elsif unmarked(note.body) != s.text
        wrong << "#{s.name} reads #{unmarked(note.body).inspect}, not #{s.text.inspect}"
      end
    end
    wrong
  end

  private def self.examples(notes, note) : Array(String)
    blocks = BurlRecipe::Examples.blocks(BurlRecipe::Parser.note(note.body))
    return ["the case expects nothing: no expectation section and no Example: block"] if blocks.empty?
    dir = File.tempname("burl-rules", "")
    Dir.mkdir_p(dir)
    begin
      blocks.flat_map do |block|
        result = Burl::Recipe::ExampleRun.new(notes, Burl::Recipe::Vocabulary.of(notes), note, block.line, DAY, dir).run!
        next [] of String if result.passed?
        said = result.checks.reject(&.verdict.truth).map(&.verdict.says)
        ["the example on line #{block.line} did not pass: #{result.reason} #{result.issues.map(&.message)} #{said}"]
      end
    ensure
      FileUtils.rm_rf(dir)
    end
  end
end
