// =============================================================================
// Status.pde - MANAGER: board status list, alarm overview (display only), named setups
//   * One row per board: name, COM port, state, interval, logging, window open/closed, alarm.
//     A click on a row brings that board's window to the front.
//   * Alarms: the manager reads the ALARM(1)/(2) set-up of every board (channel, above/below, threshold,
//     hysteresis) and compares it with the newest readings. Active alarms show as red text in the board's row and as a
//     red "!" in the plot panel. Visual only (no sound). It is a calculation from the readings, not the board's own output pin.
//   * Named setups: File -> "Save setup as name..." and File -> "Recall named setup" (list of the setups folder).
// =============================================================================

// ---- scaling: when the manager window is bigger than its normal size (maximized) everything is drawn larger ----
float mgrS = 1;                                         // set every frame in mgrDraw
float vw() {
  return width / mgrS;
}
float vh() {
  return height / mgrS - MENU_H;                          // height of the area below the menu strip
}
float mx() {
  return mouseX / mgrS;
}
float my() {
  return mouseY / mgrS - MENU_H;                          // 0 = top of the area below the menu strip (negative = on the strip)
}
// ---- menu strip: File / View / Tools drawn at the top of the canvas; a click opens a Swing pop-up menu ----
static final int MENU_H = 26;                              // height of the strip (before scaling)
final String[] MENU_T = { "File", "View", "Tools" };
final float[]  MENU_X = { 6, 62, 118 };
final float    MENU_W = 54;
javax.swing.JPopupMenu[] mgrPopups = null;
java.awt.Font mgrMenuFont = null;
float lastMenuS = 1;

void mgrDrawMenuStrip() {
  noStroke();
  fill(222);
  rect(0, 0, vw(), MENU_H);
  stroke(180);
  line(0, MENU_H - 1, vw(), MENU_H - 1);
  noStroke();
  float rx = mouseX / mgrS, ry = mouseY / mgrS;
  textSize(14);
  for (int i = 0; i < MENU_T.length; i++) {
    boolean over = rx >= MENU_X[i] && rx < MENU_X[i] + MENU_W && ry >= 0 && ry < MENU_H - 1;
    if (over) {
      fill(200, 214, 240);
      rect(MENU_X[i], 2, MENU_W, MENU_H - 5, 3);
    }
    fill(20);
    textAlign(CENTER, CENTER);
    text(MENU_T[i], MENU_X[i] + MENU_W / 2, MENU_H / 2 - 1);
  }
  textAlign(LEFT, BASELINE);
}

// click on the strip: open that menu under its title (returns true when the click was on the strip)
boolean mgrMenuStripClick() {
  float rx = mouseX / mgrS, ry = mouseY / mgrS;
  if (ry >= MENU_H) return false;
  for (int i = 0; i < MENU_T.length; i++) {
    if (rx >= MENU_X[i] && rx < MENU_X[i] + MENU_W && mgrPopups != null) {
      final javax.swing.JPopupMenu pm = mgrPopups[i];
      final int px = round(MENU_X[i] * mgrS), py = round((MENU_H - 1) * mgrS);
      final Object nat = surface.getNative();
      java.awt.EventQueue.invokeLater(new Runnable() {
        public void run() {
          try {
            if (nat instanceof java.awt.Component) pm.show((java.awt.Component) nat, px, py);
          }
          catch (Exception e) {
          }
        }
      }
      );
      break;
    }
  }
  return true;
}

// the menu font gets larger when the window is maximized (applies to the items, also those added later)
void setMenuFontRec(java.awt.Component c, java.awt.Font f) {
  c.setFont(f);
  if (c instanceof javax.swing.JMenu) {
    javax.swing.JMenu mn = (javax.swing.JMenu) c;
    mn.getPopupMenu().setFont(f);
    for (java.awt.Component x : mn.getMenuComponents()) setMenuFontRec(x, f);
  } else if (c instanceof javax.swing.JPopupMenu) {
    for (java.awt.Component x : ((javax.swing.JPopupMenu) c).getComponents()) setMenuFontRec(x, f);
  }
}

void mgrMenuFontUpdate() {
  if (mgrPopups == null || abs(mgrS - lastMenuS) < 0.1f) return;
  lastMenuS = mgrS;
  final java.awt.Font f = new java.awt.Font("Dialog", java.awt.Font.PLAIN, round(constrain(13 * mgrS, 13, 26)));
  mgrMenuFont = f;
  java.awt.EventQueue.invokeLater(new Runnable() {
    public void run() {
      try {
        for (javax.swing.JPopupMenu pm : mgrPopups) setMenuFontRec(pm, f);
      }
      catch (Exception e) {
      }
    }
  }
  );
}

