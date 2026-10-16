import java.awt.*;
import java.awt.font.*;
import java.awt.geom.*;
import java.awt.image.*;
import java.io.*;
import java.util.*;

// Reads "style size text" lines (text with \\uXXXX escapes, _ for space) and
// prints, per line, what Java2D's drawString draws as PlantUML's PNG calls it:
// the glyph vector drawString's pixels equal (S shaped = layoutGlyphVector, U
// unshaped = createGlyphVector, X neither, B both), then glyph id@x,y in user
// space and the end advance.
public class Dump {
  static FontRenderContext frc = new FontRenderContext(null, true, true);
  static BufferedImage draw(Font f, String s, GlyphVector gv) {
    BufferedImage im = new BufferedImage(400, 80, BufferedImage.TYPE_INT_RGB);
    Graphics2D g = im.createGraphics();
    g.setColor(Color.WHITE); g.fillRect(0, 0, 400, 80);
    g.setRenderingHint(RenderingHints.KEY_TEXT_ANTIALIASING, RenderingHints.VALUE_TEXT_ANTIALIAS_ON);
    g.setRenderingHint(RenderingHints.KEY_FRACTIONALMETRICS, RenderingHints.VALUE_FRACTIONALMETRICS_ON);
    g.setFont(f); g.setColor(Color.BLACK);
    if (gv == null) g.drawString(s, 10.0f, 50.0f); else g.drawGlyphVector(gv, 10.0f, 50.0f);
    g.dispose();
    return im;
  }
  static boolean same(BufferedImage a, BufferedImage b) {
    for (int y = 0; y < a.getHeight(); y++) for (int x = 0; x < a.getWidth(); x++) if (a.getRGB(x, y) != b.getRGB(x, y)) return false;
    return true;
  }
  static String unescape(String t) {
    StringBuilder sb = new StringBuilder();
    for (int i = 0; i < t.length(); i++) {
      char c = t.charAt(i);
      if (c == '\\' && i + 5 < t.length() + 0 && t.charAt(i + 1) == 'u') { sb.append((char) Integer.parseInt(t.substring(i + 2, i + 6), 16)); i += 5; }
      else if (c == '_') sb.append(' ');
      else sb.append(c);
    }
    return sb.toString();
  }
  public static void main(String[] a) throws Exception {
    BufferedReader r = new BufferedReader(new InputStreamReader(System.in, "UTF-8"));
    String line;
    while ((line = r.readLine()) != null) {
      if (line.isBlank() || line.startsWith("#")) continue;
      String[] p = line.split(" ", 3);
      int style = p[0].equals("bold") ? Font.BOLD : p[0].equals("italic") ? Font.ITALIC : Font.PLAIN;
      Font f = new Font("SansSerif", style, Integer.parseInt(p[1]));
      String s = unescape(p[2]);
      char[] cs = s.toCharArray();
      GlyphVector sh = f.layoutGlyphVector(frc, cs, 0, cs.length, Font.LAYOUT_LEFT_TO_RIGHT);
      GlyphVector un = f.createGlyphVector(frc, s);
      BufferedImage ds = draw(f, s, null);
      boolean eS = same(ds, draw(f, s, sh)), eU = same(ds, draw(f, s, un));
      GlyphVector gv = eS ? sh : un;
      StringBuilder sb = new StringBuilder(line).append(" | ").append(eS && eU ? "B" : eS ? "S" : eU ? "U" : "X");
      for (int i = 0; i < gv.getNumGlyphs(); i++) {
        Point2D q = gv.getGlyphPosition(i);
        sb.append(String.format(" %d@%.4f,%.4f", gv.getGlyphCode(i), q.getX(), q.getY()));
      }
      sb.append(String.format(" end=%.4f", gv.getGlyphPosition(gv.getNumGlyphs()).getX()));
      System.out.println(sb);
    }
  }
}
