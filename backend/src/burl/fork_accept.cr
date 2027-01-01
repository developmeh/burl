require "./fork_answer"

# Home's record of a computed answer, what `.adopt!` is for a fork file:
# the new objects, the check of everything under the new root, and the pin,
# in one write transaction.
module Burl
  module Fork
    # The answer holds something a copy of this note does not.
    class NotAsChosen < Error
    end

    # What home says a copy may hold, read beside the pin.
    private record Allowed,
      notes : Set(String),
      guided : Set(String),
      remarks : Set(String),
      folder : Bool

    # Pins `answer.root` as `fork:<copy_id>` once every object under it is
    # in the answer and may be in a copy of `note_id`. Only those objects
    # are stored. Raises, having written nothing, otherwise.
    def self.accept!(home : Database, answer : Answer, note_id : Int64, choices : Choices = SERVED_CHOICES,
                     reason : String? = nil, holder : String? = nil) : Nil
      raise NotAsChosen.new("the copy id is not 32 hex characters") unless answer.copy_id.matches?(/\A[0-9a-f]{32}\z/)
      tree = answer.tree
      WriteTransaction.open(home.db) do |conn|
        reached = check(tree, answer.root, allowed(home, note_id, choices))
        merkle = Merkle.new(conn)
        reached.each do |object|
          held = merkle.object_kind(object.hash)
          next if held == object.kind
          raise NotAsChosen.new("#{object.hash} is held as a #{held} and came as a #{object.kind}") if held
          merkle.ingest!(object.hash, object.kind, object.text, object.children)
        end
        Copies.record!(conn, answer.copy_id, answer.root, is_copy: false, holder: holder)
        merkle.pin!("fork:#{answer.copy_id}", answer.root, reason)
      end
    end

    private def self.allowed(home : Database, note_id : Int64, choices : Choices) : Allowed
      selection = choose(home, note_id, choices)
      guided = Set(String).new
      remarks = Set(String).new
      selection.notes.each do |note|
        if choices.guidance && note.id != selection.note.id && !Guidance.raw_lines(home.db, note.id).empty?
          guided << note.stable_id
        end
        Annotations.rows_of_note(home.db, note.stable_id, live_only: true).each { |row| remarks << row.stable_id }
      end
      guided << selection.note.stable_id if given_guidance(home, note_id, choices).text
      Allowed.new(selection.notes.map(&.stable_id).to_set, guided, remarks, !selection.linked.empty?)
    end

    # Everything under `root`, children before parents, each held to what
    # its place in the tree says it is.
    private def self.check(tree : Tree, root : String, allowed : Allowed) : Array(Merkle::Blob)
      reached = [] of Merkle::Blob
      seen = Set(String).new
      text, edges = object_of(tree, root, "root")
      top = Merkle.parse_root_object(text, edges)
      if settings = top.settings
        take(tree, settings, "settings", reached, seen)
      end
      folders = 0
      stack = top.children.map { |hash| {hash, true} }
      order = [] of String
      while pair = stack.pop?
        hash, at_top = pair
        body, list = object_of(tree, hash, "note")
        note = Merkle.parse_note(hash, body, list)
        unless allowed.notes.includes?(note.stable_id)
          folders += 1
          check_folder(tree, note, at_top && allowed.folder && folders == 1)
        end
        raise NotAsChosen.new("note #{note.stable_id} lists a shortcut") unless note.attached.shortcuts.empty?
        if guidance = note.guidance
          raise NotAsChosen.new("note #{note.stable_id} has guidance it was not given") unless allowed.guided.includes?(note.stable_id)
          guidance_body, guidance_list = object_of(tree, guidance, "guidance")
          Merkle.parse_guidance(guidance, guidance_body, guidance_list).blocks.each do |line|
            take(tree, line, "block", reached, seen)
          end
          take(tree, guidance, "guidance", reached, seen)
        end
        if annotations = note.annotations
          annotations_body, annotations_list = object_of(tree, annotations, "annotations")
          Merkle.parse_annotations(annotations, annotations_body, annotations_list).members.each do |member|
            remark_body, _ = object_of(tree, member, "annotation")
            remark = Merkle.parse_annotation(member, remark_body)
            raise NotAsChosen.new("remark #{remark.stable_id} is not a live remark of the copy") unless allowed.remarks.includes?(remark.stable_id)
            take(tree, member, "annotation", reached, seen)
          end
          take(tree, annotations, "annotations", reached, seen)
        end
        note.blocks.each { |line| take(tree, line, "block", reached, seen) }
        order << hash
        note.children.each { |child| stack << {child, false} }
      end
      order.reverse_each { |under| take(tree, under, "note", reached, seen) }
      take(tree, root, "root", reached, seen)
      reached
    end

    # The one note of a copy that home does not have: the linked folder,
    # empty, at the top.
    private def self.check_folder(tree : Tree, note : Merkle::NoteObject, placed : Bool) : Nil
      line = note.blocks.first?
      empty = note.blocks.size == 1 && line && Merkle.parse_block(line, object_of(tree, line, "block")[0]).text.empty?
      unless placed && empty && note.title == Notes.fold_title(LINKED_FOLDER, refuse_empty: true) &&
             note.guidance.nil? && note.annotations.nil?
        raise NotAsChosen.new("note #{note.stable_id} is not one the copy takes")
      end
    end

    private def self.object_of(tree : Tree, hash : String, kind : String) : {String, Array(String)}
      text = tree.object(hash)
      raise NotAsChosen.new("#{hash} is not in the answer") unless text && tree.object_kind(hash) == kind
      {text, tree.edges_of(hash)}
    end

    private def self.take(tree : Tree, hash : String, kind : String, reached : Array(Merkle::Blob), seen : Set(String)) : Nil
      return unless seen.add?(hash)
      text, edges = object_of(tree, hash, kind)
      reached << Merkle::Blob.new(hash, kind, text, edges)
    end
  end
end
