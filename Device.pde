// =============================================================================
// Device.pde - ONE BOARD WINDOW (this is the former single-device sketch)
// Runs as its own process, started by the manager (see 40ch_ADC_Logger.pde).
// =============================================================================
// =============================================================================
// AnalogLoggerMonitor.pde
// Processing 4.3 + jSerialComm + G4P + grafica
// =============================================================================



// =============================================================================
// CONSTANTS
// =============================================================================
static final int GUI_WIDTH   = 1200;
static final int GUI_HEIGHT  = 800;
// Debug text area geometry (used by the GUI and by the plot tooltip)
static final int DEBUG_X = GUI_WIDTH - 420;
static final int DEBUG_Y = 70;
static final int DEBUG_W = 400;
static final int DEBUG_H = 620;
static final int BAUD        = 19200;
// Setup save / load
static final int    SETUP_BTN_W        = 120;
static final int    SETUP_BTN_GAP      = 10;
static final int    SETUP_VERSION      = 1;
static final String SETUP_DEFAULT_FILE = "default.setup";

// Row Y anchors  (resolved layout chain)
static final int ROW_PORT    = 20;   // port drop + status + send time button
static final int ROW_RANGE   = 80;   // range dropdowns  (closed height = 24)
static final int ROW_ADC0    = 115;  // adcText row 0    (range y+35)
static final int ROW_ADC1    = 145;  // adcText row 1    (range y+65)
static final int ROW_SLIDER  = 175;  // interval slider  (adc1 y+40)
static final int ROW_ALARM   = 255;  // alarm rows       (slider y+70)
static final int ROW_PLOT    = 425;  // plot + legend    (alarm y+80)

// Frame header / footer bytes
static final int HDR0 = 0xFF;
static final int HDR1 = 0xFF;
static final int FRAME_END_CR = '\r';
static final int FRAME_END_LF = '\n';

// Frame R/W identifiers
static final byte RW_READ  = 'R';
static final byte RW_WRITE = 'W';
static final byte RW_ERROR = 'E';   // device -> PC: FF FF 'E' <type of the failed frame> CR LF

// Frame type bytes
static final byte TYPE_ADC       = 0x00;
static final byte TYPE_ALARM     = 0x01;
static final byte TYPE_OUT       = 0x02;
static final byte TYPE_RESET     = 0x03;
static final byte TYPE_HANDSHAKE = '?';
static final byte TYPE_TIME      = 0x05;

// Handshake bytes
static final byte[] HANDSHAKE_REQ = { (byte)0xFF, (byte)0xFF, 'R', '?', '\r', '\n' };

// Sequencer request frames
static final byte[] REQ_ADC   = { (byte)0xFF, (byte)0xFF, 'R', 0x00, '\r', '\n' };
static final byte[] REQ_ALARM = { (byte)0xFF, (byte)0xFF, 'R', 0x01, '\r', '\n' };
static final byte[] REQ_OUT   = { (byte)0xFF, (byte)0xFF, 'R', 0x02, '\r', '\n' };

// Buffer limits
static final int  BUF_MAX_BYTES = 56;   // > 2 x largest frame (28)
static final long BUF_TIMEOUT_MS = 50;   // no longer used for framing (length-based parser); kept for reference

// ADC data validity
static final int  ADC_OVRLD_RAW = 65432;   // raw ADC value the device sends for overload
static final long ADC_STALE_MS  = 3000;    // no ADC frame for this long -> data is "stale"

// Handshake / sequencer timing
static final long HANDSHAKE_TIMEOUT_MS  = 300;  // was 80: a board that resets when the port opens needs time to boot
static final long HANDSHAKE_RESEND_MS   = 120;  // the handshake is sent again every this long until the timeout
static final long HANDSHAKE_ONESHOT_MS  = 1500; // "Add device" / start-up windows: a slow board gets this long to answer
static final long SEQ_INTERVAL_MS       = 200;   // one request per tick
static final long ADC_GUI_MS            = 100;   // refresh the ADC text boxes / range drops at most this often
static final long SCAN_RETRY_MS         = 1000;
static final long MANUAL_RETRY_MS       = 5000;
static final long DISCONNECT_TIMEOUT_MS = 5000;

// =============================================================================
// PLOT
// =============================================================================
static final int PLOT_BUF_SIZE = 400;

// Alarm threshold native-field geometry
static final int ALARM_FIELD_W = 70;
static final int ALARM_FIELD_H = 24;

// out threshold native-field geometry
static final int Out_FIELD_W = 70;
static final int Out_FIELD_H = 24;

// =============================================================================
// STATE ENUM
// =============================================================================
enum CommState {
  AUTO_SCANNING, AUTO_CONNECTED, MANUAL_NOT_CONNECTED, MANUAL_CONNECTED
}

// =============================================================================
// GLOBAL DATA ARRAYS
// =============================================================================
int[]   ADC      = new int[12];   // raw ADC[0..11]
int[]   ALR      = new int[3];    // raw ALARM[0..2]
volatile boolean outCfgRx   = false;   // OUT set-up has been received from the board
volatile boolean alarmCfgRx = false;   // ALARM set-up has been received from the board (the manager shows alarms only then)
int[]   OUT      = new int[4];    // raw OUT[0..3]
float[] floatADC = new float[10];
boolean[] adcOvrld = new boolean[10];   // true = channel reported overload in the last ADC frame
long    lastAdcFrameMs = 0;             // millis() of the last valid ADC frame
long    lastAdcGuiMs   = 0;             // millis() of the last ADC text-box refresh

// =============================================================================
// GUI WIDGETS
// =============================================================================
Font guiFont;
PFont pGuiFont;   // Processing PFont used for native text drawing

GDropList  portDrop;
GLabel     statusField;
GButton    sendTimeButton;
GButton    btnSaveSetup;
GButton    btnLoadSetup;

GDropList[]  rangeDrop  = new GDropList[10];
GLabel[]     RangeLable = new GLabel[10];
GTextField[] adcText    = new GTextField[10];
GLabel       intervalLabel;
GCustomSlider intervalSlider;

GLabel[]    alarmLineLabel     = new GLabel[2];
GDropList[] alarmChannelDrop   = new GDropList[2];
GDropList[] alarmDirectionDrop = new GDropList[2];
GDropList[] alarmHystDrop      = new GDropList[2];

GLabel[]    OutLineLabel     = new GLabel[2];
GDropList[] OutChannelDrop   = new GDropList[2];
GDropList[] OutDirectionDrop = new GDropList[2];
GDropList[] OutHystDrop      = new GDropList[2];
GLabel[]    OutTypeLabel     = new GLabel[2];
GDropList[] OutTypeDrop      = new GDropList[2];

GTextArea debugArea;

GButton btnFactoryMain;

GWindow confirmWin;
GLabel confirmText;
GLabel statusText;
GButton btnEsc;
GButton btnFactoryConfirm;

//Font font18;


// ---------------------------------------------------------------------------
// Native (non-G4P) alarm threshold fields
// ---------------------------------------------------------------------------
String[]  alarmThresholdStr     = { "01.234", "01.234" };  // committed display value
boolean[] alarmThresholdEditing = { false, false };        // is field being edited?
String[]  alarmThresholdEdit    = { "", "" };              // live edit buffer
int[]     alarmThresholdCursor  = { 0, 0 };               // caret position in edit buffer
int[]     alarmFieldX           = new int[2];              // pixel X of each field box
int[]     alarmFieldY           = new int[2];              // pixel Y of each field box

String[]  OutThresholdStr     = { "1.2345", "1.2345" };  // committed display value
boolean[] OutThresholdEditing = { false, false };        // is field being edited?
String[]  OutThresholdEdit    = { "", "" };              // live edit buffer
int[]     OutThresholdCursor  = { 0, 0 };               // caret position in edit buffer
int[]     OutFieldX           = new int[2];              // pixel X of each field box
int[]     OutFieldY           = new int[2];              // pixel Y of each field box

// Plot
GPlot          plot1;
GPointsArray[] plotPoints = new GPointsArray[10];
int            plotIndex  = 0;   // rolling X index
static final String[] LAYER_NAMES = { "l1", "l2", "l3", "l4", "l5", "l6", "l7", "l8", "l9" };
String[]  PlotLegendUser = { "Edit me", "Edit me", "Edit me", "Edit me", "Edit me", "Edit me", "Edit me", "Edit me", "Edit me", "Edit me" };  // committed initial user edited plot lables value
String[]  PlotLegendDefault = PlotLegendUser.clone();   // factory values, captured before any load/edit

// Legend checkboxes (manual, no GCheckbox label colour + user editable ledend)
GCheckbox[] legendCheck = new GCheckbox[10];
int[]       plotColors  = new int[10];
static final String[] LEGEND_NAMES = {
  "A0", "A1", "A2", "A3", "A4", "A5", "A6", "A7", "A8", "A9"
};
static final int LEGEND_BASE_X = 25;
static final int LEGEND_BASE_Y = ROW_PLOT + 305 + 10;  // just below plot outer box
static final int LEGEND_EDIT_MAX_CHARS = 9;
static final int LEGEND_FIELD_W  = 94;   // editable box width in pixels
static final int LEGEND_FIELD_H  = 18;   // editable box height (rows are 20 px apart)
static final int LEGEND_FIELD_DX = 46;   // offset from the checkbox X to the edit box
boolean[] legendEditing = new boolean[10];   // is this field being edited?
static final String LEGEND_FILE = "legend_names.txt";   // saved in the sketch folder
String[]  legendEdit    = new String[10];    // live edit buffer
int[]     legendCursor  = new int[10];       // caret position in buffer
int[]     legendFieldX  = new int[10];       // pixel X of each box
int[]     legendFieldY  = new int[10];       // pixel Y of each box
// =============================================================================
// SERIAL / STATE
// =============================================================================
CommState  commState  = CommState.AUTO_SCANNING;
SerialPort activePort = null;


// Bytes arriving from jSerialComm's background thread land here,
// and are drained on the main/draw thread only.
ConcurrentLinkedQueue<Integer> rxQueue = new ConcurrentLinkedQueue<Integer>();

// Port list (USB only, no Bluetooth)
String[]     portNames   = new String[0];
SerialPort[] portObjects = new SerialPort[0];
int          scanIndex   = 0;
String       manualPortName  = null;  // port chosen by the user in manual mode
String[]     lastPortItems   = null;  // items currently shown in portDrop
String       lastPortSummary = null;  // last port list that was reported in the debug window

// Receive buffer
byte[]  rxBuf        = new byte[64];
int     rxLen        = 0;
long    rxFirstByteMs = 0;
boolean inFrame      = false;

// Last key was ESC (Processing's own ESC-quits behaviour is suppressed in keyPressed)
boolean escPressed = false;

// Timing
long    lastSeqMs          = 0;
long    lastRxMs           = 0;
long    lastScanAttemptMs  = 0;
boolean awaitingHandshake  = false;
long    handshakeSentMs    = 0;

// Sequencer
int     seqStep         = 0;   // 0=ADC, 1=ALARM, 2=OUT
ArrayList<byte[]> guiFrameQueue = new ArrayList<byte[]>();   // frames waiting to be sent to the device

// Files chosen in the Save / Load dialogs. The dialog runs on another thread,
// so the work is done later in draw().
volatile File pendingSaveFile = null;
volatile File pendingLoadFile = null;

// Slider
String[] intervalLabels = {
  "1", "2", "3", "4", "5", "6", "10", "15", "30", "60",
  "120", "180", "240", "300", "360", "600", "900", "1200", "1800"
};
int intervalSeconds = 2;

// Plot update timer
long lastPlotUpdateMs = 0;
volatile boolean plotVisDirty = true;   // true = plot layers must be refreshed from plotPoints[]
long lastRotationCheckMs = 0;

// =============================================================================
// LOGGING
// =============================================================================
volatile PrintWriter sysLog     = null;     // volatile: closed by exit() while other threads may still log
volatile PrintWriter adcLog     = null;
String      sysLogPath = "";
String      adcLogPath = "";
int         sysLogMonth = -1;
int         adcLogDay   = -1;
boolean     firstConnection = false;

// --- ADC data logging on/off + user file-name prefix --------------------------
// Checkbox ON  = logging active, name field locked.
// Checkbox OFF = no ADC logging, name field editable.
// File name = <prefix>_DD-MM-YYYY.log  (prefix: 1..LOG_NAME_MAX chars, A-Z a-z 0-9 _ -)
static final int    LOG_NAME_MAX     = 12;
static final String LOG_NAME_DEFAULT = "ADC-DATA";
GCheckbox   chkLog;
// name field is a native (sketch-drawn) field like the legend/alarm fields: G4P's GTextField
// crashes (NullPointerException in keyEvent/pre) when its text is changed while it has a caret.
static final int LOG_FIELD_W = 150, LOG_FIELD_H = 24;
int         logFieldX = 0, logFieldY = 0;
boolean     logNameEditing = false;
String      logNameEdit    = "";
int         logNameCursor  = 0;
String      logPrefix       = LOG_NAME_DEFAULT;
long        adcLogRetryMs   = 0;          // last attempt to re-open a log that failed to open
boolean     adcLogEnabled   = true;       // default ON = same behaviour as before

// Debug buffer (ring, 100 entries)
ArrayList<String> debugMessages = new ArrayList<String>();
static final int  DEBUG_BUF_SIZE = 100;

volatile boolean debugAreaDirty   = false;
String           debugAreaPending = "";

// =============================
// Calander
//==============================
Calendar c  = Calendar.getInstance();
int      hh = c.get(Calendar.HOUR_OF_DAY);
int      mm = c.get(Calendar.MINUTE);
int      ss = c.get(Calendar.SECOND);
int      YY = c.get(Calendar.YEAR)-(int)((c.get(Calendar.YEAR)/100))*100;  // take only last 2 digits
int      MM = c.get(Calendar.MONTH)+1;
int      DD = c.get(Calendar.DAY_OF_MONTH);


// =============================================================================
// SETUP
// =============================================================================
// -----------------------------------------------------------------------------
// WINDOW ZOOM: the whole GUI is laid out on a fixed VIRT_W x VIRT_H canvas.
// The window is resizable; the canvas is scaled uniformly (aspect ratio kept,
// letterbox bars fill the rest) and mouse coordinates are mapped back to the
// virtual canvas so G4P, grafica and the native fields all keep working.
// -----------------------------------------------------------------------------
static final int VIRT_W = 1200;
static final int VIRT_H = 800;
static final int MIN_WIN_W = 600;     // smallest window (content area)
static final int MIN_WIN_H = 400;
float zoomS = 1, zoomOffX = 0, zoomOffY = 0;

void updateScale() {
  zoomS    = max(0.1, min(width / (float) VIRT_W, height / (float) VIRT_H));
  zoomOffX = (width  - VIRT_W * zoomS) / 2f;
  zoomOffY = (height - VIRT_H * zoomS) / 2f;
}

// Window -> virtual coordinates for every mouse event (G4P and sketch alike)
@Override
public void handleMouseEvent(MouseEvent e) {
  if (!isChild) {
    super.handleMouseEvent(e);
    return;
  }
  updateScale();
  int vx = round((e.getX() - zoomOffX) / zoomS);
  int vy = round((e.getY() - zoomOffY) / zoomS);
  int a = e.getAction();
  MouseEvent m = new MouseEvent(e.getNative(), e.getMillis(), a, e.getModifiers(), vx, vy, e.getButton(), e.getCount());
  // Java only sends a CLICK when the mouse did not move at all between press and release, so a
  // slightly shaky hand makes G4P buttons/checkboxes ignore the click. Java's own CLICK is
  // therefore dropped and a CLICK is generated on release when the pointer moved <= CLICK_TOL_PX.
  if (a == MouseEvent.PRESS) {
    clickPressX = vx;
    clickPressY = vy;
    super.handleMouseEvent(m);
  } else if (a == MouseEvent.CLICK) {
    // ignored: generated below
  } else if (a == MouseEvent.RELEASE) {
    super.handleMouseEvent(m);
    if (e.getButton() == LEFT && abs(vx - clickPressX) <= CLICK_TOL_PX && abs(vy - clickPressY) <= CLICK_TOL_PX) {
      super.handleMouseEvent(new MouseEvent(e.getNative(), e.getMillis(), MouseEvent.CLICK, e.getModifiers(), vx, vy, e.getButton(), 1));
    }
  } else {
    super.handleMouseEvent(m);
  }
}
static final int CLICK_TOL_PX = 8;      // virtual pixels
int clickPressX = 0, clickPressY = 0;

// -----------------------------------------------------------------------------
// RESIZE GRIP (bottom-right corner). Native window resizing is switched off; the user
// resizes by dragging the three-line grip drawn in the bottom-right corner. The window
// follows the cursor and keeps the VIRT_W:VIRT_H aspect ratio at every step.
// Drawing is paused BEFORE the first resize and resumed on mouse release, because
// resizing while the draw thread renders can freeze Java's Windows buffer
// (NullPointerException in PSurfaceAWT.render -> frozen window).
// NOTE: draw() also runs the data path (serial, polling, sampling, logging), so a drag timer runs
// devicePump() while the thread is parked (startDragPump), otherwise samples would be missing.
// -----------------------------------------------------------------------------
static final int GRIP_SIZE = 24;       // hit area in window pixels
volatile boolean gripDragging = false;

boolean onGrip(java.awt.Canvas cv, int x, int y) {
  return x >= cv.getWidth() - GRIP_SIZE && y >= cv.getHeight() - GRIP_SIZE;
}

// Is the animation (draw) thread parked, i.e. safe to resize? (null / ended thread counts as parked)
boolean drawParked() {
  try {
    java.lang.reflect.Field f = processing.core.PSurfaceNone.class.getDeclaredField("thread");
    f.setAccessible(true);
    Thread t = (Thread) f.get(surface);
    return t == null || t.getState() == Thread.State.WAITING || t.getState() == Thread.State.TERMINATED;
  }
  catch (Exception e) {
    return false;
  }
}

// Wait (max 1.5 s) until the draw thread is really parked, so nothing is resized mid-frame.
// (Was 150 ms: with several windows running, a frame can take longer, the resize then started while the
// draw thread was still rendering -> NullPointerException in PSurfaceAWT.render -> window stopped responding.)
// Returns false if the thread did not park in time: the caller must NOT resize then.
boolean waitDrawParked() {
  long end = System.currentTimeMillis() + 1500;
  try {
    while (!drawParked() && System.currentTimeMillis() < end) Thread.sleep(2);
  }
  catch (Exception e) {
  }
  return drawParked();
}

// Safety net: if the draw thread ever dies (render error), rebuild the canvas buffers and restart it,
// so a window can never stay frozen until it is closed and reopened.
void startRenderWatchdog() {
  java.util.Timer tm = new java.util.Timer(true);
  tm.schedule(new java.util.TimerTask() {
    public void run() {
      renderWatchdogCheck();
    }
  }
  , 2000, 1000);
}

void renderWatchdogCheck() {
  if (!devReady || exiting || gripDragging) return;
  try {
    java.lang.reflect.Field f = processing.core.PSurfaceNone.class.getDeclaredField("thread");
    f.setAccessible(true);
    Thread t = (Thread) f.get(surface);
    if (t == null || t.getState() != Thread.State.TERMINATED) return;
    println("Draw thread has stopped (render error): restarting it");
    java.awt.EventQueue.invokeLater(new Runnable() {
      public void run() {
        try {
          Object nat = surface.getNative();
          if (nat instanceof java.awt.Canvas) ((java.awt.Canvas) nat).createBufferStrategy(2);   // fresh buffers
        }
        catch (Exception e) {
          println("Watchdog: cannot rebuild buffers: " + e);
        }
        try {
          java.lang.reflect.Field f2 = processing.core.PSurfaceNone.class.getDeclaredField("thread");
          f2.setAccessible(true);
          f2.set(surface, null);
          surface.startThread();
          logDebug("Window rendering was restarted after a render error");
        }
        catch (Exception e) {
          println("Watchdog: cannot restart draw thread: " + e);
        }
      }
    }
    );
  }
  catch (Exception e) {
    println("Watchdog: " + e);
  }
}

void installResizeGrip() {
  try {
    Object nat = surface.getNative();
    if (!(nat instanceof java.awt.Canvas)) return;
    final java.awt.Canvas cv = (java.awt.Canvas) nat;
    cv.addMouseListener(new java.awt.event.MouseAdapter() {
      public void mousePressed(java.awt.event.MouseEvent e) {
        if (e.getButton() == java.awt.event.MouseEvent.BUTTON1 && onGrip(cv, e.getX(), e.getY())) {
          gripDragging = true;
          surface.pauseThread();
          waitDrawParked();
          startDragPump();                     // keep polling / sampling / logging while draw() is parked
        }
      }
      public void mouseReleased(java.awt.event.MouseEvent e) {
        if (gripDragging) {
          gripDragging = false;
          stopDragPump();
          lastRxMs = millis();                 // polling was paused while dragging: do not treat the silence as a lost board
          lastSeqMs = millis();
          surface.resumeThread();
        }
      }
    });
    cv.addMouseMotionListener(new java.awt.event.MouseMotionAdapter() {
      public void mouseDragged(java.awt.event.MouseEvent e) {
        if (!gripDragging) return;
        if (!drawParked()) return;              // draw thread still busy: skip this mouse step, the next one resizes
        float cx = e.getX() + GRIP_SIZE / 2f, cy = e.getY() + GRIP_SIZE / 2f;   // cursor = new bottom-right corner
        int nw = round((cx + cy * VIRT_W / (float) VIRT_H) / 2f);
        java.awt.Rectangle sb = java.awt.GraphicsEnvironment.getLocalGraphicsEnvironment().getMaximumWindowBounds();
        nw = max(MIN_WIN_W, min(nw, min(sb.width - 20, round((sb.height - 60) * VIRT_W / (float) VIRT_H))));
        int nh = round(nw * VIRT_H / (float) VIRT_W);
        if (abs(nw - width) > 1 || abs(nh - height) > 1) applyWindowSize(nw, nh);
      }
      public void mouseMoved(java.awt.event.MouseEvent e) {
        cv.setCursor(java.awt.Cursor.getPredefinedCursor(
          onGrip(cv, e.getX(), e.getY()) ? java.awt.Cursor.SE_RESIZE_CURSOR : java.awt.Cursor.DEFAULT_CURSOR));
      }
    });
  } catch (Exception ex) { /* without the grip the window simply keeps its fixed size */ }
}

