// =============================================================================
// Export.pde - MANAGER TOOLS
//   * Combine the ADC logs of all boards into ONE Excel workbook (.xlsx), no extra library needed
//   * Export diagnostics (zip), delete old logs, open the log folder
// Runs in the manager process only (reads the log folders; does not talk to the boards).
// =============================================================================

static final double XL_DAY = 86400d;      // (Processing turns plain decimal literals into float: precision lost)
static final java.time.LocalDateTime XL_EPOCH = java.time.LocalDateTime.of(1899, 12, 30, 0, 0, 0);
static final java.time.format.DateTimeFormatter XL_DATE = java.time.format.DateTimeFormatter.ofPattern("dd-MM-yyyy");
static final java.time.format.DateTimeFormatter XL_TIME = java.time.format.DateTimeFormatter.ofPattern("HH:mm:ss");

class XlSample {
  long t;                                   // seconds since XL_EPOCH (local time)
  double[] v = new double[10];
  boolean[] ovr = new boolean[10];
  String adc10 = "", adc11 = "";
}

class XlBoard {
  String serial = "", label = "", nick = "";
  File labelDir = null;
  ArrayList<File> dirs = new ArrayList<File>();
  ArrayList<XlSample> samples = new ArrayList<XlSample>();
  ArrayList<Object[]> events = new ArrayList<Object[]>();    // {Long t, String text}
  ArrayList<Object[]> sys = new ArrayList<Object[]>();       // SYS-DATA log lines (user actions, connect, setup ...): {Long t, String text}
  String[] legend = new String[10];
  long step = 2;
  long lastMod = 0;
}

// ---- minimal .xlsx writer (zip of XML parts, inline strings) ----------------
class XlsxWriter {
  java.util.zip.ZipOutputStream zos;
  Writer w;
  ArrayList<String> sheetNames = new ArrayList<String>();
  int cur = 0;

  XlsxWriter(File f) throws Exception {
    zos = new java.util.zip.ZipOutputStream(new BufferedOutputStream(new FileOutputStream(f)));
    w = new BufferedWriter(new OutputStreamWriter(zos, "UTF-8"), 1 << 16);
  }

  String esc(String s) {
    StringBuilder sb = new StringBuilder();
    for (int i = 0; i < s.length(); i++) {
      char ch = s.charAt(i);
      if (ch == '&') sb.append("&amp;");
      else if (ch == '<') sb.append("&lt;");
      else if (ch == '>') sb.append("&gt;");
      else if (ch == '"') sb.append("&quot;");
      else if (ch >= 32 || ch == '\t' || ch == '\n') sb.append(ch);
    }
    return sb.toString();
  }

  String colName(int c) {
    String s = "";
    c++;
    while (c > 0) {
      int m = (c - 1) % 26;
      s = (char)('A' + m) + s;
      c = (c - 1) / 26;
    }
    return s;
  }

  void part(String name, String xml) throws Exception {
    zos.putNextEntry(new java.util.zip.ZipEntry(name));
    w.write(xml);
    w.flush();
    zos.closeEntry();
  }

  void beginSheet(String name, int nCols) throws Exception {
    double[] wd = new double[Math.max(1, nCols)];
    Arrays.fill(wd, 13);
    wd[0] = 21;
    beginSheet(name, wd);
  }

