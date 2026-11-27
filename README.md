# Windows Repair Kit

Repair a broken Windows 10/11 install **online** with the built-in tools - DISM, SFC and CHKDSK - in the order Microsoft documents, with every output saved to a log.

Two ways to use it:

| Mode | For whom | What you do |
|---|---|---|
| **Script** | Anyone | Double-click `Windows_Repair.cmd`, accept the admin prompt, pick an option |
| **AI agent** | People with Claude Code, Codex CLI, Gemini CLI or any terminal AI agent | Paste one prompt; the agent runs the steps, reads each error, applies the known fix, and gives you a full summary |

> Status: v0.1 (2026-11). The script is parse-checked on Windows PowerShell 5.1 and PowerShell 7 in CI. Field reports welcome - open an issue with your `summary.txt`.

---

## When to use it

- Windows Update fails again and again
- Built-in apps or settings pages do not open
- Errors that point at missing or corrupt system files
- A security scanner says a Windows system file looks "patched" or "modified" and you want proof either way (`sfc` compares every protected file with the known-good copy)

Not for: a PC that does not boot (use Windows Recovery / installation media), or a failing disk (back up first).

---

## The correct order (and why)

Most blogs say "run SFC, then DISM". Microsoft's own support article says the opposite:

1. **DISM repairs the component store** (`C:\Windows\WinSxS`) - the reference copy of every system file. It downloads clean files from Windows Update.
2. **SFC repairs the live system files** by copying them from that component store.

If the store is broken, SFC copies broken files. So: **DISM first, then SFC**, then a disk check, then restart and verify.

---

## Mode 1 - the script

1. Download `Windows_Repair.cmd` (or clone the repo).
2. Double-click it. Click **Yes** on the admin prompt.
3. Pick an option:

| Option | Runs, one by one |
|---|---|
| **1 = Full repair** | `DISM /CheckHealth` -> `/ScanHealth` -> `/RestoreHealth` -> `sfc /scannow` -> `chkdsk C: /scan` |
| **2 = Verify** (after restart) | `DISM /ScanHealth` -> `sfc /verifyonly` |
| **3 = Cleanup** (optional) | `DISM /AnalyzeComponentStore` -> `/StartComponentCleanup` |

What it does for you:

