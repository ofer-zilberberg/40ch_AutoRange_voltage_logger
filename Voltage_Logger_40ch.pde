// =============================================================================
// Voltage_Logger_40ch.pde  -  MANAGER + start-up switch
// Processing 4.3 + jSerialComm + G4P + grafica
//
// Tabs:  Voltage_Logger_40ch.pde (this file) : manager window, menu, starts one process per board
//        Device.pde                    : one board window (the former single-device sketch)
//
// The SAME program runs in two modes:
//   - normal start         -> manager window (small, with menu and "Add device")
//   - started by manager   -> board window (-Dadc.child=1), talks to the manager over a
//                             local socket (127.0.0.1) for arrange / always-on-top / logging.
// One process per board is used because G4P controls only work in the main window of a
// process. A board window therefore keeps all the old behaviour (zoom, resize grip, ...).
//
// Stage 1: Add device, board identity by USB serial number, per-board log folders,
//          File/View/Tools menu. Not yet: Save/Recall setup for all, nicknames, restore.
// =============================================================================

import g4p_controls.*;
import com.fazecast.jSerialComm.*;
import grafica.*;
import java.awt.Font;
import java.io.*;
import java.text.SimpleDateFormat;
import java.util.*;
import java.util.concurrent.ConcurrentLinkedQueue;
import processing.event.MouseEvent;

// ---- mode (read from -D options in settings()) ----
boolean isChild = false;
int     winId   = 0;
boolean oneShot = false;     // board window made by "Add device": closes itself if no board answers
int     mgrPort = 0;         // manager's local port (board windows only)

static final String APP_VERSION = "1.2";   // keep in step with MyAppVersion in code/Voltage_Logger_40ch.iss
static final int MAX_DEVICES = 4;
// Corner layout: manager at the top-right, board windows start at the top-left and cascade right/down.
// Set to false to swap (manager top-left, board windows from the top-right).
static final boolean MANAGER_AT_RIGHT = true;
static final int MGR_W = 540;
static final int MGR_H = 300;
static final boolean DEBUG_CHILD_LOG = false;   // true = board console output goes to logs/child_N.txt

public void settings() {
  // Windows created later (frame, menu bar, dialogs) must be left-to-right whatever the PC's language is
  java.util.Locale.setDefault(java.util.Locale.US);
  isChild = "1".equals(System.getProperty("adc.child"));
  if (isChild) {
    try {
      winId = Integer.parseInt(System.getProperty("adc.id", "0"));
    }
    catch (Exception e) {
    }
    try {
      mgrPort = Integer.parseInt(System.getProperty("adc.mgr", "0"));
    }
    catch (Exception e) {
    }
    oneShot = "1".equals(System.getProperty("adc.oneshot"));
    size(1200, 800);                    // must equal VIRT_W x VIRT_H
  } else {
    size(540, 300 + MENU_H);            // must equal MGR_W x (MGR_H + MENU_H): the menu strip is part of the canvas
  }
}

public void setup() {
  if (isChild) deviceSetup();
  else mgrSetup();
}

public void draw() {
  if (isChild) deviceDraw();
  else mgrDraw();
}

public void exit() {
  if (isChild) {
    if (!exiting) {
      exiting = true;
      deviceCleanup();
    }
  } else {
    mgrShutdown();
  }
  super.exit();
}

// =============================================================================
// MANAGER
// =============================================================================
class ChildInfo {
  int     id;
  boolean oneShot;
  Process proc;
  java.net.Socket sock;
  PrintWriter out;
  volatile boolean hello = false, ready = false, connected = false, scanning = true, noBoard = false;
  volatile String serial = "", com = "", dir = "", nick = "";
  String prevSerial = "", prevNick = "";
  boolean wasConnected = false, notified = false;
  long lostMs = 0;
  // samples for the combined plot (ring buffer)
  long[] pt = new long[PLOT_MAX];
  float[][] pv = new float[PLOT_MAX][];
  int pHead = 0, pCount = 0;
  volatile long ivMs = 2000;
  String[] leg = new String[10];

  synchronized void addSample(long t, long iv, float[] v) {
    pt[pHead] = t;
    pv[pHead] = v;
    pHead = (pHead + 1) % PLOT_MAX;
    if (pCount < PLOT_MAX) pCount++;
    ivMs = iv * 1000;
  }
  synchronized int sampleCount() {
    return pCount;
  }
  synchronized long timeAt(int i) {                 // i = 0 is the oldest sample
    return pt[(pHead - pCount + i + 2 * PLOT_MAX) % PLOT_MAX];
  }
  synchronized float valAt(int i, int ch) {
    return pv[(pHead - pCount + i + 2 * PLOT_MAX) % PLOT_MAX][ch];
  }
  int ix(int i) {
    return (pHead - pCount + i + 2 * PLOT_MAX) % PLOT_MAX;
  }
  // the samples between t0 and t1 (plus one interval of margin), thinned to at most maxPts
  synchronized PlotSnap snapshot(long t0, long t1, int maxPts) {
    PlotSnap s = new PlotSnap();
    long margin = 2 * ivMs + 5000;
    int last = pCount;
    while (last > 0 && pt[ix(last - 1)] > t1 + margin) last--;
    int first = last;
    while (first > 0 && pt[ix(first - 1)] >= t0 - margin) first--;
    int cnt = last - first;
    int stride = max(1, cnt / max(1, maxPts));
    int m = (cnt + stride - 1) / stride;
    s.t = new long[m];
    s.v = new float[m][];
    s.stride = stride;
    for (int i = first; i < last; i += stride) {
      s.t[s.n] = pt[ix(i)];
      s.v[s.n] = pv[ix(i)];
      s.n++;
    }
    return s;
  }
  synchronized long newestTime() {
    return pCount == 0 ? 0 : pt[ix(pCount - 1)];
  }
  synchronized float lastValue(int ch) {              // newest reading of a channel (NaN = overload / none)
    return pCount == 0 ? Float.NaN : pv[ix(pCount - 1)][ch];
  }
  synchronized long oldestTime() {
    return pCount == 0 ? 0 : pt[ix(0)];
  }
  synchronized int lastMask() {                        // range bits of the newest sample (v[10]): bit set = 60 V range
    return pCount == 0 ? 0 : (int) pv[ix(pCount - 1)][10];
  }
  // ALARM(1) / ALARM(2) set-up of the board {channel, direction 0 above / 1 below, threshold in mV, hysteresis index} x 2; null = not known
  volatile int[] alm = null;
  boolean[] almOn = new boolean[2];                     // alarm condition active (computed here from the readings, display only)
  float[] almVal = new float[2];
  volatile int intervalSec = 0;
  volatile boolean logOn = false;
  volatile boolean shown = false;                       // the board window is open (not hidden)
  long lastIntervalMs() {
    return ivMs;
  }
  long startMs = millis();

