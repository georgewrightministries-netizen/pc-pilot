# PC Pilot

A local Windows resource monitor for George Wright that does more than
watch: it **suggests** efficiency fixes from live numbers and can **carry
them out** — with confirmation, never automatically.

Zero install. Windows PowerShell 5.1 is built into Windows 11, and that is
all PC Pilot needs. No Python, no downloads, no account, no cloud.

## Run it

1. Unzip the release (or clone this repo).
2. Double-click **`PC-Pilot.bat`**.
   - Better: right-click → **Run as administrator** (some processes can
     only be ended or re-prioritized by an administrator).
3. If Windows shows "Windows protected your PC" (SmartScreen) → **More
   info** → **Run anyway**. That appears because the file is new and
   unsigned, not because it failed a scan.

Headless snapshot (like the old PC Check report):

```
powershell -ExecutionPolicy Bypass -File .\PC-Pilot.ps1 -Snapshot
```

## What it shows

- Overall CPU, RAM, C: free space, and uptime, refreshed every 4 seconds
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
git tag v0.1.0
git push origin v0.1.0
```

`.github/workflows/release.yml` runs `build.ps1` on a Windows runner and
attaches the resulting zip to a GitHub Release for that tag.

## Lineage

PC Pilot grows out of **PC Check v2** (October 2026), the read-only
PowerShell checker built after the Python v1 failed on a PC without
Python. PC Check reported; PC Pilot reports, suggests, and — carefully —
acts.
