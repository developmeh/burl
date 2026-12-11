# A heredoc's `#{...}` is code. mask.awk masks a heredoc's body whole,
# so the `<` inside the interpolation below is not listed; the `>` after
# the terminator is listed by both.
def sql(archived : Bool, limit : Int32) : String
  text = <<-SQL
    SELECT * FROM notes
    #{limit < 10 ? "LIMIT 10" : ""}
    SQL
  text.size > 0 ? text : ""
end
