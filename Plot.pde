// =============================================================================
// Plot.pde - COMBINED PLOT inside the manager window (up to 4 boards x 10 channels = 40 lines)
// View menu -> "Combined plot": the manager window grows and shows one plot with all boards.
//   Top right : tick boxes per board and channel (click a board name = all on / all off)
//   Bottom    : time span buttons.  Plot: mouse wheel = zoom Y, drag = pan Y, double-click = auto Y
//   Hover a line: tooltip with board name, channel name, value and time.
// Every board window sends one "DATA" message per sample interval (see sendPlotSample in Device.pde).
// =============================================================================

static final int PLOT_MAX = 43200;         // samples kept per board (12 h at 1 s)
static final int PLOT_W   = 1200;          // size of the manager window while the plot is shown
static final int PLOT_H   = 800;
static final int PANEL_X  = 560;
static final int PLOT_OPEN_DX = 104;         // OPEN / CLOSE button: distance from the left edge of a board column           // tick-box panel (top strip, right of the manager controls)
static final float PLOT_MIN_Y = 0.1f;      // smallest allowed Y range (V)

class PlotSnap {                           // the samples of one board inside the visible time window
  long[] t = new long[0];
  float[][] v = new float[0][];
  int n = 0, stride = 1;
}

boolean plotOn = false;
long    plotSpanMs = 900000L;              // visible time span
long    plotLastEnd = 0;                   // right edge of the last frame
long    plotEndMs  = 0;                    // right edge of the plot; 0 = live (follows the clock)
HashMap<String, boolean[]> plotSel = new HashMap<String, boolean[]>();

boolean plotYManual = false;
float   plotYLo = 0, plotYHi = 1;                 // range used in the last frame
float   dragStartX = 0, dragStartY = 0, dragLo = 0, dragHi = 1;
long    dragEnd0 = 0;
int     dragAxis = 0;                             // 0 undecided, 1 time (left/right), 2 Y (up/down)
boolean dragging = false;
long    lastPlotClickMs = 0;
float   pX0 = 70, pY0 = 0, pX1 = 0, pY1 = 0;     // plot rectangle of the last frame

final String[] PLOT_BTN_T = { "5 min", "15 min", "1 h", "2 h", "12 h", "Live", "Y -", "Y +", "Auto Y" };
final long[]   PLOT_BTN_SPAN = { 300000L, 900000L, 3600000L, 7200000L, 43200000L };
final float[]  PLOT_BTN_W = { 62, 62, 52, 52, 56, 58, 44, 44, 70 };

// ---- helpers --------------------------------------------------------------------
String plotKey(ChildInfo ci) {
  return ci.serial.length() > 0 ? ci.serial : "id" + ci.id;
}

boolean[] plotSelFor(ChildInfo ci) {
  String k = plotKey(ci);
  boolean[] s = plotSel.get(k);
  if (s == null) {
    s = new boolean[10];
    Arrays.fill(s, true);
    plotSel.put(k, s);
  }
  return s;
}

String plotBoardName(ChildInfo ci) {
  if (ci.dir.length() > 0) return ci.dir;
  return "#" + (ci.id + 1);
}

// 40 clearly different colours: hues spaced by the golden angle, brightness / saturation alternate.
// Every board and channel gets its own colour (index = board * 10 + channel); the boards also differ in line style.
int plotColor(int k, int ch) {
  int idx = (k % MAX_DEVICES) * 10 + (ch % 10);
  float h = (idx * 0.381966f + 0.02f) % 1.0f;
  float[] s = { 0.95f, 0.70f, 1.00f };
  float[] v = { 0.80f, 0.95f, 0.60f };
  return java.awt.Color.HSBtoRGB(h, s[idx % 3], v[(idx / 3) % 3]);
}

// line style of board k: {dash length, gap length, weight}; dash 0 = solid
float[] plotStyle(int k) {
  switch (k % 4) {
  case 1:
    return new float[]{ 7, 4, 1f };
  case 2:
    return new float[]{ 2, 3, 1f };
  case 3:
    return new float[]{ 12, 5, 1f };
  default:
    return new float[]{ 0, 0, 1f };
  }
}