// three diagonal lines in the bottom-right corner (virtual coordinates; canvas fills the window)
void drawResizeGrip() {
  stroke(120);
  strokeWeight(1.5);
  for (int i = 1; i <= 3; i++) line(VIRT_W - 6 * i - 3, VIRT_H - 4, VIRT_W - 4, VIRT_H - 6 * i - 3);
  strokeWeight(1);
}

void deviceSetup() {
  surface.setResizable(false);          // resizing is done with the corner grip only
  installResizeGrip();
  frameRate(30); //Caution: your serial code runs inside draw(), and its timing limits are tight (BUF_TIMEOUT_MS = 50, HANDSHAKE_TIMEOUT_MS = 80). At 30 fps the drain interval is about 33 ms, which is still inside them.
  background(240);

  guiFont  = new Font("Arial", Font.PLAIN, 16);
  pGuiFont = createFont("Arial", 14, true);

  G4P.setGlobalColorScheme(GCScheme.BLUE_SCHEME);
  G4P.setDisplayFont("Arial", Font.PLAIN, 16);

  buildGUI();
  initPlotColors();
  initPlot();

  // The device folder (and so the SYS log) is only known after the first handshake.
  // Until then logSys() keeps its lines in memory; openSysLog() writes them out.
  String ow = System.getProperty("adc.owned", "");
  if (ow.length() > 0) for (String x : ow.split(",")) if (x.length() > 0) ownedByOthers.add(x);
  startNick       = System.getProperty("adc.nick", "");            // restored from the last session
  startNickSerial = System.getProperty("adc.nickserial", "");
  String ss0 = System.getProperty("adc.setup", "");
  if (ss0.length() > 0) startSetupText = urlDec(ss0);
  String sp0 = System.getProperty("adc.port", "");
  if (sp0.length() > 0) scanOnly = sp0;
  logDebug("SYSTEM START");
  logSys("SYSTEM START (window " + (winId + 1) + ")");
  updatePortList();
  scanTarget = portObjects.length;      // used by "Add device" (one pass over the ports present now)

  commState = CommState.AUTO_SCANNING;
  updateStatusLabel();
  startHidden = "1".equals(System.getProperty("adc.hidden"));
  ipcStart();                           // connect to the manager
  installCloseHide();
  startRenderWatchdog();
  devReady = true;
}

// =============================================================================
// DRAW
// =============================================================================
void deviceDraw() {
  processManagerRequests();
  if (!visInit && frameCount >= 4) {                    // Processing shows the window after setup(): hide it a few frames later
    visInit = true;
    if (startHidden) applyVisible(false);
  }
  // Apply any pending debug text update (must be on draw thread)
  if (debugAreaDirty) {
    debugAreaDirty = false;
    debugArea.setText(debugAreaPending);
  }

  // Save / Load setup chosen in the file dialogs (done here, on the draw thread)
  if (pendingSaveFile != null) {
    File sf = pendingSaveFile;
    pendingSaveFile = null;
    saveSetup(sf);
  }
  if (pendingLoadFile != null) {
    File lf = pendingLoadFile;
    pendingLoadFile = null;
    loadSetup(lf);
  }

  background(60);                       // letterbox bars
  updateScale();
  translate(zoomOffX, zoomOffY);        // matrix is reset every frame; G4P draws after draw() with this transform
  scale(zoomS);
  noStroke();
  fill(240);
  rect(0, 0, VIRT_W, VIRT_H);           // virtual canvas background
  drawResizeGrip();
  noStroke();
  textSize(16);
  fill(0, 0, 95);
  text("COM port:", 20, ROW_PORT);
  text("Name:", 300, ROW_PORT + 22);

  // Native alarm threshold fields — drawn before G4P widgets paint over
  drawAlarmThresholdFields();

  // Native Out threshold fields — drawn before G4P widgets paint over
  drawOutThresholdFields();

  // Coloured channel markers next to ADC text fields
  drawADCMarkers();

  // Legend coloured text next to checkboxes
  drawLegendLabels();
  drawLegendEditFields();
  drawLogNameHint();
  drawLogNameField();
  drawNickField();
  // Draw plot
  if (plot1 != null) {
    if (plotVisDirty) {
      plotVisDirty = false;
      updatePlotVisibility();
    }
    plot1.beginDraw();
    plot1.drawBackground();
    plot1.drawBox();
    plot1.drawXAxis();
    plot1.drawYAxis();
    plot1.drawTitle();
    plot1.drawGridLines(GPlot.BOTH);
    plot1.drawLines();
    //    plot1.drawPoints(); //draws one ellipse per point (10 × 400) every frame, at size 1 px. That is almost invisible next to the line already drawn through them.
    plot1.endDraw();
    drawPlotLabels();           // own tooltip: flips left near the debug panel
  }

  // Data path (serial, polling, sampling, log, manager data). Also run by the drag timer while the draw
  // thread is parked for a window resize - see devicePump().
  synchronized (pumpLock) {
    devicePump();
  }
}  // end DRAW

// -----------------------------------------------------------------------------
// DATA PATH, no drawing: serial bytes -> frames, polling (communication state machine), the sampling timer
// (local plot, ADC log, data for the manager's combined plot) and the status line for the manager.
// It runs in draw() every frame. While the window is resized by the grip, draw() is parked (see the notes at
// the resize grip), so a drag timer calls it instead: otherwise the board is not polled, no sample is taken and
// the local plot, the log file and the manager's plot all get a gap for as long as the mouse button is held.
// pumpLock keeps the draw thread and the drag timer from running it at the same time.
// -----------------------------------------------------------------------------
final Object pumpLock = new Object();

void devicePump() {
  sendStateIfDue();
  // ORDER MATTERS: the queue is drained BEFORE runCommStateMachine() checks any response
  // timeout, so replies that arrived while draw() was stalled (window drag etc.) are processed first.
  // Serial bytes are drained here (draw thread or drag timer, never jSerialComm's own thread):
  // this removes the race with mousePressed()/keyPressed() and G4P's own internal state.
  Integer b;
  while ((b = rxQueue.poll()) != null) {
    receiveByte(b);
  }

  // Communication state machine
  runCommStateMachine();

  // Sync interval from slider every frame
  applyIntervalFromSlider();

  long now = millis();

  // Log rotation check (before sampling: the first sample of a new day goes to the new file)
  if (now - lastRotationCheckMs >= 1000) {
    lastRotationCheckMs = now;
    checkLogRotation();
  }

  // Plot update timer
  if (now - lastPlotUpdateMs >= (long)(intervalSeconds * 1000L)) {
    lastPlotUpdateMs = now;
    appendPlotSample();
    appendAdcLog();
    sendPlotSample();
  }
}

java.util.Timer dragPumpTimer = null;

void startDragPump() {
  stopDragPump();
  dragPumpTimer = new java.util.Timer("drag-pump", true);
  dragPumpTimer.schedule(new java.util.TimerTask() {
    public void run() {
      try {
        synchronized (pumpLock) {
          if (gripDragging && !exiting) devicePump();
        }
      }
      catch (Throwable t) {
        println("Drag pump error: " + t);
      }
    }
  }
  , 30, 30);
}

void stopDragPump() {
  java.util.Timer t = dragPumpTimer;
  dragPumpTimer = null;
  if (t != null) t.cancel();
}

// =============================================================================
// GUI CONSTRUCTION
// =============================================================================
void buildGUI() {
  // --- PORT DROP ---
  portDrop = new GDropList(this, 20, ROW_PORT+5, 100, 220, 9);
  portDrop.setItems(new String[]{ "AUTO" }, 0);
  portDrop.setFont(guiFont);
  portDrop.addEventHandler(this, "handlePortDropEvents");

  // --- STATUS LABEL ---
  statusField = new GLabel(this, 140, ROW_PORT+5, 150, 24);
  statusField.setText("Searching");
  statusField.setFont(guiFont);

  // --- SEND TIME BUTTON ---
  sendTimeButton = new GButton(this, GUI_WIDTH - 150, ROW_PORT, 110, 30);
  sendTimeButton.setText("SEND TIME");
  sendTimeButton.setFont(guiFont);
  sendTimeButton.addEventHandler(this, "handleSendTimeButtonEvents");

  // --- SAVE SETUP / LOAD SETUP (left of SEND TIME) ---
  btnSaveSetup = new GButton(this, GUI_WIDTH - 160 - SETUP_BTN_GAP - SETUP_BTN_W, ROW_PORT, SETUP_BTN_W, 30);
  btnSaveSetup.setText("SAVE SETUP");
  btnSaveSetup.setFont(guiFont);
  btnSaveSetup.addEventHandler(this, "handleSaveSetupButtonEvents");

  btnLoadSetup = new GButton(this, GUI_WIDTH - 160 - 2 * (SETUP_BTN_GAP + SETUP_BTN_W), ROW_PORT, SETUP_BTN_W, 30);
  btnLoadSetup.setText("LOAD SETUP");
  btnLoadSetup.setFont(guiFont);
  btnLoadSetup.addEventHandler(this, "handleLoadSetupButtonEvents");

  // Factory Default button
  btnFactoryMain = new GButton(this, VIRT_W - 170, VIRT_H - 97, 130, 30);   // height 30 = same as SAVE SETUP; centred on the LOG row
  btnFactoryMain.setText("Factory Default");
  btnFactoryMain.setFont(guiFont);
  btnFactoryMain.addEventHandler(this, "mainFactoryButtonClicked");

  // --- LOG ON/OFF CHECKBOX + FILE NAME PREFIX (left of Factory Default, below debug area) ---
  chkLog = new GCheckbox(this, DEBUG_X, VIRT_H - 94, 62, 24);
  chkLog.setText("LOG");
  chkLog.setFont(guiFont);
  chkLog.setSelected(adcLogEnabled);
  chkLog.addEventHandler(this, "handleLogCheckEvents");

  logFieldX = DEBUG_X + 70;                         // native name field (drawn in drawLogNameField)
  logFieldY = VIRT_H - 94;


  // --- DEBUG AREA ---
  debugArea = new GTextArea(this, DEBUG_X, DEBUG_Y, DEBUG_W, DEBUG_H, G4P.SCROLLBARS_VERTICAL_ONLY);
  debugArea.setFont(guiFont);
  debugArea.setOpaque(true);
  debugArea.setTextEditEnabled(false);   // it's a log view, not user-editable

  // --- RANGE DROPDOWNS ---
  String[] rangeItems = { "AUTO", "6V", "60V" };
  for (int i = 0; i < 10; i++) {
    int x = 20 + i * 73;
    RangeLable[i] =new GLabel(this, x+10, ROW_RANGE-22, 50, 20);
    RangeLable[i].setText("A(" + (i) + ")");
    RangeLable[i].setFont(guiFont);

    rangeDrop[i] = new GDropList(this, x, ROW_RANGE, 60, 80, 3);
    rangeDrop[i].setItems(rangeItems, 0);
    rangeDrop[i].setFont(guiFont);
    rangeDrop[i].addEventHandler(this, "handleRangeDropEvents");
  }

  // --- ADC TEXT FIELDS (2 rows × 5 columns) ---
  for (int i = 0; i < 5; i++) {
    int x    = 40 + i * 145;
    int idx0 = i * 2;
    int idx1 = i * 2 + 1;

    adcText[idx0] = new GTextField(this, x, ROW_ADC0, 95, 24);
    adcText[idx0].setText("A(" + idx0 + ")=0.0000");
    adcText[idx0].setTextEditEnabled(false);
    adcText[idx0].setFont(guiFont);

    adcText[idx1] = new GTextField(this, x, ROW_ADC1, 95, 24);
    adcText[idx1].setText("A(" + idx1 + ")=0.0000");
    adcText[idx1].setTextEditEnabled(false);
    adcText[idx1].setFont(guiFont);
  }

  // --- INTERVAL SLIDER ---
  intervalLabel = new GLabel(this, 20, ROW_SLIDER + 17, 200, 24);
  intervalLabel.setText("Time interval (Sec.):");
  intervalLabel.setFont(guiFont);

  intervalSlider = new GCustomSlider(this, 170, ROW_SLIDER, 580, 60, null);
  intervalSlider.setLimits(1, 0, intervalLabels.length - 1);
  intervalSlider.setNbrTicks(intervalLabels.length);
  intervalSlider.setTickLabels(intervalLabels);
  intervalSlider.setShowValue(false);
  intervalSlider.addEventHandler(this, "handleIntervalSliderEvents");

  // --- ALARM GUI ---
  buildAlarmGUI();

  // --- Out GUI ---
  buildOutGUI();

  // --- LEGEND CHECKBOXES ---
  buildLegendCheckboxes();
}

void buildAlarmGUI() {
  String[] channelItems   = { "A[0]", "A[1]", "A[2]", "A[3]", "A[4]", "A[5]", "A[6]", "A[7]", "A[8]", "A[9]" };
  String[] directionItems = { "above", "below" };
  String[] hystItems      = { "3.0V", "0.8V", "0.2V", "0.05V", "0.01V" };

  for (int i = 0; i < 2; i++) {
    int y = ROW_ALARM + i * 35;

    alarmLineLabel[i] = new GLabel(this, 20, y, 130, 24);
    alarmLineLabel[i].setText("Set ALARM(" + (i + 1) + ") if");
    alarmLineLabel[i].setFont(guiFont);

    alarmChannelDrop[i] = new GDropList(this, 155, y, 80, 240, 10);
    alarmChannelDrop[i].setItems(channelItems, 0);
    alarmChannelDrop[i].setFont(guiFont);
    alarmChannelDrop[i].addEventHandler(this, "handleAlarmChannelEvents");

    alarmDirectionDrop[i] = new GDropList(this, 245, y, 80, 85, 2);
    alarmDirectionDrop[i].setItems(directionItems, 0);
    alarmDirectionDrop[i].setFont(guiFont);
    alarmDirectionDrop[i].addEventHandler(this, "handleAlarmDirectionEvents");

    // Store position for native drawing — no G4P widget here
    alarmFieldX[i] = 335;
    alarmFieldY[i] = y-1;

    GLabel withLabel = new GLabel(this, 415, y, 140, 24);
    withLabel.setText("with hysteresis of");
    withLabel.setFont(guiFont);

    alarmHystDrop[i] = new GDropList(this, 560, y, 90, 140, 5);
    alarmHystDrop[i].setItems(hystItems, 1);
    alarmHystDrop[i].setFont(guiFont);
    alarmHystDrop[i].addEventHandler(this, "handleAlarmHystEvents");
  }
}

void buildOutGUI() {
  String[] channelItems   = { "A[0]", "A[1]", "A[2]", "A[3]", "A[4]", "A[5]", "A[6]", "A[7]", "A[8]", "A[9]" };
  String[] directionItems = { "above", "below" };
  String[] OuthystItems      = { "0.16V", "0.5V", "1.6V", "5V", "16V" };
  String[] TypeItems      = { "0-5V", "On/Off", "PWM", "D/A 0-5V" };

  for (int i = 0; i < 2; i++) {
    int y = (ROW_ALARM+80) + i * 35;

    OutLineLabel[i] = new GLabel(this, 20, y, 130, 24);
    OutLineLabel[i].setText("Set Out(" + (i + 1) + ") if");
    OutLineLabel[i].setFont(guiFont);

    OutChannelDrop[i] = new GDropList(this, 120, y, 55, 240, 10);
    OutChannelDrop[i].setItems(channelItems, 0);
    OutChannelDrop[i].setFont(guiFont);
    OutChannelDrop[i].addEventHandler(this, "handleOutChannelEvents");

    OutDirectionDrop[i] = new GDropList(this, 185, y, 70, 85, 2);
    OutDirectionDrop[i].setItems(directionItems, 0);
    OutDirectionDrop[i].setFont(guiFont);
    OutDirectionDrop[i].addEventHandler(this, "handleOutDirectionEvents");

    // Store position for native drawing — no G4P widget here
    OutFieldX[i] = 265;
    OutFieldY[i] = y-1;

    GLabel withLabel = new GLabel(this, 345, y, 140, 24);
    withLabel.setText("with hysteresis of");
    withLabel.setFont(guiFont);

    OutHystDrop[i] = new GDropList(this, 480, y, 60, 140, 5);
    OutHystDrop[i].setItems(OuthystItems, 2);
    OutHystDrop[i].setFont(guiFont);
    OutHystDrop[i].addEventHandler(this, "handleOutHystEvents");

    OutTypeLabel[i] = new GLabel(this, 545, y, 130, 24);
    OutTypeLabel[i].setText("and Out Type of");
    OutTypeLabel[i].setFont(guiFont);

    OutTypeDrop[i] = new GDropList(this, 675, y, 80, 140, 5);
    OutTypeDrop[i].setItems(TypeItems, 0);
    OutTypeDrop[i].setFont(guiFont);
    OutTypeDrop[i].addEventHandler(this, "handleOutTypeEvents");
  }
}

void buildLegendCheckboxes() {
  int baseY = LEGEND_BASE_Y;
  for (int i = 0; i < 10; i++) {
    //    int col = i % 5;
    //    int row = i / 5;
    int x   = LEGEND_BASE_X + (i&0xFFFE) * 73;
    int y   = baseY + (i&0x01)*20 ;
    legendCheck[i] = new GCheckbox(this, x, y, 20, 20);
    legendCheck[i].setSelected(true);
    legendCheck[i].addEventHandler(this, "handleLegendCheckEvents");
    legendFieldX[i] = x + LEGEND_FIELD_DX;
    legendFieldY[i] = y + 1;
    legendEdit[i]   = "";
  }
}

// =============================================================================
// NATIVE ALARM THRESHOLD FIELD — DRAW
// =============================================================================
void drawAlarmThresholdFields() {
  textFont(pGuiFont);
  textAlign(LEFT, CENTER);

  for (int i = 0; i < 2; i++) {
    boolean editing = alarmThresholdEditing[i];
    String  display = editing ? alarmThresholdEdit[i] : alarmThresholdStr[i];

    // Box background + border
    fill(255);
    strokeWeight(editing ? 2 : 1);
    stroke(editing ? color(30, 100, 220) : color(130, 130, 160));
    rect(alarmFieldX[i], alarmFieldY[i], ALARM_FIELD_W, ALARM_FIELD_H, 2);

    // Text — fixed vertical centre, never recalculated by a layout engine
    fill(0);
    noStroke();
    float textY = alarmFieldY[i] + ALARM_FIELD_H * 0.5f;
    text(display, alarmFieldX[i] + 4, textY);

    // Blinking cursor
    if (editing) {
      int    clamped = min(alarmThresholdCursor[i], display.length());
      float  tw      = textWidth(display.substring(0, clamped));
      int    cx      = alarmFieldX[i] + 4 + (int)tw;
      stroke(0);
      strokeWeight(1);
      line(cx, alarmFieldY[i] + 4, cx, alarmFieldY[i] + ALARM_FIELD_H - 4);
    }
  }

  // Restore Processing defaults so other drawing is unaffected
  textAlign(LEFT, BASELINE);
  strokeWeight(1);
}

