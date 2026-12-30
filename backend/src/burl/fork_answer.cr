require "./fork"
require "./sync_exchange"

# A fork's tree and the rows a `/sync` answer carries, worked out from one
# reading of home. No notebook is written and no file's bytes are read.
#
# Every object is computed from the rows a fork file would have held, never
# taken from home's store: what nobody hands over here is not in the answer.
# `.build` (fork.cr) writes the same fork to a file, and
# `fork_answer_spec.cr` holds the two equal.
module Burl
  module Fork
    # The objects of a computed tree, read the way `Merkle` is read.
    struct Tree
      def initialize(objects : Array(Merkle::Blob))
        @objects = {} of String => Merkle::Blob
        objects.each { |object| @objects[object.hash] = object }
      end

      def object(hash : String) : String?
        @objects[hash]?.try(&.text)
      end

      def object_kind(hash : String) : String?
        @objects[hash]?.try(&.kind)
      end

      def edges_of(hash : String) : Array(String)
        @objects[hash]?.try(&.children) || [] of String
      end
    end

    # `objects` come children before parents, each one `root` reaches.
    record Answer, copy_id : String, root : String, note_count : Int32, guidance : String,
      objects : Array(Merkle::Blob), notes : Array(SyncExchange::NoteRow),
      retired : Array(SyncExchange::RetiredRow), identity : Array(SyncExchange::IdentityTable),
      write_conflicts : Array(SyncExchange::ConflictRow) do
      def tree : Tree
        Tree.new(objects)
      end
    end

    # What a build makes up rather than reads: the linked folder's ids and
    # time, and the ids of the guidance lines. A spec hands in the ones a
    # fork file holds; anything left out is made here.
    record Minted, folder_id : String? = nil, folder_line_id : String? = nil,
      folder_created : String? = nil, folder_updated : String? = nil,
      guidance_line_ids : Array(String) = [] of String

    # The answer for `note_id`, for a peer whose notebook is at `peer_format`.
    def self.answer(home : Database, note_id : Int64, choices : Choices = SERVED_CHOICES,
                    peer_format : Int32 = Migrate::CURRENT_VERSION, copy_id : String = UUID.random.hexstring,
                    minted : Minted = Minted.new) : Answer
      raise Error.new("the answer is not computed yet")
    end
  end
end
