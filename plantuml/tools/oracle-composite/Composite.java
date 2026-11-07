// Prints the composite font Java draws PlantUML's text in: for each style
// of `SansSerif`, every face in slot order, then the face each sentinel
// codepoint is drawn from. PlantUML asks for `SansSerif`, and Java draws a
// glyph from the first face in this order that has it, so the list is what
// decides every width the oracle measures for a glyph Noto Sans lacks.
//
// `plantumlChecks.plantuml-oracle-composite` runs it under the oracle's
// JVM and fonts and compares spec/fixtures/oracle-composite.txt. To
// regenerate that file on purpose, from plantuml/ (the JVM is the lock's
// `jre`, the one the oracle runs on). The fresh user.home matters: the JVM
// caches its composite there and reuses it whatever FONTCONFIG_FILE says.
// So does the locale, which the first line records: fontconfig sorts the
// faces by it, and a Korean, Japanese or Chinese one puts Noto Sans CJK
// ahead of Noto Sans. The oracle wrappers and judge.sh run under C.UTF-8.
//
//   jre=$(nix build --no-link --print-out-paths --impure --expr \
//     '(builtins.getFlake (toString ../.)).inputs.nixpkgs.legacyPackages.x86_64-linux.jre')
//   h=$(mktemp -d)
//   env -u LC_ALL -u LC_CTYPE LANG=C.UTF-8 \
//     FONTCONFIG_FILE=$(nix build --no-link --print-out-paths ..#plantuml-oracle-fonts) \
//     HOME=$h ~/.claude/burl-heavyslot.sh "$jre/bin/java" -Duser.home=$h \
//     --add-exports java.desktop/sun.font=ALL-UNNAMED -Djava.awt.headless=true \
//     tools/oracle-composite/Composite.java > spec/fixtures/oracle-composite.txt
import java.awt.Font;
import java.util.Locale;
import sun.font.CompositeFont;
import sun.font.Font2D;
import sun.font.FontUtilities;

public class Composite {
  // One codepoint per face that matters: Latin (Noto Sans), box drawing
  // (Hack before CJK was added), ★ and ✓ (Noto Sans Symbols 2 before),
  // U+3000 (New Tai Lue before), CJK, Hangul, emoji, and a math digit
  // (Noto Sans Math).
  static final int[] SENTINELS = {0x41, 0x2500, 0x2605, 0x2713, 0x3000, 0x4E2D, 0xD55C, 0x1F600, 0x1D7CE};
  static final String[] STYLES = {"plain", "bold", "italic", "bold italic"};

  public static void main(String[] args) {
    System.out.println("locale LANG=" + env("LANG") + " LC_CTYPE=" + env("LC_CTYPE")
        + " LC_ALL=" + env("LC_ALL") + " java=" + Locale.getDefault());
    for (int style = 0; style < 4; style++) {
      Font2D font = FontUtilities.getFont2D(new Font("SansSerif", style, 14));
      if (!(font instanceof CompositeFont)) {
        throw new IllegalStateException("SansSerif " + STYLES[style] + " is " + font.getClass().getName() + ", not a composite");
      }
      CompositeFont c = (CompositeFont) font;
      System.out.println("style " + STYLES[style]);
      for (int i = 0; i < c.getNumSlots(); i++) {
        System.out.println("  slot " + i + " " + c.getSlotFont(i).getFontName(null));
      }
      for (int cp : SENTINELS) {
        String face = "none";
        for (int i = 0; i < c.getNumSlots(); i++) {
          if (c.getSlotFont(i).canDisplay(cp)) {
            face = c.getSlotFont(i).getFontName(null);
            break;
          }
        }
        System.out.printf("  U+%04X %s%n", cp, face);
      }
    }
  }

  static String env(String name) {
    String v = System.getenv(name);
    return v == null ? "-" : v;
  }
}
