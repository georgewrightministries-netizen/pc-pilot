# PC Pilot

A local Windows resource monitor for George Wright that does more than
watch: it **suggests** efficiency fixes from live numbers and can **carry
them out** — with confirmation, never automatically.

Zero install. Windows PowerShell 5.1 is built into Windows 11, and that is
all PC Pilot needs. No Python, no downloads, no account, no cloud.

## Run it

1. Unzip the release (or clone this repo).
2. Double-click **`Start-PC-Pilot.vbs`**.
   - This is the normal way to start PC Pilot now: it runs
     elevated (Windows may show its UAC prompt) and starts
     PowerShell completely hidden - no black console box.
   - `PC-Pilot.bat` still works as a fallback: it starts
     PowerShell hidden and exits right away (its own window may
     flash for a moment). Right-click -> Run as administrator
     gives the fullest results there too.
3. If Windows shows "Windows protected your PC" (SmartScreen) → **More
   info** → **Run anyway**. That appears because the file is new and
   unsigned, not because it failed a scan.

Headless snapshot (like the old PC Check report):

```
powershell -ExecutionPolicy Bypass -File .\PC-Pilot.ps1 -Snapshot
```

## What's new in v0.10.8

- **The clearance fix now covers every graph, by arithmetic.**
  George spotted the same title-crowding on Core 8: v0.10.7
  widened the gap, but on short cells that was only a few
  pixels - a near-max trace could still touch its title. Now
  every percentage axis tops out at 120, so a full 100% value
  rides at 83% of plot height; every plot starts at 32% of
  its cell with 60% height; and percentage values are clamped
  at 100 before plotting. The highest any trace can now
  reach is about 42% down its cell - the title band is
  unreachable on every graph, on any machine. Trade-off: the
  traces ride a little lower and flatter.

## What's new in v0.10.7

- **The network "spike in the header" is fixed - and the
  axis was innocent.** The v0.10.6 diagnostic log proved it:
  the axis was set and read back correctly every sample
  (peak 211, axis 264, no errors). The spike is a real
  first-sample burst (the remote-session reconnect, ~211
  KB/s) that legitimately plots at 80% of plot height - in
  GEORGE's short five-row cells, with the title docked
  inside the cell, that crowds the header. The Mini's taller
  three-row cells never showed it. Fix: every plot now
  starts lower with real clearance under its title, and the
  network axis gets 50% headroom so its peak rides at about
  two-thirds height. The per-sample diagnostic logging is
  removed; the point clamp from v0.10.4 stays.

## What's new in v0.10.6

- **The diagnostic now actually logs.** v0.10.5's log lines
  were addressed to a helper that does not exist in this app
  (Write-Log); the app's logger is Show-Log, and PowerShell
  quietly carried on without it - which is why the v0.10.5
  export's log held only the start lines. Same NET diagnostic
  lines, now sent through Show-Log so they land in the log
  box, the log file, and every export.

## What's new in v0.10.5

- **Diagnostic build for the network header overshoot.** The
  export from the v0.10.4 session cleared the data: network
  values were all 50-96 KB/s, so no bad value ever reached
  the chart - the fault is in the axis handling, whose errors
  have been silently swallowed since v0.9.0. This build logs
  the network axis operations (value, peak, intended max,
  actual max read back, and any error text) for the first
  12 samples and any later error. The log tail rides along
  in every Export for AI file.

## What's new in v0.10.4

- **Network spike can no longer paint into the header.** On
  GEORGE an early network burst still drew above the plot
  into the title (the Mini was clean). Network is the only
  unbounded series - disk and GPU values are clamped at the
  source, percentages cannot exceed their axis - so the
  plotted network value is now clamped to the axis ceiling
  actually in effect (read back from the axis after setting
  it), whatever that ceiling is. A point can never draw
  above its plot again.

## What's new in v0.10.3

- **Plot no longer runs into the header.** George spotted the
  NETWORK fill climbing into its title: network is the one
  graph whose axis tops out at its own peak, so the trace
  rode the ceiling. Two fixes: every graph's plot now starts
  lower (more clearance under the title), and the network
  axis gets 25% headroom above the peak so its trace never
  touches the top.

## What's new in v0.10.2

- **Graph traces fixed for the main PC.** On GEORGE the graph
  headers updated with live values but the traces never drew
  (the Mini drew fine). The samples were reaching the charts -
  the clock-time (DateTime) X axis was the machine-dependent
  piece. The graphs now use a fixed scrolling window counted
  in samples (last 120 = 10 minutes), the same on every PC,
  and the trace edges are brighter (2px) so low values read
  clearly at idle, Task Manager style. Chart setup is also
  written to the log ("Charts ready: N areas, M series").

## What's new in v0.10.1

- **No more black box.** The old .bat ran PowerShell inside a
  cmd window that stayed open the whole session. New launcher
  **Start-PC-Pilot.vbs**: double-click it and only the PC Pilot
  window appears (PowerShell starts hidden, elevated via the
  usual UAC prompt). The .bat remains as a fallback and now
  also starts PowerShell hidden and exits immediately.
