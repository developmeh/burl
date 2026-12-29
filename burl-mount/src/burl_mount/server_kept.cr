module Burl
  module Mount
    # `_not-saved/` as the folder answers for it.
    class Server
      private def texts : Array(NotSaved::Text)
        @writing.try(&.kept.call) || [] of NotSaved::Text
      end

      private def lookup_kept_folder : Bytes
        raise Refused.new(Errno::ENOENT) if texts.empty?
        key = {true, KeptFolder::NAME, "", 0_u64}
        found_node(key) do
          Node.new(true, KeptFolder::NAME, "", KEPT_INO, Time.utc, Bytes.empty, key)
        end
      end

      private def lookup_kept(tree : Tree, name : String) : Bytes
        found = KeptFolder.files(texts, tree).find { |(known, _)| known == name }
        raise Refused.new(Errno::ENOENT) unless found
        text = found[1]
        content = text.content
        key = {false, text.note, "#{KeptFolder::VERSION} #{name}", content.hash}
        found_node(key) do
          Node.new(false, text.note, KeptFolder::VERSION, kept_ino(name), text.at, content, key)
        end
      end

      # The same in a listing as in a lookup, for as long as this runs.
      private def kept_ino(name : String) : UInt64
        KEPT_INO + 1 + (name.hash & 0xffff_ffff_u64)
      end

      private def found_node(key : Key, & : -> Node) : Bytes
        nodeid = @keys[key]? || begin
          @last_node += 1
          @nodes[@last_node] = yield
          @keys[key] = @last_node
        end
        node = @nodes[nodeid]
        node.lookups += 1
        entry = Wire::EntryOut.new
        entry.nodeid = nodeid
        entry.attr = attr_of(node)
        bytes_of(entry)
      end
    end
  end
end
