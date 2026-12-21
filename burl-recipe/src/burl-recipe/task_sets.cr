require "json"
require "todotxt"
require "./set_value"

module BurlRecipe
  # One todo.txt task as a recipe holds it (ADR-0064, ruling 6's `task`):
  # its text with completion, priority and dates taken off, which is what
  # tells it from another task (ruling 7) and how the run panel labels it;
  # the note it is in; its line as written there, by which a verb finds it
  # again; how deep it is indented; and whether it is done.
  record Task, text : String, note : Int64, line : String, depth : Int32 = 0, done : Bool = false do
    # The task as a verb is given it: an object of strings, the hidden
    # argument a set step passes for each item.
    def to_json_any : JSON::Any
      JSON::Any.new({"text" => JSON::Any.new(text), "note" => JSON::Any.new(note.to_s),
                     "line" => JSON::Any.new(line)} of String => JSON::Any)
    end

    # The task a verb was given, back from `#to_json_any`. Nil when the
    # value is not one.
    def self.from_json_any(value : JSON::Any) : Task?
      text = value["text"]?.try(&.as_s?) || return nil
      note = value["note"]?.try(&.as_s?).try(&.to_i64?) || return nil
      line = value["line"]?.try(&.as_s?) || return nil
      TaskSets.task(note, line) || Task.new(text, note, line)
    end
  end

  # Tasks, in the order their note lists them (ruling 6's `tasks`).
  record Tasks, items : Array(Task) do
    include SetValue

    def item_labels : Array(String)
      items.map(&.text)
    end

    def item_word : String
      "task"
    end
  end

  # Reading tasks, and the steps that read or split them (plan 430, RL5;
  # REVIEW 2150 item 1, which Paul answered as written; the split steps are
  # RL8's):
  #
  #     Tasks of {x: note}, or {x: tasks}, then its filters
  #     Rows of {n: note}
  #     Attachments of {n: note}
  #     Notes of {x: note}, or {x: notes}, then its filters
  #     Decompose {x: tasks}, and once for each other list kind
  #     Destructure {r: row}, or {t: task}
  #
  # They write nothing. Each gives tasks, rows, files, notes, a row or a
  # task's parts to bind with `as`, so a later step acts on them.
  # `Attachments of` is RL8 unit 5's, in the words Paul approved (REVIEW
  # 2468 item 5); `Notes of` and a task's parts are 5c's (REVIEW 2772).
  #
  # `Tasks of` is one step for a note or a list, its clause chosen by kind
  # (RL8 unit 5c; Paul, 2026-12-20, plan 2767). Its filters, `with status
  # "open"`, `with project "home"`, `not in [[Filed]]` and `not in [[Filed]]
  # by "Task"`, are joined by `and`, each written once, in any order; a
  # later one drops its `with`. The matcher reads fixed patterns, so every
  # order is one signature of `TASKS`: 114 for each kind. `matching
  # "<query>"` (RL8 unit 6; REVIEW 2774 Q1) asks the host, which reads the
  # query in task search's language.
  module TaskSets
    TASKS       = "tasks.of"
    STATUSES    = {"open", "done"}
    ROWS        = "rows.of"
    ATTACHMENTS = "attachments.of"
    # Splitting a list or a row into names, which reads and writes nothing
    # (RL8, REVIEW 2468 item 1): `Decompose` once per list kind, chosen by
    # the kind of the list it is given, and `Destructure` for a row.
    DECOMPOSE = {Kind::Tasks => "tasks.decompose", Kind::Rows => "rows.decompose",
                 Kind::Notes => "notes.decompose", Kind::Attachments => "attachments.decompose"}
    DESTRUCTURE      = "row.destructure"
    DESTRUCTURE_TASK = "task.destructure"
    DESTRUCTURES     = {DESTRUCTURE, DESTRUCTURE_TASK}
    NOTES            = "notes.of"
    NOTE_STATUSES    = {"archived", "live"}
    READERS          = [TASKS, ROWS, ATTACHMENTS, NOTES, DESTRUCTURE, DESTRUCTURE_TASK] + DECOMPOSE.values
    DATE             = /\A\d{4}-\d\d-\d\d\s+/
    PRIORITY         = /\A\([A-Z]\)\s+/

    # `Tasks of`'s filters, each as written first and as written after
    # `and`. The two `not in` forms are one filter: a step takes one.
    FILTERS = [
      [{"with status {s: text}", "and status {s: text}"}],
      [{"with project {p: text}", "and project {p: text}"}],
      [{"not in {n: note}", "and not in {n: note}"},
       {"not in {n: note} by {c: text}", "and not in {n: note} by {c: text}"}],
      [{"matching {m: text}", "and matching {m: text}"}],
    ]

    # `Notes of`'s filters, as `FILTERS` are (RL8 unit 5c): with status
    # "archived" or "live", and with title.
    NOTE_FILTERS = [
      [{"with status {s: text}", "and status {s: text}"}],
      [{"with title {t: text}", "and title {t: text}"}],
    ]

    # The steps, as the vocabulary lists them beside the host's built-ins.
    # Destructure's row clause comes before its task clause, so the step
    # list, which offers a step once by its words, shows the row's.
    def self.signatures : Array(Signature)
      SIGNATURES
    end

    # Built once, on first use, and shared by every vocabulary: a
    # signature never changes, Tasks of alone has 228, and a vocabulary is
    # built again whenever a verb note changes (RL8 unit 6, burl-coordinator's
    # bench). Callers read it and never change it.
    SIGNATURES = build_signatures

    private def self.build_signatures : Array(Signature)
      tasks_of + [
        Signature.new("Rows of {n: note}", ROWS, Kind::Rows, Origin::BuiltIn),
        Signature.new("Attachments of {n: note}", ATTACHMENTS, Kind::Attachments, Origin::BuiltIn),
      ] + notes_of + [
        Signature.new("Destructure {r: row}", DESTRUCTURE, Kind::Row, Origin::BuiltIn),
        Signature.new("Destructure {t: task}", DESTRUCTURE_TASK, Kind::Task, Origin::BuiltIn),
      ] + DECOMPOSE.map { |kind, name| Signature.new("Decompose {x: #{kind.to_s.downcase}}", name, kind, Origin::BuiltIn) }
    end

    # Every `Tasks of`: for a note and for a list, with each order of each
    # set of filters, the base form first.
    def self.tasks_of : Array(Signature)
      {"note", "tasks"}.flat_map do |kind|
        filter_orders(FILTERS).map do |order|
          Signature.new((["Tasks of {x: #{kind}}"] + filter_words(order)).join(' '), TASKS, Kind::Tasks, Origin::BuiltIn)
        end
      end
    end

    # Every `Notes of`: for a note and for a list, with each order of its
    # filters, the base form first: 5 a kind.
    def self.notes_of : Array(Signature)
      {"note", "notes"}.flat_map do |kind|
        filter_orders(NOTE_FILTERS).map do |order|
          Signature.new((["Notes of {x: #{kind}}"] + filter_words(order)).join(' '), NOTES, Kind::Notes, Origin::BuiltIn)
        end
      end
    end

    # An order of filters as written: the first with its `with`, each
    # later one after `and`.
    private def self.filter_words(order : Array({String, String})) : Array(String)
      order.map_with_index { |(first, later), k| k.zero? ? first : later }
    end

    # Each order of each set of filters, each filter once, the empty order
    # first: 114 for `FILTERS`.
    private def self.filter_orders(filters : Array(Array({String, String}))) : Array(Array({String, String}))
      orders = [[] of {String, String}]
      (1..filters.size).each do |n|
        filters.each_permutation(n) do |kinds|
          choices = kinds.reduce([[] of {String, String}]) { |acc, forms| acc.flat_map { |a| forms.map { |f| a + [f] } } }
          orders.concat(choices)
        end
      end
      orders
    end

    def self.reader?(name : String) : Bool
      READERS.includes?(name)
    end

    # What each reading step does, as the step list shows it under its row
    # (RL8 unit 5c). No line holds "ren": the step list's golden for "Ren"
    # offers none of them.
    DOCS = {
      TASKS => %(Gives the tasks at the top level of a todo.txt note, open and done, or the tasks of a list. ) +
               %(Filters: with status "open" or "done", with project, not in [[note]], ) +
               %(not in [[note]] by "column", matching "+home due:{today}"; join several with and.),
      ROWS        => "Gives the rows of a note's first table.",
      ATTACHMENTS => "Gives a note's attached files as a list, in the order the note lists them.",
      NOTES       => %(Gives the notes directly under a note, in tree order, archived ones included, or the notes of a list. ) +
               %(Filters: with title, with status "archived" or "live"; join them with and.),
      DESTRUCTURE => "Names a row's cells, in column order, or a task's parts by name: #{PARTS.join(", ")}.",
    }

    # The Doc line of reading step `name`.
    def self.doc(name : String) : String?
      name = DESTRUCTURE if name == DESTRUCTURE_TASK
      return "Names the first items of a list, and the rest." if DECOMPOSE.values.includes?(name)
      DOCS[name]?
    end

    # The task on todo.txt line `raw` of note `note`, or nil for a blank
    # line, which is no task.
    def self.task(note : Int64, raw : String) : Task?
      stripped = raw.lstrip
      return nil if stripped.strip.empty?
      done = stripped.starts_with?("x ")
      Task.new(text(stripped), note, raw, raw.size - stripped.size, done)
    end

    # What tells one task from another (ruling 7): the line with its
    # completion mark, its priority and its leading dates taken off, and
    # its spaces collapsed. "x 2026-12-04 2026-12-01 Buy stamps +home" and
    # "(A) Buy stamps +home" are both "Buy stamps +home".
    def self.text(raw : String) : String
      rest = raw.strip
      rest = rest[2..].lstrip if rest.starts_with?("x ")
      2.times do
        rest = rest.sub(PRIORITY, "")
        rest = rest.sub(DATE, "")
      end
      rest = rest.sub(PRIORITY, "")
      rest.split.join(' ')
    end

    # The top-level tasks of `all`, a note's tasks, open and done, each
    # standing for the lines indented under it (RL8 unit 5c, as Open tasks
    # of read a note).
    def self.top(all : Tasks) : Tasks
      Tasks.new(all.items.select(&.depth.zero?))
    end

    # The tasks whose status is `status`, "open" or "done". Raises
    # `Refused` for any other word, which lint marks first.
    def self.with_status(tasks : Tasks, status : String) : Tasks
      raise Refused.new(STATUS_WORDS) unless STATUSES.includes?(status)
      Tasks.new(tasks.items.select { |t| t.done == (status == "done") })
    end

    STATUS_WORDS = %(status is "open" or "done".)

    # The tasks carrying `+project`, named with or without its +.
    def self.with_project(tasks : Tasks, project : String) : Tasks
      tag = "+#{project.lchop('+')}"
      Tasks.new(tasks.items.select { |t| t.text.split.includes?(tag) })
    end

    # The tasks whose text no task of `other` has, done or not, at any
    # depth (ruling 7).
    def self.not_in(tasks : Tasks, other : Tasks) : Tasks
      seen = other.items.map(&.text).to_set
      Tasks.new(tasks.items.reject { |t| seen.includes?(t.text) })
    end

    # The tasks whose text no row of `rows` has in `column`, or in its first
    # column (ruling 7). Raises `Refused` for a column the rows have not
    # got, rather than comparing blanks; `title` names the note.
    def self.not_in(tasks : Tasks, rows : Rows, column : String?, title : String) : Tasks
      if column && !rows.columns.includes?(column)
        raise Refused.new("#{title} has no column #{column}; its columns are #{rows.columns.join(", ")}")
      end
      seen = rows.items.map { |row| TaskSets.text(row.key(column)) }.to_set
      Tasks.new(tasks.items.reject { |t| seen.includes?(t.text) })
    end

    NOTE_STATUS_WORDS = %(status is "archived" or "live".)

    # The notes whose status is `status`, "archived" or "live". Raises
    # `Refused` for any other word, which lint marks first.
    def self.notes_with_status(notes : Notes, status : String) : Notes
      raise Refused.new(NOTE_STATUS_WORDS) unless NOTE_STATUSES.includes?(status)
      Notes.new(notes.items.select { |n| n.archived == (status == "archived") })
    end

    # The notes titled `title`, ignoring case, as a link matches a title.
    def self.notes_with_title(notes : Notes, title : String) : Notes
      Notes.new(notes.items.select { |n| n.title.compare(title, case_insensitive: true) == 0 })
    end

    # A task's parts, by the names `Destructure` takes (RL8 unit 5c;
    # REVIEW 2772 Q1), in the order its Doc line lists them.
    PARTS = %w[text words project projects context contexts due priority status created completed]

    # The parts that are dates, which bind as dates; the rest are text.
    DATE_PARTS = {"due", "created", "completed"}

    # The kind a part binds as, or nil for a name that is no part.
    def self.part_kind(name : String) : Kind?
      return nil unless PARTS.includes?(name)
      DATE_PARTS.includes?(name) ? Kind::Date : Kind::Text
    end

    # "colour is no part of a task; its parts are text, words, ...".
    def self.no_part(name : String) : String
      "#{name} is no part of a task; its parts are #{PARTS.join(", ")}."
    end

    # Task `task`'s part `name`, read from its line by todotxt's parser:
    # empty when the task has not got it (Q2). `words` is its text without
    # +project, @context and key:value; `project` and `context` are the
    # first, `projects` and `contexts` all of them, joined by ", ".
    def self.part(task : Task, name : String) : String
      line = Todotxt.parse_line(task.line)
      case name
      when "text"      then task.text
      when "words"     then words(line.text)
      when "project"   then line.projects.first? || ""
      when "projects"  then line.projects.join(", ")
      when "context"   then line.contexts.first? || ""
      when "contexts"  then line.contexts.join(", ")
      when "due"       then line.due || ""
      when "priority"  then line.priority.try(&.to_s) || ""
      when "status"    then task.done ? "done" : "open"
      when "created"   then line.creation_date || ""
      when "completed" then line.completion_date || ""
      else                  raise Refused.new(no_part(name))
      end
    end

    private def self.words(text : String) : String
      rest = Todotxt.remove_matching(text, Todotxt::PROJECT)
      rest = Todotxt.remove_matching(rest, Todotxt::CONTEXT)
      Todotxt.remove_matching(rest, Todotxt::KEY_VALUE_NOT_URI).split.join(' ')
    end
  end
end
