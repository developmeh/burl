module PlantUML::Render
  # A layout's tiles, nested ones included, for the passes that walk them.
  class Layout
    # Every tile, nested ones included, in stream order.
    def each_tile(&block : Tile ->) : Nil
      @tiles.each(&.each_tile(&block))
    end

    # Every tile, nested ones included, in stream order, as a list.
    def all_tiles : Array(Tile)
      result = [] of Tile
      each_tile { |t| result << t }
      result
    end

    # The tile of element `index` (0-based), if it has one.
    def tile?(index : Int32) : Tile?
      all_tiles.find(&.index.==(index))
    end
  end
end
