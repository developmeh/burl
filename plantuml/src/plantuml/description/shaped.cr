module PlantUML::Description
  module Draw
    # A `storage`'s corners (12 S49; `USymbolStorage`'s `rounded(70)`).
    STORAGE_CORNER = 35.0
    # A folder leaf's tab, as `USymbolFolder` draws it with no title: 40
    # and 3 each side wide, 15 and 3 each side high (12 S49).
    FOLDER_LEAF_TAB   = 46.0
    FOLDER_LEAF_TAB_H = 21.0
    # A frame leaf's corner line: down 5, then 7 in and down to 12 (12
    # S49; `USymbolFrame` with no title).
    FRAME_LEAF_DROP   = 12.0
    FRAME_LEAF_CORNER =  7.0
    # A frame body's: its title's width and 10, its line height and 3, a
    # corner of 10 (12 S49).
    FRAME_TITLE_ROOM_W = 10.0
    FRAME_TITLE_ROOM_H =  3.0
    FRAME_BODY_CORNER  = 10.0
    # Where a body's name goes (12 S49): a database's and a storage's
    # centered, their tops 22 and 7 below the box's, `TOP` (2) and these;
    # a frame's 3 in, its top 1 below the box's.
    DATABASE_NAME_DOWN = 20.0
    STORAGE_NAME_DOWN  =  5.0
    FRAME_NAME_IN      =  3.0
    FRAME_NAME_UP      =  1.0
    # A cloud body's name: centered, its top 13 below the box's (12 S50;
    # `USymbolCloud.asBig`), `TOP` and this.
    CLOUD_NAME_DOWN = 11.0
    # A stack body's name, 11 lower than a rectangle body's (12 S57).
    STACK_NAME_DOWN = 11.0
    # A body's outline, but a folder's (12 S49).
    BODY_STROKE = 1.0

    # A `database`, `storage`, `folder` or `frame` leaf (12 S49): its
    # outline, filled #F1F1F1 and stroked #181818 at 0.5, then its name.
    private def self.shape_leaf(items : Array(Render::DL::Prim), image : EntityImage, x : Float64, y : Float64) : Nil
      w, h = image.width, image.height
      paint = Render::DL::Paint.new(fill: "#F1F1F1", stroke: Render::DL::Stroke.new("#181818", Style::BORDER))
      case image.entity.shape
      when "database"
        body, rim = Shapes.outline("database", x, y, w, h)
        items << Render::DL::Path.new(body, paint)
        items << Render::DL::Path.new(rim, Render::DL::Paint.new(fill: "none", stroke: paint.stroke))
      when "storage"
        items << Render::DL::Rect.new(x, y, w, h, paint, STORAGE_CORNER, STORAGE_CORNER)
      when "folder"
        folder(items, x, y, w, h, FOLDER_LEAF_TAB, FOLDER_LEAF_TAB_H, paint)
      when "cloud"
        items << Render::DL::Path.new(Cloud.segments(x, y, w, h), paint)
      else
        items << Render::DL::Rect.new(x, y, w, h, paint, FILE_CORNER, FILE_CORNER)
        t = w / 3
        corner(items, x, y, t, FRAME_LEAF_DROP, FRAME_LEAF_CORNER, paint.stroke)
      end
      image.draw_text(items, x, y, COMPONENT_PAINT)
    end

    # A `database`, `storage` or `frame` body on dot's cluster box (12
    # S49): its outline, unfilled and stroked #181818 at 1, then its name,
    # bold. A `folder` body is a package's.
    private def self.shape_body(items : Array(Render::DL::Prim), pl : Plan, k : Int32, shape : String,
                                x : Float64, y : Float64, w : Float64, h : Float64) : Nil
      return package(items, pl, k, x, y, w, h) if shape == "folder"
      title = pl.titles[k]
      stroke = Render::DL::Stroke.new("#181818", BODY_STROKE)
      paint = Render::DL::Paint.new(fill: "none", stroke: stroke)
      case shape
      when "database"
        Shapes.outline("database", x, y, w, h).each { |segs| items << Render::DL::Path.new(segs, paint) }
      when "storage"
        items << Render::DL::Rect.new(x, y, w, h, paint, STORAGE_CORNER, STORAGE_CORNER)
      when "cloud"
        items << Render::DL::Path.new(Cloud.segments(x, y, w, h), paint)
      when "frame"
        items << Render::DL::Rect.new(x, y, w, h, paint, FILE_CORNER, FILE_CORNER)
        t = title.block + FRAME_TITLE_ROOM_W
        corner(items, x, y, t, title.text_height + FRAME_TITLE_ROOM_H, FRAME_BODY_CORNER, stroke)
      else
        # A leaf-keyword symbol's body (12 S57).
        Render::USymbol.body(items, shape, x, y, w, h)
      end
      body_runs(title, x, y, w).each { |tr| Render::Draw.text(items, tr, fill: "#000000") }
    end

    # A frame's corner line (12 S49): from (t, 0) down to (t, d - c), in to
    # (t - c, d), and across to (0, d), unfilled.
    private def self.corner(items : Array(Render::DL::Prim), x : Float64, y : Float64, t : Float64, d : Float64,
                            c : Float64, stroke : Render::DL::Stroke?) : Nil
      segs = [Render::DL::Segment.new('M', [x + t, y]), Render::DL::Segment.new('L', [x + t, y + d - c]),
              Render::DL::Segment.new('L', [x + t - c, y + d]), Render::DL::Segment.new('L', [x, y + d])]
      items << Render::DL::Path.new(segs, Render::DL::Paint.new(fill: "none", stroke: stroke))
    end

    # A group's title's runs where its frame draws them: a package's and a
    # folder's 4 in (12 S46), a shape body's as S49 places it, and any
    # other's centered, `dy` lower. A leaf-keyword symbol's body's name is
    # centered, a stack's 11 lower (12 S57).
    def self.title_runs(title : GroupTitle, x : Float64, y : Float64, w : Float64, dy : Float64 = 0.0) : Array(Render::TextRun)
      return title.left_runs(x + PACKAGE_NAME_IN, y) if title.package?
      title.shape ? body_runs(title, x, y, w) : title.runs(x, y + dy, w)
    end

    private def self.body_runs(title : GroupTitle, x : Float64, y : Float64, w : Float64) : Array(Render::TextRun)
      case title.shape
      when "database" then title.runs(x, y + DATABASE_NAME_DOWN, w)
      when "storage"  then title.runs(x, y + STORAGE_NAME_DOWN, w)
      when "cloud"    then title.runs(x, y + CLOUD_NAME_DOWN, w)
      when "frame"    then title.left_runs(x + FRAME_NAME_IN, y - FRAME_NAME_UP)
      when "stack"    then title.runs(x, y + STACK_NAME_DOWN, w)
      else                 title.runs(x, y, w)
      end
    end

    # A folder leaf's magnetic border (12 S49; `USymbolFolder.getMagneticBorder`):
    # a link's end on the folder's top beside its tab, or in the step
    # down to it, moves down to the line under the tab, and its last
    # control point with it, as `DotPath.moveEndPoint` moves them; its
    # head is drawn from the moved end. Each link's start and end are
    # tried; `at` is each node's top-left in the paths' frame.
    def self.magnetic(g : Graph, pl : Plan, links : Array(Dot::Edge), paths : Array(Array(Point)), at : Array(Point)) : Array(Array(Point))
      paths.map_with_index do |ps, j|
        l = g.links[j]
        from, to = links[j].inverted ? {l.to, l.from} : {l.from, l.to}
        ps = ps.dup
        if (dy = folder_force(g, pl, at, from, ps[0])) > 0
          if ps.size > 4 && dy >= Math.hypot(ps[3][0] - ps[0][0], ps[3][1] - ps[0][1])
            raise Render::Refused.new("a link leaving a folder's top across its whole first piece", l.line_number)
          end
          {0, 1}.each { |k| ps[k] = {ps[k][0], ps[k][1] + dy} }
        end
        if (dy = folder_force(g, pl, at, to, ps[-1])) > 0
          {-1, -2}.each { |k| ps[k] = {ps[k][0], ps[k][1] + dy} }
        end
        ps
      end
    end

    # How far down a folder leaf named `name` moves a link's end at `p`,
    # or 0 (`USymbolFolder`'s force, with no title: a tab 46 wide and 21
    # high, its step 7 each side of the tab's end).
    private def self.folder_force(g : Graph, pl : Plan, at : Array(Point), name : String, p : Point) : Float64
      i = g.entities.index { |e| e.alias == name } || return 0.0
      e = g.entities[i]
      return 0.0 unless e.plain? && e.shape == "folder"
      x, y = p[0] - at[i][0], p[1] - at[i][1]
      wt, ht, step = FOLDER_LEAF_TAB, FOLDER_LEAF_TAB_H, PACKAGE_TAB_SLOPE
      return ht if x >= wt && y >= 0 && y <= ht
      return 0.0 unless y <= 0
      return ht if x >= wt + step
      return ht * (x - (wt - step)) / (2 * step) if x >= wt - step
      0.0
    end

    # A body's frame's extent (12 S45, S46, S49): a node body's reaches as
    # a node does; a package's and a folder's outline is a path, which
    # reaches its own points; a database's reaches 10 past its box, right
    # and below, as a leaf's does; any other's is a rectangle's.
    def self.frame_extent(title : GroupTitle, x : Float64, y : Float64, w : Float64, fh : Float64) : Array({Float64, Float64, Float64, Float64})
      return node_extent(x, y, w, fh) if title.node?
      return [{x, y, x + w, y + fh}] if title.package?
      return [{x, y, x + w + 10, y + fh + 10}] if title.shape == "database"
      return [Cloud.extent(x, y, w, fh)] if title.shape == "cloud"
      # A leaf-keyword symbol's body (12 S57).
      title.shape.try { |s| return Render::USymbol.body_extent(s, x, y, w, fh) if Render::USymbol::BODIES.includes?(s) }
      [{x - 1, y - 1, x + w - 1, y + fh - 1}]
    end
  end
end