  ChildInfo(int id, boolean oneShot) {
    this.id = id;
    this.oneShot = oneShot;
  }

  synchronized void send(String line) {
    try {
      if (out != null) out.println(line);
    }
    catch (Exception e) {
    }
  }

  boolean alive() {
    return proc != null && proc.isAlive();
  }

  String statusLine() {
    String st = !ready ? "Starting..." : connected ? "Connected" : scanning ? (noBoard ? "No board yet - searching..." : "Searching...") : "NOT connected";
    String nm = dir.length() > 0 ? dir : "(searching)";
    if (nm.length() > 14) nm = nm.substring(0, 14) + "~";
    return "#" + (id + 1) + "   " + nm + "   " + (com.length() > 0 ? com : "-") + "   " + st;
  }
}

long mgrFrontUntil = 0, mgrFrontLast = 0;

// Bring the manager window to the front (the always-on-top toggle is the reliable way on Windows)
void mgrBringToFront() {
  try {
    Object nat = surface.getNative();
    if (!(nat instanceof processing.awt.PSurfaceAWT.SmoothCanvas)) return;
    java.awt.Frame fr = ((processing.awt.PSurfaceAWT.SmoothCanvas) nat).getFrame();
    if (!allOnTop) {
      fr.setAlwaysOnTop(true);
      fr.setAlwaysOnTop(false);
    }
    fr.toFront();
  }
  catch (Exception e) {
  }
}

// Nickname last used for each board (serial number): a window that is closed and opened again gets it back.
java.util.concurrent.ConcurrentHashMap<String, String> nickMemory = new java.util.concurrent.ConcurrentHashMap<String, String>();

ArrayList<ChildInfo> children = new ArrayList<ChildInfo>();
java.net.ServerSocket mgrServer = null;
int       mgrPortNum      = 0;
int       nextWinId       = 0;
String    managerMsg      = "";
long      managerMsgMs    = 0;
boolean   autoTilePending = false;
boolean   allOnTop        = false;
GButton   btnAdd;
javax.swing.JCheckBoxMenuItem miTop;
ConcurrentLinkedQueue<String> menuCmds = new ConcurrentLinkedQueue<String>();   // menu clicks (AWT thread) -> draw()

synchronized ArrayList<ChildInfo> mgrChildren() {
  return new ArrayList<ChildInfo>(children);
}

synchronized void managerMessage(String msg) {
  managerMsg   = msg;
  managerMsgMs = millis();
  mgrAct("Message: " + msg);
}

// What the user did in the manager window (menu, plot buttons, ...) and what the manager reported: logs/MANAGER_DD-MM-YYYY.log.
// The Excel export prints it on its "Activity" sheet.
synchronized void mgrAct(String s) {
  try {
    File d = new File(sketchPath("logs"));
    if (!d.exists()) d.mkdirs();
    PrintWriter w = new PrintWriter(new FileWriter(new File(d, "MANAGER_" + new SimpleDateFormat("dd-MM-yyyy").format(new Date()) + ".log"), true));
    w.println(new SimpleDateFormat("yyyy-MM-dd HH:mm:ss").format(new Date()) + " | " + s);
    w.close();
  }
  catch (Exception e) {
  }
}

String mgrCmdText(String cmd) {
  String[][] t = { {"ADD", "Select boards"}, {"SAVE", "Save setup (all windows)"}, {"RECALL", "Recall setup (all windows)"}, {"EXIT", "Exit"},
    {"CASCADE", "Cascade"}, {"TILE", "Tile"}, {"TOP1", "Always on top ON"}, {"TOP0", "Always on top OFF"},
    {"LOGON", "Start ADC logging (all windows)"}, {"LOGOFF", "Stop ADC logging (all windows)"}, {"SENDTIME", "Send time to all"},
    {"OPENLOGS", "Open log folder"}, {"CLOSEALL", "Close all windows"}, {"OPENALL", "Open all connected"}, {"FRONT", "Bring all to front"},
    {"INTERVAL", "Apply interval to all..."}, {"PURGE", "Delete old logs..."}, {"FACTORY", "Factory default all..."},
    {"PLOT1", "Combined plot ON"}, {"PLOT0", "Combined plot OFF"}, {"NOTIFY1", "Notify on disconnect ON"}, {"NOTIFY0", "Notify on disconnect OFF"},
    {"AUTOXL1", "Auto-export Excel ON"}, {"AUTOXL0", "Auto-export Excel OFF"} };
  for (String[] r : t) if (r[0].equals(cmd)) return r[1];
  if (cmd.startsWith("NSETUP:")) return "Recall named setup " + cmd.substring(7);
  if (cmd.equals("SAVENAME")) return "Save setup as name...";
  return cmd;
}

void mgrSetup() {
  surface.setTitle("40ch Voltage Logger v" + APP_VERSION + " - Manager");
  mgrAct("Manager started");
  if (!DEBUG_CHILD_LOG) {                           // remove the old debug files
    File[] old = new File(sketchPath("logs")).listFiles();
    if (old != null) for (File f : old) if (f.isFile() && f.getName().startsWith("child_") && f.getName().endsWith(".txt")) f.delete();
  }
  G4P.setGlobalColorScheme(GCScheme.BLUE_SCHEME);
  G4P.setDisplayFont("Arial", Font.PLAIN, 16);
  frameRate(15);

  // the "Select boards" button is drawn by mgrDrawStatus (so that it scales with the window like everything else)

  java.awt.Rectangle wa = mgrWorkArea();
  int mx = MANAGER_AT_RIGHT ? (wa.x + wa.width - MGR_W - 16) : (wa.x + 10);
  surface.setLocation(mx, wa.y + 10);
  mgrStartServer();
  mgrBuildMenu();
  surface.setResizable(true);                       // the maximize button of the manager window works (the plot follows the size)
  mgrStartWindows();
}