// =============================================================================
// NATIVE ALARM THRESHOLD FIELD — MOUSE
// =============================================================================
void mousePressed() {
  if (!isChild) {
    mgrMousePressed();
    return;
  }
  for (int i = 0; i < 2; i++) {
    boolean hit = (mouseX >= alarmFieldX[i] &&
      mouseX <= alarmFieldX[i] + ALARM_FIELD_W &&
      mouseY >= alarmFieldY[i] &&
      mouseY <= alarmFieldY[i] + ALARM_FIELD_H);
    if (hit) {
      // Start editing this field (only once: a click inside an active field must keep the typed text)
      if (!alarmThresholdEditing[i]) {
        alarmThresholdEditing[i] = true;
        alarmThresholdEdit[i]    = alarmThresholdStr[i];
        alarmThresholdCursor[i]  = alarmThresholdEdit[i].length();
      }
    } else {
      // Commit if we were editing and clicked away
      if (alarmThresholdEditing[i]) {
        alarmThresholdEditing[i] = false;
        commitAlarmThreshold(i);
      }
    }
  }
  for (int i = 0; i < 2; i++) {
    boolean hit = (mouseX >= OutFieldX[i] &&
      mouseX <= OutFieldX[i] + Out_FIELD_W &&
      mouseY >= OutFieldY[i] &&
      mouseY <= OutFieldY[i] + Out_FIELD_H);
    if (hit) {
      // Start editing this field (only once: a click inside an active field must keep the typed text)
      if (!OutThresholdEditing[i]) {
        OutThresholdEditing[i] = true;
        OutThresholdEdit[i]    = OutThresholdStr[i];
        OutThresholdCursor[i]  = OutThresholdEdit[i].length();
      }
    } else {
      // Commit if we were editing and clicked away
      if (OutThresholdEditing[i]) {
        OutThresholdEditing[i] = false;
        commitOutThreshold(i);
      }
    }
  }
  for (int i = 0; i < 10; i++) {
    boolean hit = (mouseX >= legendFieldX[i] &&
      mouseX <= legendFieldX[i] + LEGEND_FIELD_W &&
      mouseY >= legendFieldY[i] &&
      mouseY <= legendFieldY[i] + LEGEND_FIELD_H);
    if (hit) {
      if (!legendEditing[i]) {              // only start once
        legendEditing[i] = true;
        legendEdit[i]    = PlotLegendUser[i];
        legendCursor[i]  = legendEdit[i].length();
      }
    } else if (legendEditing[i]) {          // clicked elsewhere -> commit
      legendEditing[i] = false;
      commitLegendUser(i);
    }
  }
  // log file name: editable only while logging is OFF
  boolean logHit = (!adcLogEnabled && mouseX >= logFieldX && mouseX <= logFieldX + LOG_FIELD_W &&
    mouseY >= logFieldY && mouseY <= logFieldY + LOG_FIELD_H);
  if (logHit) {
    if (!logNameEditing) {
      logNameEditing = true;
      logNameEdit    = logPrefix;
      logNameCursor  = logNameEdit.length();
    }
  } else if (logNameEditing) {
    logNameEditing = false;
    commitLogName();
  }
  // device nickname: editable once the board is known
  boolean nickHit = (deviceSerial != null && mouseX >= nickX && mouseX <= nickX + NICK_W &&
    mouseY >= nickY && mouseY <= nickY + NICK_H);
  if (nickHit) {
    if (!nickEditing) {
      nickEditing = true;
      nickEdit    = nickname;
      nickCursor  = nickEdit.length();
    }
  } else if (nickEditing) {
    nickEditing = false;
    commitNickname();
  }
}

// =============================================================================
// NATIVE ALARM THRESHOLD FIELD — KEYBOARD
// =============================================================================
void keyPressed() {
  if (!isChild) {                       // manager window: ESC must not close everything
    if (key == ESC) key = 0;
    return;
  }
  // ESC must never quit the logger. Remember it, then hide it from Processing.
  escPressed = (key == ESC);
  if (escPressed) key = 0;

  for (int i = 0; i < 2; i++) {
    if (!alarmThresholdEditing[i]) continue;

    if (key == ENTER || key == RETURN) {
      alarmThresholdEditing[i] = false;
      commitAlarmThreshold(i);
    } else if (escPressed) {
      // Discard edit
      alarmThresholdEditing[i] = false;
      alarmThresholdEdit[i]    = alarmThresholdStr[i];
    } else if (key == BACKSPACE) {
      if (alarmThresholdCursor[i] > 0) {
        String s = alarmThresholdEdit[i];
        alarmThresholdEdit[i] = s.substring(0, alarmThresholdCursor[i] - 1)
          + s.substring(alarmThresholdCursor[i]);
        alarmThresholdCursor[i]--;
      }
    } else if (key == DELETE) {
      String s = alarmThresholdEdit[i];
      if (alarmThresholdCursor[i] < s.length()) {
        alarmThresholdEdit[i] = s.substring(0, alarmThresholdCursor[i])
          + s.substring(alarmThresholdCursor[i] + 1);
      }
    } else if (keyCode == LEFT) {
      if (alarmThresholdCursor[i] > 0) alarmThresholdCursor[i]--;
    } else if (keyCode == RIGHT) {
      if (alarmThresholdCursor[i] < alarmThresholdEdit[i].length())
        alarmThresholdCursor[i]++;
    } else if (keyCode == java.awt.event.KeyEvent.VK_HOME) {
      alarmThresholdCursor[i] = 0;
    } else if (keyCode == java.awt.event.KeyEvent.VK_END) {
      alarmThresholdCursor[i] = alarmThresholdEdit[i].length();
    } else if (key >= 32 && key < 127) {
      // Allow only digits and one decimal point
      if (Character.isDigit(key) ||
        (key == '.' && !alarmThresholdEdit[i].contains("."))) {
        String s = alarmThresholdEdit[i];
        alarmThresholdEdit[i] = s.substring(0, alarmThresholdCursor[i])
          + key
          + s.substring(alarmThresholdCursor[i]);
        alarmThresholdCursor[i]++;
      }
    }
  }
  for (int i = 0; i < 2; i++) {
    if (!OutThresholdEditing[i]) continue;

    if (key == ENTER || key == RETURN) {
      OutThresholdEditing[i] = false;
      commitOutThreshold(i);
    } else if (escPressed) {
      // Discard edit
      OutThresholdEditing[i] = false;
      OutThresholdEdit[i]    = OutThresholdStr[i];
    } else if (key == BACKSPACE) {
      if (OutThresholdCursor[i] > 0) {
        String s = OutThresholdEdit[i];
        OutThresholdEdit[i] = s.substring(0, OutThresholdCursor[i] - 1)
          + s.substring(OutThresholdCursor[i]);
        OutThresholdCursor[i]--;
      }
    } else if (key == DELETE) {
      String s = OutThresholdEdit[i];
      if (OutThresholdCursor[i] < s.length()) {
        OutThresholdEdit[i] = s.substring(0, OutThresholdCursor[i])
          + s.substring(OutThresholdCursor[i] + 1);
      }
    } else if (keyCode == LEFT) {
      if (OutThresholdCursor[i] > 0) OutThresholdCursor[i]--;
    } else if (keyCode == RIGHT) {
      if (OutThresholdCursor[i] < OutThresholdEdit[i].length())
        OutThresholdCursor[i]++;
    } else if (keyCode == java.awt.event.KeyEvent.VK_HOME) {
      OutThresholdCursor[i] = 0;
    } else if (keyCode == java.awt.event.KeyEvent.VK_END) {
      OutThresholdCursor[i] = OutThresholdEdit[i].length();
    } else if (key >= 32 && key < 127) {
      // Allow only digits and one decimal point
      if (Character.isDigit(key) ||
        (key == '.' && !OutThresholdEdit[i].contains("."))) {
        String s = OutThresholdEdit[i];
        OutThresholdEdit[i] = s.substring(0, OutThresholdCursor[i])
          + key
          + s.substring(OutThresholdCursor[i]);
        OutThresholdCursor[i]++;
      }
    }
  }
  for (int i = 0; i < 10; i++) {
    if (legendEditing[i]) handleLegendKey(i);
  }
  if (logNameEditing) handleLogNameKey();
  if (nickEditing) handleNickKey();
}

void handleLegendKey(int i) {
  String s   = legendEdit[i];
  int    cur = legendCursor[i];

  if (key == ENTER || key == RETURN) {
    legendEditing[i] = false;
    commitLegendUser(i);
  } else if (escPressed) {
    legendEditing[i] = false;             // discard edit, committed value untouched
  } else if (key == BACKSPACE) {
    if (cur > 0) {
      legendEdit[i] = s.substring(0, cur - 1) + s.substring(cur);
      legendCursor[i]--;
    }
  } else if (key == DELETE) {
    if (cur < s.length()) legendEdit[i] = s.substring(0, cur) + s.substring(cur + 1);
  } else if (key == CODED && keyCode == LEFT) {
    if (cur > 0) legendCursor[i]--;
  } else if (key == CODED && keyCode == RIGHT) {
    if (cur < s.length()) legendCursor[i]++;
  } else if (key == CODED && keyCode == java.awt.event.KeyEvent.VK_HOME) {
    legendCursor[i] = 0;
  } else if (key == CODED && keyCode == java.awt.event.KeyEvent.VK_END) {
    legendCursor[i] = s.length();
  } else if (key >= 32 && key < 127) {
    if (s.length() >= LEGEND_EDIT_MAX_CHARS) return;        // 9-character limit
    String t = s.substring(0, cur) + key + s.substring(cur);
    textFont(pGuiFont);
    if (textWidth(t) > LEGEND_FIELD_W - 8) return;          // must visually fit the box
    legendEdit[i] = t;
    legendCursor[i]++;
  }
}

void commitLegendUser(int i) {
  String s = legendEdit[i].trim();
  if (s.length() == 0) return;                       // empty -> keep old name
  if (s.length() > LEGEND_EDIT_MAX_CHARS) s = s.substring(0, LEGEND_EDIT_MAX_CHARS);
  if (!s.equals(PlotLegendUser[i])) {
    PlotLegendUser[i] = s;
    relabelLegendPoints(i);      // rename tooltips of points already on the plot
    saveLegendUser();            // persist to file
    logSys("Legend " + i + " name changed to: " + s);
    logDebug("Legend " + i + " name changed to: " + s);
  }
}

// Name shown in the plot tooltip: "A(i)" unless the user edited this name.
String legendTipName(int i) {
  if (PlotLegendUser[i].equals(PlotLegendDefault[i])) return "A(" + i + ")";
  return PlotLegendUser[i];
}

// Rewrite the name part of every existing tooltip for channel i,
// keeping the value part (and its 3 or 4 decimals) as it was.
void relabelLegendPoints(int i) {
  GPointsArray pts = plotPoints[i];
  for (int j = 0; j < pts.getNPoints(); j++) {
    String old = pts.getLabel(j);
    if (old == null) continue;
    int eq = old.lastIndexOf('=');       // last '=', in case a name contains one
    if (eq < 0) continue;
    pts.setLabel(j, legendTipName(i) + old.substring(eq));
  }
  plotVisDirty = true;      // layers hold their own COPY of the points, so push the new labels
}

void saveLegendUser() {
  try {
    saveStrings(new File(legendFilePath()), PlotLegendUser);
  }
  catch (Exception e) {
    logDebug("Cannot save legend names: " + e.getMessage());
  }
}

void loadLegendUser() {
  File f = new File(legendFilePath());
  if (!f.exists()) return;                     // first run: keep defaults
  try {
    String[] lines = loadStrings(f);
    if (lines == null) return;
    for (int i = 0; i < PlotLegendUser.length && i < lines.length; i++) {
      String s = lines[i].trim();
      if (s.length() == 0) continue;           // blank line -> keep default
      if (s.length() > LEGEND_EDIT_MAX_CHARS) s = s.substring(0, LEGEND_EDIT_MAX_CHARS);
      PlotLegendUser[i] = s;
    }
    logDebug("Legend names loaded from " + LEGEND_FILE);
  }
  catch (Exception e) {
    logDebug("Cannot load legend names: " + e.getMessage());
  }
}

// Factory default: restore names, drop any edit in progress, relabel
// existing tooltips, and delete the saved file.
void resetLegendUser() {
  for (int i = 0; i < PlotLegendUser.length; i++) {
    PlotLegendUser[i] = PlotLegendDefault[i];
    legendEditing[i]  = false;
    legendEdit[i]     = "";
    legendCursor[i]   = 0;
    relabelLegendPoints(i);          // points already on the plot get the default name
    if (legendCheck[i] != null) legendCheck[i].setSelected(true);   // show every channel again
  }
  plotVisDirty = true;          // checkboxes are all set now: refresh the plot once more
  File f = new File(legendFilePath());
  if (f.exists() && !f.delete()) {
    logDebug("Cannot delete " + LEGEND_FILE);
  }
  logSys("Legend names reset to default");
  logDebug("Legend names reset to default");
}

// Validate and commit an edited threshold value
void commitAlarmThreshold(int i) {
  if (!alarmCfgRx) {                                // board set-up not read yet: never write the unread defaults to the board
    updateAlarmGUIFromALR();
    alarmThresholdEdit[i] = alarmThresholdStr[i];
    return;
  }
  try {
    float val     = Float.parseFloat(alarmThresholdEdit[i].trim());
    int   encoded = Math.round(val * 1000.0f);
    encoded = constrain(encoded, 10, 59990);
    // ======= check conflict ===========

    boolean OK=true;
    // Replace anything that is NOT a digit or a period with an empty string
    String cleanText = alarmHystDrop[i].getSelectedText();
    cleanText = cleanText.replaceAll("[^\\d.]", "");  // take only digits + point.

    // Convert the cleaned string directly to a float
    float HYSTvalue = float(cleanText);
    float sentVal = encoded / 1000.0f;                       // the clamped value that is really sent to the board
    if (alarmDirectionDrop[i].getSelectedIndex() ==0) {  // if above
      if (sentVal <= HYSTvalue) {  // if not alowed
        OK=false;
      }
    } else {                                                  // if below
      if ((sentVal + HYSTvalue) >= 60) {  // if not alowed
        OK=false;
      }
    }
    if (OK) {
      //      encodeAlarmConfigFromUI();
      ALR[i]                 = encoded;
      alarmThresholdStr[i]   = String.format(java.util.Locale.US, "%.3f", encoded / 1000.0f);

      logSys("Alarm "+i+" threshold changed to:"+ alarmThresholdStr[i]);
      logDebug("Alarm "+i+" threshold changed to:"+ alarmThresholdStr[i]);
      println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Alarm "+i+" threshold changed to:"+ alarmThresholdStr[i]);
      if (isConnected()) queueGuiFrame(buildAlarmWriteFrame());
    } else {
      logSys("Alarm "+i+" threshold changed conflict, rejected:"+ val);
      logDebug("Alarm "+i+" threshold changed conflict, rejected:"+ val);
      println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Alarm "+i+" threshold changed conflict, rejected:"+ val);
    }

    // ====== end check conflict ========
  }
  catch (Exception e) {
    // Restore last good value on parse error
    alarmThresholdStr[i] = String.format(java.util.Locale.US, "%.3f", ALR[i] / 1000.0f);
  }
}

// =============================================================================
// NATIVE OUT THRESHOLD FIELD — DRAW
// =============================================================================
void drawOutThresholdFields() {
  textFont(pGuiFont);
  textAlign(LEFT, CENTER);

  for (int i = 0; i < 2; i++) {
    boolean editing = OutThresholdEditing[i];
    String  display = editing ? OutThresholdEdit[i] : OutThresholdStr[i];

    // Box background + border
    fill(255);
    strokeWeight(editing ? 2 : 1);
    stroke(editing ? color(30, 100, 220) : color(130, 130, 160));
    rect(OutFieldX[i], OutFieldY[i], Out_FIELD_W, Out_FIELD_H, 2);

    // Text — fixed vertical centre, never recalculated by a layout engine
    fill(0);
    noStroke();
    float textY = OutFieldY[i] + Out_FIELD_H * 0.5f;
    text(display, OutFieldX[i] + 4, textY);

    // Blinking cursor
    if (editing) {
      int    clamped = min(OutThresholdCursor[i], display.length());
      float  tw      = textWidth(display.substring(0, clamped));
      int    cx      = OutFieldX[i] + 4 + (int)tw;
      stroke(0);
      strokeWeight(1);
      line(cx, OutFieldY[i] + 4, cx, OutFieldY[i] + Out_FIELD_H - 4);
    }
  }

  // Restore Processing defaults so other drawing is unaffected
  textAlign(LEFT, BASELINE);
  strokeWeight(1);
}

// Validate and commit an edited threshold value
void commitOutThreshold(int i) {
  if (!outCfgRx) {                                  // board set-up not read yet: never write the unread defaults to the board
    updateOutGUIFromOUT();
    OutThresholdEdit[i] = OutThresholdStr[i];
    return;
  }
  try {
    // =========== D/A 0-5V to use 4 digits ==============
    float factor=1000.0;
    float val     = Float.parseFloat(OutThresholdEdit[i].trim());
    if (OutTypeDrop[i].getSelectedIndex() ==3) {  // if in DAC 0-5V mode
      factor = 10000.0;
      int   encoded = Math.round(val * factor);
      encoded = constrain(encoded, 20, 59990);
      OUT[i]                 = encoded;
      OutThresholdStr[i]   = String.format(java.util.Locale.US, "%.4f", encoded / factor);
      OutThresholdEdit[i]   = OutThresholdStr[i];
      OutThresholdCursor[i] = OutThresholdStr[i].length();
      logSys("Out "+i+" D/A value changed to:"+ OutThresholdStr[i]);
      logDebug("Out "+i+" D/A value changed to:"+ OutThresholdStr[i]);
      if (isConnected()) queueGuiFrame(buildOutWriteFrame());   // was missing: the value was never sent to the board
    } else {                                      // if in OUT modes.
      factor = 1000.0;
      int   encoded = Math.round(val * factor);
      encoded = constrain(encoded, 200, 59990);
      // ======= check conflict ===========
      boolean OK=true;
      // Replace anything that is NOT a digit or a period with an empty string
      String cleanText = OutHystDrop[i].getSelectedText();
      cleanText = cleanText.replaceAll("[^\\d.]", "");  // take only digits + point.

      // Convert the cleaned string directly to a float
      float HYSTvalue = float(cleanText);
      float sentVal = encoded / factor;                       // the clamped value that is really sent to the board
      if (OutDirectionDrop[i].getSelectedIndex() ==0) {  // if above
        if (sentVal <= HYSTvalue) {  // if not alowed
          OK=false;
        }
      } else {                                                  // if below
        if ((sentVal + HYSTvalue) >= 60) {  // if not alowed
          OK=false;
        }
      }
      if (OK) {
        //      encodeOutConfigFromUI();
        OUT[i]                 = encoded;
        OutThresholdStr[i]   = String.format(java.util.Locale.US, "%.3f", encoded / factor);
        OutThresholdEdit[i]   = OutThresholdStr[i];
        OutThresholdCursor[i] = OutThresholdStr[i].length();
        logSys("Out "+i+" threshold changed to:"+ OutThresholdStr[i]);
        logDebug("Out "+i+" threshold changed to:"+ OutThresholdStr[i]);
        println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Out "+i+" threshold changed to:"+ OutThresholdStr[i]);
        if (isConnected()) queueGuiFrame(buildOutWriteFrame());
      } else {
        logSys("Out "+i+" threshold changed conflict, rejected:"+ val);
        logDebug("Out "+i+" threshold changed conflict, rejected:"+ val);
        println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Out "+i+" threshold changed conflict, rejected:"+ val);
      }
      // ====== end check conflict ========
    }
    // ============ end not D/A 0-5V =========================
  }
  catch (Exception e) {
    // Restore last good value on parse error (D/A mode: 4 digits, factor 10000)
    boolean da = OutTypeDrop[i].getSelectedIndex() == 3;
    OutThresholdStr[i] = String.format(java.util.Locale.US, da ? "%.4f" : "%.3f", OUT[i] / (da ? 10000.0f : 1000.0f));
  }
}

// =============================================================================
// COLORS + PLOT INIT
// =============================================================================
void initPlotColors() {
  plotColors[0] = color(255, 0, 0);
  plotColors[1] = color(  0, 200, 0);
  plotColors[2] = color(  0, 0, 255);
  plotColors[3] = color(255, 128, 0);
  plotColors[4] = color(128, 0, 255);
  plotColors[5] = color(  0, 200, 200);
  plotColors[6] = color(200, 0, 200);
  plotColors[7] = color(160, 160, 0);
  plotColors[8] = color(  0, 128, 128);
  plotColors[9] = color(128, 0, 128);
}

void initPlot() {
  for (int i = 0; i < 10; i++) {
    plotPoints[i] = new GPointsArray();
  }

  plot1 = new GPlot(this);
  plot1.setPos(20, ROW_PLOT);
  plot1.setMar(50, 50, 25, 20);
  plot1.setOuterDim(740, 305);
  plot1.setAxesOffset(2);
  plot1.setTicksLength(5);
  plot1.setXLim(0, 400);
  plot1.setYLim(0, 1);
  plot1.setTitleText("Analog Logger");
  plot1.getXAxis().setAxisLabelText("Read Index");
  plot1.getYAxis().setAxisLabelText("Voltage (V)");

  plot1.setPoints(plotPoints[0]);
  plot1.setLineColor(plotColors[0]);
  plot1.setPointColor(plotColors[0]);
  plot1.setPointSize(3);
  plot1.setLineWidth(1.5);

  for (int i = 1; i < 10; i++) {
    plot1.addLayer(LAYER_NAMES[i - 1], plotPoints[i]);
    plot1.getLayer(LAYER_NAMES[i - 1]).setLineColor(plotColors[i]);
    plot1.getLayer(LAYER_NAMES[i - 1]).setPointColor(plotColors[i]);
    plot1.getLayer(LAYER_NAMES[i - 1]).setPointSize(3);
    plot1.getLayer(LAYER_NAMES[i - 1]).setLineWidth(1.5);
  }

  plot1.getXAxis().setFontSize(16);
  plot1.getYAxis().setFontSize(16);
  plot1.getXAxis().getAxisLabel().setFontSize(16);
  plot1.getYAxis().getAxisLabel().setFontSize(16);
  plot1.getTitle().setFontSize(18);

  plot1.activatePanning();
  plot1.activateZooming(1.2, CENTER, CENTER);
  plot1.activatePointLabels();
}

// =============================================================================
// DRAW HELPERS
// =============================================================================
void drawADCMarkers() {
  noStroke();
  for (int i = 0; i < 10; i++) {
    fill(plotColors[i]);
    int x = (int)adcText[i].getX() - 18;
    int y = (int)adcText[i].getY() + 6;
    rect(x, y, 12, 12);
  }
}

void drawLegendLabels() {
  textFont(pGuiFont);
  noStroke();
  int baseY = LEGEND_BASE_Y;
  for (int i = 0; i < 10; i++) {
    //    int col = i % 5;
    //    int row = 0;
    int x   = LEGEND_BASE_X + (i&0xFFFE)*73 + 22;
    int y   = baseY + 14 +(i&0x01)*20;
    fill(plotColors[i]);
    text(LEGEND_NAMES[i], x, y);
  }
}

