import java.awt.*; import java.awt.image.*; import java.io.*; import javax.imageio.*;
// Draws a[1] with Graphics2D.drawString as DriverTextG2d does, at the SVG's x,y
// and size, on white, and counts pixels in the box x0..x1, y0..y1 that differ
// from the oracle's PNG a[0].
public class Link { public static void main(String[] a) throws Exception {
  BufferedImage o = ImageIO.read(new File(a[0]));
  String s = a[1]; float x = Float.parseFloat(a[2]), y = Float.parseFloat(a[3]); int size = Integer.parseInt(a[4]);
  int x0 = Integer.parseInt(a[5]), y0 = Integer.parseInt(a[6]), x1 = Integer.parseInt(a[7]), y1 = Integer.parseInt(a[8]);
  BufferedImage m = new BufferedImage(o.getWidth(), o.getHeight(), BufferedImage.TYPE_INT_RGB);
  Graphics2D g = m.createGraphics(); g.setColor(Color.WHITE); g.fillRect(0, 0, m.getWidth(), m.getHeight());
  g.setRenderingHint(RenderingHints.KEY_TEXT_ANTIALIASING, RenderingHints.VALUE_TEXT_ANTIALIAS_ON);
  g.setRenderingHint(RenderingHints.KEY_FRACTIONALMETRICS, RenderingHints.VALUE_FRACTIONALMETRICS_ON);
  g.setFont(new Font("SansSerif", Font.PLAIN, size)); g.setColor(Color.BLACK);
  boolean shaped = a.length > 9 && a[9].equals("unshaped");
  if (shaped) { g.drawGlyphVector(g.getFont().createGlyphVector(g.getFontRenderContext(), s), x, y); } else g.drawString(s, x, y);
  int d = 0, ink = 0, maxd = 0;
  for (int j = y0; j <= y1; j++) for (int i = x0; i <= x1; i++) {
    int p = o.getRGB(i, j) & 0xff, q = m.getRGB(i, j) & 0xff;
    if (p != 255) ink++;
    if (p != q) { d++; maxd = Math.max(maxd, Math.abs(p - q)); } }
  ImageIO.write(m, "png", new File("mine-" + (shaped ? "u" : "s") + ".png")); System.out.println((shaped ? "unshaped" : "drawString") + ": box " + x0 + "," + y0 + "-" + x1 + "," + y1 + " oracle ink px " + ink + ", differing px " + d + ", max channel diff " + maxd);
} }