// draw a polyline in the style of board k
void plotStroke(float[] xs, float[] ys, int m, int k) {
  if (m < 1) return;
  float[] st = plotStyle(k);
  strokeWeight(st[2]);
  noFill();
  if (m == 1) {
    point(xs[0], ys[0]);
    return;
  }
  if (st[0] <= 0) {
    beginShape();
    for (int i = 0; i < m; i++) vertex(xs[i], ys[i]);
    endShape();
    return;
  }
  float cyc = st[0] + st[1], phase = 0;
  for (int i = 1; i < m; i++) {
    float x0 = xs[i - 1], y0 = ys[i - 1], dx = xs[i] - x0, dy = ys[i] - y0;
    float len = sqrt(dx * dx + dy * dy);
    float pos = 0;
    while (pos < len) {
      float inCyc = phase % cyc;
      boolean on = inCyc < st[0];
      float remain = on ? st[0] - inCyc : cyc - inCyc;
      float step = min(remain, len - pos);
      if (on) line(x0 + dx * pos / len, y0 + dy * pos / len, x0 + dx * (pos + step) / len, y0 + dy * (pos + step) / len);
      pos += step;
      phase += step;
      if (step <= 0) break;
    }
  }
}

String plotTimeText(long ms, boolean secs) {
  return new SimpleDateFormat(secs ? "HH:mm:ss" : "HH:mm").format(new Date(ms));
}

float plotNiceStep(float raw) {
  if (raw <= 0) return 1;
  float p = pow(10, floor(log(raw) / log(10)));
  float f = raw / p;
  float n = f < 1.5f ? 1 : f < 3.5f ? 2 : f < 7.5f ? 5 : 10;
  return n * p;
}

void plotClampY() {                                // never less than PLOT_MIN_Y between bottom and top
  if (plotYHi - plotYLo < PLOT_MIN_Y) {
    float c = (plotYHi + plotYLo) / 2f;
    plotYLo = c - PLOT_MIN_Y / 2f;
    plotYHi = c + PLOT_MIN_Y / 2f;
  }
  if (plotYLo < 0) {                                 // values are never negative: the bottom stays at 0
    plotYHi -= plotYLo;
    plotYLo = 0;
  }
}

float[] plotBtnRect(int i) {
  float x = pX0;
  for (int j = 0; j < i; j++) x += PLOT_BTN_W[j] + 8;
  return new float[]{ x, vh() - 38, PLOT_BTN_W[i], 24 };
}

// Time -> pixel. Epoch milliseconds (~1.8e12) do NOT fit in a float (24-bit mantissa = 131 s steps), so the
// subtraction and the division are done in long / double and only the small result becomes a float.
float plotX(long t, long tmin, long tmax) {
  if (tmax <= tmin) return pX0;
  return pX0 + (float) ((pX1 - pX0) * ((double) (t - tmin) / (double) (tmax - tmin)));
}

// ---- switch the plot on / off (manager window grows / shrinks) -----------------------------
void mgrSetPlot(final boolean on) {
  java.awt.Rectangle wa = mgrWorkArea();
  final int nw = on ? max(MGR_W + 300, min(PLOT_W, wa.width - 20)) : MGR_W;
  final int nh = (on ? max(MGR_H + 250, min(PLOT_H, wa.height - 110)) : MGR_H) + MENU_H;   // + the menu strip
  java.awt.EventQueue.invokeLater(new Runnable() {
    public void run() {
      surface.pauseThread();                       // never resize while the draw thread renders
      if (waitDrawParked()) {
        try {
          surface.setSize(nw, nh);
          java.awt.Rectangle w2 = mgrWorkArea();
          int nx = MANAGER_AT_RIGHT ? (w2.x + w2.width - nw - 16) : (w2.x + 10);
          surface.setLocation(max(w2.x, nx), w2.y + 10);
          plotOn = on;
          mgrAct("Combined plot " + (on ? "shown" : "hidden"));
          plotYManual = false;
          plotEndMs = 0;
        }
        catch (Exception e) {
          managerMessage("Combined plot: " + e.getMessage());
        }
      } else {
        managerMessage("Combined plot: window busy, try again");
      }
      if (miPlot != null) miPlot.setSelected(plotOn);
      surface.resumeThread();
      mgrFrontUntil = millis() + 1500;
    }
  }
  );
}

// A reading as the board window shows it: 60 V range (bit set in ADC[10]) = 3 decimals, 6 V range = 4 decimals
String plotFmt(float v, int mask, int ch) {
  if (Float.isNaN(v)) return "OVRLD";
  return nf(v, 0, (((mask >> ch) & 1) == 1) ? 3 : 4);
}