void mgrDraw() {
  background(235);
  if (millis() < mgrFrontUntil && millis() - mgrFrontLast > 500) {
    mgrFrontLast = millis();
    mgrBringToFront();
  }

  String cmd;
  while ((cmd = menuCmds.poll()) != null) mgrHandleMenuCmd(cmd);

  if (mgrPendingSave != null) {
    File sf = mgrPendingSave;
    mgrPendingSave = null;
    if (sf.getName().indexOf('.') < 0) sf = new File(sf.getParentFile(), sf.getName() + ".msetup");
    mgrBeginCollect(sf, 1);
  }
  if (mgrPendingLoad != null) {
    File lf = mgrPendingLoad;
    mgrPendingLoad = null;
    mgrRecall(lf);
  }
  mgrCollectPoll();
  mgrNotifyCheck();
  if (millis() - lastNamedMs > 5000) {                        // File -> Recall named setup follows the setups folder
    lastNamedMs = millis();
    mgrRefreshNamedMenu();
  }
  if (autoPlotPending) {                                      // more than one board at start: combined plot as soon as every window is up
    ArrayList<ChildInfo> pc = mgrChildren();
    boolean allUp = pc.size() > 0;
    for (ChildInfo ci : pc) if (!ci.ready) allUp = false;
    if (allUp) {
      autoPlotPending = false;
      mgrSetPlot(true);
      if (miAutoXl != null) miAutoXl.setSelected(autoExportOn);
    }
  }
  if (autoExportOn && millis() - lastAutoXlMs > 60000) {     // keep today's Excel file up to date
    lastAutoXlMs = millis();
    xlAutoExport();
  }
  if (openAllPending && (mgrChildren().size() == 0 || millis() - lastCloseAllMs > 8000)) mgrOpenAllConnected();
  if (collectMode == 0 && millis() - lastAutoSaveMs > 30000) {      // keep the "last session" file up to date
    lastAutoSaveMs = millis();
    if (mgrAllHaveBoards()) mgrBeginCollect(mgrLastFile(), 2);
  }

  // forget board windows whose process has ended (closed by the user, or "no board found")
  boolean removed = false;
  for (ChildInfo ci : mgrChildren()) {
    if (!ci.alive()) {
      int code = -1;
      try {
        code = ci.proc.exitValue();
      }
      catch (Exception e) {
      }
      if (code != 0 && code != -1) managerMessage("Window #" + (ci.id + 1) + " ended with an error (see logs/child_" + ci.id + ".txt)");
      mgrAct("Window #" + (ci.id + 1) + " closed (" + (ci.dir.length() > 0 ? ci.dir : "no board") + ")");
      synchronized (this) {
        children.remove(ci);
      }
      removed = true;
    }
  }
  if (removed) mgrBroadcastOwned();

  ArrayList<ChildInfo> cs = mgrChildren();
  if (autoTilePending) {                       // wait until every new window has finished its setup()
    boolean allReady = true;
    for (ChildInfo ci : cs) if (!ci.ready) allReady = false;
    if (allReady) {
      autoTilePending = false;
      mgrTile();
    }
  }

  for (ChildInfo ci : cs) mgrAlarmUpdate(ci);
  mgrUpdateScale();
  mgrMenuFontUpdate();
  pushMatrix();
  scale(mgrS);                                          // maximized window = larger fonts and rows
  mgrDrawMenuStrip();                                   // File / View / Tools (own menu strip: always left-aligned)
  translate(0, MENU_H);                                 // everything below is drawn under the strip
  mgrDrawStatus(cs);
  if (plotOn) mgrDrawPlot(cs);
  if (managerMsg.length() > 0 && millis() - managerMsgMs < 10000) {
    fill(managerMsg.startsWith("OK:") ? color(0, 120, 0) : color(180, 0, 0));
    textSize(14);
    text(managerMsg, 20, MGR_H - 20);
  }
  popMatrix();
}

public void handleAddDeviceButton(GButton source, GEvent event) {
  if (event == GEvent.CLICKED) mgrRequestAdd();
}

// Boards present now: USB ports with the board signature (CP2102C) and a serial number: {port, serial}.
// onlyFree = leave out boards already used by a window.
ArrayList<String[]> mgrSignatureList(boolean onlyFree) {
  HashSet<String> used = new HashSet<String>();
  if (onlyFree) for (ChildInfo ci : mgrChildren()) if (ci.serial.length() > 0) used.add(ci.serial);
  ArrayList<String[]> r = new ArrayList<String[]>();
  try {
    for (SerialPort sp : SerialPort.getCommPorts()) {
      String desc = sp.getPortDescription().toLowerCase();
      if (desc.contains("bluetooth") || !desc.contains("usb")) continue;
      if (REQUIRE_SIGNATURE && (sp.getVendorID() != BOARD_VID || sp.getProductID() != BOARD_PID)) continue;
      String ser = portSerial(sp);
      if (ser == null || used.contains(ser)) continue;
      r.add(new String[]{ sp.getSystemPortName(), ser });
    }
  }
  catch (Exception e) {
    println("Port scan error: " + e.getMessage());
  }
  return r;
}

ArrayList<String> mgrSignaturePorts(boolean onlyFree) {
  ArrayList<String> r = new ArrayList<String>();
  for (String[] x : mgrSignatureList(onlyFree)) r.add(x[0]);
  return r;
}

// At start: one window for EVERY board found (max MAX_DEVICES), each assigned its own port.
// No board at all: one window that keeps searching.
// If the boards (serial number + COM port) are exactly the same as when the program was last used, the
// last session is restored: nicknames (log folders) and every window's setup. Otherwise: clean start.
boolean spawnHidden = false;       // true while the windows of the start-up / "Open all connected" are created: they start hidden

void mgrStartWindows() {
  ArrayList<String[]> sig = mgrSignatureList(false);
  sig = mgrApplySavedSelection(sig);                    // boards the user unticked in "Select boards" stay closed
  int n = min(sig.size(), MAX_DEVICES);
  if (n == 0) {
    mgrSpawnChild(false, null, null);
  } else {
    ArrayList<DevBlock> last = mgrParseSetup(loadStrings(mgrLastFile()));
    boolean restore = (sig.size() <= MAX_DEVICES && last.size() == sig.size());
    DevBlock[] use = new DevBlock[n];
    for (int i = 0; i < n && restore; i++) {
      for (DevBlock b : last) if (b.serial.equals(sig.get(i)[1])) use[i] = b;
      if (use[i] == null || !use[i].com.equals(sig.get(i)[0])) restore = false;
    }
    spawnHidden = true;                                   // the board windows run hidden: everything is on the manager window (OPEN shows one)
    for (int i = 0; i < n; i++) mgrSpawnChild(true, sig.get(i)[0], restore ? use[i] : null);
    spawnHidden = false;
    if (restore) managerMessage("OK: same boards as last time - previous setup and names restored");
    autoPlotPending = true;                               // combined plot is the default view, even with one board
    lastAutoXlMs = millis();
  }
  if (sig.size() > MAX_DEVICES) managerMessage(sig.size() + " boards found, only " + MAX_DEVICES + " are shown - use \"Select boards\" to choose");
}

