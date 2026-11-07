// Prints, for each style of `SansSerif`, every codepoint the composite's
// first face (Noto Sans) lacks and the face Java draws it from instead:
// `<style> <hex codepoint> <face>`, one per line. `tools/font_metrics.cr
// --fallback` reads this and the faces' own files and writes
// src/plantuml/render/font_tables_fallback.cr, which is how the shard
// measures a glyph Noto Sans lacks the way the oracle does. Which face that
// is depends on fontconfig's order over the oracle's fonts, so it is read
// off the oracle's JVM here rather than worked out from the fonts' cmaps.
//
// `plantumlChecks.plantuml-oracle-composite` runs it under the oracle's
// JVM, fonts and locale and regenerates the table. By hand, from plantuml/,
// with the environment `Composite.java` names:
//
//   ... "$jre/bin/java" -Duser.home=$h --add-exports java.desktop/sun.font=ALL-UNNAMED \
//     -Djava.awt.headless=true tools/oracle-composite/Fallback.java > fallback.txt
import java.awt.Font;
import sun.font.CompositeFont;
import sun.font.FontUtilities;
import sun.font.PhysicalFont;

public class Fallback {
  static final String[] STYLES = {"plain", "bold", "italic", "bold-italic"};

  public static void main(String[] args) {
    StringBuilder out = new StringBuilder();
    for (int style = 0; style < 4; style++) {
      CompositeFont c = (CompositeFont) FontUtilities.getFont2D(new Font("SansSerif", style, 14));
      PhysicalFont[] slots = new PhysicalFont[c.getNumSlots()];
      for (int i = 0; i < slots.length; i++) slots[i] = c.getSlotFont(i);
      for (int cp = 0x80; cp <= 0x10FFFF; cp++) {
        if (cp >= 0xD800 && cp <= 0xDFFF) continue;
        if (slots[0].canDisplay(cp)) continue;
        for (int i = 1; i < slots.length; i++) {
          if (slots[i].canDisplay(cp)) {
            out.append(STYLES[style]).append(' ').append(Integer.toHexString(cp)).append(' ')
                .append(slots[i].getFontName(null)).append('\n');
            break;
          }
        }
      }
    }
    System.out.print(out);
  }
}
