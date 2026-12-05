# 40ch Voltage Logger

### See up to 40 voltages at once. Log them. Plot them. Export them to Excel. No lab computer required.

A compact, low-cost **10-channel, non-isolated, unidirectional auto-range voltage logger** and the PC software that turns up to **four of them into a 40-channel data-acquisition system**.

Measure from **0 V to +60 V DC** on every channel, with no range switches and no setup headaches. Use it on its own with its built-in screen and buttons, or connect it by USB and get live plots, automatic logging and daily Excel reports.

<p align="center">
  <img src="Top.gif" alt="10-channel voltage logger, top view with screen and buttons" width="48%">
  <img src="bottom.gif" alt="10-channel voltage logger, input and output connectors" width="48%">
</p>

---

## Why you will like it

| | Benefit |
|---|---|
| **10 channels per board** | Ten independent inputs for the price of one small box. |
| **Auto-ranging 6 V / 60 V** | Each channel picks the right range by itself: fine resolution for small signals, headroom for large ones. You can also fix the range per channel. |
| **Accurate** | Basic accuracy **0.15 %**, improving to **0.05 % after calibration**. |
| **Adaptive offset calibration** | The board tracks and corrects its own offset, so readings stay accurate over time. |
| **Works stand-alone** | Built-in **OLED screen and buttons**: read, configure and run it without a computer. |
| **Plots on the PC** | Live plot for every board, and one **combined plot of all 40 channels** with rolling view, zoom and history. |
| **Friendly to use** | Plug in the USB cable and it is found automatically. Boards are remembered by serial number, so names and settings follow the board, not the USB port. |
| **Automatic logging** | Every reading is written to a log file, without pressing anything. |
| **Excel reports** | One tidy Excel file per day, ready to share, with events and user actions listed. |
| **Alarms and outputs** | Two alarm conditions and two programmable outputs per board, with selectable thresholds and hysteresis. |
| **Free software** | Free to use. See [License](#license). |

---

## Two ways to use it

### 1. Stand-alone

Power the board, use the **UP / DN / Entr** buttons and read the channels on the **OLED screen**. Nothing else is needed. Ideal for the bench, a test rack or a field installation.

### 2. Connected to a PC

Plug in the USB cable. The software finds the board, starts logging and draws the plots. Connect up to **four boards** and watch **all 40 channels** in one window.

---

## The software

### Board window: everything for one board

<p align="center">
  <img src="screenshot.gif" alt="Board window with live readings, intervals, alarms, outputs, plot and event log" width="85%">
</p>

- **Live readings** for A0 to A9, each in its own color, with the range (AUTO, 6 V or 60 V) selectable per channel.
- **Sampling interval** from 1 second up to 30 minutes with one slider.
- **Alarms and outputs:** choose the channel, the direction (above or below), the threshold and the hysteresis.
- **Built-in plot** with a name and a tick box for every channel.
- **Event log** that records connection, settings and errors with time stamps.
- **Load / Save setup, Send time** and **Factory default** are one click away.

### Manager window: the whole system at a glance

- **One row per board:** name, port, connection state, interval, logging on or off, and alarm text in red when something needs attention.
- **Combined plot of up to 40 channels:**
  - rolling live view, drag back to see history;
  - time spans of 5 min, 15 min, 1 h, 2 h and 12 h;
  - Y zoom and a major and minor grid;
  - a distinct color for every channel and a line style for every board;
  - the latest value next to each legend name.
  - It opens by default.
- **Select boards:** tick which boards to show (up to four).
- **Click a row** to open or hide that board's own window.
- **Named setups:** save the configuration of all boards under a name and recall it later. The last session is restored automatically when the same boards are connected.
- **Maximize** the window and the whole interface, including the menu, scales up.

### Excel export: one file per day

- Written automatically every minute and again when you close the program (on by default with two or more boards).
- Sheets: **All boards**, **Events**, **Activity** (what the user did and when) and **Summary**.
- Gaps in the data are collapsed into single rows, and each board is named in full (nickname and serial number).
- No dialogs. If the file is open in Excel, a safe fallback name is used instead.

### Housekeeping

**Tools → Delete old logs** removes old logs, old manager logs and old exports in one step.

---

## Specifications at a glance

| Item | Value |
|------|-------|
| Channels per board | 10 (A0 to A9) |
| Input range | 0 to +60 V DC, unidirectional, non-isolated |
| Ranges | Auto, 6 V or 60 V, per channel |
| Basic accuracy | 0.15 % |
| Accuracy after calibration | 0.05 % |
| Offset | Adaptive offset calibration |
| Display | OLED screen with UP, DN and Entr buttons |
| Indicators | Status and ERR LEDs |
| Alarms / outputs | 2 alarm conditions and 2 programmable outputs |
| PC connection | USB |
| Sampling interval | 1 s to 30 min |
| Boards per PC | Up to 4 (40 channels) |
| Software platform | Windows 64-bit |

> The device is **non-isolated**. Connect only signals that share a common ground with the board and respect the 60 V limit.

---

## Quick start

1. Plug in the board (and up to three more) with USB cables.
2. Start **Voltage_Logger_40ch**. Each board is detected and named by its serial number.
3. Watch the readings and the combined plot. Logging starts automatically.
4. Click a row (or its OPEN button) to open a board's own window.
5. Find your daily report in the `exports` folder.

---

## Files the program creates

| Folder | Content |
|--------|---------|
| `logs/` | One log folder per board (by nickname) and a daily manager activity log. |
| `setups/` | Saved setups, the last session, and your board selection. |
| `exports/` | Daily Excel files `ADC_yyyy-MM-dd.xlsx`. |

Run the program from a folder you can write to, for example `C:\Voltage_Logger`, not Program Files.

---

## For developers

The software is a Processing 4.3 sketch.

**Requirements:** Processing 4.3, the **G4P** and **grafica** libraries (Sketch → Import Library → Manage Libraries) and jSerialComm 2.11.4 (already in `code/`).

**Run:** open the folder in Processing and press Run.

**Build a stand-alone Windows application:** File → Export Application → Windows (64-bit), tick *Embed Java*. The result runs on a PC with no Java or Processing installed.

Command line (enable `processing-java` once through Tools → Install "processing-java"):

```
processing-java --sketch="<path>\ADC_USB_MULTI" --output="<path>\build" --variant=windows-amd64 --export
```

| File | Content |
|------|---------|
| `Voltage_Logger_40ch.pde` | Manager window, menus, board detection, launching of board windows |
| `Device.pde` | One board: communication, board window, logging, alarms |
| `Plot.pde` | Combined 40-channel plot |
| `Status.pde` | Status list, interface scaling, alarm display, named setups, board selection |
| `Export.pde` | Excel writer, log parsing, daily export, cleanup |
| `code/` | Serial library and application icon |

**Architecture in short:** each board runs in its own process (the GUI library works only in the main window of a process), and a manager process collects their data over a local socket to build the combined plot, the status list and the Excel report.

---

## License

To be decided. Add a `LICENSE` file before publishing.