// =============================================================================
// SETUP OF ALL WINDOWS: save, recall, last session
// A multi-device setup file (*.msetup) holds one [device] block per window: serial, nickname, COM port
// and the window's own setup lines (the same lines as a single-window .setup file).
// =============================================================================
class DevBlock {
  String serial = "", nick = "", com = "";
  ArrayList<String> lines = new ArrayList<String>();
  String text() {
    StringBuilder sb = new StringBuilder();
    for (String l : lines) sb.append(l).append("\n");
    return sb.toString();
  }
}

volatile File mgrPendingSave = null, mgrPendingLoad = null;     // chosen in the file dialogs (other thread)
int  collectMode = 0;            // 0 none, 1 save-as, 2 last-session auto-save
File collectTarget = null;
long collectStartMs = 0, lastAutoSaveMs = 0;
HashSet<Integer> collectExpect = new HashSet<Integer>();
java.util.concurrent.ConcurrentHashMap<Integer, String[]> collectReplies = new java.util.concurrent.ConcurrentHashMap<Integer, String[]>();

File mgrSetupsDir() {
  File f = new File(sketchPath("setups"));
  if (!f.exists()) f.mkdirs();
  return f;
}

File mgrLastFile() {
  return new File(mgrSetupsDir(), "last_session.msetup");
}

// File dialog that always opens in the setups folder and only lists *.msetup files
// (Processing's selectInput/selectOutput ignore the start folder when the file does not exist).
void mgrChooseFile(final boolean forSave) {
  java.awt.EventQueue.invokeLater(new Runnable() {
    public void run() {
      try {
        javax.swing.JFileChooser fc = new javax.swing.JFileChooser(mgrSetupsDir());
        fc.setComponentOrientation(java.awt.ComponentOrientation.LEFT_TO_RIGHT);
        fc.setCurrentDirectory(mgrSetupsDir());
        fc.setDialogTitle(forSave ? "Save setup of all windows as..." : "Recall setup of all windows");
        fc.setFileFilter(new javax.swing.filechooser.FileNameExtensionFilter("Multi-device setup (*.msetup)", "msetup"));
        if (forSave) fc.setSelectedFile(new File(mgrSetupsDir(), "multi.msetup"));
        java.awt.Component parent = null;
        Object nat = surface.getNative();
        if (nat instanceof processing.awt.PSurfaceAWT.SmoothCanvas) parent = ((processing.awt.PSurfaceAWT.SmoothCanvas) nat).getFrame();
        int r = forSave ? fc.showSaveDialog(parent) : fc.showOpenDialog(parent);
        if (r != javax.swing.JFileChooser.APPROVE_OPTION) return;
        File f = fc.getSelectedFile();
        if (forSave) {
          if (f.getName().indexOf('.') < 0) f = new File(f.getParentFile(), f.getName() + ".msetup");
          if (f.exists() && javax.swing.JOptionPane.showConfirmDialog(parent, f.getName() + " already exists. Overwrite it?",
            "Save setup", javax.swing.JOptionPane.YES_NO_OPTION) != javax.swing.JOptionPane.YES_OPTION) return;
          mgrPendingSave = f;
        } else {
          mgrPendingLoad = f;
        }
      }
      catch (Exception e) {
        println("File dialog error: " + e);
      }
    }
  }
  );
}

public void mgrSaveSelected(File selection) {
  if (selection != null) mgrPendingSave = selection;
}

public void mgrLoadSelected(File selection) {
  if (selection != null) mgrPendingLoad = selection;
}

// true when every window has a board (otherwise a setup file would be incomplete)
boolean mgrAllHaveBoards() {
  ArrayList<ChildInfo> cs = mgrChildren();
  if (cs.size() == 0) return false;
  for (ChildInfo ci : cs) if (!ci.ready || ci.serial.length() == 0) return false;
  return true;
}

void mgrBeginCollect(File target, int mode) {
  if (collectMode != 0) return;
  collectReplies.clear();
  collectExpect.clear();
  for (ChildInfo ci : mgrChildren()) {
    if (ci.ready && ci.serial.length() > 0) {
      collectExpect.add(ci.id);
      ci.send("GETSETUP");
    }
  }
  if (collectExpect.isEmpty()) {
    if (mode == 1) managerMessage("Save setup: no window has a board yet");
    return;
  }
  collectTarget  = target;
  collectMode    = mode;
  collectStartMs = millis();
}

void mgrCollectPoll() {
  if (collectMode == 0) return;
  boolean all = true;
  for (Integer id : collectExpect) if (!collectReplies.containsKey(id)) all = false;
  if (all || millis() - collectStartMs > 3000) {
    int mode = collectMode;
    collectMode = 0;
    if (mode == 2 && !all) return;                 // automatic "last session" save: a window did not answer in time -> keep the previous complete file
    boolean ok = mgrWriteSetupFile(collectTarget);
    if (mode == 1) {
      if (!ok) managerMessage("Save setup failed");
      else if (!all) managerMessage("Setup saved, but not every window answered in time: " + collectTarget.getName());
      else managerMessage("OK: setup of " + collectReplies.size() + " window(s) saved: " + collectTarget.getName());
    }
  }
}

boolean mgrWriteSetupFile(File f) {
  try {
    ArrayList<String[]> rs = new ArrayList<String[]>(collectReplies.values());
    if (rs.size() == 0) return false;
    Collections.sort(rs, new Comparator<String[]>() {
      public int compare(String[] a, String[] b) {
        return Integer.parseInt(a[1]) - Integer.parseInt(b[1]);
      }
    }
    );
    ArrayList<String> L = new ArrayList<String>();
    L.add("# AnalogLoggerMonitor multi-device setup");
    L.add("multiversion=1");
    L.add("devices=" + rs.size());
    for (String[] r : rs) {
      L.add("[device]");
      L.add("serial=" + r[2]);
      L.add("nickname=" + r[3]);
      L.add("com=" + r[4]);
      for (String line : urlDec(r[5]).split("\n")) if (line.length() > 0) L.add(line);
    }
    saveStrings(f, L.toArray(new String[0]));
    return true;
  }
  catch (Exception e) {
    println("Cannot write " + f + ": " + e);
    return false;
  }
}