// ---- incoming data (reader thread) -----------------------------------------------------------
void mgrHandleData(ChildInfo ci, String[] p) {
  try {
    if (p[0].equals("DATA") && p.length >= 5) {
      long t = Long.parseLong(p[2]);
      long iv = Long.parseLong(p[3]);
      String[] vs = p[4].split(",", -1);
      float[] v = new float[11];                       // v[10] = range bits ADC[10] (bit set = 60 V range = 3 decimals)
      for (int i = 0; i < 10; i++) {
        v[i] = (i < vs.length) ? Float.parseFloat(vs[i]) : Float.NaN;
      }
      v[10] = (p.length > 5) ? Float.parseFloat(p[5]) : 0;
      ci.addSample(t, iv, v);
    } else if (p[0].equals("ALM") && p.length >= 3) {
      if (p[2].equals("none")) {
        ci.alm = null;
      } else {
        String[] as = p[2].split(",", -1);
        int[] a = new int[8];
        for (int i = 0; i < 8; i++) a[i] = Integer.parseInt(as[i]);
        ci.alm = a;
      }
    } else if (p[0].equals("LEG") && p.length >= 3) {
      String[] ns = p[2].split(";", -1);
      for (int i = 0; i < 10 && i < ns.length; i++) ci.leg[i] = ns[i];
    }
  }
  catch (Exception e) {
  }
}