void mgrUpdateScale() {
  float bw = plotOn ? PLOT_W : MGR_W, bh = (plotOn ? PLOT_H : MGR_H) + MENU_H;
  mgrS = constrain(min(width / bw, height / bh), 1f, 2.2f);
}

static final float[] ALM_HYST = { 3.0f, 0.8f, 0.2f, 0.05f, 0.01f };      // same list as the hysteresis drop-down of a board window
static final int ROW_Y0 = 88;
static final int ROW_H  = 38;

// a = snapshot of ci.alm taken by the caller (the reader thread may set ci.alm to null at any time)
String mgrAlarmText(int[] a, int i) {
  return "ALARM(" + (i + 1) + ") A[" + a[i * 4] + "] " + (a[i * 4 + 1] == 0 ? "above " : "below ") + nf(a[i * 4 + 2] / 1000f, 0, 3) + " V";
}

void mgrAlarmUpdate(ChildInfo ci) {
  int[] a = ci.alm;
  if (a == null || !ci.connected) {                    // set-up unknown or board lost: no alarm shown
    ci.almOn[0] = false;
    ci.almOn[1] = false;
    return;
  }
  long nt = ci.newestTime();
  if (nt == 0 || System.currentTimeMillis() - nt > 10000 + 3 * ci.lastIntervalMs()) return;     // no fresh reading: keep the last state
  for (int i = 0; i < 2; i++) {
    int ch = constrain(a[i * 4], 0, 9);
    float thr = a[i * 4 + 2] / 1000f;
    float hy = ALM_HYST[constrain(a[i * 4 + 3], 0, 4)];
    float v = ci.lastValue(ch);
    if (Float.isNaN(v)) v = 1000000f;                  // overload counts as "very high"
    ci.almVal[i] = v;
    boolean was = ci.almOn[i], on = was;
    if (a[i * 4 + 1] == 0) {                           // above: sets over the threshold, clears hysteresis below it
      if (v > thr) on = true;
      else if (v < thr - hy) on = false;
    } else {                                           // below
      if (v < thr) on = true;
      else if (v > thr + hy) on = false;
    }
    if (on != was) {
      ci.almOn[i] = on;
      mgrAct("Alarm " + plotBoardName(ci) + ": " + mgrAlarmText(a, i) + (on ? " ACTIVE (reading " + nf(v, 0, 3) + " V)" : " cleared"));
    }
  }
}

void mgrDrawStatus(ArrayList<ChildInfo> cs) {
  textAlign(LEFT, BASELINE);
  noStroke();
  boolean overAdd = mx() >= 20 && mx() <= 170 && my() >= 15 && my() <= 47;       // "Select boards" button
  stroke(70, 70, 160);
  fill(overAdd ? color(140, 140, 235) : color(120, 120, 220));
  rect(20, 15, 150, 32, 4);
  noStroke();
  fill(255);
  textSize(16);
  textAlign(CENTER, CENTER);
  text("Select boards", 95, 30);
  textAlign(LEFT, BASELINE);
  // ---- board rows ----
  fill(0, 0, 95);
  textSize(16);
  text("Devices (" + cs.size() + " of " + MAX_DEVICES + ")", 20, 75);
  fill(120);
  textSize(11);
  text("click a row = open its window / bring it to the front", 150, 75);
  stroke(180);
  line(20, 82, MGR_W - 20, 82);
  noStroke();
  for (int i = 0; i < cs.size(); i++) {
    ChildInfo ci = cs.get(i);
    float y0 = ROW_Y0 + i * ROW_H;
    boolean al = ci.almOn[0] || ci.almOn[1];
    boolean hover = mx() >= 14 && mx() <= MGR_W - 14 && my() >= y0 - 2 && my() < y0 + ROW_H - 6;
    if (hover) {
      fill(222, 232, 248);
      rect(14, y0 - 2, MGR_W - 28, ROW_H - 4, 4);
    }
    String st = !ci.ready ? "Starting..." : ci.connected ? "Connected" : ci.scanning ? (ci.noBoard ? "No board - searching..." : "Searching...") : "NOT connected";
    String nm = ci.dir.length() > 0 ? ci.dir : "(searching)";
    if (nm.length() > 14) nm = nm.substring(0, 14) + "~";
    fill(ci.connected ? color(0, 110, 0) : color(160, 60, 0));          // name and COM: never red (red = alarm text only)
    textSize(15);
    text("#" + (ci.id + 1) + "   " + nm + "   " + (ci.com.length() > 0 ? ci.com : "-"), 20, y0 + 14);
    fill(ci.connected ? color(0, 110, 0) : color(160, 60, 0));
    textAlign(RIGHT, BASELINE);
    text(st, MGR_W - 20, y0 + 14);
    textAlign(LEFT, BASELINE);
    fill(90);
    textSize(11);
    text("interval " + (ci.intervalSec > 0 ? ci.intervalSec + " s" : "-") + "  |  log " + (ci.logOn ? "ON" : "off") + "  |  window " + (ci.shown ? "open" : "closed"), 20, y0 + 29);
    int[] almSnap = ci.alm;
    if (al && almSnap != null) {
      int first = ci.almOn[0] ? 0 : 1;
      String at = mgrAlarmText(almSnap, first) + (ci.almOn[0] && ci.almOn[1] ? "  +1" : "");
      fill(190, 0, 0);
      textAlign(RIGHT, BASELINE);
      text(at, MGR_W - 20, y0 + 29);
      textAlign(LEFT, BASELINE);
    }
  }
  textSize(14);
}