ArrayList<DevBlock> mgrParseSetup(String[] lines) {
  ArrayList<DevBlock> r = new ArrayList<DevBlock>();
  if (lines == null) return r;
  DevBlock cur = null;
  for (String line : lines) {
    String t = line.trim();
    if (t.equals("[device]")) {
      cur = new DevBlock();
      r.add(cur);
    } else if (cur != null) {
      if      (t.startsWith("serial="))   cur.serial = t.substring(7).trim();
      else if (t.startsWith("nickname=")) cur.nick   = t.substring(9).trim();
      else if (t.startsWith("com="))      cur.com    = t.substring(4).trim();
      else if (t.length() > 0)            cur.lines.add(line);
    }
  }
  return r;
}

// Recall: only if the boards in the file are exactly the boards of the open windows
void mgrRecall(File f) {
  ArrayList<DevBlock> blocks = mgrParseSetup(loadStrings(f));
  if (blocks.size() == 0) {
    managerMessage("Recall setup: not a multi-device setup file: " + f.getName());
    return;
  }
  ArrayList<ChildInfo> cs = mgrChildren();
  HashMap<String, ChildInfo> bySerial = new HashMap<String, ChildInfo>();
  for (ChildInfo ci : cs) if (ci.serial.length() > 0) bySerial.put(ci.serial, ci);
  boolean match = (cs.size() == blocks.size() && bySerial.size() == cs.size());
  for (DevBlock b : blocks) if (!bySerial.containsKey(b.serial)) match = false;
  if (!match) {
    managerMessage("Recall setup: the boards in the file (" + blocks.size() + ") do not match the open windows (" + cs.size() + ") - nothing loaded");
    return;
  }
  for (DevBlock b : blocks) bySerial.get(b.serial).send("APPLYSETUP|" + b.nick + "|" + urlEnc(b.text()));
  managerMessage("OK: setup recalled for " + blocks.size() + " window(s): " + f.getName());
}

// On exit: save the last session (blocking, short). Only when every window has a board.
void mgrSaveLastBlocking() {
  if (!mgrAllHaveBoards()) return;
  collectMode = 0;
  collectReplies.clear();
  collectExpect.clear();
  for (ChildInfo ci : mgrChildren()) {
    collectExpect.add(ci.id);
    ci.send("GETSETUP");
  }
  long end = System.currentTimeMillis() + 1500;
  while (System.currentTimeMillis() < end) {
    boolean all = true;
    for (Integer id : collectExpect) if (!collectReplies.containsKey(id)) all = false;
    if (all) break;
    try {
      Thread.sleep(20);
    }
    catch (Exception e) {
    }
  }
  if (collectReplies.size() == collectExpect.size()) mgrWriteSetupFile(mgrLastFile());
}

// is this name already the log folder of an open window?
boolean mgrNickInUse(String name) {
  for (ChildInfo ci : mgrChildren()) if (ci.dir.equalsIgnoreCase(name)) return true;
  return false;
}

void mgrRequestAdd() {
  ArrayList<ChildInfo> cs = mgrChildren();
  if (cs.size() >= MAX_DEVICES) {
    managerMessage("Maximum of " + MAX_DEVICES + " devices reached");
    return;
  }
  for (ChildInfo ci : cs) {
    if (!ci.ready) {
      managerMessage("Window #" + (ci.id + 1) + " is still starting: wait a moment");
      return;
    }
    if (ci.scanning) {
      managerMessage("Window #" + (ci.id + 1) + " is still searching: wait for it, or pick its COM port");
      return;
    }
  }
  ArrayList<String> free = mgrSignaturePorts(true);
  mgrSpawnChild(true, free.size() > 0 ? free.get(0) : null, null);     // next board not used by any window
  if (cs.size() + 1 >= 2 && mgrShownChildren().size() + 1 >= 2) autoTilePending = true;     // several open windows: fit them all on the screen
}

// ---- starting a board window: the same program again, in its own process ----
void mgrSpawnChild(boolean oneShotMode, String targetPort, DevBlock restore) {
  try {
    int id = nextWinId++;
    ChildInfo ci = new ChildInfo(id, oneShotMode);

    String jh = System.getProperty("java.home");
    String javaBin = null;
    String[] cand = { "bin" + File.separator + "javaw.exe", "bin" + File.separator + "java.exe", "bin" + File.separator + "java" };
    for (String c : cand) {
      File f = new File(jh, c);
      if (f.exists()) {
        javaBin = f.getAbsolutePath();
        break;
      }
    }
    if (javaBin == null) {
      managerMessage("Cannot find Java to start a board window");
      return;
    }

    // New windows start in the corner opposite to the manager (each next one 30 px further in / down)
    int n = mgrChildren().size();
    java.awt.Rectangle wa = mgrWorkArea();
    int x = MANAGER_AT_RIGHT ? (wa.x + 30 * n) : max(wa.x, wa.x + wa.width - 1200 - 16 - 30 * n);
    int y = wa.y + 30 * n;

    ArrayList<String> cmd = new ArrayList<String>();
    cmd.add(javaBin);
    cmd.add("-Dadc.child=1");
    cmd.add("-Dadc.id=" + id);
    cmd.add("-Dadc.mgr=" + mgrPortNum);
    cmd.add("-Dadc.oneshot=" + (oneShotMode ? 1 : 0));
    cmd.add("-Dadc.hidden=" + (spawnHidden ? 1 : 0));
    cmd.add("-Dfile.encoding=UTF-8");                 // logs contain the arrow character
    StringBuilder owned = new StringBuilder();        // boards already used by other windows
    for (ChildInfo o : mgrChildren()) {
      if (o.serial.length() == 0) continue;
      if (owned.length() > 0) owned.append(',');
      owned.append(o.serial);
    }
    cmd.add("-Dadc.owned=" + owned.toString());
    cmd.add("-Dadc.port=" + (targetPort == null ? "" : targetPort));   // port this window tries first
    if (restore == null && targetPort != null) {                        // closed window opened again: remembered nickname
      for (String[] sg : mgrSignatureList(false)) {
        if (!sg[0].equals(targetPort)) continue;
        String rem = nickMemory.get(sg[1]);
        if (rem != null && !mgrNickInUse(rem)) {
          cmd.add("-Dadc.nick=" + rem);
          cmd.add("-Dadc.nickserial=" + sg[1]);
        }
      }
    }
    if (restore != null) {                                              // last session: nickname + setup of this board
      cmd.add("-Dadc.nick=" + restore.nick);
      cmd.add("-Dadc.nickserial=" + restore.serial);
      cmd.add("-Dadc.setup=" + urlEnc(restore.text()));
    }
    String lp = System.getProperty("java.library.path");
    if (lp != null && lp.length() > 0) cmd.add("-Djava.library.path=" + lp);
    cmd.add("-cp");
    cmd.add(System.getProperty("java.class.path"));
    cmd.add("processing.core.PApplet");
    cmd.add("--location=" + x + "," + y);
    cmd.add("--sketch-path=" + sketchPath());
    cmd.add(this.getClass().getName());

    File logs = new File(sketchPath("logs"));
    if (!logs.exists()) logs.mkdirs();
    ProcessBuilder pb = new ProcessBuilder(cmd);
    pb.directory(new File(System.getProperty("user.dir")));   // same working folder as this process (exported apps use relative class paths)
    pb.redirectErrorStream(true);
    if (DEBUG_CHILD_LOG) pb.redirectOutput(ProcessBuilder.Redirect.to(new File(logs, "child_" + id + ".txt")));
    else pb.redirectOutput(ProcessBuilder.Redirect.DISCARD);
    ci.proc = pb.start();
    synchronized (this) {
      children.add(ci);
    }
    mgrAct("Window #" + (id + 1) + " opened" + (targetPort == null ? "" : " for " + targetPort));
    mgrFrontUntil = millis() + 5000;           // keep the manager in front while the new window opens
  }
  catch (Exception e) {
    managerMessage("Cannot start a board window: " + e.getMessage());
    println("Cannot start a board window: " + e);
  }
}