// Tooltip settings
static final int   TIP_FONT_SIZE   = 12;
static final float TIP_RIGHT_LIMIT = DEBUG_X - 4;           // left edge of debug area minus margin
static final int   TIP_GAP         = 2;                     // vertical gap between stacked labels

// One tooltip waiting to be drawn
class TipItem {
  int    k;         // channel index (also the colour index)
  String s;         // label text
  float  sx, sy;    // point position on screen
  float  tw;        // text width
  float  x, y;      // final label position (left edge of text, text baseline)
}
// Replacement for plot1.drawLabelsAt(): same behaviour (label of the point
// nearest the mouse, per layer) but flips to the left and stacks overlapping labels vertically of the point when the
// label would run into the debug text area.
void drawPlotLabels() {
  if (!plot1.isOverBox(mouseX, mouseY)) return;   // mouse not over the plot: nothing to do
  float[] pp = plot1.getPlotPosAt(mouseX, mouseY);

  pushStyle();
  textFont(pGuiFont);
  textSize(TIP_FONT_SIZE);
  textAlign(LEFT, BOTTOM);
  rectMode(CORNER);

  float pad = TIP_FONT_SIZE / 4.0f;
  float bh  = TIP_FONT_SIZE + 2 * pad;                 // label box height

  // 1) Collect the labels under the mouse, sorted top-to-bottom on screen
  ArrayList<TipItem> tips = new ArrayList<TipItem>();
  for (int k = 0; k < 10; k++) {
    GLayer layer = (k == 0) ? plot1.getMainLayer() : plot1.getLayer(LAYER_NAMES[k - 1]);
    GPoint pt = layer.getPointAtPlotPos(pp[0], pp[1]);
    if (pt == null || pt.getLabel() == null) continue;

    float[] sp = plot1.getScreenPosAtValue(pt.getX(), pt.getY());
    if (Float.isNaN(sp[0]) || Float.isNaN(sp[1])) continue;

    TipItem t = new TipItem();
    t.k  = k;
    t.s  = pt.getLabel();
    t.sx = sp[0];
    t.sy = sp[1];
    t.tw = textWidth(t.s);
    t.x  = t.sx + 7;                                   // normal: right of the point
    if (t.x - pad + t.tw + 2 * pad > TIP_RIGHT_LIMIT) {
      t.x = t.sx - 7 - t.tw;                           // flip: left of the point
    }
    t.y  = t.sy - 7;                                   // text baseline

    int pos = tips.size();                             // insertion sort by screen Y
    while (pos > 0 && tips.get(pos - 1).sy > t.sy) pos--;
    tips.add(pos, t);
  }

  // 2) Push labels down so they never overlap
  for (int n = 1; n < tips.size(); n++) {
    TipItem prev = tips.get(n - 1);
    TipItem cur  = tips.get(n);
    float minY = prev.y + bh + TIP_GAP;
    if (cur.y < minY) cur.y = minY;
  }

  // 3) If the stack runs past the bottom of the plot, shift all of it up
  if (tips.size() > 0) {
    float plotBottom = plot1.getPos()[1] + plot1.getOuterDim()[1];
    float overflow   = tips.get(tips.size() - 1).y + pad - plotBottom;
    if (overflow > 0) {
      for (TipItem t : tips) t.y -= overflow;
    }
  }

  // 4) Draw
  for (TipItem t : tips) {
    if (abs(t.y - (t.sy - 7)) > 1) {                   // label was moved: draw a leader line
      stroke(plotColors[t.k]);
      strokeWeight(1);
      float lx = (t.x > t.sx) ? t.x - pad : t.x + t.tw + pad;   // near edge of the label
      line(t.sx, t.sy, lx, t.y - TIP_FONT_SIZE * 0.5f);
    }
    stroke(plotColors[t.k]);                           // border in the channel colour
    strokeWeight(1.5);
    fill(255, 220);
    rect(t.x - pad, t.y - TIP_FONT_SIZE - pad, t.tw + 2 * pad, bh);
    noStroke();
    fill(0);                                           // text stays black
    text(t.s, t.x, t.y);
  }
  popStyle();
}

void drawLegendEditFields() {
  textFont(pGuiFont);
  textAlign(LEFT, CENTER);

  for (int i = 0; i < 10; i++) {
    boolean editing = legendEditing[i];
    String  display = editing ? legendEdit[i] : PlotLegendUser[i];

    fill(255);
    strokeWeight(editing ? 2 : 1);
    stroke(editing ? color(30, 100, 220) : color(130, 130, 160));
    rect(legendFieldX[i], legendFieldY[i], LEGEND_FIELD_W, LEGEND_FIELD_H, 2);

    fill(0);
    noStroke();
    text(display, legendFieldX[i] + 4, legendFieldY[i] + LEGEND_FIELD_H * 0.5f);

    if (editing) {
      int   clamped = min(legendCursor[i], display.length());
      float tw      = textWidth(display.substring(0, clamped));
      int   cx      = legendFieldX[i] + 4 + (int)tw;
      stroke(0);
      strokeWeight(1);
      line(cx, legendFieldY[i] + 3, cx, legendFieldY[i] + LEGEND_FIELD_H - 3);
    }
  }

  textAlign(LEFT, BASELINE);
  strokeWeight(1);
}

void updatePlotVisibility() {
  if (legendCheck[0] != null) {
    boolean vis = legendCheck[0].isSelected();
    plot1.setPoints(vis ? plotPoints[0] : new GPointsArray());
    plot1.setLineColor(plotColors[0]);
    plot1.setPointColor(plotColors[0]);
    plot1.setPointSize(1);
    plot1.setLineWidth(1.0);
    plot1.activatePointLabels();
  }
  for (int i = 1; i < 10; i++) {
    if (legendCheck[i] != null) {
      boolean vis = legendCheck[i].isSelected();
      plot1.getLayer(LAYER_NAMES[i - 1]).setPoints(vis ? plotPoints[i] : new GPointsArray());
      plot1.getLayer(LAYER_NAMES[i - 1]).setLineColor(plotColors[i]);
      plot1.getLayer(LAYER_NAMES[i - 1]).setPointColor(plotColors[i]);
      plot1.getLayer(LAYER_NAMES[i - 1]).setPointSize(1);
      plot1.getLayer(LAYER_NAMES[i - 1]).setLineWidth(1.0);
      plot1.activatePointLabels();
    }
  }
}

// =============================================================================
// PLOT SAMPLE APPEND
// =============================================================================
void appendPlotSample() {
  // No fresh data (disconnected, or no ADC frame for ADC_STALE_MS): do not plot anything.
  // The plot simply pauses instead of drawing a flat line of old values.
  if (!isConnected() || (millis() - lastAdcFrameMs) > ADC_STALE_MS) return;

  float x = plotIndex;
  for (int i = 0; i < 10; i++) {
    // Overload: the raw code 65432 is plotted as its value (6.5432 V / 65.432 V),
    // which is above any real reading, and the tooltip says OVRLD.
    String fmt;
    if (adcOvrld[i]) {
      fmt = legendTipName(i) + "=OVRLD";
    } else {
      fmt = (((ADC[10] >> i) & 1) == 1)
        ? String.format(java.util.Locale.US, "%s=%.3f", legendTipName(i), floatADC[i])
        : String.format(java.util.Locale.US, "%s=%.4f", legendTipName(i), floatADC[i]);
    }
    plotPoints[i].add(x, floatADC[i], fmt);
    if (plotPoints[i].getNPoints() > PLOT_BUF_SIZE) {
      plotPoints[i].remove(0);
    }
  }
  plotIndex++;

  updatePlotVisibility();   // sends only the visible channels, once per new sample

  float yMin = Float.MAX_VALUE, yMax = -Float.MAX_VALUE;
  for (int i = 0; i < 10; i++) {
    if (legendCheck[i] != null && legendCheck[i].isSelected()) {
      for (int j = 0; j < plotPoints[i].getNPoints(); j++) {
        float v = plotPoints[i].getY(j);
        yMin = min(yMin, v);
        yMax = max(yMax, v);
      }
    }
  }
  if (yMin == Float.MAX_VALUE) {
    yMin = 0;
    yMax = 0.05f;
  }
  yMin = max(0, yMin - 0.01f);
  yMax = yMax + 0.01f;
  if ((yMax - yMin) < 0.05f) yMax = yMin + 0.05f;
  plot1.setYLim(yMin, yMax);
  plot1.setXLim(max(0, plotIndex - PLOT_BUF_SIZE), max(400, plotIndex));
}

// =============================================================================
// COMMUNICATION STATE MACHINE
// =============================================================================
void runCommStateMachine() {
  long now = millis();
  switch (commState) {
  case AUTO_SCANNING:
    runAutoScanning(now);
    break;
  case AUTO_CONNECTED:
    runConnected(now);
    break;
  case MANUAL_NOT_CONNECTED:
    runManualNotConnected(now);
    break;
  case MANUAL_CONNECTED:
    runConnected(now);
    break;
  }
}

void runAutoScanning(long now) {
  // "Add device" window: one pass over the ports that were present at start, then give up
  if (oneShot && !awaitingHandshake && (portObjects.length == 0 || scanTried >= scanTarget)) {
    finishNoDevice();
    return;
  }
  if (portObjects.length == 0) {
    if (now - lastScanAttemptMs > SCAN_RETRY_MS) {
      lastScanAttemptMs = now;
      updatePortList();
    }
    return;
  }

  if (awaitingHandshake) {
    handshakeResend(now);
    if (now - handshakeSentMs > handshakeTimeout()) {
      closeActivePort();
      logDebug("Handshake timeout on " + (activePort != null ? activePort.getSystemPortName() : "?"));
      awaitingHandshake = false;
      advanceScanIndex();
      lastScanAttemptMs = now;
    }
    return;
  }

  if (now - lastScanAttemptMs < (oneShot ? ONESHOT_GAP_MS : SCAN_RETRY_MS)) return;
  lastScanAttemptMs = now;
  if (portObjects.length == 0) return;

  scanIndex = scanIndex % portObjects.length;
  SerialPort p = portObjects[scanIndex];
  logDebug("Trying port: " + p.getSystemPortName());
  println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Trying port: " + p.getSystemPortName());
  if (tryOpenPort(p)) {
    sendBytes(HANDSHAKE_REQ);
    awaitingHandshake = true;
    handshakeSentMs   = now;
    hsCount           = 0;
  } else {
    logDebug("Failed to open: " + p.getSystemPortName());
    advanceScanIndex();
  }
}

int hsCount = 0;
long handshakeTimeout() {
  return oneShot ? HANDSHAKE_ONESHOT_MS : HANDSHAKE_TIMEOUT_MS;
}
void handshakeResend(long now) {
  if (hsCount < 12 && now - handshakeSentMs > (hsCount + 1) * HANDSHAKE_RESEND_MS) {
    hsCount++;
    sendBytes(HANDSHAKE_REQ);          // board still booting after the port was opened: ask again
  }
}

void runManualNotConnected(long now) {
  if (awaitingHandshake) {
    handshakeResend(now);
    if (now - handshakeSentMs > handshakeTimeout()) {
      closeActivePort();
      logDebug("Handshake timeout (manual)");
      awaitingHandshake = false;
      lastScanAttemptMs = now;
    }
    return;
  }

  if (now - lastScanAttemptMs < MANUAL_RETRY_MS) return;
  lastScanAttemptMs = now;

  if (manualPortName == null) return;
  SerialPort p = findMyPort();
  if (p == null) {                    // port not present (unplugged): refresh list and keep trying
    updatePortList();
    p = findMyPort();
    if (p == null) return;
  }

  logDebug("Manual trying: " + p.getSystemPortName());
  println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Manual trying: " + p.getSystemPortName());
  if (tryOpenPort(p)) {
    sendBytes(HANDSHAKE_REQ);
    awaitingHandshake = true;
    handshakeSentMs   = now;
    hsCount           = 0;
  } else {
    logDebug("Manual open failed: " + p.getSystemPortName());
  }
}

void runConnected(long now) {
  if (now - lastRxMs > DISCONNECT_TIMEOUT_MS) {
    logDebug("No data for 5s — disconnecting");
    logSys("Disconnected from " + (activePort != null ? activePort.getSystemPortName() : "unknown"));
    closeActivePort();
    changeState(commState == CommState.AUTO_CONNECTED
      ? CommState.AUTO_SCANNING : CommState.MANUAL_NOT_CONNECTED);
    return;
  }

  if (now - lastSeqMs >= SEQ_INTERVAL_MS) {
    lastSeqMs = now;
    byte[] guiFrame = pollGuiFrame();
    if (guiFrame != null) {
      sendBytes(guiFrame);
    } else {
      switch (seqStep) {
      case 0:
        sendBytes(REQ_ADC);
        break;
      case 1:
        sendBytes(REQ_ALARM);
        break;
      case 2:
        sendBytes(REQ_OUT);
        break;
      }
      seqStep = (seqStep + 1) % 3;
    }
  }
}

// =============================================================================
// PORT HELPERS
// =============================================================================
boolean tryOpenPort(SerialPort p) {
  try {
    if (p.isOpen()) p.closePort();
    p.setComPortParameters(BAUD, 8, SerialPort.ONE_STOP_BIT, SerialPort.NO_PARITY);
    p.setComPortTimeouts(SerialPort.TIMEOUT_NONBLOCKING, 0, 0);
    if (p.openPort()) {
      p.addDataListener(new SerialDataListener(p));
      activePort = p;
      rxLen   = 0;
      inFrame = false;
      rxQueue.clear();
      return true;
    }
  }
  catch (Exception e) {
    logDebug("openPort exception: " + e.getMessage());
    println("openPort exception: " + e.getMessage());
  }
  return false;
}

void closeActivePort() {
  try {
    if (activePort != null && activePort.isOpen()) {
      activePort.removeDataListener();
      activePort.closePort();
    }
  }
  catch (Exception e) {
    logDebug("closePort exception: " + e.getMessage());
  }
  activePort = null;
}

void advanceScanIndex() {
  scanTried++;
  if (portObjects.length > 0) scanIndex = (scanIndex + 1) % portObjects.length;
  if (scanIndex == 0 && !oneShot) updatePortList();   // one full scan cycle done: pick up newly plugged devices
}

SerialPort findPortByName(String name) {
  for (SerialPort sp : portObjects) {
    if (sp.getSystemPortName().equals(name)) return sp;
  }
  return null;
}

void updatePortList() {
  boolean manual = (commState == CommState.MANUAL_NOT_CONNECTED || commState == CommState.MANUAL_CONNECTED);
  // In manual mode the user's port name wins, even when the port is currently missing.
  String prevSelected = (manual && manualPortName != null) ? manualPortName : portDrop.getSelectedText();

  SerialPort[] all = SerialPort.getCommPorts();
  ArrayList<SerialPort> valid = new ArrayList<SerialPort>();
  for (SerialPort sp : all) {
    String desc = sp.getPortDescription().toLowerCase();
    if (desc.contains("bluetooth") || !desc.contains("usb")) continue;
    if (REQUIRE_SIGNATURE && (sp.getVendorID() != BOARD_VID || sp.getProductID() != BOARD_PID)) continue;   // not a board
    if (scanOnly != null && !sp.getSystemPortName().equals(scanOnly)) continue;                             // port assigned by the manager
    String ser = portSerial(sp);
    if (ser == null) continue;                          // no USB serial number: ignored, no handshake
    if (ownedByOthers.contains(ser)) continue;          // belongs to another window
    valid.add(sp);
  }
  portObjects = valid.toArray(new SerialPort[0]);
  portNames   = new String[portObjects.length];
  for (int i = 0; i < portObjects.length; i++) portNames[i] = portObjects[i].getSystemPortName();

  // Tell the user (debug window) what the scan found, only when the result changes
  String summary = String.join(",", portNames);
  if (lastPortSummary == null || !summary.equals(lastPortSummary)) {
    lastPortSummary = summary;
    if (portNames.length == 0) logDebug("No USB serial port found - searching for device...");
    else logDebug("USB serial port(s) found: " + String.join(", ", portNames));
  }

  ArrayList<String> itemList = new ArrayList<String>();
  itemList.add("AUTO");
  for (int i = 0; i < portNames.length; i++) itemList.add(portNames[i]);
  // keep the chosen manual port in the list even when it is unplugged
  if (manual && manualPortName != null && !itemList.contains(manualPortName)) itemList.add(manualPortName);
  String[] items = itemList.toArray(new String[0]);

  int restoreIdx = 0;
  if (prevSelected != null) {
    for (int i = 0; i < items.length; i++) {
      if (items[i].equals(prevSelected)) {
        restoreIdx = i;
        break;
      }
    }
  }
  // Do not rebuild the drop-down when nothing changed (keeps an open list from collapsing)
  if (lastPortItems != null && java.util.Arrays.equals(items, lastPortItems)
    && portDrop.getSelectedIndex() == restoreIdx) return;
  lastPortItems = items;
  portDrop.setItems(items, restoreIdx);
}

// =============================================================================
// SERIAL DATA LISTENER
// =============================================================================
class SerialDataListener implements SerialPortDataListener {
  SerialPort port;
  SerialDataListener(SerialPort p) {
    this.port = p;
  }

  @Override public int getListeningEvents() {
    return SerialPort.LISTENING_EVENT_DATA_AVAILABLE;
  }

  @Override public void serialEvent(SerialPortEvent event) {
    if (event.getEventType() != SerialPort.LISTENING_EVENT_DATA_AVAILABLE) return;
    try {
      int avail = port.bytesAvailable();
      if (avail <= 0) return;
      byte[] tmp = new byte[avail];
      int n = port.readBytes(tmp, avail);
      // DO NOT call receiveByte()/processFrame() here — this runs on
      // jSerialComm's own thread, not Processing's draw thread.
      // Just hand bytes off; parsing happens in draw().
      for (int i = 0; i < n; i++) rxQueue.add(tmp[i] & 0xFF);
    }
    catch (Exception e) {
      logDebug(" - RX exception: " + e.getMessage());
    }
  }
}

// =============================================================================
// BYTE-LEVEL RECEIVE
// =============================================================================
// Length-based framing. A frame starts with FF FF R|W <type> and ends with CR LF; its total
// length is known from (R/W, type). Bytes are consumed purely by content, so how late
// draw() runs (window drag, slow frame, file dialog) cannot split or discard a frame.
// Garbage or a corrupted frame is skipped one byte at a time until the next valid
// FF FF R|W header is found (resync).
int frameLength(byte rw, byte type) {
  if (rw == RW_READ) {
    if (type == TYPE_ADC)       return 30;
    if (type == TYPE_ALARM)     return 12;
    if (type == TYPE_OUT)       return 14;
    if (type == TYPE_HANDSHAKE) return 6;
    if (type == TYPE_RESET)     return 6;
    if (type == TYPE_TIME)      return 12;
  } else if (rw == RW_WRITE) {
    if (type == TYPE_ADC)       return 10;
    if (type == TYPE_ALARM)     return 12;
    if (type == TYPE_OUT)       return 14;
    if (type == TYPE_RESET)     return 6;
    if (type == TYPE_TIME)      return 12;
  }
  if (rw == RW_ERROR) return 6;   // FF FF 'E' type CR LF, any type byte
  return -1;   // unknown combination -> treat as garbage
}

void dropRxBytes(int n) {
  rxLen -= n;
  if (rxLen > 0) System.arraycopy(rxBuf, n, rxBuf, 0, rxLen);
  else rxLen = 0;
}

void receiveByte(int b) {
  if (rxLen >= BUF_MAX_BYTES) rxLen = 0;   // cannot happen with valid frames; safety only
  rxBuf[rxLen++] = (byte)b;

  while (true) {
    // locate a frame header FF FF R|W
    int start = -1;
    for (int i = 0; i <= rxLen - 3; i++) {
      if ((rxBuf[i] & 0xFF) == 0xFF && (rxBuf[i + 1] & 0xFF) == 0xFF &&
        (rxBuf[i + 2] == RW_READ || rxBuf[i + 2] == RW_WRITE || rxBuf[i + 2] == RW_ERROR)) {
        start = i;
        break;
      }
    }
    if (start < 0) {
      // no header yet: keep only the last 2 bytes (could be the start of FF FF R|W)
      if (rxLen > 2) dropRxBytes(rxLen - 2);
      return;
    }
    if (start > 0) dropRxBytes(start);        // discard junk before the header

    if (rxLen < 4) return;                    // type byte not received yet
    int need = frameLength(rxBuf[2], rxBuf[3]);
    if (need < 0) {                           // unknown frame type: skip this header, rescan
      dropRxBytes(1);
      continue;
    }
    if (rxLen < need) return;                 // frame not complete yet, wait for more bytes

    if ((rxBuf[need - 2] & 0xFF) == FRAME_END_CR && (rxBuf[need - 1] & 0xFF) == FRAME_END_LF) {
      processFrame(rxBuf, need);
      dropRxBytes(need);                      // keep any bytes already received for the next frame
    } else {
      dropRxBytes(1);                         // bad terminator: skip this header, rescan
    }
  }
}

