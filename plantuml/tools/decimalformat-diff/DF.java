// The reference side of decimalformat-diff (see run.sh beside this file).
//
// Formats every value in values.txt with every pattern in patterns.txt, as
// java.text.DecimalFormat does under Locale.US -- which is what PlantUML's
// autonumber does with its format string -- and writes one row per pair:
//
//   <pattern> TAB <value> TAB OK TAB <formatted>     the JDK formatted it
//   <pattern> TAB <value> TAB IAE                    the constructor threw
//
// The value is formatted as an int, because autonumber's numbers are.
// Run as a single-file source program, with no javac step:
//   java DF.java patterns.txt values.txt java.txt
import java.text.*;
import java.util.*;
import java.nio.file.*;

public class DF {
  public static void main(String[] a) throws Exception {
    List<Long> vals = new ArrayList<>();
    for (String v : Files.readAllLines(Path.of(a[1]))) vals.add(Long.parseLong(v));
    StringBuilder sb = new StringBuilder();
    for (String p : Files.readAllLines(Path.of(a[0]))) {
      DecimalFormat df = null;
      boolean refused = false;
      try {
        df = new DecimalFormat(p, DecimalFormatSymbols.getInstance(Locale.US));
      } catch (Exception e) {
        refused = true;
      }
      for (long v : vals) {
        sb.append(p).append('\t').append(v).append('\t');
        sb.append(refused ? "IAE" : "OK\t" + df.format((int) v)).append('\n');
      }
    }
    Files.writeString(Path.of(a[2]), sb.toString());
  }
}