// ---- local socket server: board windows connect here ----
void mgrStartServer() {
  try {
    mgrServer = new java.net.ServerSocket(0, 8, java.net.InetAddress.getLoopbackAddress());
    mgrPortNum = mgrServer.getLocalPort();
    Thread t = new Thread(new Runnable() {
      public void run() {
        while (mgrServer != null && !mgrServer.isClosed()) {
          try {
            java.net.Socket s = mgrServer.accept();
            mgrStartReader(s);
          }
          catch (Exception e) {
            break;
          }
        }
      }
    }
    );
    t.setDaemon(true);
    t.start();
  }
  catch (Exception e) {
    managerMessage("Cannot open the local server: " + e.getMessage());
  }
}

ChildInfo mgrFindChild(int id) {
  for (ChildInfo ci : mgrChildren()) if (ci.id == id) return ci;
  return null;
}

void mgrStartReader(final java.net.Socket s) {
  Thread t = new Thread(new Runnable() {
    public void run() {
      ChildInfo ci = null;
      try {
        BufferedReader r = new BufferedReader(new InputStreamReader(s.getInputStream(), "UTF-8"));
        PrintWriter w = new PrintWriter(new OutputStreamWriter(s.getOutputStream(), "UTF-8"), true);
        String line;
        while ((line = r.readLine()) != null) {
          String[] p = line.split("\\|", -1);
          if (p[0].equals("HELLO")) {
            ci = mgrFindChild(Integer.parseInt(p[1]));
            if (ci != null) {
              ci.sock  = s;
              ci.out   = w;
              ci.hello = true;
              if (allOnTop) ci.send("TOP|1");
              mgrBroadcastOwned();
            }
          } else if (ci != null) {
            try {
              mgrHandleChildMsg(ci, p);
            }
            catch (Exception ex) {                   // one bad message must not end the link to this board window
              mgrAct("Bad message from window #" + (ci.id + 1) + " ignored (" + p[0] + "): " + ex);
            }
          }
        }
      }
      catch (Exception e) {
      }
      if (ci != null) {
        ci.out = null;
        ci.sock = null;
      }
    }
  }
  );
  t.setDaemon(true);
  t.start();
}

void mgrHandleChildMsg(ChildInfo ci, String[] p) {
  if (p[0].equals("DATA") || p[0].equals("LEG") || p[0].equals("ALM")) {
    mgrHandleData(ci, p);
    return;
  }
  if (p[0].equals("STATE") && p.length >= 7) {
    boolean changedSerial = !ci.serial.equals(p[4]) || !ci.dir.equals(p[6]);
    ci.connected = p[2].equals("1");
    ci.scanning  = p[3].equals("1");
    ci.serial    = p[4];
    ci.com       = p[5];
    ci.dir       = p[6];
    ci.noBoard   = (p.length > 7 && p[7].equals("1"));
    String newNick = (p.length > 8) ? p[8] : "";
    try {
      if (p.length > 10) {
        ci.intervalSec = Integer.parseInt(p[9]);
        ci.logOn = p[10].equals("1");
      }
      if (p.length > 11) ci.shown = p[11].equals("1");
    }
    catch (Exception e) {
    }
    String ser = p[4];
    if (ser.length() > 0) {
      if (ci.prevSerial.equals(ser)) {                       // same board as before: did the user change the name?
        if (!ci.prevNick.equals(newNick)) {
          if (newNick.length() > 0) nickMemory.put(ser, newNick);
          else nickMemory.remove(ser);
        }
      } else if (newNick.length() > 0) {                     // board just appeared with a name (restored)
        nickMemory.put(ser, newNick);
      } else {                                               // board just appeared without a name: give it the remembered one
        String rem = nickMemory.get(ser);
        if (rem != null && !mgrNickInUse(rem)) ci.send("NICK|" + rem);
      }
    }
    ci.prevSerial = ser;
    ci.prevNick   = newNick;
    ci.nick       = newNick;
    ci.ready     = true;
    if (changedSerial) mgrBroadcastOwned();
  } else if (p[0].equals("SETUP") && p.length >= 6) {
    collectReplies.put(Integer.parseInt(p[1]), p);
  } else if (p[0].equals("NODEVICE")) {
    managerMessage("Add device: " + (p.length > 1 ? p[1] : "no board found"));
  }
}

// Tell every window which serial numbers the OTHER windows use, so a window never takes another's board.
void mgrBroadcastOwned() {
  ArrayList<ChildInfo> cs = mgrChildren();
  for (ChildInfo me : cs) {
    StringBuilder sb = new StringBuilder();
    StringBuilder nb = new StringBuilder();
    for (ChildInfo o : cs) {
      if (o == me || o.serial.length() == 0) continue;
      if (sb.length() > 0) sb.append(',');
      sb.append(o.serial);
      if (o.dir.length() > 0) {
        if (nb.length() > 0) nb.append(',');
        nb.append(o.dir);
      }
    }
    me.send("OWNED|" + sb.toString());
    me.send("NAMES|" + nb.toString());
  }
}

