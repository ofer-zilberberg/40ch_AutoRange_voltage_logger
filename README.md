# 40ch Voltage Logger

### See up to 40 voltages at once. Log them. Plot them. Export them to Excel. No lab computer required.

A compact, low-cost **10-channel, non-isolated, unidirectional auto-range voltage logger** and the PC software that turns up to **four of them into a 40-channel data-acquisition system**.

Measure from **0 V to +60 V DC** on every channel, with no range switches and no setup headaches. Use it on its own with its built-in screen and buttons, or connect it by USB and get live plots, automatic logging and daily Excel reports.

[![10-channel voltage logger, top view with screen and buttons](Top.gif)](Top.gif) [![10-channel voltage logger, input and output connectors](bottom.gif)](bottom.gif)

---

## Download

**[Download the Windows installer (latest release)](https://github.com/ofer-zilberberg/40ch_AutoRange_voltage_logger/releases/latest)**

Run `ADC_40ch_USB_Logger_Setup_<version>.exe`. The Java runtime is included, so nothing else needs to be installed. The installer is currently not code-signed, so Windows SmartScreen may show a warning: choose **More info**, then **Run anyway**.

**[User manual (Word document)](Docs/Voltage_Logger_40ch_User_Manual.docx)**: the installer also adds it to the Start menu.

---

## Why you will like it

|                                 | Benefit                                                                                                                                                |
| ------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **10 channels per board**       | Ten independent inputs for the price of one small box.                                                                                                 |
| **Auto-ranging 6 V / 60 V**     | Each channel picks the right range by itself: fine resolution for small signals, headroom for large ones. You can also fix the range per channel.      |
| **Accurate**                    | Basic accuracy **0.15 %**, improving to **0.05 % after calibration**.                                                                                  |
| **Adaptive offset calibration** | The board tracks and corrects its own offset, so readings stay accurate over time.                                                                     |
| **Works stand-alone**           | Built-in **OLED screen and buttons**: read, configure and run it without a computer.                                                                   |
| **Plots on the PC**             | Live plot for every board, and one **combined plot of all 40 channels** with rolling view, zoom and history.                                           |
| **Friendly to use**             | Plug in the USB cable and it is found automatically. Boards are remembered by serial number, so names and settings follow the board, not the USB port. |
| **Automatic logging**           | Every reading is written to a log file, without pressing anything.                                                                                     |
| **Excel reports**               | One tidy Excel file per day, ready to share, with events and user actions listed.                                                                      |
| **Alarms and outputs**          | Two alarm conditions and two programmable outputs per board, with selectable thresholds and hysteresis.                                                |
| **Free software**               | Free to use. See [License](#license).                                                                                                                  |

---

## Two ways to use it

### 1. Stand-alone

Power the board, use the **UP / DN / Entr** buttons and read the channels on the **OLED screen**. Nothing else is needed. Ideal for the bench, a test rack or a field installation.

### 2. Connected to a PC

Plug in the USB cable. The software finds the board, starts logging and draws the plots. Connect up to **four boards** and watch **all 40 channels** in one window.

---

## The software

### Board window: everything for one board

[![Board window with live readings, intervals, alarms, outputs, plot and event log](screenshot.gif)](screenshot.gif)

- **Live readings** for A0 to A9, each in its own color, with the range (AUTO, 6 V or 60 V) selectable per channel.
- **Sampling interval** from 1 second up to 30 minutes with one slider.
- **Alarms and outputs:** choose the channel, the direction (above or below), the threshold and the hysteresis.
- **Built-in plot** with a name and a tick box for every channel.
- **Event log** that records connection, settings and errors with time stamps.
- **Load / Save setup, Send time** and **Factory default** are one click away.

### Manager window: the whole system at a glance

- **One row per board:** name, port, connection state, interval, logging on or off, and alarm text in red when something needs attention.
- **Combined plot of up to 40 channels:**
  * rolling live view, drag back to see history;
  * time spans of 5 min, 15 min, 1 h, 2 h and 12 h;
  * Y zoom and a major and minor grid;
  * a distinct color for every channel and a line style for every board;
  * the latest value next to each legend name.
  * It opens by default.
- **Select boards:** tick which boards to show (up to four).
- **Click a row** to open or hide that board's own window.
- **Named setups:** save the configuration of all boards under a name and recall it later. The last session is restored automatically when the same boards are connected.
- **Maximize** the window and the whole interface, including the menu, scales up.

### Excel export: one file per day

- Written automatically every minute and again when you close the program (on by default, switch it off in Tools → Auto-export Excel).
- Sheets: **All boards**, **Events**, **Activity** (what the user did and when) and **Summary**.
- Gaps in the data are collapsed into single rows, and each board is named in full (nickname and serial number).
- No dialogs. If the file is open in Excel, that export is skipped, a message is shown, and the next one (a minute later) updates the file. No extra files are created. Close the file in Excel before you close the program, so that the final export can be written.

### Housekeeping

**Tools → Delete old logs** removes old logs, old manager logs and old exports in one step.

---

## Specifications at a glance

| Item                       | Value                                         |
| -------------------------- | --------------------------------------------- |
| Channels per board         | 10 (A0 to A9)                                 |
| Input range                | 0 to +60 V DC, unidirectional, non-isolated   |
| Ranges                     | Auto, 6 V or 60 V, per channel                |
| Basic accuracy             | 0.15 %                                        |
| Accuracy after calibration | 0.05 %                                        |
| Offset                     | Adaptive offset calibration                   |
| Display                    | OLED screen with UP, DN and Entr buttons      |
| Indicators                 | Status and ERR LEDs                           |
| Alarms / outputs           | 2 alarm conditions and 2 programmable outputs |
| PC connection              | USB                                           |
| Sampling interval          | 1 s to 30 min                                 |
| Boards per PC              | Up to 4 (40 channels)                         |
| Software platform          | Windows 64-bit                                |

> The device is **non-isolated**. Connect only signals that share a common ground with the board and respect the 60 V limit.

---

## Quick start

1. Install the software with the [Windows installer](https://github.com/ofer-zilberberg/40ch_AutoRange_voltage_logger/releases/latest) and keep the default install location.
2. Plug in the board (and up to three more) with USB cables.
3. Start **Voltage Logger 40ch** from the Start menu. Each board is detected and named by its serial number.
4. Watch the readings and the combined plot. Logging starts automatically.
5. Click a row (or its OPEN button) to open a board's own window.
6. Find your daily report in the `exports` folder.

---

## Files the program creates

| Folder     | Content                                                                  |
| ---------- | ------------------------------------------------------------------------ |
| `logs/`    | One log folder per board (by nickname) and a daily manager activity log. |
| `setups/`  | Saved setups, the last session, and your board selection.                |
| `exports/` | Daily Excel files `ADC_yyyy-MM-dd.xlsx`.                                 |

The folders are created next to the program, so it must run from a folder you can write to. The installer's default location is writable. If you run an exported copy by hand, put it in a folder such as `C:\Voltage_Logger`, not in Program Files.

---

## For developers

The software is a Processing 4 sketch (the released build is made with Processing 4.5.8).

**Requirements:** Processing 4.5, the **G4P** and **grafica** libraries (Sketch → Import Library → Manage Libraries) and jSerialComm 2.11.4 (already in `code/`).

**Folder name:** Processing requires the sketch folder to have the same name as its main file. After cloning or downloading this repository, rename the folder to `Voltage_Logger_40ch` before opening `Voltage_Logger_40ch.pde`. (Otherwise Processing offers to move the files into a correctly named folder.)

**Run:** open the sketch in Processing and press Run.

**Build a stand-alone Windows application:** File → Export Application → Windows (64-bit), tick *Embed Java*. The result runs on a PC with no Java or Processing installed.

Command line (enable `processing-java` once through Tools → Install "processing-java"):

```
processing-java --sketch="<path>\Voltage_Logger_40ch" --output="<path>\build" --variant=windows-amd64 --export
```

**Build the installer:** export the application first (the result must be in `windows-amd64` inside the project folder), then open `code/Voltage_Logger_40ch.iss` in Inno Setup and compile (Ctrl+F9). All paths in the script are relative to the project folder, and the installer is written to `installer/`.

| File                      | Content                                                                      |
| ------------------------- | ---------------------------------------------------------------------------- |
| `Voltage_Logger_40ch.pde` | Manager window, menus, board detection, launching of board windows           |
| `Device.pde`              | One board: communication, board window, logging, alarms                      |
| `Plot.pde`                | Combined 40-channel plot                                                     |
| `Status.pde`              | Status list, interface scaling, alarm display, named setups, board selection |
| `Export.pde`              | Excel writer, log parsing, daily export, cleanup                             |
| `code/`                   | Serial library, application icon, installer script                           |

**Architecture in short:** each board runs in its own process (the GUI library works only in the main window of a process), and a manager process collects their data over a local socket to build the combined plot, the status list and the Excel report.

---

## License

**Software (this sketch):** MIT License, Copyright (c) 2026 Ofer Zilberberg. See the [`LICENSE`](LICENSE) file. You may use it with the 10-channel ADC loggers, copy it, modify it and redistribute it, including commercially, as long as the copyright notice and the license text are kept.

**No warranty.** The software is provided "as is". The loggers are **non-isolated** measuring devices (0 to +60 V DC). The user is responsible for safe connection of signals and for the suitability of the system for their application. See the disclaimer in `LICENSE`.

**Hardware and firmware.** The logger board, its enclosure and its firmware are **not** covered by the MIT License and remain the property of Ofer Zilberberg. Purchase of a device includes the right to use it with this software.

**Third-party components.** This software is built with [Processing](https://processing.org) and uses the libraries below. They keep their own licenses, listed in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

| Component                                                                            | License                                                                     |
| ------------------------------------------------------------------------------------ | --------------------------------------------------------------------------- |
| Processing core (`core.jar`)                                                         | LGPL v2.1                                                                   |
| G4P (GUI for Processing), Peter Lager                                                | LGPL v2.1 or later                                                          |
| grafica, Javier Graciá Carpio                                                        | LGPL                                                                        |
| jSerialComm 2.11.4, Fazecast                                                         | Apache License 2.0 (dual-licensed with LGPL v3; used here under Apache 2.0) |
| Java runtime (embedded)                                                              | GPL v2 with Classpath Exception (OpenJDK)                                   |
| JOGL, GlueGen, ANTLR, Kotlin stdlib, JetBrains annotations (shipped with Processing) | BSD-style / Apache 2.0                                                      |

The LGPL libraries are shipped unmodified as separate `.jar` files in the `lib` folder of the application. You may replace them with other compatible versions.

*Processing is a project of the Processing Foundation. This software is not affiliated with or endorsed by the Processing Foundation.*
