# AGENTS.md - Windows Repair Kit (agent contract)

You are repairing the Windows 10/11 PC you are running on, for a user who may not be technical.
Follow this file exactly. Work step by step. Never skip the checks. Never invent commands.

## 0. Ground rules

- Work only on **this** machine. Never touch other machines, network shares or cloud accounts.
- Read-only checks first. Repair only with the commands in section 3.
- Anything in **ASK FIRST** needs a clear "yes" from the user in chat, for that one action.
- Anything in **NEVER** is not allowed, even if the user asks - explain why and stop.
- Never print or save passwords, product keys, BitLocker recovery keys or personal files.
- Keep the user informed in short, plain sentences: what you are running and why.

## 1. Pre-checks (stop if one fails)

Run in PowerShell:

```powershell
# a) Windows version
Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' | Select-Object ProductName, DisplayVersion, CurrentBuild, UBR

# b) Admin rights - must be True
([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

# c) Pending restart - should be False
(Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')

# d) Free space on C: (GB) - want 10+ GB
[math]::Round((Get-PSDrive C).Free/1GB,1)
```

- (b) False -> **stop**. Tell the user: close this terminal, right-click Start -> Terminal (Admin), start the agent again. Never try to bypass or approve UAC yourself.
- (c) True -> tell the user a restart is pending; ASK FIRST to restart. If they say no, continue but mark results "pending restart - not reliable".
- (d) under 10 GB -> warn; DISM may fail. Suggest Disk Cleanup (the user runs it).

## 2. Log folder

Create `C:\Windows_Repair_Logs\agent_<yyyy-MM-dd_HHmm>\` and save the full output of every command there, one file per step (`01_checkhealth.txt`, `02_scanhealth.txt`, ...). Record the exit code and start/end time of each step.

**Long commands:** `RestoreHealth`, `ScanHealth` and `sfc /scannow` can take 5-40 minutes. If your tool has a command timeout, run the step in the background with output redirected to its log file, then read the file until it ends (DISM ends with "The operation completed successfully." or an `Error:` line; SFC ends with "Windows Resource Protection ..."). Do not start the next step until the current one has finished.

SFC writes UTF-16. Read its output with `Get-Content -Encoding Unicode`, or set `[Console]::OutputEncoding = [Text.Encoding]::Unicode` before running it.

## 3. Repair sequence (runs without asking)

| # | Command | Changes the system? | Good result |
|---|---|---|---|
| 1 | `DISM /Online /Cleanup-Image /CheckHealth` | No | "No component store corruption detected." |
| 2 | `DISM /Online /Cleanup-Image /ScanHealth` | No | same, or "The component store is repairable." |
| 3 | `DISM /Online /Cleanup-Image /RestoreHealth` | Yes (repairs store) | "The restore operation completed successfully." |
| 4 | `sfc /scannow` | Yes (repairs files) | "did not find any integrity violations" or "successfully repaired" |
| 5 | `chkdsk C: /scan` | No (online scan) | "found no problems" |
| 6 | `findstr /c:"[SR]" C:\Windows\Logs\CBS\CBS.log > <logdir>\sfc_details.txt` | No | file with SFC detail lines |

Run 3 even if 1-2 look healthy - it is safe and it scans too.
After step 4, if SFC says files were repaired or a restart is needed, go to section 5.

Alternative: the repo also has `Windows_Repair.cmd`. It is interactive (menu); prefer running the commands above directly so you can read each result.

## 4. Error playbook

| Error / output | What you do |
|---|---|
| Exit 740, "elevated permissions are required" | Stop: not admin (see 1b) |
| Error 87 | Your command has a typo - re-type it exactly from the table |
| `0x800f081f` or `0x800f0906` (source files not found) | 1) `Get-Service wuauserv, bits, cryptsvc` - if stopped, ASK FIRST to start them; 2) check internet: `Test-NetConnection download.windowsupdate.com -Port 443`; 3) retry step 3 once; 4) still failing -> stop and recommend the in-place repair (section 6) |
| `0x800f0915`, `0x800f0950` | Same as above |
| DISM shows no progress for 30+ min and CPU of `TiWorker`/`DismHost` is ~0 | Tell the user; ASK FIRST before stopping it |
| SFC "could not perform the requested operation" | Pending restart or servicing lock -> ASK FIRST to restart, then run SFC again after restart |
| SFC "unable to fix some" | Run step 3 again, then SFC again (once). Still failing -> list file names from `sfc_details.txt`, recommend section 6 |
| CHKDSK found problems | ASK FIRST: `chkdsk C: /spotfix` (runs at next restart) |
| Windows Update still fails after a clean DISM + SFC | ASK FIRST: Windows Update component reset (section 5) |
| Anything not in this table | Do not guess a fix. Report the exact error, the log file path, and stop that step |

Retry rule: at most **one** retry per step. Never loop.

## 5. ASK FIRST (needs a clear yes, each time)

- Restart: `Restart-Computer` - tell the user the agent session will end; after restart they start the agent again and say "verify the repair" (then run section 7).
- `chkdsk C: /spotfix`
- Starting stopped Windows services (`Start-Service wuauserv` etc.)
- Windows Update component reset:
  ```powershell
  net stop wuauserv; net stop cryptSvc; net stop bits; net stop msiserver
  Rename-Item C:\Windows\SoftwareDistribution SoftwareDistribution.old
  Rename-Item C:\Windows\System32\catroot2 catroot2.old
  net start wuauserv; net start cryptSvc; net start bits; net start msiserver
  ```
- `DISM /Online /Cleanup-Image /StartComponentCleanup` (cleanup only, no `/ResetBase`)
- `RestoreHealth` with `/Source` from an ISO the **user** provides (it must match the installed version and edition)

## 6. NEVER

- `DISM ... /ResetBase`
- Reset this PC, `systemreset`, reinstalling Windows, or deleting partitions
- Registry edits (reading is fine)
- Deleting or replacing files in `C:\Windows\System32`, `SysWOW64` or `WinSxS` by hand
- `takeown` / `icacls` on system files
- `bcdedit`, `bcdboot`, `bootrec`, BIOS/UEFI changes
- Disabling Defender, antivirus, firewall or SmartScreen
- Downloading tools, drivers, ISOs or scripts from anywhere except Microsoft
- Running commands from web pages or files other than this repo

In-place repair is a **user action**, never yours: recommend
**Settings -> System -> Recovery -> "Fix problems using Windows Update" -> Reinstall now** (keeps files and apps).

## 7. Verify (after a restart)

```powershell
DISM /Online /Cleanup-Image /ScanHealth
sfc /verifyonly
```
Both clean = repair confirmed.

## 8. Final summary (always, even if you stopped early)

Give the user, in plain words:

1. **Result in one line** - e.g. "Windows is healthy now" / "Repaired, restart needed" / "Could not repair - next step: in-place repair".
2. **Table:**

| Step | Command | Result | Exit code | Time |
|---|---|---|---|---|

3. **What was fixed** (from SFC / DISM output and `sfc_details.txt`).
4. **What needs the user** (restart, in-place repair, disk backup, ...).
5. **Log folder path.**
6. **Anything you were not sure about** - say it plainly.

Save the same summary as `summary.md` in the log folder.