// =============================================================================
// FRAME PROCESSING
// =============================================================================
void processFrame(byte[] buf, int len) {
  if (len < 6) return;
  if ((buf[0] & 0xFF) != 0xFF || (buf[1] & 0xFF) != 0xFF) return;
  byte rw   = buf[2];
  byte type = buf[3];
  long now  = millis();

  if (rw == RW_ERROR) {
    // Device reports it could not receive a good frame of this type.
    // Logging only: no retry, no state change. The frame proves the device is alive,
    // so lastRxMs is refreshed (this is the ONLY link to the disconnect logic - deliberate).
    lastRxMs = now;
    noteErrorFrame(type);
    return;
  }

  if (rw == RW_READ) {
    if (type == TYPE_HANDSHAKE && len == 6) {
      boolean ok = true;
      for (int i = 0; i < 6; i++) {
        if ((buf[i] & 0xFF) != (HANDSHAKE_REQ[i] & 0xFF)) {
          ok = false;
          break;
        }
      }
      if (ok && awaitingHandshake) {
        awaitingHandshake = false;
        logDebug("Handshake OK on " + (activePort != null ? activePort.getSystemPortName() : "?"));
        println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Handshake OK on " + (activePort != null ? activePort.getSystemPortName() : "?"));
        onHandshakeSuccess();
      } else if (awaitingHandshake) {
        awaitingHandshake = false;
        closeActivePort();
        logDebug("Handshake FAIL (mismatch)");
        advanceScanIndex();
        lastScanAttemptMs = now - SCAN_RETRY_MS;
      }
      return;
    }

    lastRxMs = now;
    noteGoodFrame(type);
    if      (type == TYPE_ADC   && len == 30) parseADCFrame(buf);
    else if (type == TYPE_ALARM && len == 12) parseAlarmFrame(buf);
    else if (type == TYPE_OUT   && len == 14) parseOutFrame(buf);
  } else if (rw == RW_WRITE) {
    //    println ("checkink write handshake.");
    lastRxMs = now;
    noteGoodFrame(type);
    if (type == TYPE_ADC && len == 10) {
      int hiRx = (buf[4] & 0xFF) << 8 | (buf[5] & 0xFF);
      int loRx = (buf[6] & 0xFF) << 8 | (buf[7] & 0xFF);
      if (hiRx != ADC[10] || loRx != ADC[11]) logDebug("RANGE ACK mismatch");
    } else if (type == TYPE_ALARM && len == 12) {
      int a0 = (buf[4]&0xFF)<<8|(buf[5]&0xFF);
      int a1 = (buf[6]&0xFF)<<8|(buf[7]&0xFF);
      int a2 = (buf[8]&0xFF)<<8|(buf[9]&0xFF);
      if (a0 != ALR[0] || a1 != ALR[1] || a2 != ALR[2]) logDebug("ALARM ACK mismatch");
    } else if (type == TYPE_OUT && len == 14) {
      int o0 = (buf[4]&0xFF)<<8|(buf[5]&0xFF);
      int o1 = (buf[6]&0xFF)<<8|(buf[7]&0xFF);
      int o2 = (buf[8]&0xFF)<<8|(buf[9]&0xFF);
      int o3 = (buf[10]&0xFF)<<8|(buf[11]&0xFF);
      if (o0 != OUT[0] || o1 != OUT[1] || o2 != OUT[2] || o3 != OUT[3]) logDebug("OUT ACK mismatch");
    } else if (type == TYPE_TIME && len==12) {    // it time frame write
      //      println ("checking, length= "+ len);
      if ((byte)ss!=(byte)buf[4] || (byte)mm!=(byte)buf[5] || hh!=(byte)buf[6] || DD!=(byte)buf[7] || MM!=(byte)buf[8] || YY!=(byte)buf[9]) {  // compare return timeframe to sent frame
        logDebug("TimeFrame handshake problem");
        println ("TimeFrame handshake problem");
      }
    }
  }
}

// ---- ERROR frame tracking (per frame type) ----------------------------------
// First error of a type is logged; further errors of that type are only counted and
// summarised at most every ERR_LOG_INTERVAL_MS. The next good frame of that type logs
// "recovered" with the time the link was failing.
static final long ERR_LOG_INTERVAL_MS = 5000;
boolean[] errActive    = new boolean[256];   // indexed by type & 0xFF
long[]    errFirstMs   = new long[256];
long[]    errLastLogMs = new long[256];
int[]     errCount     = new int[256];

String typeName(byte t) {
  if (t == TYPE_ADC)       return "ADC/RANGE";
  if (t == TYPE_ALARM)     return "ALARM";
  if (t == TYPE_OUT)       return "OUT";
  if (t == TYPE_RESET)     return "RESET";
  if (t == TYPE_HANDSHAKE) return "HANDSHAKE";
  if (t == TYPE_TIME)      return "TIME";
  return "UNKNOWN";
}

void emitErr(String msg) {
  logSys(msg);
  logDebug(msg);
  println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- " + msg);
}

void noteErrorFrame(byte type) {
  int  t   = type & 0xFF;
  long now = millis();
  String base = "DEVICE ERROR frame: failed " + typeName(type) + " (0x" + hex(type) + ")";
  if (!errActive[t]) {                         // first error of this type
    errActive[t]    = true;
    errFirstMs[t]   = now;
    errLastLogMs[t] = now;
    errCount[t]     = 1;
    emitErr(base);
  } else {
    errCount[t]++;
    if (now - errLastLogMs[t] >= ERR_LOG_INTERVAL_MS) {   // still failing: one summary line
      errLastLogMs[t] = now;
      emitErr(base + " - still failing, " + errCount[t] + " errors in "
        + nf((now - errFirstMs[t]) / 1000.0f, 0, 1) + " s");
    }
  }
}

void noteGoodFrame(byte type) {
  int t = type & 0xFF;
  if (!errActive[t]) return;
  errActive[t] = false;
  emitErr(typeName(type) + " (0x" + hex(type) + ") recovered: link was failing for "
    + nf((millis() - errFirstMs[t]) / 1000.0f, 0, 1) + " s, " + errCount[t] + " error frames");
}

void onHandshakeSuccess() {
  String ser = portSerial(activePort);
  if (ser == null || !adoptDevice(ser)) {     // no serial number, or the board belongs to another window
    logDebug("Device rejected (no serial number, or used by another window)");
    closeActivePort();
    advanceScanIndex();
    lastScanAttemptMs = millis() - SCAN_RETRY_MS;
    return;
  }
  noBoard        = false;
  alarmCfgRx     = false;                            // the alarm set-up is read again from this board
  outCfgRx       = false;
  scanOnly       = null;
  manualPortName = activePort.getSystemPortName();   // from now on this window stays on this port
  followSerial   = true;
  oneShot        = false;
  if (commState == CommState.AUTO_SCANNING || commState == CommState.MANUAL_NOT_CONNECTED) changeState(CommState.MANUAL_CONNECTED);
  stateSentMs = 0;                                    // tell the manager right away
  connectedMs = millis();

  lastRxMs  = millis();
  lastSeqMs = millis() - SEQ_INTERVAL_MS;
  seqStep   = 0;
  clearGuiFrames();      // never send anything queued before this connection
  java.util.Arrays.fill(errActive, false);   // new connection: forget old error states
  if (startSetupText != null) {                       // restored last session: apply it once the board is connected
    String t = startSetupText;
    startSetupText = null;
    if (deviceSerial != null && deviceSerial.equals(startNickSerial)) applySetupLines(t.split("\n"), "last session", "last session");
  }

  String portName = activePort != null ? activePort.getSystemPortName() : "unknown";
  logDebug("Connected on " + portName);
  logSys("Connected on " + portName);
  println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Connected on " + portName);

  if (!firstConnection) {
    firstConnection = true;
    if (adcLogEnabled) openAdcLog("SYSTEM START");
  }
}

// =============================================================================
// FRAME PARSERS
// =============================================================================
void parseADCFrame(byte[] buf) {
  int prev10 = ADC[10], prev11 = ADC[11];
  parseADCFrameInner(buf);
  if (writeGuard(0)) {                                 // keep what the user just chose; the readings above were scaled with the board's own bits
    ADC[10] = prev10;
    ADC[11] = prev11;
  }
}

void parseADCFrameInner(byte[] buf) {
  for (int i = 0; i < 12; i++) {
    ADC[i] = ((buf[4 + i*2] & 0xFF) << 8) | (buf[5 + i*2] & 0xFF);
  }
  for (int i = 0; i < 10; i++) adcOvrld[i] = (ADC[i] == ADC_OVRLD_RAW);
  lastAdcFrameMs = millis();
  for (int i = 0; i < 10; i++) {
    floatADC[i] = (((ADC[10] >> i) & 1) == 1)
      ? (int)ADC[i] / 1000.0f
      : (int)ADC[i] / 10000.0f;
  }
  // The arrays above are updated on every frame; the GUI widgets only every ADC_GUI_MS.
  if (millis() - lastAdcGuiMs < ADC_GUI_MS) return;
  lastAdcGuiMs = millis();
  for (int i = 0; i < 10; i++) {
    boolean is60V = ((ADC[10] >> i) & 1) == 1;
    if (adcOvrld[i]) {
      String s = "A("+ i+")=OVRLD";
      adcText[i].setText(s);
    } else {
      adcText[i].setText(is60V
        ? String.format(java.util.Locale.US, "A%d=%.3f", i, floatADC[i])
        : String.format(java.util.Locale.US, "A%d=%.4f", i, floatADC[i]));
    }
  }
  if (!writeGuard(0)) updateRangeDropsFromADC10();
}

void updateRangeDropsFromADC10() {
  for (int pair = 0; pair < 10; pair++) {
    int manualBit = (ADC[11] >> (pair)) & 1;
    int rangeBit  = (ADC[10] >> (pair)) & 1;
    if (manualBit == 0) rangeDrop[pair].setSelected(0);
    else                rangeDrop[pair].setSelected(rangeBit == 1 ? 2 : 1);
  }
}

void parseAlarmFrame(byte[] buf) {
  if (alarmCfgRx && writeGuard(1)) return;             // the user's change is on its way to the board
  for (int i = 0; i < 3; i++) {
    ALR[i] = ((buf[4 + i*2] & 0xFF) << 8) | (buf[5 + i*2] & 0xFF);
  }
  alarmCfgRx = true;
  updateAlarmGUIFromALR();
}

void updateAlarmGUIFromALR() {
  float t0 = constrain(ALR[0] / 1000.0f, 0.010f, 59.990f);
  float t1 = constrain(ALR[1] / 1000.0f, 0.010f, 59.990f);
  String s0 = String.format(java.util.Locale.US, "%.3f", t0);
  String s1 = String.format(java.util.Locale.US, "%.3f", t1);

  // Only update display string when not being edited and value actually changed
  if (!alarmThresholdEditing[0] && !s0.equals(alarmThresholdStr[0]))
    alarmThresholdStr[0] = s0;
  if (!alarmThresholdEditing[1] && !s1.equals(alarmThresholdStr[1]))
    alarmThresholdStr[1] = s1;

  int ch1 = ALR[2] & 0x0F;
  int ch0 = (ALR[2] >> 8) & 0x0F;
  alarmChannelDrop[0].setSelected(constrain(ch0, 0, 9));
  alarmChannelDrop[1].setSelected(constrain(ch1, 0, 9));

  int d1 = (ALR[2] >> 7) & 1;
  int d0 = (ALR[2] >> 15) & 1;
  alarmDirectionDrop[0].setSelected(d0);
  alarmDirectionDrop[1].setSelected(d1);

  int h1 = (ALR[2] >> 4) & 0x07;
  int h0 = (ALR[2] >> 12) & 0x07;
  alarmHystDrop[0].setSelected(constrain(h0, 0, 4));
  alarmHystDrop[1].setSelected(constrain(h1, 0, 4));
}

void parseOutFrame(byte[] buf) {
  if (outCfgRx && writeGuard(2)) return;
  for (int i = 0; i < 4; i++) {
    OUT[i] = ((buf[4 + i*2] & 0xFF) << 8) | (buf[5 + i*2] & 0xFF);
  }
  outCfgRx = true;
  updateOutGUIFromOUT();
}

void updateOutGUIFromOUT() {
  // The output types are set FIRST: the threshold text below (4 digits for D/A 0-5V, 3 for the others)
  // must be formatted with the type the board reports now, not with the previous selection.
  int mt1 = (OUT[3] >> 8) & 0x07;
  int mt0 = (OUT[2] >> 8) & 0x07;
  OutTypeDrop[0].setSelected(constrain(mt0, 0, 3));
  OutTypeDrop[1].setSelected(constrain(mt1, 0, 3));
  // ======== section to support D/A 0-5V output =============
  float t0, t1;
  String s0, s1;
  if (OutTypeDrop[0].getSelectedIndex() ==3) {
    t0 = constrain(OUT[0] / 10000.0f, 0.020f, 5.9999f);
    s0 = String.format(java.util.Locale.US, "%.4f", t0);
  } else {
    t0 = constrain(OUT[0] / 1000.0f, 0.200f, 59.999f);
    s0 = String.format(java.util.Locale.US, "%.3f", t0);
  }
  if (OutTypeDrop[1].getSelectedIndex() ==3) {
    t1 = constrain(OUT[1] / 10000.0f, 0.020f, 5.9999f);
    s1 = String.format(java.util.Locale.US, "%.4f", t1);
  } else {
    t1 = constrain(OUT[1] / 1000.0f, 0.200f, 59.999f);
    s1 = String.format(java.util.Locale.US, "%.3f", t1);
  }
  // ======== end section to support D/A 0-5V output ==========
  // Only update display string when not being edited and value actually changed
  if (!OutThresholdEditing[0] && !s0.equals(OutThresholdStr[0]))
    OutThresholdStr[0] = s0;
  if (!OutThresholdEditing[1] && !s1.equals(OutThresholdStr[1]))
    OutThresholdStr[1] = s1;

  int ch1 = OUT[3] & 0x0F;
  int ch0 = (OUT[2]) & 0x0F;
  OutChannelDrop[0].setSelected(constrain(ch0, 0, 9));
  OutChannelDrop[1].setSelected(constrain(ch1, 0, 9));

  int d1 = (OUT[3] >> 7) & 1;
  int d0 = (OUT[2] >> 7) & 1;
  OutDirectionDrop[0].setSelected(d0);
  OutDirectionDrop[1].setSelected(d1);

  int h1 = (OUT[3] >> 4) & 0x07;
  int h0 = (OUT[2] >> 4) & 0x07;
  OutHystDrop[0].setSelected(constrain(h0, 0, 4));
  OutHystDrop[1].setSelected(constrain(h1, 0, 4));

}

// =============================================================================
// TRANSMIT HELPERS
// =============================================================================
void sendBytes(byte[] data) {
  try {
    if (activePort != null && activePort.isOpen())
      activePort.writeBytes(data, data.length);
  }
  catch (Exception e) {
    logDebug("TX exception: " + e.getMessage());
  }
}

// Queue a frame for the device. A newer frame of the same type replaces an
// older waiting one (same behaviour as before), but different types now
// wait in line instead of overwriting each other.
// A frame the user just wrote (range / alarm / out) is not overwritten by the board's older read-back for a moment:
// otherwise a quick second change is built from the reverted value and the first change is lost.
static final long WRITE_GUARD_MS = 1500;
final long[] guiWriteMs = new long[3];                 // [0] range, [1] alarm, [2] out: millis() of the last queued write
boolean writeGuard(int kind) {
  return millis() - guiWriteMs[kind] < WRITE_GUARD_MS;
}

synchronized void queueGuiFrame(byte[] frame) {
  if (frame.length > 3 && frame[2] == 'W' && frame[3] >= 0 && frame[3] <= 2) guiWriteMs[frame[3]] = millis();
  for (int i = guiFrameQueue.size() - 1; i >= 0; i--) {
    if (guiFrameQueue.get(i)[3] == frame[3]) guiFrameQueue.remove(i);
  }
  guiFrameQueue.add(frame);
}

synchronized byte[] pollGuiFrame() {
  return guiFrameQueue.isEmpty() ? null : guiFrameQueue.remove(0);
}


synchronized void clearGuiFrames() {
  guiFrameQueue.clear();
}

byte[] buildAlarmWriteFrame() {
  return new byte[]{
    (byte)0xFF, (byte)0xFF, 'W', 0x01,
    (byte)((ALR[0] >> 8) & 0xFF), (byte)(ALR[0] & 0xFF),
    (byte)((ALR[1] >> 8) & 0xFF), (byte)(ALR[1] & 0xFF),
    (byte)((ALR[2] >> 8) & 0xFF), (byte)(ALR[2] & 0xFF),
    '\r', '\n'
  };
}

byte[] buildOutWriteFrame() {
  return new byte[]{
    (byte)0xFF, (byte)0xFF, 'W', 0x02,
    (byte)((OUT[0] >> 8) & 0xFF), (byte)(OUT[0] & 0xFF),
    (byte)((OUT[1] >> 8) & 0xFF), (byte)(OUT[1] & 0xFF),
    (byte)((OUT[2] >> 8) & 0xFF), (byte)(OUT[2] & 0xFF),
    (byte)((OUT[3] >> 8) & 0xFF), (byte)(OUT[3] & 0xFF),
    '\r', '\n'
  };
}

byte[] buildRangeFrame() {
  return new byte[]{
    (byte)0xFF, (byte)0xFF, 'W', 0x00,
    (byte)((ADC[10] >> 8) & 0xFF), (byte)(ADC[10] & 0xFF),
    (byte)((ADC[11] >> 8) & 0xFF), (byte)(ADC[11] & 0xFF),
    '\r', '\n'
  };
}

byte[] buildTimeFrame() {
  Calendar c  = Calendar.getInstance();
  hh = c.get(Calendar.HOUR_OF_DAY);
  mm = c.get(Calendar.MINUTE);
  ss = c.get(Calendar.SECOND);
  YY = c.get(Calendar.YEAR)-(int)((c.get(Calendar.YEAR)/100))*100;  // take only last 2 digits
  MM = c.get(Calendar.MONTH)+1;
  DD = c.get(Calendar.DAY_OF_MONTH);

  return new byte[]{
    (byte)0xFF, (byte)0xFF, 'W', 0x05, (byte)ss, (byte)mm, (byte)hh,
    (byte)DD, (byte)MM, (byte)YY, '\r', '\n' };
}

byte[] buildResetFrame() {
  return new byte[]{
    (byte)0xFF, (byte)0xFF, 'W', (byte)0x03,
    '\r', '\n'
  };
}


// =============================================================================
// ENCODE ALARM FROM GUI
// =============================================================================
void encodeAlarmConfigFromUI() {
  for (int i = 0; i < 2; i++) {
    // Read from the live edit buffer if editing, otherwise from committed string
    String t = alarmThresholdEditing[i]
      ? alarmThresholdEdit[i].trim()
      : alarmThresholdStr[i].trim();
    try {
      float val     = Float.parseFloat(t);
      int   encoded = Math.round(val * 1000.0f);
      encoded = constrain(encoded, 10, 59990);
      ALR[i] = encoded;
    }
    catch (Exception e) {
      // keep previous value
    }
  }

  int bits = 0;
  int ch1 = alarmChannelDrop[1].getSelectedIndex();
  bits |= (ch1 & 0x0F);
  int h1 = alarmHystDrop[1].getSelectedIndex();
  bits |= ((h1 & 0x07) << 4);
  int d1 = alarmDirectionDrop[1].getSelectedIndex();
  if (d1 == 1) bits |= (1 << 7);
  int ch0  = alarmChannelDrop[0].getSelectedIndex();
  bits |= (ch0 & 0x0F)<<8;
  int h0 = alarmHystDrop[0].getSelectedIndex();
  bits |= ((h0 & 0x07) << 12);
  int d0 = alarmDirectionDrop[0].getSelectedIndex();
  if (d0 == 1) bits |= (1 << 15);
  ALR[2] = bits;
}

// =============================================================================
// ENCODE Out FROM GUI
// =============================================================================
void encodeOutConfigFromUI() {
  for (int i = 0; i < 2; i++) {
    // Read from the live edit buffer if editing, otherwise from committed string
    String t = OutThresholdEditing[i]     // if in treshold  field editing mode
      ? OutThresholdEdit[i].trim()        // take edited data
      : OutThresholdStr[i].trim();        // otherwise - use last commited data
    try {
      float val = Float.parseFloat(t);  // convert final text into float.
      // ===============new =============
      float factor=1000.0;
      if (OutTypeDrop[i].getSelectedIndex() ==3) {  // if type =5V range
        factor = 10000.0;                           // volt=int/factor = 50000/10000=5.0000
        int   encoded = Math.round(val * factor);        // float to int
        encoded = constrain(encoded, 20, 59990);    // clamp treshold within range
        OUT[i]                 = encoded;           // update treshold variable
        OutThresholdStr[i]   = String.format(java.util.Locale.US, "%.4f", encoded / factor); // commit new value.
      } else {                                      // if other type
        factor = 1000.0;                            // use normal factor
        int   encoded = Math.round(val * factor);
        encoded = constrain(encoded, 200, 59990);
        OUT[i]                 = encoded;
        OutThresholdStr[i]   = String.format(java.util.Locale.US, "%.3f", encoded / factor);
      }
      // =============== end new ===========
    }
    catch (Exception e) {
      // keep previous value
    }
  }

  int bits = 0;
  int ch1 = OutChannelDrop[1].getSelectedIndex();
  bits |= (ch1 & 0x0F);
  int h1 = OutHystDrop[1].getSelectedIndex();
  bits |= ((h1 & 0x07) << 4);
  int d1 = OutDirectionDrop[1].getSelectedIndex();
  if (d1 == 1) bits |= (1 << 7);
  int t1 = OutTypeDrop[1].getSelectedIndex();
  bits |= ((t1 & 0x07) << 8);
  OUT[3] = bits;

  bits = 0;
  int ch0  = OutChannelDrop[0].getSelectedIndex();
  bits |= (ch0 & 0x0F);
  int h0 = OutHystDrop[0].getSelectedIndex();
  bits |= ((h0 & 0x07) << 4);
  int d0 = OutDirectionDrop[0].getSelectedIndex();
  if (d0 == 1) bits |= (1 << 7);
  int t0 = OutTypeDrop[0].getSelectedIndex();
  bits |= ((t0 & 0x07) << 8);
  OUT[2] = bits;
}