// click on a board row: bring that window to the front
boolean mgrRowClick() {
  if (mx() >= 20 && mx() <= 170 && my() >= 15 && my() <= 47) {                 // Select boards
    mgrAct("Menu: Select boards (button)");
    mgrSelectBoardsDialog();
    return true;
  }
  if (mx() < 14 || mx() > MGR_W - 14 || my() < ROW_Y0 - 2) return false;
  int i = (int) ((my() - (ROW_Y0 - 2)) / ROW_H);
  ArrayList<ChildInfo> cs = mgrChildren();
  if (i < 0 || i >= cs.size()) return false;
  if (my() >= ROW_Y0 - 2 + i * ROW_H + ROW_H - 4) return false;           // gap between rows
  ChildInfo ci = cs.get(i);
  if (!ci.shown) mgrToggleWindow(ci);                                          // closed: open it
  else {
    ci.send("FRONT");                                                          // open: bring it to the front
    mgrAct("Status list: window of " + plotBoardName(ci) + " brought to the front");
  }
  return true;
}

// OPEN / CLOSE button: show or hide the board window (the board keeps running and logging while hidden)
void mgrToggleWindow(ChildInfo ci) {
  boolean on = !ci.shown;
  ci.shown = on;                                                               // optimistic; the window confirms in its next STATE
  ci.send("SHOW|" + (on ? 1 : 0));
  mgrAct("Window of " + plotBoardName(ci) + (on ? " opened" : " closed") + " (by the user)");
  if (on) autoTilePending = false;
}

// =============================================================================
// NAMED SETUPS
// =============================================================================
javax.swing.JMenu mNamed;
String namedMenuKey = "#not built yet#";
long lastNamedMs = -10000;

ArrayList<String> mgrNamedList() {
  ArrayList<String> r = new ArrayList<String>();
  File[] fs = mgrSetupsDir().listFiles();
  if (fs != null) {
    for (File f : fs) {
      String n = f.getName();
      if (f.isFile() && n.toLowerCase().endsWith(".msetup") && !n.equalsIgnoreCase("last_session.msetup")) r.add(n.substring(0, n.length() - 7));
    }
  }
  Collections.sort(r, String.CASE_INSENSITIVE_ORDER);
  return r;
}

// keeps File -> "Recall named setup" in step with the setups folder (checked every 5 s)
void mgrRefreshNamedMenu() {
  if (mNamed == null) return;
  final ArrayList<String> names = mgrNamedList();
  String key = String.join("|", names);
  if (key.equals(namedMenuKey)) return;
  namedMenuKey = key;
  java.awt.EventQueue.invokeLater(new Runnable() {
    public void run() {
      try {
        mNamed.removeAll();
        if (names.size() == 0) {
          javax.swing.JMenuItem none = new javax.swing.JMenuItem("(no named setups saved yet)");
          none.setEnabled(false);
          mNamed.add(none);
        }
        for (String n : names) mNamed.add(mgrMenuItem(n, "NSETUP:" + n));
        if (mgrMenuFont != null) setMenuFontRec(mNamed, mgrMenuFont);
        mNamed.applyComponentOrientation(java.awt.ComponentOrientation.LEFT_TO_RIGHT);
      }
      catch (Exception e) {
      }
    }
  }
  );
}

