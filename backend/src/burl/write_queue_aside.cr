module Burl
  class WriteQueue
    # **An action set aside** (plan 2623 slice 5b; burl-coordinator,
    # 2026-12-21). An import's turn can come while a panel is open, and a
    # merge would rebuild the window under it. It steps out of the way: it
    # stays in the file, as an `aside` entry that cancels its `action`, and
    # nothing waits on it. No write is refused for it, no count shows it,
    # and the edits after it land. `#resume_aside!` makes it an action
    # again, once the panel is closed.
    #
    # One line does each, so a crash never has the action twice or not at
    # all. A close or a crash leaves it in the file, and the next open
    # names it with the actions it does not run (`#land!`'s `skip_through`).

    # The actions set aside, in the order they were clicked.
    @asides = [] of Line
    # Those were in the file when it was attached: a close or a crash left
    # them, and the next landing has them to name.
    @left_aside = false

    # Are actions set aside?
    def aside? : Bool
      !@asides.empty?
    end

    # Sets `action`, the one `#land!` answered, aside.
    def set_aside_action!(action : Line) : Nil
      append!("aside", "", nil, action.change, cancel: action.seq, clicked: WriteQueue.clicked(action))
      recount!(WriteQueue.read(@path).lines)
    end

    # Every action set aside waits again, in the order they were clicked.
    def resume_aside! : Nil
      @asides.dup.each { |line| append!("action", "", nil, line.change, cancel: line.seq, clicked: WriteQueue.clicked(line)) }
      recount!(WriteQueue.read(@path).lines)
    end

    # The actions not yet started, waiting or set aside, as clicked.
    def actions_left : Array(Line)
      return [] of Line unless File.exists?(@path)
      (@asides + waiting_lines.select { |line| line.kind == "action" }).sort_by! { |line| WriteQueue.clicked(line) }
    end

    # Whether the notebook was edited here after `action` was clicked, as
    # far as the file knows.
    def edited_since?(action : Line) : Bool
      return false unless File.exists?(@path)
      WriteQueue.read(@path).lines.any? { |line| line.seq > WriteQueue.clicked(action) && !line.kind.in?("cancel", "action", "aside") }
    end

    # When `line` was clicked, as an order: an action that was set aside or
    # taken up again keeps the place of the entry it stands for.
    def self.clicked(line : Line) : Int64
      line.clicked || line.seq
    end

    # The actions set aside, as `lines` has them.
    private def track_asides!(lines : Array(Line)) : Nil
      cancelled = lines.compact_map(&.cancel).to_set
      @asides = lines.select { |line| line.kind == "aside" && !cancelled.includes?(line.seq) }
        .sort_by! { |line| WriteQueue.clicked(line) }
    end

    # Whether `line` is one nothing waits on: an action set aside, or the
    # entry it took the place of.
    private def out_of_the_way?(line : Line, cancelled : Set(Int64)) : Bool
      line.kind == "aside" || (line.kind == "action" && cancelled.includes?(line.seq))
    end

    # The actions a close or a crash left set aside go among `skipped`,
    # which the next open names.
    private def skip_left_aside!(skipped : Array(Line), skip_through : Int64) : Nil
      @asides.each do |line|
        skipped << line if line.seq <= skip_through && skipped.none?(&.seq.==(line.seq))
      end
    end

    # Named now, so gone: with the file when it emptied, or else cancelled.
    private def forget_left_aside!(skip_through : Int64) : Nil
      return if skip_through == 0
      @left_aside = false
      return unless File.exists?(@path)
      left = @asides.select { |line| line.seq <= skip_through }
      return if left.empty?
      left.each { |line| append!("cancel", "", nil, "{}", cancel: line.seq) }
      recount!(WriteQueue.read(@path).lines)
    end
  end
end