void mgrShutdown() {
  try {
    mgrSaveLastBlocking();
  }
  catch (Exception e) {
    println("Last-session save failed: " + e);
  }
  ArrayList<ChildInfo> cs = mgrChildren();
  for (ChildInfo ci : cs) ci.send("CLOSE");
  long end = System.currentTimeMillis() + 1500;
  boolean any = true;
  while (any && System.currentTimeMillis() < end) {
    any = false;
    for (ChildInfo ci : cs) if (ci.alive()) any = true;
    if (any) {
      try {
        Thread.sleep(50);
      }
      catch (Exception e) {
      }
    }
  }
  for (ChildInfo ci : cs) if (ci.alive()) ci.proc.destroy();
  mgrAct("Manager exit");
  if (autoExportOn) {                                         // last export of today's file (max 4 s)
    try {
      long waitEnd = System.currentTimeMillis() + 4000;       // a periodic export may still be running: let it finish first
      while (xlBusy && System.currentTimeMillis() < waitEnd) Thread.sleep(50);
      if (xlBusy) throw new Exception("periodic export still running");   // never write the same temp file twice
      xlBusy = true;                                          // blocks a new periodic export while the last one runs
      Thread xt = new Thread(new Runnable() {
        public void run() {
          try {
            xlExportDaily(true);
          }
          catch (Exception e) {
          }
          finally {
            xlBusy = false;
          }
        }
      }
      );
      xt.start();
      xt.join(4000);
    }
    catch (Exception e) {
    }
  }
  try {
    if (mgrServer != null) mgrServer.close();
  }
  catch (Exception e) {
  }
}

// =============================================================================
// ARRANGE
// =============================================================================
java.awt.Rectangle mgrWorkArea() {
  return java.awt.GraphicsEnvironment.getLocalGraphicsEnvironment().getMaximumWindowBounds();
}

ArrayList<ChildInfo> mgrShownChildren() {              // windows that are open (the others are hidden: no arranging)
  ArrayList<ChildInfo> r = new ArrayList<ChildInfo>();
  for (ChildInfo ci : mgrChildren()) if (ci.shown) r.add(ci);
  return r;
}

void mgrCascade() {
  java.awt.Rectangle a = mgrWorkArea();
  int i = 0;
  for (ChildInfo ci : mgrShownChildren()) {
    ci.send("ARRANGE|" + (a.x + 30 * i) + "|" + (a.y + 30 * i) + "|0|0");     // natural size
    i++;
  }
}

void mgrTile() {
  ArrayList<ChildInfo> cs = mgrShownChildren();
  int n = cs.size();
  if (n == 0) return;
  java.awt.Rectangle a = mgrWorkArea();
  if (n == 1) {
    cs.get(0).send("ARRANGE|" + a.x + "|" + a.y + "|0|0");                     // natural size
    return;
  }
  int cols = 2;
  int rows = (n + cols - 1) / cols;
  int cw = a.width / cols, ch = a.height / rows;
  for (int i = 0; i < n; i++) {
    cs.get(i).send("ARRANGE|" + (a.x + (i % cols) * cw) + "|" + (a.y + (i / cols) * ch) + "|" + cw + "|" + ch);
  }
}

void mgrSetAllOnTop(boolean on) {
  allOnTop = on;
  surface.setAlwaysOnTop(on);
  for (ChildInfo ci : mgrChildren()) ci.send("TOP|" + (on ? 1 : 0));
}

// =============================================================================
// MENU (AWT menu bar on the manager frame)
// =============================================================================
void mgrHandleMenuCmd(String cmd) {
  mgrAct("Menu: " + mgrCmdText(cmd));
  if      (cmd.equals("ADD"))      mgrSelectBoardsDialog();
  else if (cmd.equals("SAVE"))     mgrChooseFile(true);
  else if (cmd.equals("RECALL"))   mgrChooseFile(false);
  else if (cmd.equals("SAVENAME")) mgrSaveNamedDialog();
  else if (cmd.startsWith("NSETUP:")) mgrPendingLoad = new File(mgrSetupsDir(), cmd.substring(7) + ".msetup");
  else if (cmd.equals("EXIT"))     exit();
  else if (cmd.equals("CASCADE"))  mgrCascade();
  else if (cmd.equals("TILE"))     mgrTile();
  else if (cmd.equals("TOP1"))     mgrSetAllOnTop(true);
  else if (cmd.equals("TOP0"))     mgrSetAllOnTop(false);
  else if (cmd.equals("LOGON"))    for (ChildInfo ci : mgrChildren()) ci.send("LOG|1");
  else if (cmd.equals("LOGOFF"))   for (ChildInfo ci : mgrChildren()) ci.send("LOG|0");
  else if (cmd.equals("SENDTIME")) for (ChildInfo ci : mgrChildren()) ci.send("SENDTIME");
  else if (cmd.equals("OPENLOGS")) mgrOpenLogs();
  else if (cmd.equals("CLOSEALL")) { lastCloseAllMs = millis(); for (ChildInfo ci : mgrChildren()) ci.send("CLOSE"); }
  else if (cmd.equals("OPENALL"))  mgrOpenAllConnected();
  else if (cmd.equals("FRONT"))    { for (ChildInfo ci : mgrChildren()) ci.send("FRONT"); mgrBringToFront(); }
  else if (cmd.equals("INTERVAL")) mgrIntervalDialog();
  else if (cmd.equals("PURGE"))    mgrPurgeDialog();
  else if (cmd.equals("FACTORY"))  mgrFactoryDialog();
  else if (cmd.equals("PLOT1"))    mgrSetPlot(true);
  else if (cmd.equals("PLOT0"))    mgrSetPlot(false);
  else if (cmd.equals("AUTOXL1"))  { autoExportOn = true; lastAutoXlMs = millis(); }
  else if (cmd.equals("AUTOXL0"))  autoExportOn = false;
  else if (cmd.equals("NOTIFY1"))  notifyOn = true;
  else if (cmd.equals("NOTIFY0"))  notifyOn = false;
}

boolean notifyOn = true;
boolean autoPlotPending = false;       // more than one board at start: open the combined plot once the windows are ready
boolean autoExportOn = true;           // periodic Excel export of today's file (on by default; Tools > Auto-export Excel switches it off)
long    lastAutoXlMs = 0;
javax.swing.JCheckBoxMenuItem miAutoXl;
long lastCloseAllMs = -100000;
boolean openAllPending = false;