// ---- drawing --------------------------------------------------------------------------------------
void mgrDrawPlot(ArrayList<ChildInfo> cs) {
  if (vw() < 800 || vh() < MGR_H + 200) return;      // window not resized yet
  textAlign(LEFT, BASELINE);
  int n = cs.size();

  // ---- tick-box panel (top strip) ----
  float colW = (vw() - PANEL_X - 10) / (float) MAX_DEVICES;
  stroke(200);
  line(PANEL_X - 12, 10, PANEL_X - 12, MGR_H - 10);
  noStroke();
  for (int k = 0; k < n; k++) {
    ChildInfo ci = cs.get(k);
    boolean[] sel = plotSelFor(ci);
    float x = PANEL_X + k * colW;
    int nOn = 0;
    for (int ch = 0; ch < 10; ch++) if (sel[ch]) nOn++;
    stroke(90);                                          // board tick box: all / some / none of its channels shown
    strokeWeight(1);
    fill(nOn == 10 ? color(70, 120, 210) : color(255));
    rect(x, 16, 14, 14);
    if (nOn > 0 && nOn < 10) {
      noStroke();
      fill(70, 120, 210);
      rect(x + 3, 19, 8, 8);
    }
    noStroke();
    fill(0, 0, 95);
    textSize(14);
    String nm = plotBoardName(ci);
    if (nm.length() > 8) nm = nm.substring(0, 8) + "~";
    text(nm, x + 20, 29);
    float sx = x + PLOT_OPEN_DX;                         // OPEN / CLOSE button: fixed distance from the name, so it stays next to its own board when the window is enlarged
    stroke(120);
    fill(ci.shown ? color(70, 120, 210) : color(245));
    rect(sx, 14, 48, 18, 4);
    noStroke();
    fill(ci.shown ? color(255) : color(30));
    textSize(11);
    textAlign(CENTER, CENTER);
    text(ci.shown ? "CLOSE" : "OPEN", sx + 24, 23);
    textAlign(LEFT, BASELINE);
    for (int ch = 0; ch < 10; ch++) {
      float y = 44 + ch * 25;
      int col = plotColor(k, ch);
      stroke(90);
      strokeWeight(1);
      fill(sel[ch] ? col : color(255));
      rect(x, y + 3, 14, 14);
      stroke(col);
      plotStroke(new float[]{ x + 20, x + 38 }, new float[]{ y + 10, y + 10 }, 2, k);   // swatch in the board's line style
      strokeWeight(1);
      noStroke();
      fill(40);
      textSize(12);
      String lg = ci.leg[ch];
      if (lg == null || lg.length() == 0) lg = "A(" + ch + ")";
      if (lg.length() > 8) lg = lg.substring(0, 8) + "~";
      text(lg, x + 44, y + 15);
      float lv = ci.lastValue(ch);                       // newest reading, right after the channel name
      float vx = x + 44 + textWidth(lg) + 8;
      fill(ci.newestTime() > 0 && System.currentTimeMillis() - ci.newestTime() < 10000 + 3 * ci.lastIntervalMs() ? color(0, 70, 0) : color(150));
      text(ci.newestTime() == 0 ? "-" : plotFmt(lv, ci.lastMask(), ch), vx, y + 15);
    }
  }
  if (n == 0) {
    fill(120);
    textSize(14);
    text("No board windows", PANEL_X, 40);
  }

  // ---- plot area ----
  pX0 = 75;
  pY0 = MGR_H + 20;
  pX1 = vw() - 20;
  pY1 = vh() - 55;
  long now = System.currentTimeMillis();
  long span = plotSpanMs;
  long newest = 0;                                   // live view = strip chart: the right edge is the newest sample,
  for (ChildInfo ci : cs) newest = Math.max(newest, ci.newestTime());   // so the grid and the lines step left with EVERY new sample
  long liveEnd = (newest > 0 && now - newest < 180000L) ? newest : now;  // no samples for 3 min (board lost): follow the clock
  long sweep0 = Long.MAX_VALUE;                            // live view starts at the oldest sample (changing the span never loses readings)
  for (ChildInfo ci : cs) {
    long ot = ci.oldestTime();
    if (ot > 0) sweep0 = Math.min(sweep0, ot);
  }
  if (sweep0 == Long.MAX_VALUE) sweep0 = now;
  long tmax, tmin;
  if (plotEndMs != 0) {                                    // history view
    tmax = plotEndMs;
    tmin = tmax - span;
  } else if (liveEnd - sweep0 < span) {                // sweep: starts at the present, the future is empty space for new samples
    tmin = sweep0;
    tmax = sweep0 + span;
  } else {                                                 // full: scrolls left with every new sample
    tmax = liveEnd;
    tmin = tmax - span;
  }
  plotLastEnd = tmax;
  fill(255);
  stroke(150);
  rect(pX0, pY0, pX1 - pX0, pY1 - pY0);

  // samples of the visible window (at most ~2 per pixel)
  PlotSnap[] snaps = new PlotSnap[n];
  float lo = Float.MAX_VALUE, hi = -Float.MAX_VALUE;
  for (int k = 0; k < n; k++) {
    ChildInfo ci = cs.get(k);
    boolean[] sel = plotSelFor(ci);
    PlotSnap sn = ci.snapshot(tmin, tmax, (int) (2 * (pX1 - pX0)));
    snaps[k] = sn;
    for (int i = 0; i < sn.n; i++) {
      if (sn.t[i] < tmin || sn.t[i] > tmax) continue;
      for (int ch = 0; ch < 10; ch++) {
        if (!sel[ch]) continue;
        float v = sn.v[i][ch];
        if (Float.isNaN(v)) continue;
        lo = min(lo, v);
        hi = max(hi, v);
      }
    }
  }
  if (!plotYManual) {
    if (lo > hi) {
      lo = 0;
      hi = 1;
    }
    float pad = (hi - lo) * 0.06f;
    plotYLo = lo - pad;
    plotYHi = hi + pad;
  }
  plotClampY();
  float ylo = plotYLo, yhi = plotYHi;

  // grid + axes: spacing follows the scale (about one line per 55 px in Y, one label per ~95 px in X)
  textSize(12);
  float ystep = plotNiceStep((yhi - ylo) / max(2f, (pY1 - pY0) / 55f));
  int ydec = max(0, (int) ceil(-log(ystep) / log(10) - 0.001f));
  float ymant = ystep / pow(10, floor(log(ystep) / log(10) + 0.001f));
  float yminor = ystep / (ymant < 1.5f ? 5f : ymant < 3f ? 4f : 5f);          // minor grid inside every major step
  for (int yi = (int) ceil(ylo / yminor); yi <= (int) floor(yhi / yminor); yi++) {
    float py = map(yi * yminor, ylo, yhi, pY1, pY0);
    stroke(243);
    strokeWeight(1);
    line(pX0, py, pX1, py);
  }
  int y0i = (int) ceil(ylo / ystep), y1i = (int) floor(yhi / ystep);
  for (int yi = y0i; yi <= y1i; yi++) {
    float yv = yi * ystep;
    float py = map(yv, ylo, yhi, pY1, pY0);
    stroke(228);
    strokeWeight(1);
    line(pX0, py, pX1, py);
    noStroke();
    fill(60);
    textAlign(RIGHT, CENTER);
    text(nf(yv, 0, ydec), pX0 - 6, py);
  }
  float[] steps = { 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200, 14400, 21600, 43200 };
  float wantS = span / 1000f / max(2f, (pX1 - pX0) / 95f);       // seconds per label
  float[] minors = { 0.2f, 0.5f, 1, 2, 5, 10, 10, 30, 60, 120, 300, 300, 600, 1800, 3600, 3600, 7200 };   // minor step of each major step
  float tstep = steps[steps.length - 1], tminor = minors[minors.length - 1];
  for (int i = 0; i < steps.length; i++) {
    if (steps[i] >= wantS) {
      tstep = steps[i];
      tminor = minors[i];
      break;
    }
  }
  long stepMs = (long) (tstep * 1000);
  long tzOff = TimeZone.getDefault().getOffset(tmin);
  long minorMs = Math.max(1L, (long) (tminor * 1000));
  for (long tv = ((tmin + tzOff) / minorMs + 1) * minorMs - tzOff; tv <= tmax; tv += minorMs) {
    float px = plotX(tv, tmin, tmax);
    stroke(243);
    strokeWeight(1);
    line(px, pY0, px, pY1);
  }
  textAlign(CENTER, TOP);
  float lastLabelX = -1000;
  for (long tv = ((tmin + tzOff) / stepMs + 1) * stepMs - tzOff; tv <= tmax; tv += stepMs) {
    float px = plotX(tv, tmin, tmax);
    stroke(228);
    line(px, pY0, px, pY1);
    noStroke();
    if (px - lastLabelX < 60) continue;                // never write labels over each other
    lastLabelX = px;
    fill(60);
    text(plotTimeText(tv, tstep < 60), px, pY1 + 4);
  }
  textAlign(LEFT, BASELINE);
  fill(90);
  textAlign(LEFT, BASELINE);
  text((plotEndMs == 0 ? "live  " : "") + new SimpleDateFormat("HH:mm:ss").format(new Date(tmin)) + "  to  " + new SimpleDateFormat("HH:mm:ss").format(new Date(tmax)), pX0, pY0 - 5);
  if (plotEndMs != 0) {                              // history view: show the date of the right edge
    fill(160, 60, 0);
    textAlign(RIGHT, BASELINE);
    text("history - " + new SimpleDateFormat("dd-MM-yyyy HH:mm:ss").format(new Date(tmax)), pX1, pY0 - 5);
    textAlign(LEFT, BASELINE);
  }

  // lines (clipped to the plot rectangle)
  java.awt.Graphics2D g2 = null;
  try {
    g2 = ((processing.awt.PGraphicsJava2D) g).g2;
  }
  catch (Exception e) {
  }
  java.awt.Shape oldClip = null;
  if (g2 != null) {
    oldClip = g2.getClip();
    g2.setClip((int) pX0, (int) pY0, (int) (pX1 - pX0), (int) (pY1 - pY0));
  }
  for (int k = 0; k < n; k++) {
    ChildInfo ci = cs.get(k);
    boolean[] sel = plotSelFor(ci);
    PlotSnap sn = snaps[k];
    long gap = (5000 + (long) (2.5 * ci.lastIntervalMs())) * sn.stride;
    float[] xs = new float[max(1, sn.n)], ys = new float[max(1, sn.n)];
    for (int ch = 0; ch < 10; ch++) {
      if (!sel[ch]) continue;
      stroke(plotColor(k, ch));
      int m = 0;
      long prevT = 0;
      for (int i = 0; i < sn.n; i++) {
        float v = sn.v[i][ch];
        long t = sn.t[i];
        if (Float.isNaN(v) || (m > 0 && t - prevT > gap)) {
          plotStroke(xs, ys, m, k);
          m = 0;
          if (Float.isNaN(v)) continue;
        }
        xs[m] = plotX(t, tmin, tmax);
        ys[m] = min(map(v, ylo, yhi, pY1, pY0), pY1 - 1.5f);      // readings at zero are drawn one pixel above the zero axis
        m++;
        prevT = t;
      }
      plotStroke(xs, ys, m, k);
    }
  }
  strokeWeight(1);
  if (g2 != null) g2.setClip(oldClip);
  noFill();
  stroke(120);
  rect(pX0, pY0, pX1 - pX0, pY1 - pY0);

  // buttons + hint
  for (int i = 0; i < PLOT_BTN_T.length; i++) {
    float[] r = plotBtnRect(i);
    boolean active = (i < PLOT_BTN_SPAN.length) ? (plotSpanMs == PLOT_BTN_SPAN[i]) : (i == 5 ? plotEndMs == 0 : (i == 8 && !plotYManual));
    stroke(120);
    fill(active ? color(70, 120, 210) : color(245));
    rect(r[0], r[1], r[2], r[3], 4);
    noStroke();
    fill(active ? color(255) : color(30));
    textSize(13);
    textAlign(CENTER, CENTER);
    text(PLOT_BTN_T[i], r[0] + r[2] / 2, r[1] + 12);
  }
  float[] lastB = plotBtnRect(PLOT_BTN_T.length - 1);
  textAlign(LEFT, CENTER);
  fill(110);
  textSize(12);
  text("drag = move   wheel = zoom Y   Shift+wheel = zoom time   double-click = auto Y", lastB[0] + lastB[2] + 12, vh() - 26);
  textAlign(LEFT, BASELINE);

  // hover tooltip
  if (!dragging && mx() >= pX0 && mx() <= pX1 && my() >= pY0 && my() <= pY1) {
    long tm = tmin + (long) ((double) (mx() - pX0) / (double) (pX1 - pX0) * (double) (tmax - tmin));
    float bestD = 16;
    int bk = -1, bch = -1, bi = -1;
    for (int k = 0; k < n; k++) {
      PlotSnap sn = snaps[k];
      boolean[] sel = plotSelFor(cs.get(k));
      if (sn.n == 0) continue;
      int lo2 = 0, hi2 = sn.n - 1;
      while (lo2 < hi2) {                          // first sample with time >= tm
        int mid = (lo2 + hi2) / 2;
        if (sn.t[mid] < tm) lo2 = mid + 1;
        else hi2 = mid;
      }
      for (int i = max(0, lo2 - 1); i <= min(sn.n - 1, lo2); i++) {
        float sx = plotX(sn.t[i], tmin, tmax);
        if (abs(sx - mx()) > 30) continue;
        for (int ch = 0; ch < 10; ch++) {
          if (!sel[ch]) continue;
          float v = sn.v[i][ch];
          if (Float.isNaN(v)) continue;
          float dx = sx - mx();
          float dy = map(v, ylo, yhi, pY1, pY0) - my();
          float d = sqrt(dx * dx + dy * dy);
          if (d < bestD) {
            bestD = d;
            bk = k;
            bch = ch;
            bi = i;
          }
        }
      }
    }
    if (bk >= 0) {
      ChildInfo ci = cs.get(bk);
      PlotSnap sn = snaps[bk];
      float px = plotX(sn.t[bi], tmin, tmax);
      float py = map(sn.v[bi][bch], ylo, yhi, pY1, pY0);
      stroke(0);
      strokeWeight(1);
      fill(plotColor(bk, bch));
      ellipse(px, py, 9, 9);
      String lg = ci.leg[bch];
      if (lg == null || lg.length() == 0) lg = "A(" + bch + ")";
      String l1 = plotBoardName(ci) + "  -  " + lg;
      String l2 = plotFmt(sn.v[bi][bch], (int) sn.v[bi][10], bch) + " V    " + plotTimeText(sn.t[bi], true);
      textSize(13);
      float tw = max(textWidth(l1), textWidth(l2)) + 14;
      float tx = min(mx() + 14, vw() - tw - 4), ty = max(pY0 + 2, my() - 48);
      stroke(60);
      fill(255, 255, 215);
      rect(tx, ty, tw, 40, 4);
      noStroke();
      fill(0);
      text(l1, tx + 7, ty + 16);
      text(l2, tx + 7, ty + 33);
    }
  }
  strokeWeight(1);
  noStroke();
  textSize(14);
}