void mgrSaveNamedDialog() {
  java.awt.EventQueue.invokeLater(new Runnable() {
    public void run() {
      try {
        java.awt.Component parent = mgrFrameObj();
        String s = javax.swing.JOptionPane.showInputDialog(parent, "Name for this setup of all windows (for example Night run):", "Save setup as name", javax.swing.JOptionPane.PLAIN_MESSAGE);
        if (s == null) return;
        s = s.trim().replaceAll("[^\\p{L}\\p{N} _\\-]", "_");           // letters of any language, digits, space, _ and -
        if (s.length() > 40) s = s.substring(0, 40);
        s = s.trim();
        if (s.length() == 0 || s.replaceAll("[_ ]", "").length() == 0) {
          managerMessage("Save setup: the name needs at least one letter or digit");
          return;
        }
        // names that Windows reserves, and the name of the automatic "last session" file
        if (s.equalsIgnoreCase("last_session") || s.matches("(?i)(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])")) {
          managerMessage("Save setup: \"" + s + "\" is a reserved name - choose another name");
          return;
        }
        File f = new File(mgrSetupsDir(), s + ".msetup");
        if (f.exists() && javax.swing.JOptionPane.showConfirmDialog(parent, "A setup named \"" + s + "\" already exists. Replace it?", "Save setup", javax.swing.JOptionPane.YES_NO_OPTION) != javax.swing.JOptionPane.YES_OPTION) return;
        mgrPendingSave = f;
      }
      catch (Exception e) {
        managerMessage("Save setup: " + e.getMessage());
      }
    }
  }
  );
}

// =============================================================================
// SELECT BOARDS: tick the boards to display (maximum MAX_DEVICES), OK applies, Cancel changes nothing
// =============================================================================
class SelEntry {
  String serial = "", port = "", label = "";
  ChildInfo ci = null;                                   // existing window of this board (null = none yet)
  boolean on = false;
}

String mgrSelLabel(String nick, String port, String serial, String state) {
  String sr = serial.length() > 12 ? serial.substring(0, 8) + "..." + serial.substring(serial.length() - 4) : serial;
  return (nick.length() > 0 ? nick : "(no nickname)") + "      " + (port.length() > 0 ? port : "-") + "      serial " + (sr.length() > 0 ? sr : "-") + (state.length() > 0 ? "      " + state : "");
}