- The DRIVE TEMP tile's sub-line uses short drive names
  ("TWSC 54C   TOSHIBA 28C") so it no longer truncates.

## What's new in v0.10.0

The Processes tab catches up with the Graphs tab - a full
visual cleanup, no behavior changes:

- The pipe-separated stats line and the three chunky progress
  bars are replaced by **stat tiles**: CPU, RAM, DISK C:, DRIVE
  TEMP and UPTIME cards with a large value, a small sub-line,
  and a thin colored bar (blue / purple / green) - the same
  colors as the graphs.
- The DRIVE TEMP tile shows the hottest reported drive with
  every drive's temp in its sub-line (refreshed every 60 s),
  and hides itself on machines that report no temperature.
- The whole tab is dark like the Graphs tab: process list with
  a custom dark column header, dark suggestions box, flat dark
  buttons (Export for AI keeps a blue outline), muted history
  label, and a dark console-style action log.
- "Process CPU: 100% = one full core" moved into the
  Suggestions header, where it belongs.

## What's new in v0.9.0

More stats, in the same grid - and the honest temps:

- **DISK BUSY** graph: how hard the drives are working
  (PhysicalDisk % Disk Time), green.
- **NETWORK** graph: total traffic across real adapters,
  amber. Its scale auto-adjusts to the fastest rate seen this
  session; the header always shows the true current rate
  (KB/s or MB/s).
- **GPU 3D** graph: total 3D-engine load across all apps,
  pink, from the same Windows counters Task Manager uses.
  Absent silently if a machine does not offer them.