// ---- mouse ---------------------------------------------------------------------------------------------
void mgrMousePressed() {
  if (mgrMenuStripClick()) return;                       // File / View / Tools strip
  if (mgrRowClick()) return;                             // a click on a board row of the status list
  if (!plotOn || vw() < 800) return;
  ArrayList<ChildInfo> cs = mgrChildren();
  float colW = (vw() - PANEL_X - 10) / (float) MAX_DEVICES;
  // tick boxes / board names
  for (int k = 0; k < cs.size(); k++) {
    float x = PANEL_X + k * colW;
    boolean[] sel = plotSelFor(cs.get(k));
    if (mx() >= x + PLOT_OPEN_DX && mx() <= x + PLOT_OPEN_DX + 48 && my() >= 14 && my() <= 32) {   // OPEN / CLOSE the board window
      mgrToggleWindow(cs.get(k));
      return;
    }
    if (mx() >= x && mx() <= x + PLOT_OPEN_DX - 4 && my() >= 14 && my() <= 34) {          // board name: all on / all off
      boolean any = false;
      for (int ch = 0; ch < 10; ch++) if (!sel[ch]) any = true;
      Arrays.fill(sel, any);
      mgrAct("Plot: all channels of " + plotBoardName(cs.get(k)) + (any ? " shown" : " hidden"));
      return;
    }
    for (int ch = 0; ch < 10; ch++) {
      float y = 44 + ch * 25;
      if (mx() >= x && mx() <= x + colW - 6 && my() >= y && my() <= y + 22) {
        sel[ch] = !sel[ch];
        mgrAct("Plot: " + plotBoardName(cs.get(k)) + " " + (cs.get(k).leg[ch] == null ? "A(" + ch + ")" : cs.get(k).leg[ch]) + (sel[ch] ? " shown" : " hidden"));
        return;
      }
    }
  }
  // buttons
  for (int i = 0; i < PLOT_BTN_T.length; i++) {
    float[] r = plotBtnRect(i);
    if (mx() >= r[0] && mx() <= r[0] + r[2] && my() >= r[1] && my() <= r[1] + r[3]) {
      mgrAct("Plot button: " + PLOT_BTN_T[i]);
      if (i < PLOT_BTN_SPAN.length) {
        plotSpanMs = PLOT_BTN_SPAN[i];
        plotEndMs = 0;
      } else if (i == 5) {
        plotEndMs = 0;
      }
      else if (i == 8) plotYManual = false;
      else {                                                   // Y - / Y +  (zoom around the middle)
        float f = (i == 6) ? 1.4f : 0.7f;
        float c = (plotYHi + plotYLo) / 2f, h = (plotYHi - plotYLo) / 2f * f;
        plotYLo = c - h;
        plotYHi = c + h;
        plotClampY();
        plotYManual = true;
      }
      return;
    }
  }
  // plot: double-click = auto Y, drag = move
  if (mx() >= pX0 && mx() <= pX1 && my() >= pY0 && my() <= pY1) {
    if (millis() - lastPlotClickMs < 350) plotYManual = false;
    lastPlotClickMs = millis();
    dragging = true;
    dragAxis = 0;
    dragStartX = mx();
    dragStartY = my();
    dragLo = plotYLo;
    dragHi = plotYHi;
    dragEnd0 = (plotEndMs == 0) ? plotLastEnd : plotEndMs;
  }
}

