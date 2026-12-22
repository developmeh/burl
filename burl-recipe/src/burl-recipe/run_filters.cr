module BurlRecipe
  class Run
    # `Tasks of`: the top-level tasks, open and done, of a note or of each
    # note in a list, or the tasks it is given, then each filter the step
    # wrote, every one holding.
    private def tasks_filtered(values : Hash(String, Value), patterns : Hash(String, Filled)) : Tasks
      x = values["x"]
      tasks = case x
              when Int64 then TaskSets.top(tasks_of(x))
              when Notes then tasks_in(x)
              else            given_tasks(x)
              end
      values["s"]?.try { |s| tasks = TaskSets.with_status(tasks, s.as?(String) || "") }
      values["p"]?.try { |p| tasks = TaskSets.with_project(tasks, p.as?(String) || "") }
      if note = values["n"]?
        tasks = tasks_not_in(tasks, note, values["c"]?.try(&.as?(String)), values.has_key?("c"))
      end
      patterns["m"]?.try { |m| tasks = matching(tasks, m) }
      values["xs"]?.try { |s| tasks = TaskSets.without(tasks, TaskSets.with_status(tasks, s.as?(String) || "")) }
      values["xp"]?.try { |p| tasks = TaskSets.without(tasks, TaskSets.with_project(tasks, p.as?(String) || "")) }
      tasks
    end

    # The top-level tasks of each of `notes`, in the list's order, by one
    # read of them all, passing over each note that can hold no task. A note in the list twice gives its tasks once, so
    # that a step that changes them acts on each once.
    private def tasks_in(notes : Notes) : Tasks
      ids = holding(notes.items, "task")
      return Tasks.new([] of Task) if ids.empty?
      found = @host.things(ids, Ask.new(ids[0], "task"))
      TaskSets.top(Tasks.new(ids.flat_map { |id| found[id]?.try { |value| given_tasks(value).items } || [] of Task }))
    end

    # The note each of `tasks` is in, each note once, in the order the tasks
    # name them.
    private def notes_with(tasks : Tasks) : Notes
      ids = tasks.items.map(&.note).uniq!
      ids.empty? ? Notes.new([] of NoteItem) : @host.notes(ids)
    end

    # `Notes of`: a note's children, archived ones included, the notes the
    # tasks it is given are in, or the list it is given, then each filter the
    # step wrote, every one holding.
    private def notes_filtered(values : Hash(String, Value), patterns : Hash(String, Filled)) : Notes
      x = values["x"]
      notes = case x
              when Int64 then notes_of(x)
              when Tasks then notes_with(x)
              when Notes then x
              else            raise PathMissing.new("notes are needed here")
              end
      values["s"]?.try { |s| notes = TaskSets.notes_with_status(notes, s.as?(String) || "") }
      values["t"]?.try { |t| notes = TaskSets.notes_with_title(notes, t.as?(String) || "") }
      patterns["l"]?.try { |l| notes = TaskSets.notes_with_title_like(notes, l) }
      patterns["r"]?.try { |r| notes = TaskSets.notes_with_title_matching(notes, r) }
      values["xs"]?.try { |s| notes = TaskSets.without(notes, TaskSets.notes_with_status(notes, s.as?(String) || "")) }
      values["xt"]?.try { |t| notes = TaskSets.without(notes, TaskSets.notes_with_title(notes, t.as?(String) || "")) }
      patterns["xl"]?.try { |l| notes = TaskSets.without(notes, TaskSets.notes_with_title_like(notes, l)) }
      patterns["xr"]?.try { |r| notes = TaskSets.without(notes, TaskSets.notes_with_title_matching(notes, r)) }
      notes
    end
  end
end
