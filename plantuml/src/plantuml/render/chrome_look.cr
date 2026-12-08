module PlantUML::Render
  class Chrome
    # What a `<style>` draws on one element (`Diagram#chrome_looks`; formal-spec 14 S38,
    # c8a2-a0005): a fill behind its text, its font's color and its size. It lives
    # apart from chrome.cr so types.cr can name it in programs that draw no chrome.
    record Look, back : String? = nil, font : String? = nil, size : Float64? = nil
  end
end