// =============================================================================
// STATE CHANGE
// =============================================================================
void changeState(CommState newState) {
  commState         = newState;
  awaitingHandshake = false;
  scanIndex         = 0;
  updatePortList();
  updateStatusLabel();
  logDebug("State → " + newState.toString());
  logSys("State → " + newState.toString());
  println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"State → " + newState.toString());
}

void updateStatusLabel() {
  updateTitle();
  switch (commState) {
  case AUTO_SCANNING:
    statusField.setText(noBoard ? "Searching (no board)" : "Searching");
    if (confirmWin != null) {
      confirmWin.close();
      confirmWin = null;
    }
    break;
  case AUTO_CONNECTED:
    statusField.setText("Connected: "+ activePort.getSystemPortName());
    break;
  case MANUAL_NOT_CONNECTED:
    statusField.setText("Not connected");
    if (confirmWin != null) {
      confirmWin.close();
      confirmWin = null;
    }
    break;
  case MANUAL_CONNECTED:
    statusField.setText("Connected: " + (activePort != null ? activePort.getSystemPortName() : manualPortName));
    break;
  }
}

boolean isConnected() {
  return commState == CommState.AUTO_CONNECTED || commState == CommState.MANUAL_CONNECTED;
}

// ============================================
// FACTORY DEFAULT
// ============================================
void openFactoryDefaultConfirmWindow() {

  int w = 400;
  int h = 150;

  int px = (displayWidth - w) / 2;
  int py = (displayHeight - h) / 2;

  confirmWin = GWindow.getWindow(
    this,
    "Factory Default Confirmation",
    px,
    py,
    w,
    h,
    JAVA2D
    );

  confirmWin.setActionOnClose(G4P.CLOSE_WINDOW);
  confirmWin.addDrawHandler(this, "drawConfirmWindow");

  confirmText = new GLabel(
    confirmWin,
    0,
    0,
    350,
    60,
    "Are you sure you want to reset all setup and calibrations factors to default?"
    );
  confirmText.setTextAlign(GAlign.CENTER, GAlign.MIDDLE);
  confirmText.setFont(guiFont);

  btnEsc = new GButton(confirmWin, 40, 90, 120, 40);
  btnEsc.setText("Esc.");
  btnEsc.setFont(guiFont);
  btnEsc.setLocalColorScheme(GCScheme.GREEN_SCHEME);
  btnEsc.addEventHandler(this, "escButtonClicked");

  btnFactoryConfirm = new GButton(confirmWin, 210, 90, 150, 40);
  btnFactoryConfirm.setText("Factory Default");
  btnFactoryConfirm.setFont(guiFont);
  btnFactoryConfirm.setLocalColorScheme(GCScheme.RED_SCHEME);
  btnFactoryConfirm.addEventHandler(this, "confirmFactoryButtonClicked");

  statusText = new GLabel(confirmWin, 30, 170, 500, 30, "");
  statusText.setTextAlign(GAlign.CENTER, GAlign.MIDDLE);
  statusText.setFont(guiFont);
}

// --------------------------------------------------
public void drawConfirmWindow(PApplet app, GWinData data) {
  app.background(254, 240, 240);
}


// =============================================================================
// GUI EVENT HANDLERS
// =============================================================================
public void handlePortDropEvents(GDropList source, GEvent event) {
  if (event != GEvent.SELECTED) return;
  int sel = source.getSelectedIndex();
  noBoard = false;
  closeActivePort();
  if (sel == 0) {
    manualPortName = null;
    changeState(CommState.AUTO_SCANNING);
  } else {
    manualPortName = source.getSelectedText();
    followSerial   = false;
    changeState(CommState.MANUAL_NOT_CONNECTED);
    lastScanAttemptMs = millis() - MANUAL_RETRY_MS;
  }
}

public void handleSendTimeButtonEvents(GButton source, GEvent event) {
  if (event != GEvent.CLICKED) return;
  if (!isConnected()) return;
  byte[] Timeframe = buildTimeFrame();  // prepare Time frame
  // Create a target array to hold exactly 12 elements (indices 4 to 15)
  byte[] DATE = new byte[6];

  // Copy the data
  System.arraycopy(Timeframe, 4, DATE, 0, 6);  // extract only date/time from TimeFrame (exclude header and footer).
  String datetext = "";
  for (int i = 0; i < DATE.length; i++) {
    datetext += str(DATE[i]); // Convert byte to text digit

    // Add a comma separation between numbers (optional)
    if (i < DATE.length - 1) {
      datetext += ", ";
    }
  }


  logDebug("SEND TIME pressed, data= "+ datetext);
  //  logSys("User pressed SEND TIME");
  println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"User pressed SEND TIME= " + datetext);
  queueGuiFrame(Timeframe);
}


// =============================================================================
// SAVE / LOAD SETUP
// =============================================================================
public void handleSaveSetupButtonEvents(GButton source, GEvent event) {
  if (event != GEvent.CLICKED) return;
  selectOutput("Save setup as...", "saveSetupSelected", new File(logDir(), SETUP_DEFAULT_FILE));
}

public void handleLoadSetupButtonEvents(GButton source, GEvent event) {
  if (event != GEvent.CLICKED) return;
  selectInput("Load setup file", "loadSetupSelected", new File(logDir(), SETUP_DEFAULT_FILE));
}

// Dialog callbacks: selection is null when the dialog was cancelled
void saveSetupSelected(File selection) {
  if (selection != null) pendingSaveFile = selection;
}

void loadSetupSelected(File selection) {
  if (selection != null) pendingLoadFile = selection;
}

void saveSetup(File f) {
  String name = f.getName();
  if (name.indexOf('.') < 0) f = new File(f.getParentFile(), name + ".setup");

  ArrayList<String> L = buildSetupLines();

  try {
    saveStrings(f, L.toArray(new String[0]));
    logSys("Setup saved to " + f.getAbsolutePath());
    logDebug("Setup saved: " + f.getName());
  }
  catch (Exception e) {
    logDebug("Cannot save setup: " + e.getMessage());
  }
}

// The setup of this window as text lines (also used by the manager's "Save setup (all windows)")
ArrayList<String> buildSetupLines() {
  // Alarm / output set-up is saved only after it was read from the board: before that the screen shows defaults,
  // and a setup file holding them would overwrite the board's real settings the next time it is applied.
  if (alarmCfgRx) encodeAlarmConfigFromUI();     // make ALR[] match what the screen shows
  if (outCfgRx)   encodeOutConfigFromUI();       // make OUT[] match what the screen shows

  ArrayList<String> L = new ArrayList<String>();
  L.add("# AnalogLoggerMonitor setup file");
  L.add("version=" + SETUP_VERSION);
  for (int i = 0; i < 10; i++) L.add("range" + i + "=" + rangeDrop[i].getSelectedIndex());   // 0=AUTO 1=6V 2=60V
  if (alarmCfgRx) for (int i = 0; i < 3; i++) L.add("alr" + i + "=" + ALR[i]);
  if (outCfgRx)   for (int i = 0; i < 4; i++) L.add("out" + i + "=" + OUT[i]);
  L.add("interval=" + intervalSeconds);
  L.add("logName=" + (logNameEditing ? sanitizeLogName(logNameEdit) : logPrefix));
  for (int i = 0; i < 10; i++) L.add("legendName" + i + "=" + PlotLegendUser[i]);
  for (int i = 0; i < 10; i++) L.add("legendShow" + i + "=" + (legendCheck[i].isSelected() ? 1 : 0));
  return L;
}

// Read an int from the setup file, keep the current value if missing or invalid
int setupInt(HashMap<String, String> m, String key, int current, int lo, int hi) {
  String v = m.get(key);
  if (v == null) return current;
  try {
    return constrain(Integer.parseInt(v.trim()), lo, hi);
  }
  catch (Exception e) {
    logDebug("Setup: bad value for " + key);
    return current;
  }
}

void loadSetup(File f) {
  String[] lines = loadStrings(f);
  if (lines == null) {
    logDebug("Cannot read setup file: " + f.getName());
    return;
  }
  applySetupLines(lines, f.getName(), f.getAbsolutePath());
}

void applySetupLines(String[] lines, String shortName, String fullName) {
  HashMap<String, String> m = new HashMap<String, String>();
  for (String line : lines) {
    line = line.trim();
    if (line.length() == 0 || line.startsWith("#")) continue;
    int eq = line.indexOf('=');                 // first '=' only: names may contain '='
    if (eq <= 0) continue;
    m.put(line.substring(0, eq).trim(), line.substring(eq + 1));
  }
  if (!m.containsKey("version")) {
    logDebug("Not a setup file: " + shortName);
    return;
  }

  // 1) channel ranges (same bit logic as handleRangeDropEvents)
  for (int i = 0; i < 10; i++) {
    int sel = setupInt(m, "range" + i, rangeDrop[i].getSelectedIndex(), 0, 2);
    int bit = 1 << i;
    if (sel == 0) {
      ADC[11] &= ~bit;
      ADC[10] |=  bit;
    } else if (sel == 1) {
      ADC[11] |=  bit;
      ADC[10] &= ~bit;
    } else {
      ADC[11] |=  bit;
      ADC[10] |=  bit;
    }
  }
  updateRangeDropsFromADC10();

  // 2) alarms
  ALR[0] = setupInt(m, "alr0", ALR[0], 10, 59990);
  ALR[1] = setupInt(m, "alr1", ALR[1], 10, 59990);
  ALR[2] = setupInt(m, "alr2", ALR[2], 0, 65535);
  updateAlarmGUIFromALR();

  // 3) outs
  OUT[0] = setupInt(m, "out0", OUT[0], 20, 59990);
  OUT[1] = setupInt(m, "out1", OUT[1], 20, 59990);
  OUT[2] = setupInt(m, "out2", OUT[2], 0, 65535);
  OUT[3] = setupInt(m, "out3", OUT[3], 0, 65535);
  updateOutGUIFromOUT();      // first pass sets the type / direction / hysteresis drop-downs
  updateOutGUIFromOUT();      // second pass formats the thresholds with the new type

  // 4) time interval
  int sec = setupInt(m, "interval", intervalSeconds, 1, 1800);
  for (int i = 0; i < intervalLabels.length; i++) {
    if (Integer.parseInt(intervalLabels[i]) == sec) {
      intervalSlider.setValue(i);
      break;
    }
  }

  // 5) legend names and checkboxes
  for (int i = 0; i < 10; i++) {
    String nm = m.get("legendName" + i);
    if (nm != null) {
      nm = nm.trim();
      if (nm.length() > LEGEND_EDIT_MAX_CHARS) nm = nm.substring(0, LEGEND_EDIT_MAX_CHARS);
      if (nm.length() > 0) PlotLegendUser[i] = nm;
    }
    legendEditing[i] = false;
    int show = setupInt(m, "legendShow" + i, legendCheck[i].isSelected() ? 1 : 0, 0, 1);
    legendCheck[i].setSelected(show == 1);
    relabelLegendPoints(i);       // also refreshes the plot
  }
  saveLegendUser();
  plotVisDirty = true;

  // 5b) ADC log file name prefix
  String ln = m.get("logName");
  if (ln != null) applyLogName(ln.trim());

  // 6) send to the device when connected
  if (isConnected()) {
    queueGuiFrame(buildRangeFrame());
    if (m.containsKey("alr0") || alarmCfgRx) queueGuiFrame(buildAlarmWriteFrame());   // never write unread defaults to the board
    if (m.containsKey("out0") || outCfgRx)   queueGuiFrame(buildOutWriteFrame());
  }

  logSys("Setup loaded from " + fullName);
  logDebug("Setup loaded: " + shortName + (isConnected() ? " (sent to device)" : " (not connected: the device's own settings will replace these on connection)"));
}

public void handleRangeDropEvents(GDropList source, GEvent event) {
  if (event != GEvent.SELECTED) return;
  for (int pair = 0; pair < 10; pair++) {
    if (source == rangeDrop[pair]) {
      int sel      = source.getSelectedIndex();
      int autoBit  = 1 << (pair);
      int rBit0    = 1 << (pair);
      //      int rBit1    = 1 << (pair * 2 + 1);
      if (sel == 0) {
        ADC[11] &= ~autoBit;
        ADC[10] |= (rBit0);
      } else if (sel == 1) {
        ADC[11] |= autoBit;
        ADC[10] &= ~(rBit0);
      } else {
        ADC[11] |= autoBit;
        ADC[10] |= (rBit0);
      }
      String label = sel == 0 ? "AUTO" : sel == 1 ? "6V" : "60V";
      logDebug("RANGE-" + pair + " → " + label + " ADC[10]=0x" + hex(ADC[10]) + " ADC[11]=0x" + hex(ADC[11]));
      logSys("RANGE- A(" + pair + ") changed to " + label);
      println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"RANGE - A(" + pair + ") changed to " + label);
      if (isConnected()) queueGuiFrame(buildRangeFrame());
      break;
    }
  }
}

public void handleAlarmChannelEvents(GDropList source, GEvent event) {
  if (event != GEvent.SELECTED) return;
  if (!alarmCfgRx) { updateAlarmGUIFromALR(); return; }   // board set-up not read yet: never write the unread defaults to the board
  try {
    encodeAlarmConfigFromUI();
    logDebug("Alarm channel changed, A1="+alarmChannelDrop[0].getSelectedText() + "A2="+alarmChannelDrop[1].getSelectedText());
    logSys("Alarm channel changed, A1="+alarmChannelDrop[0].getSelectedText() + "A2="+alarmChannelDrop[1].getSelectedText());
    println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Alarm channel changed, A1="+alarmChannelDrop[0].getSelectedText() + "A2="+alarmChannelDrop[1].getSelectedText());
    if (isConnected()) queueGuiFrame(buildAlarmWriteFrame());
  }
  catch (Exception e) {
    println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Alarm channel change error");
  }
}

public void handleAlarmDirectionEvents(GDropList source, GEvent event) {
  if (event != GEvent.SELECTED) return;
  if (!alarmCfgRx) { updateAlarmGUIFromALR(); return; }   // board set-up not read yet: never write the unread defaults to the board
  try {
    int number=0;
    boolean OK=true;
    if (source == alarmDirectionDrop[0]) {  // check what triggered the event.
      number=0;
    } else {
      number=1;
    }
    // Replace anything that is NOT a digit or a period with an empty string
    String cleanText = alarmHystDrop[number].getSelectedText();
    cleanText = cleanText.replaceAll("[^\\d.]", "");  // take only digits + point.

    // Convert the cleaned string directly to a float
    float HYSTvalue = float(cleanText);
    if (alarmDirectionDrop[number].getSelectedIndex() ==0) {  // if above
      if (float(alarmThresholdStr[number]) <= HYSTvalue) {  // if not alowed
        OK=false;
      }
    } else {                                                  // if below
      if ((float(alarmThresholdStr[number]) + HYSTvalue) >= 60) {  // if not alowed
        OK=false;
      }
    }
    if (OK) {
      encodeAlarmConfigFromUI();
      logDebug("Alarm "+number+" direction changed to:"+alarmDirectionDrop[number].getSelectedText());
      logSys("Alarm "+number+" direction changed to:"+alarmDirectionDrop[number].getSelectedText());
      println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Alarm "+number+" direction changed to"+alarmDirectionDrop[number].getSelectedText());
      if (isConnected()) queueGuiFrame(buildAlarmWriteFrame());
    } else {
      logDebug("Alarm "+number+" direction changed conflict, rejected: "+alarmDirectionDrop[number].getSelectedText());
      logSys("Alarm "+number+" direction changed conflict, rejected: "+alarmDirectionDrop[number].getSelectedText());
      println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Alarm "+number+" direction changed conflict, rejected: "+alarmDirectionDrop[number].getSelectedText());
      updateAlarmGUIFromALR();                         // put the dropdown back: the rejected value must not be sent with a later change
    }
  }
  catch (Exception e) {
    println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Alarm direction change error");
  }
}

public void handleAlarmHystEvents(GDropList source, GEvent event) {
  if (event != GEvent.SELECTED) return;
  if (!alarmCfgRx) { updateAlarmGUIFromALR(); return; }   // board set-up not read yet: never write the unread defaults to the board
  try {
    int number=0;
    boolean OK=true;
    if (source == alarmHystDrop[0]) {  // check what triggered the event.
      number=0;
    } else {
      number=1;
    }
    // Replace anything that is NOT a digit or a period with an empty string
    String cleanText = alarmHystDrop[number].getSelectedText();
    cleanText = cleanText.replaceAll("[^\\d.]", "");  // take only digits + point.

    // Convert the cleaned string directly to a float
    float HYSTvalue = float(cleanText);
    if (alarmDirectionDrop[number].getSelectedIndex() ==0) {  // if above
      if (float(alarmThresholdStr[number]) <= HYSTvalue) {  // if not alowed
        OK=false;
      }
    } else {                                                  // if below
      if ((float(alarmThresholdStr[number]) + HYSTvalue) >= 60) {  // if not alowed
        OK=false;
      }
    }
    if (OK) {
      encodeAlarmConfigFromUI();
      logSys("Alarm "+number+" hysteresis changed to:"+ alarmHystDrop[number].getSelectedText());
      logDebug("Alarm "+number+" hysteresis changed to:"+ alarmHystDrop[number].getSelectedText());
      println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Alarm "+number+" hysteresis changed to:"+ alarmHystDrop[number].getSelectedText());
      if (isConnected()) queueGuiFrame(buildAlarmWriteFrame());
    } else {
      logSys("Alarm "+number+" hysteresis changed conflict, rejected:"+ alarmHystDrop[number].getSelectedText());
      logDebug("Alarm "+number+" hysteresis changed conflict, rejected:"+ alarmHystDrop[number].getSelectedText());
      println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Alarm "+number+" hysteresis changed conflict, rejected:"+ alarmHystDrop[number].getSelectedText());
      updateAlarmGUIFromALR();
    }
  }
  catch (Exception e) {
    println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Alarm hysteresis change error");
  }
}

public void handleOutChannelEvents(GDropList source, GEvent event) {
  if (event != GEvent.SELECTED) return;
  if (!outCfgRx) { updateOutGUIFromOUT(); return; }        // board set-up not read yet: never write the unread defaults to the board
  try {
    int number=0;
    if (source == OutChannelDrop[0]) {  // check what triggered the event.
      number=0;
    } else {
      number=1;
    }
    encodeOutConfigFromUI();
    logDebug("Out "+number+"  channel changed to: "+OutChannelDrop[number].getSelectedText());
    logSys("Out "+number+"  channel changed to: "+OutChannelDrop[number].getSelectedText());
    println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Out "+number+"  channel changed to: "+OutChannelDrop[number].getSelectedText());
    if (isConnected()) queueGuiFrame(buildOutWriteFrame());
  }
  catch (Exception e) {
    println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Out channel change error");
  }
}

public void handleOutDirectionEvents(GDropList source, GEvent event) {
  if (event != GEvent.SELECTED) return;
  if (!outCfgRx) { updateOutGUIFromOUT(); return; }        // board set-up not read yet: never write the unread defaults to the board
  try {
    // ==========test conflict ===========
    int number=0;
    boolean OK=true;
    if (source == OutDirectionDrop[0]) {  // check what triggered the event.
      number=0;
    } else {
      number=1;
    }
    // Replace anything that is NOT a digit or a period with an empty string
    String cleanText = OutHystDrop[number].getSelectedText();
    cleanText = cleanText.replaceAll("[^\\d.]", "");  // take only digits + point.

    // Convert the cleaned string directly to a float
    float HYSTvalue = float(cleanText);
    if (OutDirectionDrop[number].getSelectedIndex() ==0) {  // if above
      if (float(OutThresholdStr[number]) <= HYSTvalue) {  // if not alowed
        OK=false;
      }
    } else {                                                  // if below
      if ((float(OutThresholdStr[number]) + HYSTvalue) >= 60) {  // if not alowed
        OK=false;
      }
    }
    if (OutTypeDrop[number].getSelectedIndex() == 3) OK = true;      // 5 V D/A output: no hysteresis (same exemption as the hysteresis handler)
    if (OK) {
      encodeOutConfigFromUI();
      logDebug("Out "+number+" direction changed to:"+OutDirectionDrop[number].getSelectedText());
      logSys("Out "+number+" direction changed to:"+OutDirectionDrop[number].getSelectedText());
      println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Out "+number+" direction changed to"+OutDirectionDrop[number].getSelectedText());
      if (isConnected()) queueGuiFrame(buildOutWriteFrame());
    } else {
      logDebug("Out "+number+" direction changed conflict, rejected: "+OutDirectionDrop[number].getSelectedText());
      logSys("Out "+number+" direction changed conflict, rejected: "+OutDirectionDrop[number].getSelectedText());
      println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Out "+number+" direction changed conflict, rejected: "+OutDirectionDrop[number].getSelectedText());
      updateOutGUIFromOUT();
    }
    // ===================================
  }
  catch (Exception e) {
    println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Out direction change error");
  }
}