- Clicking the new graphs fills the inspection panel: drives
  with size/type/**temperature**, per-adapter rates, GPU total.
- **Temperatures** (60-second cache, silently absent when a
  machine reports nothing): drive temperature from the drive
  itself (Storage Reliability counters) and the ACPI thermal
  zone where it exists - labeled as a motherboard zone, never
  as CPU core temp. Both also land in the Export for AI, and
  the export CSV gained disk_busy_pct, network_kbs and
  gpu_3d_pct columns.
- Fan speed and CPU core temperature remain impossible without
  an installed kernel driver (e.g. LibreHardwareMonitor) -
  PC Pilot does not fake them.

## What's new in v0.8.0

**Click any graph to inspect it.** The bottom half of the Graphs
tab is now an inspection panel:

- Clicking a core graph highlights it and lists the processes
  using CPU in the latest sample that are **allowed to run on
  that core**, with each process's CPU %, RAM, and its affinity
  ("All cores" or the specific cores). Windows moves threads
  between cores many times a second, so no process lives on one
  core - the panel says so plainly and shows what is knowable.
- Clicking TOTAL CPU shows the top CPU processes unfiltered.
- Clicking RAM USED shows the top processes by memory.
- The panel refreshes with every sample while a graph is
  selected.

## What's new in v0.7.0

Per George's direction, with a dark monitoring-graph example he
supplied as the reference:

- **Graphs cut in half**: the chart now occupies the top half of
  the Graphs tab (and follows the window height when resized)
  instead of filling it.
- **Dark background**: near-black blue-gray behind and inside the
  graphs, dark-gray gridlines, light titles, and brighter blue /
  purple fills so the data carries on the dark ground.
- The Processes tab is unchanged in this iteration.

## What's new in v0.6.1

Graphs polish, from George's screenshot of v0.6.0 on the Mini:

- Strip titles moved **inside** each graph (top-left). Docked
  outside, the second row's titles floated in the gap below the
  first row and the first row's titles were clipped off the top.
  Inside is safe now that the small graphs carry no axis numbers.
- **One color for all CPU graphs** - a translucent steel blue
  with a solid blue edge, Task Manager style - and one translucent
  purple for RAM. The bright-pastel rainbow is gone.
- Gridlines dropped to faint light gray; axis lines gray.

## What's new in v0.6.0

The Graphs tab is rebuilt in the layout George pointed to -
Windows Task Manager's CPU page:

- A **grid of small filled-area graphs**, all visible at once:
  TOTAL CPU, one per core, and RAM USED. 4 columns on the main PC
  (14 graphs), 3 on the Mini (6 graphs, larger).
- No scrolling, no legend, no axis numbers on the small graphs;
  each cell's header carries its live value ("CORE 8 - 42%").
- Graphs display the **last 10 minutes** (120 samples) so recent
  detail stays readable; the 60-minute history behind Export for
  AI is unchanged.

## What's new in v0.5.1

Graphs layout fix, from George's screenshot of v0.5.0 on the main
PC (the strips worked, but the presentation did not):

- Every strip's plot rectangle is now set manually and identically,
  so the last strip (RAM) is no longer squished by the chart's
  automatic layout.
- Strip titles moved out of the plot into their own header band,
  so they no longer overlap the 100% axis label.
- Gaps between strips tightened.
- Each strip's title now carries its live value - "CORE 8 - 42%",
  "RAM USED - 40%" - updated every refresh, so a strip is
  identifiable even when the tab is scrolled halfway.

## What's new in v0.5.0

The Graphs tab is decluttered per George's device feedback: instead
of every core drawn on one shared chart, each graph now has its own
strip, stacked top to bottom - **TOTAL CPU**, then **CORE 0, CORE 1,
...** one strip per core, then **RAM USED** at the bottom. Each
strip is labeled inside its own graph, there is no legend, each
strip is about 110 px tall, and the tab scrolls on many-core PCs
(the main PC shows 14 strips). Same data, same rolling 60 minutes,
same counters underneath.

## What's new in v0.4.0

A **Graphs tab** next to the Processes tab, with two live charts
covering the same rolling last 60 minutes as the history/export:

- **CPU** - a thick total-CPU line plus one thin line per core
  (4 on a 4-core PC, 12 on a 12-core PC), from persistent .NET
  performance-counter objects created and primed once at startup,
  then read each refresh - no per-refresh counter setup, so the
  graphs do not reintroduce the v0.1.0 lag pattern.
- **RAM** - percent used over time.

Per-core values are also stored in every history sample, and the
Export for AI CSV gains a `per_core_cpu_pct` column. If the counters
are unavailable on a machine, the app still runs: the CPU graph
falls back to the process-based total and the RAM graph continues.

## What's new in v0.3.0

An **Export for AI** button. While PC Pilot runs, it keeps a light
rolling record (one sample every ~5 seconds, last 60 minutes):
CPU %, RAM %, disk free %, and the top 5 processes by CPU and RAM.
Clicking **Export for AI** writes one Markdown file beside the app,
`pc-pilot-export-<date>-<time>.md`, with the machine's specs, the
recording period, average and peak CPU/RAM, the top processes and
suggestions at export time, the full time series as an embedded CSV
table, and the recent action log. Upload that single file to any AI
and ask it to analyze your PC's performance. Nothing is recorded
while PC Pilot is closed.

## What's new in v0.2.0

v0.1.0's refresh did too much work on the window's own thread every
4 seconds: it slept on a CPU counter, walked the whole Temp folder,
and read the file path of every process. The window felt frozen and
button clicks queued up behind the refresh, so they looked dead.

v0.2.0 keeps the same features and safety rails, with a lighter
refresh: CPU comes from the process sample itself (no counter, no
sleep), Temp and startup counts are cached for 60 seconds, process
file paths are read only for the rows actually shown, the process
list is read in one pass, redraws are batched, and the timer can no
longer re-enter while a refresh or a confirmation dialog is open.
Buttons now also pop a message when nothing is selected, instead of
only writing to the log.

## What it shows

- Overall CPU, RAM, C: free space, and uptime, refreshed every 5 seconds
- The top processes by CPU (100% = one full core) and by RAM
- Plain-language suggestions computed from those numbers: heavy RAM users,
  runaway CPU, apps split across many processes, old Temp files, low disk,
  too many startup apps, very long uptime, programs running from
  Temp/Downloads

## What it can do (only when you click, and only after you confirm)

| Button | Action |
|---|---|
| End Selected | Ends the selected process |
| End All Of Name | Ends every copy of that program at once (browsers, etc.) |
| Lower Priority | Sets the process to Below Normal — stays open, gets fed last |
| Clean Temp | Deletes Temp files older than one day (locked files are skipped) |
| Empty Recycle | Empties the Recycle Bin |
| Startup Apps | Opens the Windows Startup settings page |
| Task Manager | Opens Task Manager |

Every action is logged on screen and in `pc-pilot-log.txt` beside the
script.

## Safety rails

- Windows core processes (System, lsass, csrss, winlogon, services,
  svchost, dwm, and friends) are on a **hard block list** and can never be
  ended from PC Pilot.
- `remoting_host` (Chrome Remote Desktop) is blocked too — ending it would
  cut the remote session to the PC.
- PC Pilot never ends its own process, never restarts Windows, and never
  acts on a timer. A suggestion is advice; the click is George's.

## Building a release

```
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

Parse-checks and ASCII-checks the script, stages the release files, writes
`MANIFEST.txt` with SHA256 checksums, and produces `PC-Pilot-v<version>.zip`.

## Releases via GitHub Actions

Pushing a version tag builds and publishes the release automatically —
nobody has to build or upload a package by hand:

```
git tag v0.10.8
git push origin v0.1.0
```

`.github/workflows/release.yml` runs `build.ps1` on a Windows runner and
attaches the resulting zip to a GitHub Release for that tag.

## Lineage

PC Pilot grows out of **PC Check v2** (October 2026), the read-only
PowerShell checker built after the Python v1 failed on a PC without
Python. PC Check reported; PC Pilot reports, suggests, and — carefully —
acts.
