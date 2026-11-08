// Bilinear N SEED MAX: prints spec/fixtures/bilinear-cases.txt, N random ARGB
// images (sides up to MAX) and scales, each with Java2D's TYPE_BILINEAR result
// (`AffineTransformOp`, as `PortableImageAwt.scale` calls it), which
// `Render::Bilinear` must match pixel for pixel (render/bilinear.cr). One case
// a line: `w h scalebits px... | dw dh px...`, the scale as its double's bits
// and pixels as hex 0xAARRGGBB. A quarter of the cases are a C4 sprite's
// `fontSize / 13`. Run with the lock's `jre` (Dump.java says how to get it),
// from plantuml/:
//
//   ~/.claude/burl-heavyslot.sh "$jre/bin/java" -Djava.awt.headless=true \
//     tools/c4-sprites/Bilinear.java 120 7 16 > spec/fixtures/bilinear-cases.txt
//
// The lane that wrote the port checked it on 3000 cases of sides up to 60
// (seed 7) and two mutants each missed most of them; the committed 120 keep
// the fixture small.
import java.awt.image.*;
import java.awt.geom.*;
import java.io.*;
import java.util.*;

public class Bilinear {
  public static void main(String[] a) throws Exception {
    int n = Integer.parseInt(a[0]); Random r = new Random(Long.parseLong(a[1])); int max = Integer.parseInt(a[2]);
    try (PrintWriter out = new PrintWriter(new BufferedWriter(new OutputStreamWriter(System.out)))) {
      for (int c = 0; c < n; c++) {
        int w = 1 + r.nextInt(c % 5 == 0 ? 4 : max), h = 1 + r.nextInt(c % 7 == 0 ? 4 : max);
        double s;
        switch (c % 4) { case 0: s = 0.05 + r.nextDouble() * 3; break; case 1: s = (8 + r.nextInt(30)) / 13.0; break;
          case 2: s = r.nextInt(4) / 4.0 + 0.25 + r.nextDouble() * 0.01; break; default: s = 0.2 + r.nextDouble(); }
        if (Math.round(w * s) < 1 || Math.round(h * s) < 1) { c--; continue; }
        BufferedImage im = new BufferedImage(w, h, BufferedImage.TYPE_INT_ARGB);
        int mode = r.nextInt(3);
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
          int p = r.nextInt();
          if (mode == 1 && r.nextInt(3) == 0) p &= 0x00FFFFFF;
          if (mode == 2) { int al = r.nextInt(2) == 0 ? 0 : 255; p = (al << 24) | (p & 0xFFFFFF); }
          im.setRGB(x, y, p);
        }
        int dw = (int) Math.round(w * s), dh = (int) Math.round(h * s);
        BufferedImage sc = new BufferedImage(dw, dh, BufferedImage.TYPE_INT_ARGB);
        AffineTransform at = new AffineTransform(); at.scale(s, s);
        new AffineTransformOp(at, AffineTransformOp.TYPE_BILINEAR).filter(im, sc);
        StringBuilder sb = new StringBuilder();
        sb.append(w).append(' ').append(h).append(' ').append(Long.toHexString(Double.doubleToRawLongBits(s)));
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) sb.append(' ').append(Integer.toHexString(im.getRGB(x, y)));
        sb.append(" | ").append(dw).append(' ').append(dh);
        for (int y = 0; y < dh; y++) for (int x = 0; x < dw; x++) sb.append(' ').append(Integer.toHexString(sc.getRGB(x, y)));
        out.println(sb);
      }
    }
  }
}