public void handleOutHystEvents(GDropList source, GEvent event) {
  if (event != GEvent.SELECTED) return;
  if (!outCfgRx) { updateOutGUIFromOUT(); return; }        // board set-up not read yet: never write the unread defaults to the board
  try {
    // ========= add conflict checking ============
    int number=0;
    boolean OK=true;
    if (source == OutHystDrop[0]) {  // check what triggered the event.
      number=0;
    } else {
      number=1;
    }
    if (OutTypeDrop[number].getSelectedIndex() !=3) {  // if type not =5V range
      // Replace anything that is NOT a digit or a period with an empty string
      String cleanText = OutHystDrop[number].getSelectedText();
      cleanText = cleanText.replaceAll("[^\\d.]", "");  // take only digits + point.

      // Convert the cleaned string directly to a float
      float HYSTvalue = float(cleanText);
      if (OutDirectionDrop[number].getSelectedIndex() ==0) {  // if above
        if (float(OutThresholdStr[number]) <= HYSTvalue) {  // if not alowed
          OK=false;
        }
      } else {                                                  // if below
        if ((float(OutThresholdStr[number]) + HYSTvalue) >= 60) {  // if not alowed
          OK=false;
        }
      }
      if (OK) {
        encodeOutConfigFromUI();
        logSys("Out "+number+" hysteresis changed to:"+ OutHystDrop[number].getSelectedText());
        logDebug("Out "+number+" hysteresis changed to:"+OutHystDrop[number].getSelectedText());
        println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Out "+number+" hysteresis changed to:"+ OutHystDrop[number].getSelectedText());
        if (isConnected()) queueGuiFrame(buildOutWriteFrame());
      } else {
        logSys("Out "+number+" hysteresis changed conflict, rejected:"+ OutHystDrop[number].getSelectedText());
        logDebug("Out "+number+" hysteresis changed conflict, rejected:"+ OutHystDrop[number].getSelectedText());
        println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Out "+number+" hysteresis changed conflict, rejected:"+ OutHystDrop[number].getSelectedText());
        updateOutGUIFromOUT();
      }
    } else {                              // if type =5V D/A
      encodeOutConfigFromUI();
    }
    // ========= end conflict checking ============
  }
  catch (Exception e) {
    println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Out hysteresis change error");
  }
}

public void handleOutTypeEvents(GDropList source, GEvent event) {
  if (event != GEvent.SELECTED) return;
  if (!outCfgRx) { updateOutGUIFromOUT(); return; }        // board set-up not read yet: never write the unread defaults to the board
  try {
    encodeOutConfigFromUI();
    int number=0;
    if (source == OutTypeDrop[0]) {  // check what triggered the event.
      number=0;
    } else {
      number=1;
    }
    logSys("Output Type changed to: "+ OutTypeDrop[number].getSelectedText());
    logDebug("Output Type changed to: "+ OutTypeDrop[number].getSelectedText());
    if (isConnected()) queueGuiFrame(buildOutWriteFrame());
  }
  catch (Exception e) {
    println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Out Type Error "+ e.getMessage());
    e.printStackTrace();
  }
}

public void handleIntervalSliderEvents(GValueControl slider, GEvent event) {
  applyIntervalFromSlider();
}

void applyIntervalFromSlider() {
  if (intervalSlider == null) return;
  int idx = constrain(Math.round(intervalSlider.getValueF()), 0, intervalLabels.length - 1);
  try {
    int parsed = Integer.parseInt(intervalLabels[idx]);
    if (parsed != intervalSeconds) {
      intervalSeconds = parsed;
      println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Interval set to " + intervalSeconds + " Sec (tick " + idx + ")");
      logDebug("Interval set to " + intervalSeconds + " Sec (tick " + idx + ")");
      logSys("Interval set to " + intervalSeconds + " Sec (tick " + idx + ")");
    }
  }
  catch (Exception e) {
    intervalSeconds = 2;
  }
}

public void handleLegendCheckEvents(GCheckbox source, GEvent event) {
  plotVisDirty = true;      // checkbox changed: re-apply visibility
}

// --------------------------------------------------
public void mainFactoryButtonClicked(GButton source, GEvent event) {
  if (event == GEvent.CLICKED) {
    openFactoryDefaultConfirmWindow();
  }
}

// --------------------------------------------------
public void escButtonClicked(GButton source, GEvent event) {
  if (event == GEvent.CLICKED) {
    if (confirmWin != null) {
      confirmWin.close();
      confirmWin = null;
    }
  }
}

// --------------------------------------------------
public void confirmFactoryButtonClicked(GButton source, GEvent event) {
  if (event != GEvent.CLICKED) return;
  if (!isConnected()) {                             // nothing can be sent: leave the channel names untouched and say so
    logSys("Factory Default NOT sent: the board is not connected");
    logDebug("Factory Default NOT sent: the board is not connected");
    if (confirmWin != null) {
      confirmWin.close();
      confirmWin = null;
    }
    return;
  }
  resetLegendUser();
  logDebug("Factory Default sent");
  logSys("Factory Default sent");
  println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"User send Factory Default");
  queueGuiFrame(buildResetFrame());
  if (confirmWin != null) {
    confirmWin.close();
    confirmWin = null;
  }
}



// =============================================================================
// DEBUG LOG
// =============================================================================
synchronized void logDebug(String msg) {
  String ts   = new SimpleDateFormat("dd:MM:yyyy; HH:mm:ss").format(new Date());
  String line = "[" + ts + "] " + msg;
  if (isChild) println("DBG " + line);          // also in logs/child_N.txt
  debugMessages.add(line);
  if (debugMessages.size() > DEBUG_BUF_SIZE) debugMessages.remove(0);

  StringBuilder sb = new StringBuilder();
  for (int i = debugMessages.size() - 1; i >= 0; i--)
    sb.append(debugMessages.get(i)).append("\n");
  debugAreaPending = sb.toString();
  debugAreaDirty   = true;
}

// =============================================================================
// FILE LOGGING
// =============================================================================
String legendFilePath() {
  return logDir() + LEGEND_FILE;
}

// <app folder>/logs/<device folder>/   (device folder = USB serial number, later: nickname)
String logDir() {
  String dir = sketchPath() + File.separator + "logs";
  if (deviceDirName != null) dir += File.separator + deviceDirName;
  File   folder = new File(dir);
  if (!folder.exists()) folder.mkdirs();
  return dir + File.separator;
}

void openSysLog() {
  Calendar c = Calendar.getInstance();
  sysLogMonth = c.get(Calendar.MONTH);
  String fname = String.format(java.util.Locale.US, "SYS-DATA_%02d-%02d-%04d.log",
    c.get(Calendar.DAY_OF_MONTH), c.get(Calendar.MONTH) + 1, c.get(Calendar.YEAR));
  sysLogPath = logDir() + fname;
  try {
    File f = new File(sysLogPath);
    if (!f.exists()) f.createNewFile();
    sysLog = new PrintWriter(new BufferedWriter(new FileWriter(f, true)));
    for (String pl : pendingSys) sysLog.println(pl);   // lines logged before the folder was known
    pendingSys.clear();
    sysLog.flush();
    println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"SYS log: " + sysLogPath);
  }
  catch (Exception e) {
    println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Cannot open SYS log: " + e.getMessage());
  }
}

void openAdcLog(String reason) {
  if (deviceDirName == null) {                     // no device yet -> no folder to write to
    logDebug("ADC log will start when a device is connected");
    return;
  }
  Calendar c = Calendar.getInstance();
  adcLogDay = c.get(Calendar.DAY_OF_MONTH);
  String fname = String.format(java.util.Locale.US, "%s_%02d-%02d-%04d.log", logPrefix,
    c.get(Calendar.DAY_OF_MONTH), c.get(Calendar.MONTH) + 1, c.get(Calendar.YEAR));
  adcLogPath = logDir() + fname;
  try {
    File f = new File(adcLogPath);
    if (!f.exists()) f.createNewFile();
    adcLog = new PrintWriter(new BufferedWriter(new FileWriter(f, true)));
    println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"ADC log: " + adcLogPath);
    appendAdcLogLine(reason);
  }
  catch (Exception e) {
    println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"Cannot open ADC log: " + e.getMessage());
  }
}

