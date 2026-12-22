module Burl
  class Notes
    # **The notes that wait in the window's queue, beside the notebook's**
    # (plan 2623 slice 2b): `#find`, `#all`, `#children`, `#subtree`,
    # `#ancestors`, `#next_sort_key`, `#resolve_stable_id` and
    # `#resolve_title` answer with them too, so the window shows a note
    # made under the lock at once. `WriteQueue::Waiting` says what one is.
    #
    # And every note read (`#rows`) shows a waiting rename, move, delete or
    # restore of it at once, in the tree and in the heading (Q6). `#subtree`
    # adds waiting notes, and reads the branches of the notebook's notes as
    # the notebook has them.
    #
    # Only the window's own handle lists them (`#show_waiting!`), on the
    # database burl-ui attached a queue to, and never while the queue
    # lands: landing reads the notebook alone. Every other handle on the
    # same file sees the notebook alone, so nothing that keeps or sends
    # what it reads (an export, the phone's views, a recipe, a sync)
    # meets a waiting note or its id.
    @show_waiting = false

    # Makes this handle list the notes waiting in its database's queue:
    # the window's, once it attaches one (`App#attach_queue!`).
    def show_waiting! : Nil
      @show_waiting = true
    end

    private def waiting_queue : WriteQueue?
      return unless @show_waiting
      queue = WriteQueue.for(@db) || return
      queue.landing? || queue.acting? ? nil : queue
    end

    # `found`, each note of the notebook's as a waiting rename, move,
    # delete or restore leaves it.
    private def with_waiting_changes(found : Array(Note)) : Array(Note)
      queue = waiting_queue || return found
      return found unless queue.changing?
      found.map! { |note| as_waiting(queue, note) }
    end

    # One note of the notebook's under its waiting title and in its waiting
    # place: in Deleted after a waiting delete (the notebook's section or,
    # before it has one, `#waiting_section`), keeping its sort key there.
    private def as_waiting(queue : WriteQueue, note : Note) : Note
      title = queue.renamed_title(note.stable_id) || note.title
      placed = queue.placement(note.stable_id)
      return title == note.title ? note : note.with_title(title) unless placed
      parent_id = if placed.deleted
                    stored_id(Deleted::SECTION_STABLE_ID) || WriteQueue::WAITING_SECTION_ID
                  else
                    placed.parent.try { |sid| queue.provisional_id(sid) || stored_id(sid) }
                  end
      Note.new(id: note.id, parent_id: parent_id, sort_key: placed.sort_key || note.sort_key, title: title,
        body: note.body, icon: note.icon, created_at: note.created_at, updated_at: note.updated_at,
        stable_id: note.stable_id, format: note.format, rich_spans: note.rich_spans,
        extension: note.extension, view: note.view, archived: note.archived?, deleted: placed.deleted)
    end

    # The notes a waiting change puts under `parent_id` from elsewhere:
    # waiting notes, and notes of the notebook's a waiting move, delete or
    # restore takes there. Views never, as `#children` lists none.
    private def waiting_children(parent_id : Int64?) : Array(Note)
      queue = waiting_queue || return [] of Note
      found = waiting_rows.select { |note| note.parent_id == parent_id }
      queue.placed_stable_ids.each do |stable_id|
        id = stored_id(stable_id) || next
        note = find(id) || next
        found << note if note.parent_id == parent_id && note.format != Note::VIEW_FORMAT
      end
      found
    end

    # `#children`'s rows, less those a waiting change took elsewhere, and
    # with those it brings, in sibling order.
    private def children_as_waiting(found : Array(Note), parent_id : Int64?) : Array(Note)
      queue = waiting_queue || return found
      return found if queue.waiting_notes.empty? && !queue.changing?
      kept = found.select { |note| note.parent_id == parent_id }
      waiting_children(parent_id).each { |note| kept << note unless kept.any? { |held| held.id == note.id } }
      kept.sort_by!(&.sort_key)
    end

    # The waiting note `id`, as a `Note`, or nil.
    private def waiting_find(id : Int64) : Note?
      queue = waiting_queue || return
      return waiting_section(queue) if id == WriteQueue::WAITING_SECTION_ID
      stable_id = queue.provisional_stable(id) || return
      waiting_row(queue, queue.waiting_note(stable_id) || return)
    end

    # Every waiting note shown in the tree, and the Deleted section a
    # waiting delete shows before the notebook has one.
    private def waiting_rows : Array(Note)
      queue = waiting_queue || return [] of Note
      found = queue.waiting_notes.map { |waiting| waiting_row(queue, waiting) }
      waiting_section(queue).try { |section| found << section }
      found
    end

    # `found` with the waiting notes `keep` takes, in sibling order when
    # any are added.
    private def with_waiting(found : Array(Note), & : Note -> Bool) : Array(Note)
      extra = waiting_rows.select { |note| yield note }
      return found if extra.empty?
      (found + extra).sort_by!(&.sort_key)
    end

    # A waiting note as the tree draws it: under its parent, waiting or
    # not, or at the top when that parent is gone; and in Deleted after a
    # waiting delete, the notebook's section or, before it has one,
    # `#waiting_section`.
    private def waiting_row(queue : WriteQueue, waiting : WriteQueue::Waiting) : Note
      parent_id = if waiting.deleted?
                    stored_id(Deleted::SECTION_STABLE_ID) || WriteQueue::WAITING_SECTION_ID
                  else
                    waiting.parent.try { |sid| queue.provisional_id(sid) || stored_id(sid) }
                  end
      Note.new(id: waiting.id, parent_id: parent_id, sort_key: waiting.sort_key, title: waiting.title,
        body: Blocks.join(waiting.lines), icon: waiting.icon, created_at: waiting.made_at,
        updated_at: waiting.made_at, stable_id: waiting.stable_id, format: waiting.format,
        extension: waiting.extension, deleted: waiting.deleted?)
    end

    # The Deleted section as the tree draws it while a waiting note is
    # deleted and the notebook has no section yet (frame b2-3): last at
    # the top of the tree, where `#deleted_section!` puts the one the
    # delete's landing makes. Nil otherwise.
    private def waiting_section(queue : WriteQueue) : Note?
      placed = queue.placed_stable_ids.any? { |stable_id| queue.placement(stable_id).try(&.deleted) && stored_id(stable_id) }
      return unless placed || queue.waiting_notes.any?(&.deleted?)
      return if stored_id(Deleted::SECTION_STABLE_ID)
      max = @db.scalar("SELECT MAX(sort_key) FROM notes WHERE parent_id IS NULL").as(String?)
      queue.waiting_notes.each do |waiting|
        max = waiting.sort_key if waiting.parent.nil? && !waiting.deleted? && waiting.sort_key > (max || "")
      end
      Note.new(id: WriteQueue::WAITING_SECTION_ID, parent_id: nil, sort_key: SortKey.key_between(max, nil, @device_id),
        title: Deleted::SECTION_TITLE, body: "", icon: nil, created_at: "", updated_at: "",
        stable_id: Deleted::SECTION_STABLE_ID, deleted: true)
    end

    # The notebook's own row for `stable_id`, never a waiting one.
    private def stored_id(stable_id : String) : Int64?
      @db.query_one?("SELECT id FROM notes WHERE stable_id = :stable_id", stable_id, as: Int64)
    end

    # The `stable_id` of note `id`, waiting or not, for an entry naming it.
    private def stable_id_for(id : Int64) : String?
      waiting_queue.try(&.provisional_stable(id)) ||
        @db.query_one?("SELECT stable_id FROM notes WHERE id = ?", id, as: String)
    end

    # The waiting notes below `id`, within `depth` levels, nearest first.
    private def waiting_below(id : Int64, known : Array(Note), depth : Int32) : Array(Note)
      waiting = waiting_rows
      return [] of Note if waiting.empty?
      found = [] of Note
      ids = Set{id}
      known.each { |note| ids << note.id }
      depth.times do
        level = waiting.select { |note| (parent = note.parent_id) && ids.includes?(parent) && !found.includes?(note) }
        break if level.empty?
        level.sort_by!(&.sort_key)
        found.concat(level)
        level.each { |note| ids << note.id }
      end
      found
    end

    # Ancestors, root first, as the waiting changes leave them: walked up
    # through `#find`, which shows each one in its waiting place.
    private def waiting_ancestors(id : Int64) : Array(Note)
      chain = [] of Note
      current = find(id)
      # A bound, as `#subtree`'s depth is one: the tree cannot cycle, and a
      # waiting move into a note's own branch is refused when it lands.
      1000.times do
        note = current || break
        chain.unshift(note)
        parent = note.parent_id || break
        current = find(parent)
      end
      chain
    end

    # The waiting note a `[[title]]` names, when no note of the notebook's
    # does: oldest first, as `#resolve_title` breaks ties.
    private def waiting_title(title : String) : Int64?
      queue = waiting_queue || return
      key = LinkIdentity.resolution_key(title)
      queue.waiting_notes.find { |waiting| LinkIdentity.resolution_key(waiting.title) == key }.try(&.id)
    end
  end
end