void mouseDragged() {
  if (isChild || !plotOn || !dragging) return;
  float dx = mx() - dragStartX, dy = my() - dragStartY;
  if (dragAxis == 0) {                                 // the first few pixels decide: left/right = time, up/down = Y
    if (abs(dx) < 6 && abs(dy) < 6) return;
    dragAxis = (abs(dx) >= abs(dy)) ? 1 : 2;
  }
  if (dragAxis == 1) {
    long now = System.currentTimeMillis();
    long ne = dragEnd0 - (long) (dx / (pX1 - pX0) * plotSpanMs);      // drag right = look further back in time
    ne = Math.max(ne, now - 13L * 3600000L);
    if (ne >= now - plotSpanMs / 200) plotEndMs = 0;                   // back at the present: live again
    else plotEndMs = ne;
  } else {
    float dv = dy / (pY1 - pY0) * (dragHi - dragLo);
    plotYManual = true;
    plotYLo = dragLo + dv;
    plotYHi = dragHi + dv;
  }
}

void mouseReleased() {
  dragging = false;
}

void mouseWheel(MouseEvent e) {
  if (isChild || !plotOn) return;
  if (mx() < pX0 || mx() > pX1 || my() < pY0 || my() > pY1) return;
  float f = pow(1.15f, e.getCount());                   // wheel down (+) = zoom out
  if (e.isShiftDown()) {                                // time zoom (right edge stays)
    plotSpanMs = (long) constrain(plotSpanMs * f, 30000f, 43200000f);
    return;
  }
  float cy = map(my(), pY1, pY0, plotYLo, plotYHi);
  plotYLo = cy - (cy - plotYLo) * f;
  plotYHi = cy + (plotYHi - cy) * f;
  plotClampY();
  plotYManual = true;
}