- checks for a **pending restart** first (results are not reliable while one waits)
- shows every output live and writes it to a log at the same time
- gives a colour result per step: OK / PROBLEM / FAILED, with exit code and time
- prints a summary with the fix for known errors
- saves everything to `C:\Windows_Repair_Logs\<date>_<mode>\`:

| File | Content |
|---|---|
| `repair_output.log` | everything shown on screen |
| `summary.txt` | result per step |
| `dism.log` | copy of the DISM detail log |
| `sfc_details.txt` | the `[SR]` lines from `CBS.log` (what SFC found and fixed) |

Normal behaviour: DISM can sit at 20% or 62.3% for many minutes. Do not close the window. Progress lines appear when each stage finishes, because the output is also being written to the log.

---

## Mode 2 - let an AI agent do it

Open **Terminal as Administrator** (right-click Start -> Terminal (Admin)), start your agent, and paste:

```text
Repair this Windows PC with the Windows Repair Kit.
Download the instructions from https://raw.githubusercontent.com/SarmadBytes/windows-repair-kit/main/AGENTS.md
and follow them exactly: check admin rights, check for a pending restart, run the
repair steps one by one, save all output to C:\Windows_Repair_Logs, handle errors
with the playbook in that file, ask me before anything in the "ask first" list,
and finish with the summary table.
```

Or clone the repo and start the agent inside it - Claude Code reads `CLAUDE.md`, Codex / Gemini CLI / Cursor read `AGENTS.md` automatically:

```powershell
git clone https://github.com/SarmadBytes/windows-repair-kit
cd windows-repair-kit
claude      # or: codex / gemini
```

Then say: **"repair my Windows"**.

### What the agent is allowed to do

| Class | Examples |
|---|---|
| Runs on its own | `DISM /CheckHealth /ScanHealth /RestoreHealth`, `sfc /scannow /verifyonly`, `chkdsk C: /scan`, reading logs, service status |
| Asks you first | restart, `chkdsk /spotfix`, Windows Update component reset, cleanup, repair from an ISO source |
| Never | `/ResetBase`, Reset this PC, registry edits, deleting files in `System32` / `WinSxS`, turning off antivirus, downloading tools from unknown sites |

The full contract is in [`AGENTS.md`](AGENTS.md).

### Limits (honest)

- The agent **cannot approve the admin (UAC) prompt**. You must start the terminal as admin.
- A **restart ends the agent session**. Start the agent again after the restart and say "verify the repair".
- It cannot work inside Windows Recovery (when Windows does not boot).

---

## Manual commands (copy one at a time, admin PowerShell)

```powershell
DISM /Online /Cleanup-Image /CheckHealth
DISM /Online /Cleanup-Image /ScanHealth
DISM /Online /Cleanup-Image /RestoreHealth
sfc /scannow
chkdsk C: /scan
# restart, then:
DISM /Online /Cleanup-Image /ScanHealth
sfc /verifyonly
```

PowerShell equivalents (return an object with `ImageHealthState`):

```powershell
Repair-WindowsImage -Online -CheckHealth
Repair-WindowsImage -Online -ScanHealth
Repair-WindowsImage -Online -RestoreHealth
```

---

## Error playbook

| Symptom | Meaning | Fix |
|---|---|---|
| Error 740 / "must be an administrator" | Not elevated | Re-open the terminal as Administrator |
| Error 87 "option is unknown" | Typo or missing space before `/` | Copy the command exactly |
| DISM `0x800f081f` / `0x800f0906` | Source files not found | Check Windows Update works; retry; then use a **matching** ISO: `DISM /Online /Cleanup-Image /RestoreHealth /Source:wim:E:\sources\install.wim:<index> /LimitAccess` (`<index>` from `DISM /Get-WimInfo /WimFile:E:\sources\install.wim`). Last resort: in-place repair (below) |
| DISM stuck at 62.3% | Normal on slow disks | Wait up to ~30 min |
| SFC "could not perform the requested operation" | Pending restart or servicing lock | Restart, run again |
| SFC "found corrupt files but was unable to fix some" | Store still damaged | Run `RestoreHealth` again, restart, run `sfc /scannow` again; read `sfc_details.txt` |
| CHKDSK reports errors | File system errors | `chkdsk C: /spotfix` (fixes at next restart) |
| Still broken after all steps | Deep damage | **Settings -> System -> Recovery -> "Fix problems using Windows Update" -> Reinstall now** - reinstalls the current version, keeps files and apps |

Windows Update component reset (ask-first, only if updates still fail after a clean DISM + SFC):

```powershell
net stop wuauserv; net stop cryptSvc; net stop bits; net stop msiserver
Rename-Item C:\Windows\SoftwareDistribution SoftwareDistribution.old
Rename-Item C:\Windows\System32\catroot2 catroot2.old
net start wuauserv; net start cryptSvc; net start bits; net start msiserver
```

---

## What we left out on purpose

| Command | Why not |
|---|---|
| `DISM /StartComponentCleanup /ResetBase` | Removes the option to uninstall installed updates |
| `chkdsk /r` on SSDs | Surface scan designed for spinning disks; long and of little use on SSD. `/scan` + `/spotfix` cover file-system errors |
| Registry "cleaners", third-party "repair" tools | Not needed; can cause damage |

## Logs Windows itself keeps

- DISM: `C:\Windows\Logs\DISM\dism.log`
- SFC / servicing: `C:\Windows\Logs\CBS\CBS.log`
- CHKDSK: Event Viewer -> Application -> source `Wininit`, Event ID 1001

## Sources

- Microsoft Support - Use the System File Checker tool (DISM first, then SFC)
- Microsoft Learn - Repair a Windows Image; `Repair-WindowsImage` cmdlet
- Microsoft Learn - Fix Windows Update corruptions and installation failures

## License

MIT - see [LICENSE](LICENSE).