// open a window for every connected board that has none yet (after "Close all windows" wait until the old ones are gone)
void mgrOpenAllConnected() {
  if (mgrChildren().size() > 0 && millis() - lastCloseAllMs < 8000) {
    openAllPending = true;
    return;
  }
  openAllPending = false;
  ArrayList<String[]> free = mgrSignatureList(true);
  if (free.size() == 0) {
    managerMessage("Open all: no unused connected board found");
    return;
  }
  int room = MAX_DEVICES - mgrChildren().size();
  int n = min(free.size(), room);
  if (n <= 0) {
    managerMessage("Maximum of " + MAX_DEVICES + " devices reached");
    return;
  }
  spawnHidden = true;
  for (int i = 0; i < n; i++) mgrSpawnChild(true, free.get(i)[0], null);
  spawnHidden = false;
  if (free.size() > room) managerMessage(free.size() + " boards found, only " + MAX_DEVICES + " windows are supported");
}
javax.swing.JCheckBoxMenuItem miNotify;
javax.swing.JCheckBoxMenuItem miPlot;

// beep and message when a board stays disconnected for ~10 s
void mgrNotifyCheck() {
  for (ChildInfo ci : mgrChildren()) {
    if (!ci.ready) continue;
    if (ci.connected) {
      ci.wasConnected = true;
      ci.notified = false;
      ci.lostMs = 0;
    } else if (ci.wasConnected) {
      if (ci.lostMs == 0) ci.lostMs = millis();
      if (notifyOn && !ci.notified && millis() - ci.lostMs > 10000) {
        ci.notified = true;
        java.awt.Toolkit.getDefaultToolkit().beep();
        managerMessage("Board lost: " + (ci.dir.length() > 0 ? ci.dir : "#" + (ci.id + 1)) + " (" + ci.com + ") is disconnected");
      }
    }
  }
}

javax.swing.JMenuItem mgrMenuItem(String label, final String cmd) {
  javax.swing.JMenuItem mi = new javax.swing.JMenuItem(label);
  mi.addActionListener(new java.awt.event.ActionListener() {
    public void actionPerformed(java.awt.event.ActionEvent e) {
      menuCmds.add(cmd);
    }
  }
  );
  return mi;
}

// check-box item: the command is sent only when the USER clicks it (setSelected() from the program fires no action)
javax.swing.JCheckBoxMenuItem mgrCheckItem(String label, boolean on, final String cmdOn, final String cmdOff) {
  final javax.swing.JCheckBoxMenuItem ci = new javax.swing.JCheckBoxMenuItem(label, on);
  ci.addActionListener(new java.awt.event.ActionListener() {
    public void actionPerformed(java.awt.event.ActionEvent e) {
      menuCmds.add(ci.isSelected() ? cmdOn : cmdOff);
    }
  }
  );
  return ci;
}

// The menus are Swing pop-up menus opened from a strip drawn at the top of the manager canvas (mgrDrawMenuStrip).
// The native Windows menu bar was not used: on a PC whose keyboard language is Hebrew/Arabic it is built right-to-left
// (items on the right) and Java cannot override that. Swing menus follow ComponentOrientation, set to LEFT_TO_RIGHT here.
void mgrBuildMenu() {
  try {
    javax.swing.JPopupMenu mFile = new javax.swing.JPopupMenu();
    mFile.add(mgrMenuItem("Select boards...", "ADD"));
    mFile.addSeparator();
    mFile.add(mgrMenuItem("Save setup (all windows)...", "SAVE"));
    mFile.add(mgrMenuItem("Recall setup (all windows)...", "RECALL"));
    mFile.add(mgrMenuItem("Save setup as name...", "SAVENAME"));
    mNamed = new javax.swing.JMenu("Recall named setup");
    mNamed.getPopupMenu().setLightWeightPopupEnabled(false);
    mFile.add(mNamed);
    mFile.addSeparator();
    mFile.add(mgrMenuItem("Open log folder", "OPENLOGS"));
    mFile.add(mgrMenuItem("Open all connected", "OPENALL"));
    mFile.add(mgrMenuItem("Close all windows", "CLOSEALL"));
    mFile.addSeparator();
    mFile.add(mgrMenuItem("Exit", "EXIT"));

    javax.swing.JPopupMenu mView = new javax.swing.JPopupMenu();
    miTop = mgrCheckItem("Always on top", false, "TOP1", "TOP0");
    mView.add(miTop);
    miPlot = mgrCheckItem("Combined plot (all boards)", plotOn, "PLOT1", "PLOT0");
    mView.add(miPlot);
    mView.addSeparator();
    mView.add(mgrMenuItem("Cascade", "CASCADE"));
    mView.add(mgrMenuItem("Tile", "TILE"));
    mView.add(mgrMenuItem("Bring all to front", "FRONT"));

    javax.swing.JPopupMenu mTools = new javax.swing.JPopupMenu();
    mTools.add(mgrMenuItem("Start ADC logging (all windows)", "LOGON"));
    mTools.add(mgrMenuItem("Stop ADC logging (all windows)", "LOGOFF"));
    mTools.addSeparator();
    mTools.add(mgrMenuItem("Send time to all", "SENDTIME"));
    mTools.add(mgrMenuItem("Apply interval to all...", "INTERVAL"));
    mTools.add(mgrMenuItem("Factory default all...", "FACTORY"));
    mTools.addSeparator();
    mTools.add(mgrMenuItem("Delete old logs...", "PURGE"));
    mTools.addSeparator();
    miAutoXl = mgrCheckItem("Auto-export Excel (every 1 min)", autoExportOn, "AUTOXL1", "AUTOXL0");
    mTools.add(miAutoXl);
    miNotify = mgrCheckItem("Notify on disconnect", true, "NOTIFY1", "NOTIFY0");
    mTools.add(miNotify);

    mgrPopups = new javax.swing.JPopupMenu[]{ mFile, mView, mTools };
    for (javax.swing.JPopupMenu pm : mgrPopups) {
      pm.setLightWeightPopupEnabled(false);              // the canvas is a heavy-weight component: the menu must be one too
      pm.applyComponentOrientation(java.awt.ComponentOrientation.LEFT_TO_RIGHT);
    }
    mgrMenuFont = new java.awt.Font("Dialog", java.awt.Font.PLAIN, 13);
    for (javax.swing.JPopupMenu pm : mgrPopups) setMenuFontRec(pm, mgrMenuFont);
    surface.setSize(MGR_W, MGR_H + MENU_H);
  }
  catch (Exception e) {
    println("Menu not available: " + e.getMessage());
  }
}
