module Burl
  module UI
    # A mode that opens no panel, as `App#mode_answer` (the one registry
    # of modes, #571 slice 5) answers for it: the tree, the body, guidance
    # and remark editors, rename, and the four whole-column views (find,
    # tasks, search, the dictionary). Such a mode covers nothing and has
    # no overlay; all the registry needs from it is its update, which
    # delegates to the `App` method that did it before.
    #
    # Raylib-free and plain: what a mode that opens no panel should draw
    # is the panes', which are kit surfaces of their own.
    class HostMode
      enum Id
        Tree
        EditBody
        EditGuidance
        EditRemark
        Rename
        Find
        Tasks
        Search
        Dictionary
        Decorate
        LineConflict
      end

      module Host
        abstract def host_mode_update(id : Id) : Nil
      end

      getter id : Id

      def initialize(@host : Host, @id : Id)
      end

      def update : Nil
        @host.host_mode_update(@id)
      end
    end
  end
end