// ---- ADC logging switch -----------------------------------------------------
String sanitizeLogName(String s) {
  if (s == null) s = "";
  StringBuilder sb = new StringBuilder();
  for (int i = 0; i < s.length() && sb.length() < LOG_NAME_MAX; i++) {
    char ch = s.charAt(i);
    if ((ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '_' || ch == '-')
      sb.append(ch);
    else if (ch == ' ') sb.append('_');
  }
  return sb.length() == 0 ? LOG_NAME_DEFAULT : sb.toString();
}

void closeAdcLog() {
  if (adcLog != null) {
    adcLog.flush();
    adcLog.close();
    adcLog = null;
  }
}

void setAdcLogging(boolean on) {
  if (on) {
    if (logNameEditing) { logNameEditing = false; commitLogName(); }   // finish an edit in progress; field is locked while logging
    adcLogEnabled   = true;
    firstConnection = true;                       // do not let the first-connect hook open a second log
    closeAdcLog();
    openAdcLog("LOGGING STARTED (user)");
    if (adcLog != null) {
      logDebug("ADC logging ON: " + logPrefix + "_DD-MM-YYYY.log");
      logSys("ADC logging ON: " + adcLogPath);
    } else {
      logDebug(deviceDirName == null ? "ADC logging armed: it starts when a board is connected" : "ADC log file could not be opened - will retry");
    }
  } else {
    appendAdcLogLine("LOGGING STOPPED (user)");
    adcLogEnabled = false;
    closeAdcLog();
    logDebug("ADC logging OFF");
    logSys("ADC logging OFF");
  }
}

// Log name coming from a setup file. Logging ON: the log switches to the new file now.
// Logging OFF: the name is just stored (field stays editable).
void applyLogName(String raw) {
  String nm = sanitizeLogName(raw);
  if (nm.equals(logPrefix)) return;
  logNameEditing = false;
  if (adcLogEnabled) {
    appendAdcLogLine("LOG NAME CHANGED (setup) -> " + nm);
    logPrefix = nm;
    closeAdcLog();
    openAdcLog("LOGGING CONTINUED (name from setup)");
  } else {
    logPrefix = nm;
  }
  logDebug("Log file name: " + nm + "_DD-MM-YYYY.log");
}

public void handleLogCheckEvents(GCheckbox source, GEvent event) {
  if (source != chkLog) return;
  setAdcLogging(chkLog.isSelected());
}

void drawLogNameHint() {
  fill(90);
  textSize(12);
  String shown = logNameEditing ? sanitizeLogName(logNameEdit) : logPrefix;
  text("Log file: " + shown + "_DD-MM-YYYY.log", DEBUG_X, VIRT_H - 54);
  if (!adcLogEnabled) {   // one line below; shrunk if needed so it never leaves the window
    String hint = "(logging OFF - click the name to edit, tick LOG to start logging)";
    float  maxW = VIRT_W - DEBUG_X - 12;
    float  tw   = textWidth(hint);
    if (tw > maxW) textSize(12 * maxW / tw);
    text(hint, DEBUG_X, VIRT_H - 38);
  }
  textSize(16);
}

// ---- native log-name field (same technique as the legend fields) ----------------
void drawLogNameField() {
  textFont(pGuiFont);
  textAlign(LEFT, CENTER);
  String display = logNameEditing ? logNameEdit : logPrefix;
  boolean locked = adcLogEnabled;
  fill(locked ? color(225) : color(255));
  strokeWeight(logNameEditing ? 2 : 1);
  stroke(logNameEditing ? color(30, 100, 220) : color(130, 130, 160));
  rect(logFieldX, logFieldY, LOG_FIELD_W, LOG_FIELD_H, 2);
  fill(locked ? color(90) : color(0));
  noStroke();
  text(display, logFieldX + 4, logFieldY + LOG_FIELD_H * 0.5f);
  if (logNameEditing) {
    int   clamped = min(logNameCursor, display.length());
    float tw      = textWidth(display.substring(0, clamped));
    int   cx      = logFieldX + 4 + (int) tw;
    stroke(0);
    strokeWeight(1);
    line(cx, logFieldY + 3, cx, logFieldY + LOG_FIELD_H - 3);
  }
  textAlign(LEFT, BASELINE);
  strokeWeight(1);
}

void commitLogName() {
  String s = sanitizeLogName(logNameEdit);
  if (logNameEdit.trim().length() == 0) s = logPrefix;      // empty -> keep the old name
  logPrefix = s;
}

void handleLogNameKey() {
  String s   = logNameEdit;
  int    cur = min(logNameCursor, s.length());
  if (key == ENTER || key == RETURN) {
    logNameEditing = false;
    commitLogName();
  } else if (escPressed) {
    logNameEditing = false;                         // discard the edit, committed name untouched
  } else if (key == BACKSPACE) {
    if (cur > 0) { logNameEdit = s.substring(0, cur - 1) + s.substring(cur); logNameCursor = cur - 1; }
  } else if (key == DELETE) {
    if (cur < s.length()) logNameEdit = s.substring(0, cur) + s.substring(cur + 1);
  } else if (key == CODED && keyCode == LEFT) {
    if (cur > 0) logNameCursor = cur - 1;
  } else if (key == CODED && keyCode == RIGHT) {
    if (cur < s.length()) logNameCursor = cur + 1;
  } else if (key == CODED && keyCode == java.awt.event.KeyEvent.VK_HOME) {
    logNameCursor = 0;
  } else if (key == CODED && keyCode == java.awt.event.KeyEvent.VK_END) {
    logNameCursor = s.length();
  } else if (key != CODED && key >= 32 && key < 127) {
    char ch = key;
    if (ch == ' ') ch = '_';
    boolean ok = (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '_' || ch == '-';
    if (!ok || s.length() >= LOG_NAME_MAX) return;
    logNameEdit = s.substring(0, cur) + ch + s.substring(cur);
    logNameCursor = cur + 1;
  }
}

void logSys(String msg) {
  String ts = new SimpleDateFormat("yyyy-MM-dd HH:mm:ss").format(new Date());
  if (sysLog == null) {                            // folder not known yet (or already closed): keep the line
    if (pendingSys.size() < 200) pendingSys.add(ts + " | " + msg);
    return;
  }
  PrintWriter sl = sysLog;                         // local copy: another thread may close it meanwhile
  if (sl == null) return;
  sl.println(ts + " | " + msg);
  sl.flush();
}

void appendAdcLog() {
  if (adcLog == null) return;
  if (!isConnected()) {
    appendAdcLogLine("Not Connected");
    return;
  }
  if ((millis() - lastAdcFrameMs) > ADC_STALE_MS) {   // connected but no fresh ADC frame
    if (millis() - connectedMs < ADC_STALE_MS) return;  // just connected: the first ADC frame is not here yet, no line
    appendAdcLogLine("No Data");
    return;
  }
  StringBuilder sb = new StringBuilder();
  sb.append(new SimpleDateFormat("yyyy-MM-dd HH:mm:ss").format(new Date())).append(" | ");
  for (int i = 0; i < 10; i++) {
    boolean is60V = ((ADC[10] >> i) & 1) == 1;
    if (adcOvrld[i]) sb.append("OVRLD");
    else sb.append(is60V ? String.format(java.util.Locale.US, "%.3f", floatADC[i]) : String.format(java.util.Locale.US, "%.4f", floatADC[i]));
    sb.append(",");
  }
  sb.append(String.format(java.util.Locale.US, "0x%04X", ADC[10]));
  sb.append(",");
  sb.append(String.format(java.util.Locale.US, "0x%04X", ADC[11]));
  adcLog.println(sb.toString());
  adcLog.flush();
}

void appendAdcLogLine(String msg) {
  PrintWriter al = adcLog;
  if (al == null) return;
  String ts = new SimpleDateFormat("yyyy-MM-dd HH:mm:ss").format(new Date());
  al.println(ts + " | " + msg);
  al.flush();
}

void checkLogRotation() {
  if (exiting) return;                              // closing: never reopen a log file
  Calendar c        = Calendar.getInstance();
  int      curMonth = c.get(Calendar.MONTH);
  int      curDay   = c.get(Calendar.DAY_OF_MONTH);

  if (deviceDirName != null && curMonth != sysLogMonth) {
    if (sysLog != null) {
      sysLog.flush();
      sysLog.close();
      sysLog = null;
    }
    openSysLog();
    logSys("SYSTEM START (monthly rotate)");
    println(year() + ":" + month() + ":" + day() + "; " + hour()+ ":" + minute()+ ":" + second()+ "- "+"SYSTEM START (monthly rotate)");
  }

  if (adcLogEnabled && firstConnection) {
    if (adcLog != null && curDay != adcLogDay) {
      closeAdcLog();                                    // end of day: close the old file ...
      openAdcLog("NEW DAY (file rotated)");              // ... and start <name>_<new date>.log
    } else if (adcLog == null && deviceDirName != null && millis() - adcLogRetryMs > 30000) {
      adcLogRetryMs = millis();                         // an earlier open failed: try again
      openAdcLog("LOG REOPENED");
    }
  }
}

// =============================================================================
// CLEANUP
// =============================================================================
// Called from exit() (main tab) when a board window closes: close port and logs.
void deviceCleanup() {
  try {
    appendAdcLogLine("WINDOW CLOSED");
    logSys("Window closed");
  }
  catch (Exception e) {
  }
  closeActivePort();
  if (sysLog != null) {
    sysLog.flush();
    sysLog.close();
    sysLog = null;
  }
  closeAdcLog();
}


// =============================================================================
// MULTI-DEVICE SUPPORT, board-window side (one process per board)
// The manager (main tab) starts this program with -Dadc.child=1 and talks to it over a
// local socket: it sends ARRANGE / TOP / LOG / SENDTIME / OWNED / CLOSE, and this window
// reports STATE lines and NODEVICE.
// =============================================================================
static final long ONESHOT_GAP_MS = 100;       // pause between ports in one-shot mode

// Board signature: only USB ports with this VID/PID (CP2102C) and a serial number are used.
// Set REQUIRE_SIGNATURE to false to accept any USB serial port that has a serial number.
static final boolean REQUIRE_SIGNATURE = true;
static final int     BOARD_VID = 0x10C4;      // Silicon Labs
static final int     BOARD_PID = 0xEA64;      // as reported for your CP2102C boards

volatile boolean devReady = false;
int          scanTried  = 0;        // ports tried in the current one-shot pass
int          scanTarget = 0;        // ports present when the window opened
String       deviceSerial  = null;  // USB serial number of the board owned by this window
String       deviceDirName = null;  // folder under logs/ (serial number; nickname in a later stage)
boolean      followSerial  = false; // true: after a disconnect look for the board by serial number
ArrayList<String> pendingSys = new ArrayList<String>();   // SYS-log lines kept until the folder is known
volatile HashSet<String> ownedByOthers = new HashSet<String>();   // serial numbers used by other windows
long         stateSentMs = 0;
volatile boolean exiting = false;
volatile boolean pendingClose = false;   // CLOSE from the manager: exit() must run on the draw thread, not on the socket thread
long         connectedMs = 0;       // millis() of the last successful handshake
String       startNick = "", startNickSerial = "";   // nickname restored at start-up
String       startSetupText = null;                  // setup restored at start-up (applied after the first connection)
String       scanOnly = null;       // first scan: only this port (assigned by the manager)
boolean      noBoard = false;       // "Add device" found no board; window waits for the user

// requests from the manager (set on the IPC thread, executed on the draw thread)
volatile String  pendingNickCmd  = null;    // manager: "this board had the nickname X when it was last open"
volatile boolean pendingGetSetup = false;   // manager wants this window's setup
volatile String  pendingApplyText = null;   // manager sends a setup to apply (and a nickname)
volatile String  pendingApplyNick = null;
volatile int     pendingLog      = -1;      // -1 none, 0 = stop ADC logging, 1 = start
volatile boolean pendingSendTime = false;
volatile int     pendingInterval = -1;      // seconds from the manager, -1 none
volatile boolean pendingFront    = false;
volatile int     pendingShow     = -1;      // from the manager: 1 = open this window, 0 = hide it (the board keeps running and logging)
volatile boolean winVisible      = true;
boolean          startHidden     = false;   // started by the manager without a visible window
boolean          visInit         = false;
volatile boolean pendingFactory  = false;
volatile boolean topOn           = false;

volatile java.net.Socket ipcSock = null;
volatile PrintWriter     ipcOut  = null;
// Lines for the manager go through a queue and a writer thread: a slow or stuck manager can no longer block
// draw() or the serial thread (they used to wait on the same monitor as logDebug / queueGuiFrame).
final java.util.concurrent.LinkedBlockingQueue<String> ipcQueue = new java.util.concurrent.LinkedBlockingQueue<String>(2000);

void ipcStart() {
  if (mgrPort <= 0) return;
  Thread t = new Thread(new Runnable() {
    public void run() {
      try {
        ipcSock = new java.net.Socket(java.net.InetAddress.getLoopbackAddress(), mgrPort);
        final PrintWriter pw = new PrintWriter(new OutputStreamWriter(ipcSock.getOutputStream(), "UTF-8"), true);
        ipcQueue.clear();
        ipcOut  = pw;
        Thread wt = new Thread(new Runnable() {
          public void run() {
            try {
              while (true) {
                String l = ipcQueue.take();
                pw.println(l);
                if (pw.checkError()) break;                 // manager gone: the reader loop ends too
              }
            }
            catch (InterruptedException e) {
            }
          }
        }
        );
        wt.setDaemon(true);
        wt.start();
        ipcSend("HELLO|" + winId);
        BufferedReader r = new BufferedReader(new InputStreamReader(ipcSock.getInputStream(), "UTF-8"));
        String line;
        while ((line = r.readLine()) != null) ipcHandle(line);
      }
      catch (Exception e) {
        println("IPC error: " + e.getMessage());
      }
      // manager closed the connection (or died): this window ends too
      requestClose();
    }
  }
  );
  t.setDaemon(true);
  t.start();
}

// exit() must run on the draw thread (it closes the logs and the serial port that draw() is using).
// If draw() does not pick the request up within 3 s (stuck or paused), exit from here as a fallback.
void requestClose() {
  if (exiting) return;
  pendingClose = true;
  try {
    for (int i = 0; i < 30 && !exiting; i++) Thread.sleep(100);
  }
  catch (InterruptedException e) {
  }
  if (!exiting) exit();
}

void ipcSend(String line) {
  if (ipcOut != null) ipcQueue.offer(line);       // queue full (manager not reading): the line is dropped, never blocks
}

void ipcHandle(String line) {
  String[] p = line.split("\\|", -1);
  try {
    if (p[0].equals("OWNED")) {
      HashSet<String> h = new HashSet<String>();
      if (p.length > 1 && p[1].length() > 0) for (String x : p[1].split(",")) if (x.length() > 0) h.add(x);
      ownedByOthers = h;
    } else if (p[0].equals("NICK")) {
      pendingNickCmd = p[1];
    } else if (p[0].equals("GETSETUP")) {
      pendingGetSetup = true;
    } else if (p[0].equals("APPLYSETUP")) {
      pendingApplyNick = p[1];
      pendingApplyText = urlDec(p[2]);
    } else if (p[0].equals("NAMES")) {
      HashSet<String> h = new HashSet<String>();
      if (p.length > 1 && p[1].length() > 0) for (String x : p[1].split(",")) if (x.length() > 0) h.add(x.toLowerCase());
      namesByOthers = h;
    } else if (p[0].equals("ARRANGE")) {
      arrangeSelf(Integer.parseInt(p[1]), Integer.parseInt(p[2]), Integer.parseInt(p[3]), Integer.parseInt(p[4]));
    } else if (p[0].equals("TOP")) {
      topOn = p[1].equals("1");
      surface.setAlwaysOnTop(topOn);
    } else if (p[0].equals("INTERVAL")) {
      pendingInterval = Integer.parseInt(p[1].trim());
    } else if (p[0].equals("FRONT")) {
      pendingFront = true;
    } else if (p[0].equals("SHOW")) {
      pendingShow = p[1].equals("1") ? 1 : 0;
    } else if (p[0].equals("FACTORY")) {
      pendingFactory = true;
    } else if (p[0].equals("LOG")) {
      pendingLog = p[1].equals("1") ? 1 : 0;
    } else if (p[0].equals("SENDTIME")) {
      pendingSendTime = true;
    } else if (p[0].equals("CLOSE")) {
      requestClose();
    }
  }
  catch (Exception e) {
    println("IPC command error: " + line + " -> " + e.getMessage());
  }
}

String nz(String s) {
  return (s == null) ? "" : s;
}

// One sample for the combined plot in the manager window (same moment as the log line)
void sendPlotSample() {
  if (!isConnected() || (millis() - lastAdcFrameMs) > ADC_STALE_MS) return;
  StringBuilder sb = new StringBuilder();
  sb.append("DATA|").append(winId).append("|").append(System.currentTimeMillis()).append("|").append(intervalSeconds).append("|");
  for (int i = 0; i < 10; i++) {
    if (i > 0) sb.append(",");
    if (adcOvrld[i]) sb.append("NaN");
    else sb.append(floatADC[i]);
  }
  sb.append("|").append(ADC[10]);                       // range bits: the manager shows 3 decimals in the 60 V range, 4 in the 6 V range
  ipcSend(sb.toString());
}

void sendStateIfDue() {
  if (millis() - stateSentMs < 500) return;
  stateSentMs = millis();
  ipcSend("STATE|" + winId + "|" + (isConnected() ? 1 : 0) + "|" + (commState == CommState.AUTO_SCANNING ? 1 : 0)
    + "|" + nz(deviceSerial) + "|" + nz(manualPortName) + "|" + nz(deviceDirName) + "|" + (noBoard ? 1 : 0) + "|" + nickname
    + "|" + intervalSeconds + "|" + (adcLogEnabled ? 1 : 0) + "|" + (winVisible ? 1 : 0));
  if (isConnected() && alarmCfgRx) {                    // ALARM(1)/(2) set-up of the board: channel, direction, threshold mV, hysteresis index
    ipcSend("ALM|" + winId + "|" + ((ALR[2] >> 8) & 0x0F) + "," + ((ALR[2] >> 15) & 1) + "," + ALR[0] + "," + ((ALR[2] >> 12) & 0x07)
      + "," + (ALR[2] & 0x0F) + "," + ((ALR[2] >> 7) & 1) + "," + ALR[1] + "," + ((ALR[2] >> 4) & 0x07));
  } else {
    ipcSend("ALM|" + winId + "|none");
  }
  StringBuilder lg = new StringBuilder();
  for (int i = 0; i < 10; i++) {
    if (i > 0) lg.append(";");
    lg.append(legendTipName(i).replace('|', ' ').replace(';', ' '));
  }
  ipcSend("LEG|" + winId + "|" + lg);
}

String urlEnc(String s) {
  try {
    return java.net.URLEncoder.encode(s, "UTF-8");
  }
  catch (Exception e) {
    return "";
  }
}

String urlDec(String s) {
  try {
    return java.net.URLDecoder.decode(s, "UTF-8");
  }
  catch (Exception e) {
    return "";
  }
}

// nickname first (it may switch the log folder), then the setup values
void applyNickAndSetup(String nick, String text) {
  if (deviceSerial != null && nick != null) {
    String n = sanitizeNick(nick);
    if (!n.equals(nickname)) {
      nickEdit = n;
      commitNickname();
    }
  }
  applySetupLines(text.split("\n"), "multi-device setup", "multi-device setup");
}

// Show / hide this board window. Hidden = no window and no task bar button, but the draw loop (serial, logging) keeps running.
void applyVisible(final boolean on) {
  winVisible = on;
  java.awt.EventQueue.invokeLater(new Runnable() {
    public void run() {
      java.awt.Frame f = getFrameObj();
      if (f == null) return;
      f.setVisible(on);
      if (on) {
        f.setState(java.awt.Frame.NORMAL);
        f.toFront();
      }
    }
  }
  );
}

// The X button of a board window only hides it (the manager's OPEN button shows it again); the board keeps running.
void installCloseHide() {
  if (mgrPort <= 0) return;
  java.awt.EventQueue.invokeLater(new Runnable() {
    public void run() {
      java.awt.Frame f = getFrameObj();
      if (f == null) return;
      for (java.awt.event.WindowListener l : f.getWindowListeners()) f.removeWindowListener(l);
      f.addWindowListener(new java.awt.event.WindowAdapter() {
        public void windowClosing(java.awt.event.WindowEvent e) {
          applyVisible(false);
          logDebug("Window hidden with the X button: the board keeps running");
        }
      }
      );
    }
  }
  );
}

void processManagerRequests() {
  if (pendingClose && !exiting) {
    pendingClose = false;
    exit();
    return;
  }
  if (pendingShow >= 0) {
    boolean on = (pendingShow == 1);
    pendingShow = -1;
    applyVisible(on);
  }
  if (pendingNickCmd != null) {
    String n = sanitizeNick(pendingNickCmd);
    pendingNickCmd = null;
    if (deviceSerial != null && n.length() > 0 && !n.equals(nickname) && nickname.length() == 0) {
      nickEdit = n;
      commitNickname();                // switches the log folder to the remembered nickname
    }
  }
  if (pendingGetSetup) {
    pendingGetSetup = false;
    ArrayList<String> L = buildSetupLines();
    StringBuilder sb = new StringBuilder();
    for (String l : L) sb.append(l).append("\n");
    ipcSend("SETUP|" + winId + "|" + nz(deviceSerial) + "|" + nickname + "|" + nz(manualPortName) + "|" + urlEnc(sb.toString()));
  }
  if (pendingApplyText != null) {
    String t = pendingApplyText, nk = pendingApplyNick;
    pendingApplyText = null;
    pendingApplyNick = null;
    applyNickAndSetup(nk, t);
  }
  if (pendingLog >= 0) {
    boolean on = (pendingLog == 1);
    pendingLog = -1;
    if (on != adcLogEnabled) {
      chkLog.setSelected(on);
      setAdcLogging(on);
    }
  }
  if (pendingInterval > 0) {
    int sec = pendingInterval;
    pendingInterval = -1;
    for (int i = 0; i < intervalLabels.length; i++) {
      if (Integer.parseInt(intervalLabels[i]) == sec) {
        intervalSlider.setValue(i);
        break;
      }
    }
  }
  if (pendingFront) {
    pendingFront = false;
    if (!topOn) {
      surface.setAlwaysOnTop(true);
      surface.setAlwaysOnTop(false);
    }
  }
  if (pendingFactory) {
    pendingFactory = false;
    resetLegendUser();
    if (isConnected()) {
      logDebug("Factory Default sent (from manager)");
      logSys("Factory Default sent (from manager)");
      queueGuiFrame(buildResetFrame());
    } else {
      logDebug("Factory Default skipped: not connected");
    }
  }
  if (pendingSendTime) {
    pendingSendTime = false;
    if (isConnected()) {
      logDebug("SEND TIME (from manager)");
      queueGuiFrame(buildTimeFrame());
    } else {
      logDebug("SEND TIME skipped: not connected");
    }
  }
}

String portSerial(SerialPort sp) {
  if (sp == null) return null;
  String s = sp.getSerialNumber();
  if (s == null) return null;
  s = s.trim();
  if (s.length() == 0 || s.equalsIgnoreCase("Unknown")) return null;
  return s;
}

SerialPort findPortBySerial(String ser) {
  for (SerialPort sp : portObjects) {
    String x = portSerial(sp);
    if (x != null && x.equals(ser)) return sp;
  }
  return null;
}

// The port this window should reconnect to: by serial number first (COM number can change)
SerialPort findMyPort() {
  SerialPort p = null;
  if (followSerial && deviceSerial != null) {
    p = findPortBySerial(deviceSerial);
    if (p != null && !p.getSystemPortName().equals(manualPortName)) {
      logDebug("COM port of this device changed: " + manualPortName + " -> " + p.getSystemPortName());
      logSys("COM port of this device changed: " + manualPortName + " -> " + p.getSystemPortName());
      manualPortName = p.getSystemPortName();
    }
  }
  if (p == null && manualPortName != null) p = findPortByName(manualPortName);
  return p;
}

// Make this window the owner of the board with this serial number.
boolean adoptDevice(String ser) {
  if (ownedByOthers.contains(ser)) {
    logDebug("Board " + ser + " is already used by another window");
    return false;
  }
  if (!ser.equals(deviceSerial)) {
    deviceSerial = ser;
    nickname = "";
    String dirName = sanitizeDirName(ser);
    if (startNick.length() > 0 && ser.equals(startNickSerial)) {   // same board as last session: use its nickname folder
      nickname = startNick;
      dirName  = startNick;
    }
    switchDeviceFolder(dirName);
  }
  return true;
}

String sanitizeDirName(String s) {
  StringBuilder sb = new StringBuilder();
  for (int i = 0; i < s.length(); i++) {
    char ch = s.charAt(i);
    boolean ok = (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '_' || ch == '-';
    sb.append(ok ? ch : '_');
  }
  return sb.length() == 0 ? "DEVICE" : sb.toString();
}

// Close the logs of the old folder, open the logs of the new one.
void switchDeviceFolder(String name) {
  switchDeviceFolder(name, false);
}

// carryOver = true (nickname change): legend names and *.setup files are copied into the new folder once
void switchDeviceFolder(String name, boolean carryOver) {
  File oldDir = (deviceDirName != null) ? new File(logDir()) : null;
  String oldName = deviceDirName;
  if (adcLog != null) {
    appendAdcLogLine("DEVICE FOLDER CHANGED -> " + name);
    closeAdcLog();
  }
  if (sysLog != null) {
    logSys("Log folder changed -> " + name);
    sysLog.flush();
    sysLog.close();
    sysLog = null;
  }
  deviceDirName = name;
  openSysLog();                                   // also writes the lines kept in memory
  logSys("Device serial number " + deviceSerial + ", folder " + name);
  logDebug("Device " + deviceSerial + " -> folder logs/" + name);
  if (carryOver) {
    logSys("Continued from folder " + oldName);
    saveLegendUser();                             // current legend names, now saved in the new folder
    copySetupFiles(oldDir);
  } else {
    for (int i = 0; i < PlotLegendUser.length; i++) PlotLegendUser[i] = PlotLegendDefault[i];
    loadLegendUser();                             // legend names saved in this device's folder
    for (int i = 0; i < PlotLegendUser.length; i++) relabelLegendPoints(i);
  }
  if (adcLogEnabled && firstConnection) openAdcLog("DEVICE FOLDER OPENED");
}

// copy the setup files (*.setup) of the old folder into the current one (never overwrites)
void copySetupFiles(File oldDir) {
  if (oldDir == null) return;
  File[] fs = oldDir.listFiles();
  if (fs == null) return;
  File nd = new File(logDir());
  for (File f : fs) {
    if (!f.isFile() || !f.getName().toLowerCase().endsWith(".setup")) continue;
    File t = new File(nd, f.getName());
    if (t.exists()) continue;
    try {
      java.nio.file.Files.copy(f.toPath(), t.toPath());
    }
    catch (Exception e) {
      logDebug("Cannot copy " + f.getName() + ": " + e.getMessage());
    }
  }
}

// ---- device nickname ---------------------------------------------------------
// Shown in the window title and the manager list, and used as the log folder name instead of the serial number.
static final int NICK_W = 150, NICK_H = 24, NICK_MAX = 16;
int         nickX = 350, nickY = ROW_PORT + 5;
String      nickname    = "";          // "" = no nickname (folder = serial number)
boolean     nickEditing = false;
String      nickEdit    = "";
int         nickCursor  = 0;
volatile HashSet<String> namesByOthers = new HashSet<String>();   // folder names of the other windows (lower case)

String sanitizeNick(String s) {
  if (s == null) return "";
  StringBuilder sb = new StringBuilder();
  for (int i = 0; i < s.length() && sb.length() < NICK_MAX; i++) {
    char ch = s.charAt(i);
    if ((ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '_' || ch == '-') sb.append(ch);
    else if (ch == ' ') sb.append('_');
  }
  return sb.toString();
}

void commitNickname() {
  if (deviceSerial == null) return;
  String n = sanitizeNick(nickEdit);
  String newDir = (n.length() == 0) ? sanitizeDirName(deviceSerial) : n;
  if (newDir.equals(deviceDirName)) {
    nickname = n;
    return;
  }
  if (namesByOthers.contains(newDir.toLowerCase()) || ownedByOthers.contains(newDir)) {
    logDebug("Name '" + newDir + "' is already used by another window - choose another name");
    return;
  }
  String old = deviceDirName;
  nickname = n;
  String msg = (n.length() == 0 ? "Nickname removed" : "Nickname set to " + n) + ": log folder " + old + " -> " + newDir;
  logSys(msg);
  logDebug(msg);
  switchDeviceFolder(newDir, true);
  updateTitle();
  stateSentMs = 0;
}

void drawNickField() {
  textFont(pGuiFont);
  textAlign(LEFT, CENTER);
  boolean usable = (deviceSerial != null);
  String shown = nickEditing ? nickEdit : nickname;
  fill(usable ? color(255) : color(225));
  strokeWeight(nickEditing ? 2 : 1);
  stroke(nickEditing ? color(30, 100, 220) : color(130, 130, 160));
  rect(nickX, nickY, NICK_W, NICK_H, 2);
  noStroke();
  if (shown.length() == 0 && !nickEditing) {
    fill(150);
    text(usable ? "click to name" : "(no board yet)", nickX + 4, nickY + NICK_H * 0.5f);
  } else {
    fill(0);
    text(shown, nickX + 4, nickY + NICK_H * 0.5f);
  }
  if (nickEditing) {
    int   clamped = min(nickCursor, shown.length());
    float tw      = textWidth(shown.substring(0, clamped));
    int   cx      = nickX + 4 + (int) tw;
    stroke(0);
    strokeWeight(1);
    line(cx, nickY + 3, cx, nickY + NICK_H - 3);
  }
  textAlign(LEFT, BASELINE);
  strokeWeight(1);
}

void handleNickKey() {
  String s   = nickEdit;
  int    cur = min(nickCursor, s.length());
  if (key == ENTER || key == RETURN) {
    nickEditing = false;
    commitNickname();
  } else if (escPressed) {
    nickEditing = false;                            // discard the edit
  } else if (key == BACKSPACE) {
    if (cur > 0) { nickEdit = s.substring(0, cur - 1) + s.substring(cur); nickCursor = cur - 1; }
  } else if (key == DELETE) {
    if (cur < s.length()) nickEdit = s.substring(0, cur) + s.substring(cur + 1);
  } else if (key == CODED && keyCode == LEFT) {
    if (cur > 0) nickCursor = cur - 1;
  } else if (key == CODED && keyCode == RIGHT) {
    if (cur < s.length()) nickCursor = cur + 1;
  } else if (key == CODED && keyCode == java.awt.event.KeyEvent.VK_HOME) {
    nickCursor = 0;
  } else if (key == CODED && keyCode == java.awt.event.KeyEvent.VK_END) {
    nickCursor = s.length();
  } else if (key != CODED && key >= 32 && key < 127) {
    char ch = key;
    if (ch == ' ') ch = '_';
    boolean ok = (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '_' || ch == '-';
    if (!ok || s.length() >= NICK_MAX) return;
    nickEdit = s.substring(0, cur) + ch + s.substring(cur);
    nickCursor = cur + 1;
  }
}

// "Add device": no board answered in one pass over the ports. The window STAYS OPEN and simply keeps
// searching in AUTO mode (the user may fix a cable, plug a board in, pick a COM port by hand, or close it).
void finishNoDevice() {
  logSys("No responding board found in one pass (" + scanTarget + " port(s) tried) - still searching");
  logDebug("No responding board found (" + scanTarget + " port(s) tried). Still searching: check the cable/board, or pick a COM port in the list, or close this window.");
  ipcSend("NODEVICE|Window #" + (winId + 1) + ": no responding board found - it keeps searching (check cable), or close it");
  noBoard = true;
  oneShot = false;                    // from now on: normal continuous AUTO search ...
  scanOnly = null;                    // ... over every free board port
  updatePortList();
  updateStatusLabel();
  stateSentMs = 0;
}

void updateTitle() {
  if (surface == null) return;
  String st = isConnected() ? "connected" : (commState == CommState.AUTO_SCANNING ? (noBoard ? "searching, no board yet" : "searching") : "not connected");
  String nm = (deviceDirName != null) ? deviceDirName : "(no device yet)";
  String pn = (manualPortName != null) ? manualPortName : "";
  surface.setTitle("Voltage Logger #" + (winId + 1) + "   " + nm + "   " + pn + "   [" + st + "]");
}

java.awt.Frame getFrameObj() {
  try {
    Object nat = surface.getNative();
    if (nat instanceof processing.awt.PSurfaceAWT.SmoothCanvas) {
      return ((processing.awt.PSurfaceAWT.SmoothCanvas) nat).getFrame();
    }
  }
  catch (Exception e) {
  }
  return null;
}

// Set the size of this window and make SURE the OS frame follows the canvas.
// (Seen in a window: the content was scaled but the frame kept its old size, so the content was clipped.)
void applyWindowSize(int nw, int nh) {
  surface.setSize(nw, nh);
  java.awt.Frame f = getFrameObj();
  if (f != null) {
    java.awt.Insets in = f.getInsets();
    int fw = nw + in.left + in.right, fh = nh + in.top + in.bottom;
    if (f.getWidth() != fw || f.getHeight() != fh) f.setSize(fw, fh);
  }
}

// Place / size this window (cascade, tile). The resize itself runs on the AWT event thread, exactly like the
// corner grip does: resizing from another thread while the event thread validates the canvas gave a
// NullPointerException in PSurfaceAWT.render (frozen window). The draw thread is parked during the resize.
// cellW/cellH <= 0 : natural size. Aspect ratio VIRT_W:VIRT_H is always kept.
void arrangeSelf(final int x, final int y, final int cellW, final int cellH) {
  if (!devReady) return;
  java.awt.EventQueue.invokeLater(new Runnable() {
    public void run() {
      int nw = VIRT_W;
      java.awt.Frame f = getFrameObj();
      if (cellW > 0 && cellH > 0) {
        int iw = 0, ih = 0;
        if (f != null) {
          java.awt.Insets in = f.getInsets();
          iw = in.left + in.right;
          ih = in.top + in.bottom;
        }
        int cw = cellW - iw, ch = cellH - ih;
        nw = max(MIN_WIN_W, min(VIRT_W, min(cw, round(ch * VIRT_W / (float) VIRT_H))));
      }
      int nh = round(nw * VIRT_H / (float) VIRT_W);
      surface.pauseThread();                   // never resize while the draw thread renders
      if (waitDrawParked()) {
        try {
          applyWindowSize(nw, nh);
          surface.setLocation(x, y);
        }
        catch (Exception e) {
          logDebug("arrange error: " + e.getMessage());
        }
      } else {
        logDebug("Arrange skipped: the draw thread was busy (press Tile / Cascade again)");
      }
      lastRxMs = millis();                     // draw was parked: the board was not polled meanwhile
      surface.resumeThread();
      if (f != null) f.toFront();
    }
  }
  );
}
