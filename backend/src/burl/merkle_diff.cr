module Burl
  class Merkle
    # What changed between two trees, found by comparing hashes and
    # descending **only where they differ** (ADR-0016 part 5, ticket #45).
    #
    # This is the part that proves the tree is worth having. Two databases
    # whose roots match are known equal after one string comparison; two
    # that differ are compared at a cost proportional to what actually
    # moved, because any subtree whose hash appears on both sides is
    # skipped whole — never read, never parsed.
    #
    # It is deliberately transport-free. Both sides are ordinary `Merkle`
    # handles over ordinary databases, so the whole thing is testable
    # in-process by building two `.burl` files, and ticket #39's sync
    # becomes a *consumer* of this rather than the thing that has to
    # contain it.
    #
    # ## Reading the result
    #
    # `Diff.between(base, other)` answers "what would turn `base` into
    # `other`", so `Added` means present in `other` only and `Removed`
    # means present in `base` only. With a fork-point tree as `base` that
    # is exactly ADR-0016's tombstone-free delete detection: absent here,
    # present there, no bookkeeping row anywhere.
    #
    # Notes are matched by `stable_id`, never by position or rowid, so a
    # note that moved to a different parent comes back as one `Modified`
    # carrying `"parent"` rather than as a delete and an unrelated create.
    module Diff
      enum Kind
        # In `other`, not in `base`.
        Added
        # In `base`, not in `other`.
        Removed
        # In both, under the same `stable_id`, with at least one hashed
        # field different. A note whose own fields are identical and whose
        # *descendants* changed is not reported — its descendants are.
        Modified
      end

      # The hashed fields, in the order `#differing_fields` reports them.
      # `"parent"` is the parent's stable id, not a rowid; there is no
      # entry for `created_at`/`updated_at` because the serialisation does
      # not carry them.
      FIELDS = %w[parent sort_key title format body rich_spans guidance annotations]

      record Change,
        kind : Kind,
        stable_id : String,
        base : NoteObject?,
        other : NoteObject?,
        fields : Array(String) do
        def moved? : Bool
          fields.includes?("parent")
        end

        def reordered? : Bool
          fields.includes?("sort_key")
        end
      end

      # One side's unmatched objects, and what has already been walked, so
      # nothing is expanded twice.
      private class Pool
        getter store : Merkle
        getter orphans = {} of String => NoteObject
        getter expanded = Set(String).new

        def initialize(@store : Merkle)
        end

        # Parse the objects at `hashes`, minus the ones the other side has
        # byte for byte — those are identical subtrees and are the whole
        # saving.
        def objects(hashes : Array(String), skip : Set(String)) : Hash(String, NoteObject)
          found = {} of String => NoteObject
          hashes.each do |hash|
            next if skip.includes?(hash)
            object = @store.note_object(hash)
            found[object.stable_id] = object
          end
          found
        end
      end

      # The two databases' current trees.
      def self.between(base : Merkle, other : Merkle) : Array(Change)
        between_roots(base, base.root_hash, other, other.root_hash)
      end

      # Any two roots, in any two stores — including **the same store
      # twice**, which is what makes a fork point free. A peer records
      # where the two databases last agreed by pinning that root
      # (`Merkle#pin!`); "what have I done since" is then this method with
      # the pin on one side and `'live'` on the other, with no separate
      # base store to keep, invalidate, or get out of step.
      def self.between_roots(base : Merkle, base_root : String,
                             other : Merkle, other_root : String) : Array(Change)
        changes = [] of Change
        return changes if base_root == other_root

        left = Pool.new(base)
        right = Pool.new(other)
        pending = [{base.root_children(base_root), other.root_children(other_root)}]

        loop do
          # Phase 1: descend the pairs we know line up, pruning any
          # subtree whose hash is the same on both sides.
          until pending.empty?
            base_hashes, other_hashes = pending.pop
            shared = base_hashes.to_set & other_hashes.to_set
            base_objects = left.objects(base_hashes, shared)
            other_objects = right.objects(other_hashes, shared)
            base_objects.each do |stable_id, base_object|
              if other_object = other_objects.delete(stable_id)
                record(changes, base_object, other_object)
                pending << {base_object.children, other_object.children}
                left.expanded << base_object.hash
                right.expanded << other_object.hash
              else
                left.orphans[stable_id] = base_object
              end
            end
            other_objects.each { |stable_id, object| right.orphans[stable_id] = object }
          end

          # Phase 2: a note whose parent changed is unmatched on both
          # sides at *different* levels, so it only pairs up here. Its
          # children go back through phase 1, where an unchanged moved
          # subtree prunes to nothing.
          matched = left.orphans.keys.to_set & right.orphans.keys.to_set
          if !matched.empty?
            matched.each do |stable_id|
              base_object = left.orphans.delete(stable_id).not_nil!
              other_object = right.orphans.delete(stable_id).not_nil!
              record(changes, base_object, other_object)
              pending << {base_object.children, other_object.children}
              left.expanded << base_object.hash
              right.expanded << other_object.hash
            end
            next
          end

          # Phase 3: nothing pairs up any more, so expand what is left one
          # level and try again — a note moved *out* of a deleted subtree
          # is only findable once that subtree has been walked. Terminates
          # because every object is expanded at most once.
          break unless expand(left) | expand(right)
        end

        left.orphans.each_value do |object|
          changes << Change.new(Kind::Removed, object.stable_id, object, nil, [] of String)
        end
        right.orphans.each_value do |object|
          changes << Change.new(Kind::Added, object.stable_id, nil, object, [] of String)
        end

        changes.sort_by!(&.stable_id)
      end

      # One level of expansion on a side's unmatched objects. Returns
      # whether anything new appeared.
      private def self.expand(pool : Pool) : Bool
        grew = false
        pool.orphans.values.each do |object|
          next if pool.expanded.includes?(object.hash)
          pool.expanded << object.hash
          object.children.each do |child_hash|
            child = pool.store.note_object(child_hash)
            next if pool.orphans.has_key?(child.stable_id)
            pool.orphans[child.stable_id] = child
            grew = true
          end
        end
        grew
      end

      private def self.record(changes : Array(Change), base : NoteObject, other : NoteObject) : Nil
        fields = differing_fields(base, other)
        return if fields.empty?
        changes << Change.new(Kind::Modified, base.stable_id, base, other, fields)
      end

      def self.differing_fields(base : NoteObject, other : NoteObject) : Array(String)
        fields = [] of String
        fields << "parent" if base.parent_stable_id != other.parent_stable_id
        fields << "sort_key" if base.sort_key != other.sort_key
        fields << "title" if base.title != other.title
        fields << "format" if base.format != other.format
        # Since `burl-note-v3` (ticket #169). It has to be here and not
        # only in the serialisation: `#record` drops a change whose field
        # list comes back empty, so a note the tree correctly reports as
        # *different* -- two peers, same text, one Crystal and one SQL --
        # would be diffed into nothing at all and silently not merged.
        # A field entering the hash and not entering this list is the one
        # way to make the Merkle tree right and the merge wrong.
        fields << "extension" if base.extension != other.extension
        fields << "icon" if base.icon != other.icon
        # Still reported as `body`, because that is the field a caller is
        # asking about and `notes.body` is still the column it lands in.
        # What is *compared* is the block hash list, which since ticket
        # #40 is what a note object carries in place of its text — and it
        # is strictly sharper than comparing the text was: two notes that
        # read identically but whose lines have different identities are
        # genuinely different notes to a merge, and this now says so.
        fields << "body" if base.blocks != other.blocks
        fields << "rich_spans" if base.rich_spans != other.rich_spans
        # Since `burl-note-v6` (#538), and here for the reason the
        # paragraph above `extension` gives in full: a field that enters
        # the hash and not this list makes the tree right and the merge
        # wrong. Archiving is a state a drain has to be able to carry,
        # or a note arrives under the Archive section still editable --
        # which is the fixture that decided it.
        fields << "archived" if base.archived != other.archived
        # Since `burl-note-v7` (#525), and it is listed rather than
        # overruled -- which is the opposite call to attachments below,
        # for the one reason that separates the two cases: attachments
        # were deliberately made *visible and not carried*, and guidance
        # is meant to travel. A field entering the hash and not entering
        # this list is the one way to make the tree right and the merge
        # wrong, and here that would be a note whose guidance changed on
        # one side being diffed into nothing at all.
        #
        # Compared as **one hash**, not as a block list, and the two are
        # not equivalent: the guidance object's hash is over its whole
        # ordered list, so this is the same one-comparison-then-descend
        # the note hash gives the tree. The descent happens in
        # `Import::Pass`, which resolves the hash to its blocks only for
        # the notes this reports.
        fields << "guidance" if base.guidance != other.guidance
        # ADR-0052, listed for guidance's reason: remarks travel, so a
        # note whose margin moved on one side must not diff into nothing.
        # `Import::Pass#plan_annotations` does the descent.
        fields << "annotations" if base.annotations != other.annotations
        # ## Attachments are hashed and deliberately not listed (#60)
        #
        # The paragraph above says a field entering the hash and not
        # entering this list is the one way to make the tree right and
        # the merge wrong. Attachments joined the hash with
        # `burl-note-v4` and are **not** here, so that warning is being
        # read and overruled rather than missed.
        #
        # What it warns about is a change diffed into nothing and
        # silently not merged. That is precisely what ADR-0042 chose:
        # *"It does not make attachments sync. Nothing here drains an
        # attachment. It makes the difference visible, which is the
        # prerequisite."* Listing them would put a field into
        # `Change#fields` that `Pass#take_theirs` would hand to
        # `field_of`, which raises on anything outside
        # `Import::SCALAR_FIELDS` -- so naming it here means teaching
        # the apply path to carry bytes, which is the separate work.
        #
        # Measured rather than assumed, on two copies differing only by
        # one `sqlar` row: `Import.report` answers `nothing_to_do =
        # false`, so the difference **is** visible to a person deciding
        # whether to drain; the drain then carries no attachment and
        # queues no conflict. Visible and not carried, which is the
        # decision.
        #
        # The day attachments do travel, this list is the first thing
        # that has to grow, and `Import::SCALAR_FIELDS` the second.
        fields
      end
    end
  end
end