  void beginSheet(String name, double[] widths) throws Exception {
    sheetNames.add(name);
    cur = sheetNames.size();
    zos.putNextEntry(new java.util.zip.ZipEntry("xl/worksheets/sheet" + cur + ".xml"));
    w.write("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n");
    w.write("<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">");
    w.write("<sheetViews><sheetView workbookViewId=\"0\"><pane xSplit=\"1\" ySplit=\"1\" topLeftCell=\"B2\" activePane=\"bottomRight\" state=\"frozen\"/></sheetView></sheetViews>");
    w.write("<cols>");
    for (int i = 0; i < widths.length; i++) w.write("<col min=\"" + (i + 1) + "\" max=\"" + (i + 1) + "\" width=\"" + widths[i] + "\" customWidth=\"1\"/>");
    w.write("</cols><sheetData>");
  }

  void startRow(int r) throws Exception {
    w.write("<row r=\"" + r + "\">");
    curRow = r;
  }
  void startRowH(int r, int height) throws Exception {
    w.write("<row r=\"" + r + "\" ht=\"" + height + "\" customHeight=\"1\">");
    curRow = r;
  }
  int curRow = 0;

  // style: 0 normal, 1 date-time, 2 bold header
  void cellStr(int c, String s, int style) throws Exception {
    w.write("<c r=\"" + colName(c) + curRow + "\" t=\"inlineStr\"" + (style > 0 ? " s=\"" + style + "\"" : "") + "><is><t xml:space=\"preserve\">" + esc(s) + "</t></is></c>");
  }

  void cellNum(int c, double v, int style) throws Exception {
    w.write("<c r=\"" + colName(c) + curRow + "\"" + (style > 0 ? " s=\"" + style + "\"" : "") + "><v>" + v + "</v></c>");
  }

  // date-time cell from seconds since 1899-12-30 (whole days + fraction, exact integer maths first)
  void cellTime(int c, long t) throws Exception {
    double d = (double) (t / 86400L) + (double) (t % 86400L) / XL_DAY;
    w.write("<c r=\"" + colName(c) + curRow + "\" s=\"1\"><v>" + String.format(java.util.Locale.US, "%.9f", d) + "</v></c>");
  }

  void endRow() throws Exception {
    w.write("</row>");
  }

  void endSheet() throws Exception {
    w.write("</sheetData></worksheet>");
    w.flush();
    zos.closeEntry();
  }

  // after an error: release the file handle (the half-written file is deleted by the caller)
  void abort() {
    try {
      zos.close();
    }
    catch (Exception e) {
    }
  }

  void close() throws Exception {
    int n = sheetNames.size();
    StringBuilder ct = new StringBuilder();
    ct.append("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">");
    ct.append("<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>");
    ct.append("<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>");
    for (int i = 1; i <= n; i++) ct.append("<Override PartName=\"/xl/worksheets/sheet" + i + ".xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>");
    ct.append("<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/></Types>");
    part("[Content_Types].xml", ct.toString());

    part("_rels/.rels", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
      + "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>");

    StringBuilder wb = new StringBuilder();
    wb.append("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets>");
    for (int i = 1; i <= n; i++) wb.append("<sheet name=\"" + esc(sheetNames.get(i - 1)) + "\" sheetId=\"" + i + "\" r:id=\"rId" + i + "\"/>");
    wb.append("</sheets></workbook>");
    part("xl/workbook.xml", wb.toString());

    StringBuilder rl = new StringBuilder();
    rl.append("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">");
    for (int i = 1; i <= n; i++) rl.append("<Relationship Id=\"rId" + i + "\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet" + i + ".xml\"/>");
    rl.append("<Relationship Id=\"rId" + (n + 1) + "\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>");
    part("xl/_rels/workbook.xml.rels", rl.toString());

    part("xl/styles.xml", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">"
      + "<numFmts count=\"1\"><numFmt numFmtId=\"164\" formatCode=\"yyyy\\-mm\\-dd\\ hh:mm:ss\"/></numFmts>"
      + "<fonts count=\"2\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font><font><b/><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts>"
      + "<fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills>"
      + "<borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders>"
      + "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>"
      + "<cellXfs count=\"4\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>"
      + "<xf numFmtId=\"164\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyNumberFormat=\"1\"/>"
      + "<xf numFmtId=\"0\" fontId=\"1\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\"/>"
      + "<xf numFmtId=\"0\" fontId=\"1\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\" applyAlignment=\"1\"><alignment vertical=\"top\" wrapText=\"1\"/></xf></cellXfs>"
      + "<cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>");
    w.flush();
    zos.close();
  }
}

// ---- helpers ------------------------------------------------------------------
java.awt.Component mgrFrameObj() {
  try {
    Object nat = surface.getNative();
    if (nat instanceof processing.awt.PSurfaceAWT.SmoothCanvas) return ((processing.awt.PSurfaceAWT.SmoothCanvas) nat).getFrame();
  }
  catch (Exception e) {
  }
  return null;
}

File mgrExportsDir() {
  File f = new File(sketchPath("exports"));
  if (!f.exists()) f.mkdirs();
  return f;
}

String xlReadText(File f) throws Exception {
  return new String(java.nio.file.Files.readAllBytes(f.toPath()), java.nio.charset.StandardCharsets.UTF_8);
}

String xlTimeText(long t) {
  return XL_TIME.format(XL_EPOCH.plusSeconds(t));
}

String xlSafeSheet(String s, HashSet<String> used) {
  String r = s.replaceAll("[\\[\\]:*?/\\\\]", "_");
  if (r.length() > 31) r = r.substring(0, 31);
  if (r.length() == 0) r = "Sheet";
  String base = r;
  int n = 2;
  while (used.contains(r.toLowerCase())) {
    String suf = "_" + n++;
    r = base.substring(0, min(base.length(), 31 - suf.length())) + suf;
  }
  used.add(r.toLowerCase());
  return r;
}

// last "Device serial number X," found in the SYS logs of a folder (null = not a board folder)
// The result is cached per folder until one of its SYS logs changes (size or time), so the export does not
// re-read every SYS log of every folder each minute.
java.util.concurrent.ConcurrentHashMap<String, String[]> xlSerialCache = new java.util.concurrent.ConcurrentHashMap<String, String[]>();
String xlFolderSerial(File dir) {
  File[] fs = dir.listFiles();
  if (fs == null) return null;
  StringBuilder sig = new StringBuilder();
  for (File f : fs) if (f.isFile() && f.getName().startsWith("SYS-DATA_")) sig.append(f.getName()).append(':').append(f.length()).append(':').append(f.lastModified()).append(';');
  String key = dir.getAbsolutePath();
  String[] hit = xlSerialCache.get(key);
  if (hit != null && hit[0].equals(sig.toString())) return hit[1].length() == 0 ? null : hit[1];
  String ser = xlFolderSerialScan(fs);
  xlSerialCache.put(key, new String[]{ sig.toString(), ser == null ? "" : ser });
  return ser;
}

String xlFolderSerialScan(File[] fs) {
  Arrays.sort(fs, new Comparator<File>() {
    public int compare(File a, File b) {
      return Long.compare(a.lastModified(), b.lastModified());
    }
  }
  );
  java.util.regex.Pattern p = java.util.regex.Pattern.compile("Device serial number ([0-9A-Za-z_\\-]+),");
  String last = null;
  for (File f : fs) {
    if (!f.isFile() || !f.getName().startsWith("SYS-DATA_")) continue;
    try {
      java.util.regex.Matcher m = p.matcher(xlReadText(f));
      while (m.find()) last = m.group(1);
    }
    catch (Exception e) {
    }
  }
  return last;
}

// "yyyy-MM-dd HH:mm:ss | text" lines of a SYS or manager log -> list of {Long t, String text}
void xlParseTextLog(ArrayList<Object[]> out, File f) throws Exception {
  xlParseTextLog(out, f, Long.MIN_VALUE, Long.MAX_VALUE);
}

// same, keeping only the lines whose own time stamp lies in [tLo, tHi) (seconds since XL_EPOCH)
void xlParseTextLog(ArrayList<Object[]> out, File f, long tLo, long tHi) throws Exception {
  java.util.regex.Pattern rowP = java.util.regex.Pattern.compile("^(\\d{4}-\\d\\d-\\d\\d) (\\d\\d:\\d\\d:\\d\\d) \\| (.*)$");
  for (String line : xlReadText(f).split("\\r?\\n")) {
    java.util.regex.Matcher m = rowP.matcher(line);
    if (!m.matches()) continue;
    try {
      long t = java.time.temporal.ChronoUnit.SECONDS.between(XL_EPOCH, java.time.LocalDateTime.of(java.time.LocalDate.parse(m.group(1)), java.time.LocalTime.parse(m.group(2))));
      if (t < tLo || t >= tHi) continue;
      out.add(new Object[]{ Long.valueOf(t), m.group(3).trim() });
    }
    catch (Exception ex) {
    }
  }
}

void xlParseFile(XlBoard b, File f) throws Exception {
  java.util.regex.Pattern rowP = java.util.regex.Pattern.compile("^(\\d{4}-\\d\\d-\\d\\d) (\\d\\d:\\d\\d:\\d\\d) \\| (.*)$");
  for (String line : xlReadText(f).split("\\r?\\n")) {
    java.util.regex.Matcher m = rowP.matcher(line);
    if (!m.matches()) continue;
    long t;
    try {
      t = java.time.temporal.ChronoUnit.SECONDS.between(XL_EPOCH, java.time.LocalDateTime.of(java.time.LocalDate.parse(m.group(1)), java.time.LocalTime.parse(m.group(2))));
    }
    catch (Exception e) {
      continue;
    }
    String body = m.group(3).trim();
    String[] parts = body.split(",", -1);
    if (parts.length == 12 && parts[10].startsWith("0x")) {
      XlSample s = new XlSample();
      s.t = t;
      for (int i = 0; i < 10; i++) {
        if (parts[i].equals("OVRLD")) {
          s.ovr[i] = true;
          s.v[i] = Double.NaN;
        } else {
          try {
            s.v[i] = Double.parseDouble(parts[i]);
          }
          catch (Exception e) {
            s.v[i] = Double.NaN;
          }
        }
      }
      s.adc10 = parts[10];
      s.adc11 = parts[11];
      b.samples.add(s);
    } else {
      b.events.add(new Object[]{ Long.valueOf(t), body });
    }
  }
}

// ---- "Activity" sheet: one row per user action / event ------------------------------------------------------
// The raw logs hold several lines for one click (menu line + result message + one SYS line per board ...).
// They are combined here: a menu click with its result, one board's lines within 2 s, identical lines of several boards
// within 5 s ("All boards"), windows opened / closed in one go.
String xlJoinParts(ArrayList<String> parts) {
  ArrayList<String> opened = new ArrayList<String>(), closed = new ArrayList<String>(), rest = new ArrayList<String>();
  java.util.regex.Pattern po = java.util.regex.Pattern.compile("^Window #(\\d+) opened(?: for (.*))?$");
  java.util.regex.Pattern pc = java.util.regex.Pattern.compile("^Window #(\\d+) closed \\((.*)\\)$");
  for (String p : parts) {
    java.util.regex.Matcher mo = po.matcher(p), mc = pc.matcher(p);
    if (mo.matches()) opened.add("#" + mo.group(1) + (mo.group(2) != null ? " " + mo.group(2) : ""));
    else if (mc.matches()) closed.add(mc.group(2));
    else if (p.length() > 0) rest.add(p);
  }
  StringBuilder sb = new StringBuilder();
  for (String p : rest) sb.append(sb.length() > 0 ? "; " : "").append(p);
  if (opened.size() > 0) sb.append(sb.length() > 0 ? "; " : "").append("windows opened: ").append(String.join(", ", opened));
  if (closed.size() > 0) sb.append(sb.length() > 0 ? "; " : "").append("windows closed: ").append(String.join(", ", closed));
  return sb.toString();
}

String xlNoPrefix(String s) {
  if (s.startsWith("Message: ")) s = s.substring(9);
  if (s.startsWith("OK: ")) s = s.substring(4);
  return s;
}

// manager log lines {Long t, String text} -> one entry per action
ArrayList<Object[]> xlMergeManager(ArrayList<Object[]> ml) {
  ArrayList<Object[]> out = new ArrayList<Object[]>();
  int i = 0;
  while (i < ml.size()) {
    long t0 = ((Long) ml.get(i)[0]).longValue();
    String tx = (String) ml.get(i)[1];
    ArrayList<String> parts = new ArrayList<String>();
    int j = i + 1;
    if (tx.startsWith("Menu: ")) {                                  // a click and its results
      while (j < ml.size()) {
        long tj = ((Long) ml.get(j)[0]).longValue();
        String xj = (String) ml.get(j)[1];
        boolean take = (xj.startsWith("Message: ") && tj - t0 <= 60)
          || ((xj.startsWith("Combined plot ") || xj.startsWith("Window #") || xj.startsWith("Manager exit")) && tj - t0 <= 10);
        if (!take) break;
        parts.add(xlNoPrefix(xj));
        j++;
      }
      String res = xlJoinParts(parts);
      out.add(new Object[]{ Long.valueOf(t0), tx.substring(6) + (res.length() > 0 ? "  ->  " + res : "") });
    } else {                                                        // start-up, exit, plot clicks ... within 3 s
      parts.add(xlNoPrefix(tx));
      boolean plotClick = tx.startsWith("Plot");
      while (!plotClick && j < ml.size()) {
        long tj = ((Long) ml.get(j)[0]).longValue();
        String xj = (String) ml.get(j)[1];
        if (tj - t0 > 3 || xj.startsWith("Menu: ") || xj.startsWith("Plot")) break;
        parts.add(xlNoPrefix(xj));
        j++;
      }
      out.add(new Object[]{ Long.valueOf(t0), xlJoinParts(parts) });
    }
    i = j;
  }
  return out;
}

ArrayList<Object[]> xlBuildActivity(ArrayList<XlBoard> use, java.time.LocalDate from, java.time.LocalDate to) {
  ArrayList<Object[]> boardRows = new ArrayList<Object[]>();     // {t, label, text}
  for (XlBoard b : use) {
    int i = 0;
    while (i < b.sys.size()) {                                    // this board's lines within 2 s = one event
      long t0 = ((Long) b.sys.get(i)[0]).longValue();
      ArrayList<String> parts = new ArrayList<String>();
      int j = i;
      while (j < b.sys.size() && ((Long) b.sys.get(j)[0]).longValue() - t0 <= 2) {
        parts.add((String) b.sys.get(j)[1]);
        j++;
      }
      boolean nick = false;
      for (String p : parts) if (p.startsWith("Nickname set")) nick = true;
      ArrayList<String> keep = new ArrayList<String>();
      for (String p : parts) {
        if (nick && (p.startsWith("Log folder changed") || p.startsWith("Continued from folder") || p.startsWith("Device serial number"))) continue;
        keep.add(p);
      }
      boardRows.add(new Object[]{ Long.valueOf(t0), b.label, xlJoinParts(keep) });
      i = j;
    }
  }
  Collections.sort(boardRows, new Comparator<Object[]>() {
    public int compare(Object[] a, Object[] c) {
      return Long.compare((Long) a[0], (Long) c[0]);
    }
  }
  );
  // identical text of several boards within 5 s = one row
  ArrayList<Object[]> merged = new ArrayList<Object[]>();         // {t, TreeSet labels, text}
  for (Object[] r : boardRows) {
    Object[] hit = null;
    for (int k = merged.size() - 1; k >= 0 && k >= merged.size() - 12; k--) {
      Object[] m = merged.get(k);
      if (((String) m[2]).equals((String) r[2]) && Math.abs(((Long) m[0]).longValue() - ((Long) r[0]).longValue()) <= 5) {
        hit = m;
        break;
      }
    }
    if (hit == null) {
      TreeSet<String> ls = new TreeSet<String>();
      ls.add((String) r[1]);
      merged.add(new Object[]{ r[0], ls, r[2] });
    } else {
      ((TreeSet<String>) hit[1]).add((String) r[1]);
    }
  }
  ArrayList<Object[]> act = new ArrayList<Object[]>();
  for (Object[] m : merged) {
    TreeSet<String> ls = (TreeSet<String>) m[1];
    String src = (use.size() > 1 && ls.size() == use.size()) ? "All boards" : String.join(", ", ls);
    act.add(new Object[]{ m[0], src, m[2] });
  }
  // the manager window
  try {
    File[] top = new File(sketchPath("logs")).listFiles();
    java.util.regex.Pattern mp = java.util.regex.Pattern.compile("^MANAGER_(\\d\\d)-(\\d\\d)-(\\d{4})\\.log$");
    ArrayList<Object[]> ml = new ArrayList<Object[]>();
    if (top != null) {
      Arrays.sort(top);
      for (File f : top) {
        java.util.regex.Matcher mm = mp.matcher(f.getName());
        if (!f.isFile() || !mm.matches()) continue;
        java.time.LocalDate day = java.time.LocalDate.of(Integer.parseInt(mm.group(3)), Integer.parseInt(mm.group(2)), Integer.parseInt(mm.group(1)));
        if (day.isBefore(from) || day.isAfter(to)) continue;
        xlParseTextLog(ml, f);
      }
    }
    for (Object[] s : xlMergeManager(ml)) act.add(new Object[]{ s[0], "Manager", s[1] });
  }
  catch (Exception ex) {
    println("Activity: " + ex.getMessage());
  }
  Collections.sort(act, new Comparator<Object[]>() {
    public int compare(Object[] a, Object[] c) {
      return Long.compare((Long) a[0], (Long) c[0]);
    }
  }
  );
  return act;
}

// ---- the export itself (runs in a background thread) ---------------------------
// Writes to "<name>.tmp" first and renames it over the target when complete, so a crash, power loss or error
// never leaves a truncated .xlsx that looks up to date.
volatile XlsxWriter xlOpenWriter = null;
String xlExport(java.time.LocalDate from, java.time.LocalDate to, File out) throws Exception {
  File tmp = new File(out.getParentFile(), out.getName() + ".tmp");
  try {
    String res = xlExportTo(from, to, tmp, out.getName());
    xlOpenWriter = null;
    java.nio.file.Files.move(tmp.toPath(), out.toPath(), java.nio.file.StandardCopyOption.REPLACE_EXISTING);
    return res;
  }
  catch (Exception e) {
    XlsxWriter ow = xlOpenWriter;
    xlOpenWriter = null;
    if (ow != null) ow.abort();
    tmp.delete();
    throw e;
  }
}

String xlExportTo(java.time.LocalDate from, java.time.LocalDate to, File out, String shownName) throws Exception {
  File root = new File(sketchPath("logs"));
  File[] dirs = root.listFiles();
  if (dirs == null) throw new Exception("There is no logs folder yet");
  Arrays.sort(dirs);

  // 1) find the boards: every log folder belongs to a board (serial number found in its SYS log)
  HashMap<String, XlBoard> bySerial = new HashMap<String, XlBoard>();
  ArrayList<XlBoard> boards = new ArrayList<XlBoard>();
  for (File d : dirs) {
    if (!d.isDirectory()) continue;
    String ser = xlFolderSerial(d);
    if (ser == null) continue;
    XlBoard b = bySerial.get(ser);
    if (b == null) {
      b = new XlBoard();
      b.serial = ser;
      bySerial.put(ser, b);
      boards.add(b);
    }
    b.dirs.add(d);
    long lm = 0;
    File[] fs = d.listFiles();
    if (fs != null) for (File f : fs) lm = Math.max(lm, f.lastModified());
    if (lm >= b.lastMod) {                       // the newest folder gives the board its name
      b.lastMod = lm;
      b.label = d.getName();
      b.labelDir = d;
    }
  }

  // 2) read the log files of the selected days
  final long sysLo = java.time.temporal.ChronoUnit.SECONDS.between(XL_EPOCH, from.atStartOfDay());
  final long sysHi = java.time.temporal.ChronoUnit.SECONDS.between(XL_EPOCH, to.plusDays(1).atStartOfDay());
  java.util.regex.Pattern fileP = java.util.regex.Pattern.compile("^(.+)_(\\d\\d)-(\\d\\d)-(\\d{4})\\.log$");
  for (XlBoard b : boards) {
    for (File d : b.dirs) {
      File[] fs = d.listFiles();
      if (fs == null) continue;
      for (File f : fs) {
        java.util.regex.Matcher m = fileP.matcher(f.getName());
        if (!f.isFile() || !m.matches()) continue;
        boolean isSys = m.group(1).equals("SYS-DATA");
        java.time.LocalDate day;
        try {
          day = java.time.LocalDate.of(Integer.parseInt(m.group(4)), Integer.parseInt(m.group(3)), Integer.parseInt(m.group(2)));
        }
        catch (Exception e) {
          continue;
        }
        if (isSys) {
          // SYS logs rotate per MONTH but are named after the day they were opened: read every SYS file that
          // could overlap the range and keep only the lines whose own time stamp is inside it
          if (day.isAfter(to) || day.isBefore(from.minusDays(32))) continue;
          xlParseTextLog(b.sys, f, sysLo, sysHi);
        } else {
          if (day.isBefore(from) || day.isAfter(to)) continue;
          xlParseFile(b, f);
        }
      }
    }
    Collections.sort(b.samples, new Comparator<XlSample>() {
      public int compare(XlSample a, XlSample c) {
        return Long.compare(a.t, c.t);
      }
    }
    );
    Collections.sort(b.sys, new Comparator<Object[]>() {
      public int compare(Object[] a, Object[] c) {
        return Long.compare((Long) a[0], (Long) c[0]);
      }
    }
    );
    Collections.sort(b.events, new Comparator<Object[]>() {
      public int compare(Object[] a, Object[] c) {
        return Long.compare((Long) a[0], (Long) c[0]);
      }
    }
    );
  }
  ArrayList<XlBoard> use = new ArrayList<XlBoard>();
  for (XlBoard b : boards) if (b.samples.size() > 0) use.add(b);
  if (use.size() == 0) throw new Exception("No log data found for the selected days");

  // 3) names, legend names, sampling step of every board
  HashSet<String> labels = new HashSet<String>();
  for (XlBoard b : use) {
    String nick = (b.labelDir != null && !b.labelDir.getName().equals(b.serial)) ? b.labelDir.getName() : "";
    b.nick = nick;
    b.label = nick.length() > 0 ? nick + " (" + b.serial + ")" : b.serial;       // always the full board name (serial number) + nickname if there is one
    for (int i = 0; i < 10; i++) b.legend[i] = "A" + i;
    try {
      File lf = new File(b.labelDir, LEGEND_FILE);
      if (lf.exists()) {
        String[] ls = xlReadText(lf).split("\\r?\\n");
        for (int i = 0; i < 10 && i < ls.length; i++) if (ls[i].trim().length() > 0 && !ls[i].trim().equals("Edit me")) b.legend[i] = ls[i].trim();
      }
    }
    catch (Exception e) {
    }
    ArrayList<Long> diffs = new ArrayList<Long>();
    for (int i = 1; i < b.samples.size(); i++) {
      long dlt = b.samples.get(i).t - b.samples.get(i - 1).t;
      if (dlt >= 1 && dlt <= 3600) diffs.add(Long.valueOf(dlt));
    }
    if (diffs.size() > 0) {
      Collections.sort(diffs);
      b.step = diffs.get(diffs.size() / 2).longValue();
    }
  }
  long stepAll = Long.MAX_VALUE, tmin = Long.MAX_VALUE, tmax = Long.MIN_VALUE;
  for (XlBoard b : use) {
    stepAll = Math.min(stepAll, b.step);
    tmin = Math.min(tmin, b.samples.get(0).t);
    tmax = Math.max(tmax, b.samples.get(b.samples.size() - 1).t);
  }
  if (stepAll < 1) stepAll = 1;
  long nRows = 0;
  boolean cut = false;

  // 4) write the workbook
  XlsxWriter xw = new XlsxWriter(out);
  xlOpenWriter = xw;
  HashSet<String> sheetUsed = new HashSet<String>();
  int nb = use.size();

  // --- sheet "All boards": one row per time step, 10 columns per board ---
  double[] allW = new double[1 + 10 * nb];
  Arrays.fill(allW, 19);
  allW[0] = 21;
  xw.beginSheet(xlSafeSheet("All boards", sheetUsed), allW);
  xw.startRowH(1, 80);                                                   // header: nickname, full serial number, channel name (wrapped)
  xw.cellStr(0, "Time", 3);
  int col = 1;
  for (XlBoard b : use) for (int ch = 0; ch < 10; ch++) xw.cellStr(col++, (b.nick.length() > 0 ? b.nick + "\n" : "") + b.serial + "\n" + b.legend[ch], 3);
  xw.endRow();
  int[] idx = new int[nb];
  long T = tmin;
  int rowNo = 2;
  long rowsWritten = 0;
  while (T <= tmax && rowNo <= 1048575) {
    boolean[] ok = new boolean[nb];
    boolean anyOk = false;
    for (int k = 0; k < nb; k++) {
      XlBoard b = use.get(k);
      ArrayList<XlSample> ss = b.samples;
      while (idx[k] + 1 < ss.size() && ss.get(idx[k] + 1).t <= T) idx[k]++;
      XlSample sm = ss.get(idx[k]);
      ok[k] = (sm.t <= T) && (T - sm.t <= 3 * b.step + 1);      // value of the latest sample, not older than 3 intervals
      if (ok[k]) anyOk = true;
    }
    xw.startRow(rowNo);
    xw.cellTime(0, T);
    if (!anyOk) {                                          // nobody has data: one note row, then jump to the next sample
      long nextT = Long.MAX_VALUE;
      for (int k = 0; k < nb; k++) {
        ArrayList<XlSample> ss = use.get(k).samples;
        if (idx[k] + 1 < ss.size()) nextT = Math.min(nextT, ss.get(idx[k] + 1).t);
      }
      xw.cellStr(1, nextT == Long.MAX_VALUE ? "(no data)" : "(no data until " + xlTimeText(nextT) + ")", 0);
      xw.endRow();
      rowNo++;
      rowsWritten++;
      if (nextT == Long.MAX_VALUE) break;
      long jump = (nextT - T + stepAll - 1) / stepAll;     // first grid time at or after the next sample
      T += Math.max(1L, jump) * stepAll;
      continue;
    }
    col = 1;
    for (int k = 0; k < nb; k++) {
      XlSample sm = use.get(k).samples.get(idx[k]);
      for (int ch = 0; ch < 10; ch++) {
        if (ok[k]) {
          if (sm.ovr[ch]) xw.cellStr(col, "OVRLD", 0);
          else if (!Double.isNaN(sm.v[ch])) xw.cellNum(col, sm.v[ch], 0);
        }
        col++;
      }
    }
    xw.endRow();
    rowNo++;
    rowsWritten++;
    T += stepAll;
  }
  nRows = rowsWritten;
  xw.endSheet();

  // --- sheet "Events": start, stop, disconnect ... of every board (runs of "Not Connected"/"No Data" are merged) ---
  ArrayList<Object[]> ev = new ArrayList<Object[]>();
  for (XlBoard b : use) {
    int i = 0;
    while (i < b.events.size()) {
      Object[] e = b.events.get(i);
      String tx = (String) e[1];
      if (tx.equals("Not Connected") || tx.equals("No Data")) {
        int j = i;
        while (j + 1 < b.events.size() && ((String) b.events.get(j + 1)[1]).equals(tx)) j++;
        String txt = tx;
        if (j > i) txt = tx + " (" + (j - i + 1) + " samples, until " + xlTimeText((Long) b.events.get(j)[0]) + ")";
        ev.add(new Object[]{ e[0], b.label, txt });
        i = j + 1;
      } else {
        ev.add(new Object[]{ e[0], b.label, tx });
        i++;
      }
    }
  }
  Collections.sort(ev, new Comparator<Object[]>() {
    public int compare(Object[] a, Object[] c) {
      return Long.compare((Long) a[0], (Long) c[0]);
    }
  }
  );
  xw.beginSheet(xlSafeSheet("Events", sheetUsed), new double[]{ 21, 50, 90 });
  xw.startRow(1);
  xw.cellStr(0, "Time", 2);
  xw.cellStr(1, "Board", 2);
  xw.cellStr(2, "Event", 2);
  xw.endRow();
  for (int i = 0; i < ev.size() && i < 1048574; i++) {
    xw.startRow(i + 2);
    xw.cellTime(0, ((Long) ev.get(i)[0]).longValue());
    xw.cellStr(1, (String) ev.get(i)[1], 0);
    xw.cellStr(2, (String) ev.get(i)[2], 0);
    xw.endRow();
  }
  xw.endSheet();

  // --- sheet "Activity": what the user did (manager menu / plot actions) and what every board window logged (SYS-DATA) ---
  ArrayList<Object[]> act = xlBuildActivity(use, from, to);
  xw.beginSheet(xlSafeSheet("Activity", sheetUsed), new double[]{ 21, 50, 110 });
  xw.startRow(1);
  xw.cellStr(0, "Time", 2);
  xw.cellStr(1, "Source", 2);
  xw.cellStr(2, "Action", 2);
  xw.endRow();
  for (int i = 0; i < act.size() && i < 1048574; i++) {
    xw.startRow(i + 2);
    xw.cellTime(0, ((Long) act.get(i)[0]).longValue());
    xw.cellStr(1, (String) act.get(i)[1], 0);
    xw.cellStr(2, (String) act.get(i)[2], 0);
    xw.endRow();
  }
  xw.endSheet();

  // --- sheet "Summary": min / max / average per board and channel ---
  xw.beginSheet(xlSafeSheet("Summary", sheetUsed), new double[]{ 50, 16, 10, 12, 12, 12, 13, 21, 21 });
  String[] hd = { "Board", "Channel", "Samples", "Min", "Max", "Average", "OVRLD count", "First sample", "Last sample" };
  xw.startRow(1);
  for (int i = 0; i < hd.length; i++) xw.cellStr(i, hd[i], 2);
  xw.endRow();
  int sr = 2;
  for (XlBoard b : use) {
    for (int ch = 0; ch < 10; ch++) {
      int cnt = 0, ov = 0;
      double mn = Double.MAX_VALUE, mx = -Double.MAX_VALUE, sum = 0;
      for (XlSample s : b.samples) {
        if (s.ovr[ch]) {
          ov++;
        } else if (!Double.isNaN(s.v[ch])) {
          cnt++;
          sum += s.v[ch];
          mn = Math.min(mn, s.v[ch]);
          mx = Math.max(mx, s.v[ch]);
        }
      }
      xw.startRow(sr++);
      xw.cellStr(0, b.label, 0);
      xw.cellStr(1, b.legend[ch], 0);
      xw.cellNum(2, cnt, 0);
      if (cnt > 0) {
        xw.cellNum(3, mn, 0);
        xw.cellNum(4, mx, 0);
        xw.cellNum(5, sum / cnt, 0);
      }
      xw.cellNum(6, ov, 0);
      xw.cellTime(7, b.samples.get(0).t);
      xw.cellTime(8, b.samples.get(b.samples.size() - 1).t);
      xw.endRow();
    }
  }
  xw.endSheet();

  xw.close();
  return "OK: Excel file written: " + shownName + " (" + nb + " board(s), " + nRows + " rows" + (rowNo > 1048575 ? ", cut at the Excel row limit" : "") + ")";
}

// ---- dialogs (run on the AWT thread) ----------------------------------------------
// One Excel file per day (exports/ADC_yyyy-MM-dd.xlsx). Finished days that are already exported are skipped.
void xlStartDaily() {
  managerMessage("OK: writing Excel files ... please wait");
  new Thread(new Runnable() {
    public void run() {
      try {
        String res = xlExportDaily(false);
        mgrAct(res);
        managerMessage(res);
      }
      catch (Exception ex) {
        managerMessage("Excel export failed: " + ex.getMessage());
        println("Excel export failed: " + ex);
      }
    }
  }
  ).start();
}

// auto = true: periodic export of today's file only (a locked file is skipped quietly, no extra files)
String xlExportDaily(boolean auto) throws Exception {
  File[] dirs = new File(sketchPath("logs")).listFiles();
  if (dirs == null) throw new Exception("There is no logs folder yet");
  java.util.regex.Pattern fileP = java.util.regex.Pattern.compile("^(.+)_(\\d\\d)-(\\d\\d)-(\\d{4})\\.log$");
  TreeMap<java.time.LocalDate, Long> days = new TreeMap<java.time.LocalDate, Long>();
  for (File d : dirs) {
    File[] fs = d.isDirectory() ? d.listFiles() : null;
    if (fs == null) continue;
    for (File f : fs) {
      java.util.regex.Matcher m = fileP.matcher(f.getName());
      if (!f.isFile() || !m.matches() || m.group(1).equals("SYS-DATA")) continue;
      try {
        java.time.LocalDate day = java.time.LocalDate.of(Integer.parseInt(m.group(4)), Integer.parseInt(m.group(3)), Integer.parseInt(m.group(2)));
        Long old = days.get(day);
        days.put(day, Long.valueOf(Math.max(old == null ? 0L : old.longValue(), f.lastModified())));
      }
      catch (Exception ex) {
      }
    }
  }
  if (days.size() == 0) throw new Exception("No log files found");
  int written = 0, skipped = 0, noData = 0, errors = 0;
  String lastErr = "", altName = "";
  java.time.LocalDate today = java.time.LocalDate.now();
  for (java.time.LocalDate day : days.keySet()) {
    // auto: today's file, and yesterday's once more (the last minute before midnight is not in it yet);
    // the "up to date" test below skips it as soon as the file is newer than the day's newest log
    if (auto && !day.equals(today) && !day.equals(today.minusDays(1))) continue;
    String base = "ADC_" + day.format(java.time.format.DateTimeFormatter.ofPattern("yyyy-MM-dd"));
    File out = new File(mgrExportsDir(), base + ".xlsx");
    if (!day.equals(today) && out.exists() && out.lastModified() >= days.get(day).longValue()) {
      skipped++;
      continue;
    }
    try {
      xlExport(day, day, out);
      written++;
    }
    catch (Exception ex) {
      String msg = String.valueOf(ex.getMessage());
      if (msg.startsWith("No log data")) {
        noData++;
      } else if (ex instanceof java.io.FileNotFoundException || ex instanceof java.nio.file.FileSystemException || msg.toLowerCase().contains("being used") || msg.toLowerCase().contains("denied")) {
        if (auto) {
          lastErr = out.getName() + " is open in another program";
          errors++;
        } else {
          File alt = new File(mgrExportsDir(), base + "_" + new SimpleDateFormat("HHmmss").format(new Date()) + ".xlsx");
          try {
            xlExport(day, day, alt);
            written++;
            altName = alt.getName();
            lastErr = out.getName() + " is open in Excel - saved as " + alt.getName();
          }
          catch (Exception ex2) {
            errors++;
            lastErr = "cannot write " + out.getName() + ": " + ex2.getMessage();
          }
        }
      } else {
        errors++;
        lastErr = day + ": " + msg;
      }
      println("Excel " + day + ": " + msg);
    }
  }
  String r = "Excel (exports folder): " + written + " file(s) written, " + skipped + " up to date";
  if (noData > 0) r += ", " + noData + " day(s) without data";
  if (lastErr.length() > 0) r += ". " + lastErr;
  boolean good = errors == 0 && altName.length() == 0;
  return (good ? "OK: " : "") + r;
}

// periodic export of today's file (does not touch the manager message unless something is wrong)
volatile boolean xlBusy = false;
void xlAutoExport() {
  if (xlBusy) return;
  xlBusy = true;
  new Thread(new Runnable() {
    public void run() {
      try {
        String res = xlExportDaily(true);
        if (!res.startsWith("OK:")) managerMessage(res);
      }
      catch (Throwable ex) {
        println("Auto export: " + ex);
      }
      finally {
        xlBusy = false;
      }
    }
  }
  ).start();
}

void mgrOpenLogs() {
  try {
    File f = new File(sketchPath("logs"));
    if (!f.exists()) f.mkdirs();
    java.awt.Desktop.getDesktop().open(f);
  }
  catch (Exception e) {
    managerMessage("Cannot open the logs folder: " + e.getMessage());
  }
}

void mgrIntervalDialog() {
  java.awt.EventQueue.invokeLater(new Runnable() {
    public void run() {
      Object sel = javax.swing.JOptionPane.showInputDialog(mgrFrameObj(), "Time interval (seconds) for ALL windows:", "Apply interval to all",
        javax.swing.JOptionPane.PLAIN_MESSAGE, null, intervalLabels, "2");
      if (sel == null) return;
      for (ChildInfo ci : mgrChildren()) ci.send("INTERVAL|" + sel);
      managerMessage("OK: interval " + sel + " s sent to all windows");
    }
  }
  );
}

void mgrFactoryDialog() {
  java.awt.EventQueue.invokeLater(new Runnable() {
    public void run() {
      int r = javax.swing.JOptionPane.showOptionDialog(mgrFrameObj(),
        "Send FACTORY DEFAULT to ALL boards?\nThis resets all setup and calibration factors in every connected board.",
        "Factory default - all windows", javax.swing.JOptionPane.DEFAULT_OPTION, javax.swing.JOptionPane.WARNING_MESSAGE,
        null, new String[]{ "Cancel", "Factory Default" }, "Cancel");
      if (r != 1) return;
      for (ChildInfo ci : mgrChildren()) ci.send("FACTORY");
      managerMessage("Factory default sent to all windows");
    }
  }
  );
}

String mgrJoinNames(ArrayList<File> fs) {
  StringBuilder sb = new StringBuilder();
  for (int i = 0; i < fs.size() && i < 8; i++) sb.append(i > 0 ? ", " : "").append(fs.get(i).getName());
  if (fs.size() > 8) sb.append(", ...");
  return sb.toString();
}

void mgrPurgeDialog() {
  java.awt.EventQueue.invokeLater(new Runnable() {
    public void run() {
      try {
        java.awt.Component parent = mgrFrameObj();
        String s = javax.swing.JOptionPane.showInputDialog(parent, "Delete log files older than how many days?", "90");
        if (s == null) return;
        int days = Integer.parseInt(s.trim());
        if (days < 1) return;
        long cutoff = System.currentTimeMillis() - days * 86400000L;
        ArrayList<File> old = new ArrayList<File>();            // old *.log files (board folders and the manager logs)
        ArrayList<File> deadDirs = new ArrayList<File>();       // folders that keep no log file afterwards (old nickname folders ...)
        ArrayList<File> oldX = new ArrayList<File>();           // old Excel files in the exports folder
        long bytes = 0;
        File root = new File(sketchPath("logs"));
        File[] dirs = root.listFiles();
        if (dirs != null) {
          for (File d : dirs) {
            if (d.isFile()) {                                   // logs/MANAGER_DD-MM-YYYY.log
              if (d.getName().toLowerCase().endsWith(".log") && d.lastModified() < cutoff) {
                old.add(d);
                bytes += d.length();
              }
              continue;
            }
            File[] fs = d.listFiles();
            if (fs == null) continue;
            int keepLogs = 0;
            for (File f : fs) {
              if (!f.isFile() || !f.getName().toLowerCase().endsWith(".log")) continue;
              if (f.lastModified() < cutoff) {
                old.add(f);
                bytes += f.length();
              } else {
                keepLogs++;
              }
            }
            // A folder is removed only when it holds nothing but .log files (no legend names, no setups), no window
            // uses it now, and no recent log is left. Anything else the user may have saved there is never deleted.
            boolean onlyLogs = true;
            for (File f : fs) if (!f.isFile() || !f.getName().toLowerCase().endsWith(".log")) onlyLogs = false;
            if (keepLogs == 0 && onlyLogs && !mgrNickInUse(d.getName())) deadDirs.add(d);
          }
        }
        File[] xs = mgrExportsDir().listFiles();                // exports/ADC_*.xlsx older than the limit
        if (xs != null) {
          for (File f : xs) {
            String fn = f.getName().toLowerCase();
            if (f.isFile() && (fn.endsWith(".xlsx") || fn.endsWith(".zip")) && f.lastModified() < cutoff) {
              oldX.add(f);
              bytes += f.length();
            }
          }
        }
        if (old.size() == 0 && deadDirs.size() == 0 && oldX.size() == 0) {
          managerMessage("OK: nothing older than " + days + " days to delete");
          return;
        }
        int r = javax.swing.JOptionPane.showConfirmDialog(parent, "Delete " + old.size() + " log file(s) and " + oldX.size() + " Excel export file(s), " + (bytes / 1024) + " KB, older than " + days + " days,\n"
          + "and " + deadDirs.size() + " empty old folder(s)" + (deadDirs.size() > 0 ? " (" + mgrJoinNames(deadDirs) + ")" : "") + "?",
          "Delete old logs", javax.swing.JOptionPane.YES_NO_OPTION, javax.swing.JOptionPane.WARNING_MESSAGE);
        if (r != javax.swing.JOptionPane.YES_OPTION) return;
        int n = 0, nd = 0, nx = 0;
        for (File f : old) if (f.delete()) n++;
        for (File f : oldX) if (f.delete()) nx++;
        for (File d : deadDirs) {
          File[] rest = d.listFiles();                                                   // only old .log files are left here: they were deleted above
          if (rest != null && rest.length == 0 && d.delete()) nd++;
        }
        managerMessage("OK: " + n + " old log file(s), " + nx + " Excel file(s) and " + nd + " folder(s) deleted");
      }
      catch (Exception e) {
        managerMessage("Delete old logs: " + e.getMessage());
      }
    }
  }
  );
}
