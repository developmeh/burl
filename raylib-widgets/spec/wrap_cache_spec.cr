require "./spec_helper"

# Plan 1509: `TextEditor`'s per-line wrap cache must wrap exactly as the
# walk without it does. Every case is an oracle: after each edit the same
# measure is asked through a spec without per-line mode, on an editor
# holding the same lines.
alias WTok = RaylibWidgets::SyntaxHighlighter::Token

# A measure that reads the row's tokens, as burl's does: a character
# inside a token is wider. So a line's wrap depends on its tokens, and a
# cache that ignored them would wrap a re-coloured line the old way.
private def token_measure(tokens : Array(Array(WTok))) : RaylibWidgets::TextEditor::WrapWidth::Measure
  ->(wl : RaylibWidgets::TextEditor::WrappedLine) do
    row_tokens = tokens[wl.logical_row]? || [] of WTok
    wl.text.chars.each_with_index.sum do |(c, i)|
      col = wl.start_col + i
      base = c == 'M' ? 3 : 2
      row_tokens.any? { |t| col >= t.start_col && col < t.end_col } ? base + 1 : base
    end
  end
end

# Tokens for a line: one over every word starting with a backtick.
private def tokens_for(lines : Array(String)) : Array(Array(WTok))
  lines.map do |line|
    found = [] of WTok
    line.scan(/`\S+/) { |m| found << WTok.new(m.begin, m.end, :code) }
    found
  end
end

private def uncached(lines : Array(String), px : Int32, tokens) : Array(RaylibWidgets::TextEditor::WrappedLine)
  RaylibWidgets::TextEditor.new(lines.join("\n"))
    .wrapped_lines(RaylibWidgets::TextEditor::WrapWidth.pixels(px, 2, token_measure(tokens)))
end

private def cached(editor, px : Int32, tokens) : Array(RaylibWidgets::TextEditor::WrappedLine)
  editor.wrapped_lines(RaylibWidgets::TextEditor::WrapWidth.pixels(px, tokens.object_id.to_i32!, token_measure(tokens),
    line_key: 7, row_tokens: tokens))
end

private WORDS = %w(the quick `brown fox MMM jumps over `lazy dogs a ñandú 🙂 longwordwithoutanyspaces)

describe "TextEditor per-line wrap cache" do
  it "wraps exactly as without it after every one of 2,000 random edits" do
    rng = Random.new(1509)
    editor = RaylibWidgets::TextEditor.new((1..60).map { (1..rng.rand(14)).map { WORDS.sample(rng) }.join(" ") }.join("\n"))
    2000.times do |step|
      row = rng.rand(editor.line_count)
      col = rng.rand(editor.line(row).size + 1)
      editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, col))
      case rng.rand(5)
      when 0, 1 then editor.insert_text(" " + WORDS.sample(rng))
      when 2    then editor.delete_backward
      when 3    then editor.insert_newline
      else           editor.delete_forward
      end
      lines = editor.text.split('\n')
      tokens = tokens_for(lines)
      px = [40, 60, 100][step % 3]
      cached(editor, px, tokens).should eq(uncached(lines, px, tokens)), "step #{step}"
    end
  end

  it "wraps one line after an edit to one line, and re-rows the lines below a new one" do
    editor = RaylibWidgets::TextEditor.new((1..100).map { |i| "line #{i} " + "word " * 20 }.join("\n"))
    tokens = tokens_for(editor.text.split('\n'))
    cached(editor, 50, tokens)
    editor.line_wrap_misses.should eq(100)
    editor.move_to(RaylibWidgets::TextEditor::Pos.new(10, 0))
    editor.insert_newline
    lines = editor.text.split('\n')
    tokens = tokens_for(lines)
    cached(editor, 50, tokens).should eq(uncached(lines, 50, tokens))
    # A newline at column 0 inserts one empty line; line 10, unchanged,
    # moves to row 11 and is answered from the cache like every other.
    editor.line_wrap_misses.should eq(1)
    editor.line_wrap_hits.should eq(100)
  end

  it "wraps a line again when only its tokens changed" do
    editor = RaylibWidgets::TextEditor.new("aa bb cc dd ee ff gg hh")
    plain = [[] of WTok]
    coloured = [[WTok.new(0, 23, :code)]]
    first = cached(editor, 20, plain)
    second = cached(editor, 20, coloured)
    second.should eq(uncached(["aa bb cc dd ee ff gg hh"], 20, coloured))
    second.should_not eq(first)
  end
end