void mgrSelectBoardsDialog() {
  final ArrayList<SelEntry> list = new ArrayList<SelEntry>();
  HashSet<String> seen = new HashSet<String>();
  for (ChildInfo ci : mgrChildren()) {                   // boards that already have a window
    SelEntry e = new SelEntry();
    e.ci = ci;
    e.on = true;
    e.serial = ci.serial;
    e.port = ci.com;
    String nick = ci.nick.length() > 0 ? ci.nick : (ci.serial.length() > 0 && nickMemory.get(ci.serial) != null ? nickMemory.get(ci.serial) : "");
    e.label = mgrSelLabel(nick, ci.com, ci.serial, !ci.ready ? "starting..." : ci.connected ? "shown" : "not connected");
    list.add(e);
    if (ci.serial.length() > 0) seen.add(ci.serial);
  }
  for (String[] sg : mgrSignatureList(false)) {          // connected boards without a window
    if (seen.contains(sg[1])) continue;
    SelEntry e = new SelEntry();
    e.serial = sg[1];
    e.port = sg[0];
    e.label = mgrSelLabel(nickMemory.get(sg[1]) != null ? nickMemory.get(sg[1]) : "", sg[0], sg[1], "");
    list.add(e);
  }
  if (list.size() == 0) {
    managerMessage("Select boards: no board is connected");
    return;
  }
  java.awt.EventQueue.invokeLater(new Runnable() {
    public void run() {
      try {
        java.awt.Component parent = mgrFrameObj();
        final javax.swing.JCheckBox[] cb = new javax.swing.JCheckBox[list.size()];
        javax.swing.JPanel p = new javax.swing.JPanel();
        p.setLayout(new javax.swing.BoxLayout(p, javax.swing.BoxLayout.Y_AXIS));
        p.setComponentOrientation(java.awt.ComponentOrientation.LEFT_TO_RIGHT);
        p.add(new javax.swing.JLabel("Tick the boards to display (maximum " + MAX_DEVICES + "):"));
        p.add(javax.swing.Box.createVerticalStrut(8));
        for (int i = 0; i < cb.length; i++) {
          cb[i] = new javax.swing.JCheckBox(list.get(i).label, list.get(i).on);
          cb[i].setAlignmentX(java.awt.Component.LEFT_ALIGNMENT);
          p.add(cb[i]);
        }
        java.awt.event.ItemListener lim = new java.awt.event.ItemListener() {
          public void itemStateChanged(java.awt.event.ItemEvent ev) {
            int cnt = 0;
            for (javax.swing.JCheckBox c : cb) if (c.isSelected()) cnt++;
            for (javax.swing.JCheckBox c : cb) c.setEnabled(c.isSelected() || cnt < MAX_DEVICES);      // 4 ticked: the others wait
          }
        };
        for (javax.swing.JCheckBox c : cb) c.addItemListener(lim);
        lim.itemStateChanged(null);
        int r = javax.swing.JOptionPane.showConfirmDialog(parent, p, "Select boards", javax.swing.JOptionPane.OK_CANCEL_OPTION, javax.swing.JOptionPane.PLAIN_MESSAGE);
        if (r != javax.swing.JOptionPane.OK_OPTION) return;                  // Cancel: nothing changes
        ArrayList<SelEntry> remove = new ArrayList<SelEntry>(), add = new ArrayList<SelEntry>();
        for (int i = 0; i < cb.length; i++) {
          SelEntry e = list.get(i);
          boolean want = cb[i].isSelected();
          if (e.ci != null && !want) remove.add(e);
          if (e.ci == null && want) add.add(e);
        }
        if (remove.size() == 0 && add.size() == 0) return;
        if (remove.size() > 0) {
          StringBuilder sb = new StringBuilder();
          for (SelEntry e : remove) sb.append("\n   ").append(e.label.trim());
          int ok = javax.swing.JOptionPane.showConfirmDialog(parent, "These boards will be removed. Their logging stops:" + sb, "Select boards",
            javax.swing.JOptionPane.OK_CANCEL_OPTION, javax.swing.JOptionPane.WARNING_MESSAGE);
          if (ok != javax.swing.JOptionPane.OK_OPTION) return;
        }
        for (SelEntry e : remove) {
          e.ci.send("CLOSE");
          mgrAct("Select boards: removed " + plotBoardName(e.ci) + " (" + e.port + ")");
        }
        spawnHidden = true;
        for (SelEntry e : add) {
          mgrSpawnChild(true, e.port, null);
          mgrAct("Select boards: added " + e.port + " (serial " + e.serial + ")");
        }
        spawnHidden = false;
        mgrWriteSelection(list, cb);
        managerMessage("OK: boards selected (" + add.size() + " added, " + remove.size() + " removed)");
      }
      catch (Exception e) {
        managerMessage("Select boards: " + e.getMessage());
      }
    }
  }
  );
}

// the choice is remembered: at the next start only the selected boards open (boards that were not known then open too)
void mgrWriteSelection(ArrayList<SelEntry> list, javax.swing.JCheckBox[] cb) {
  ArrayList<String> sel = new ArrayList<String>(), known = new ArrayList<String>();
  for (int i = 0; i < list.size(); i++) {
    String s = list.get(i).serial;
    if (s.length() == 0) continue;
    known.add(s);
    if (cb[i].isSelected()) sel.add(s);
  }
  saveStrings(new File(mgrSetupsDir(), "selection.txt").getAbsolutePath(), new String[]{ "selected=" + String.join(",", sel), "known=" + String.join(",", known) });
}

ArrayList<String[]> mgrApplySavedSelection(ArrayList<String[]> sig) {
  File f = new File(mgrSetupsDir(), "selection.txt");
  if (!f.exists()) return sig;
  String[] ls = loadStrings(f.getAbsolutePath());
  if (ls == null) return sig;
  HashSet<String> sel = new HashSet<String>(), known = new HashSet<String>();
  for (String l : ls) {
    if (l.startsWith("selected=")) for (String x : l.substring(9).split(",")) if (x.length() > 0) sel.add(x);
    if (l.startsWith("known=")) for (String x : l.substring(6).split(",")) if (x.length() > 0) known.add(x);
  }
  ArrayList<String[]> r = new ArrayList<String[]>();
  for (String[] sg : sig) if (sel.contains(sg[1]) || !known.contains(sg[1])) r.add(sg);
  return r.size() > 0 ? r : sig;
}
