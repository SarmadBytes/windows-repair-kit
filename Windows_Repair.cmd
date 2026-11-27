<# : Windows_Repair.cmd  (batch + PowerShell in one file)
@echo off
REM ==========================================================================
REM  Purpose : Repair Windows online - DISM -> SFC -> CHKDSK, one by one.
REM            Shows every output live and saves it to C:\Windows_Repair_Logs\
REM  Usage   : Double-click. Accept the admin (UAC) prompt. Pick 1, 2 or 3.
REM            1 = Full repair  (restart after it)
REM            2 = Verify after restart
REM            3 = Clean old components (optional)
REM  Needs   : Windows 10/11, admin rights, internet (DISM uses Windows Update)
REM  Project : https://github.com/SarmadBytes/windows-repair-kit  (MIT)
REM ==========================================================================
net session >nul 2>&1
if %errorlevel% neq 0 (
  echo Asking for admin rights...
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -Command "$env:REPAIR_SELF='%~f0'; Invoke-Expression ([IO.File]::ReadAllText($env:REPAIR_SELF))"
echo.
pause
exit /b
#>

# ---------------------------- PowerShell part ----------------------------
$ErrorActionPreference = 'Continue'
$Host.UI.RawUI.WindowTitle = 'Windows Repair - DISM / SFC / CHKDSK'

$LogRoot = 'C:\Windows_Repair_Logs'
$Stamp   = Get-Date -Format 'yyyy-MM-dd_HHmm'
$Results = New-Object System.Collections.ArrayList

function Write-Log {
    param([string]$Text, [string]$Color = 'Gray')
    Write-Host $Text -ForegroundColor $Color
    Add-Content -Path $script:Log -Value $Text -Encoding UTF8
}

function Get-StepStatus {
    param([string]$Kind, [string]$Text, [int]$Code)
    switch ($Kind) {
        'dism' {
            if ($Code -eq -2146498529) { return 'FAILED - source files not found (0x800f081f)' }
            if ($Text -match 'No component store corruption detected') { return 'OK - healthy' }
            if ($Text -match 'component store is repairable')         { return 'PROBLEM - repairable, run RestoreHealth' }
            if ($Text -match 'restore operation completed successfully') { return 'OK - repaired' }
            if ($Text -match 'not repairable|cannot be repaired')     { return 'FAILED - not repairable' }
            if ($Code -eq 0) { return 'OK' }
            return ('FAILED - exit code {0} (0x{1:X8})' -f $Code, $Code)
        }
        'sfc' {
            if ($Text -match 'did not find any integrity violations') { return 'OK - no violations' }
            if ($Text -match 'successfully repaired')                 { return 'OK - files repaired, restart' }
            if ($Text -match 'unable to fix')                         { return 'PROBLEM - some files not fixed' }
            if ($Text -match 'found integrity violations')            { return 'PROBLEM - violations found, run option 1' }
            if ($Text -match 'could not perform')                     { return 'FAILED - SFC could not run' }
            return "CHECK LOG - exit code $Code"
        }
        'chkdsk' {
            switch ($Code) {
                0 { return 'OK - no errors' }
                1 { return 'OK - errors fixed' }
                2 { return 'OK - cleanup done' }
                3 { return 'PROBLEM - errors found, run chkdsk C: /spotfix' }
                default { return "CHECK LOG - exit code $Code" }
            }
        }
    }
}

function Invoke-Step {
    param(
        [string]$No, [string]$Title, [string]$Exe, [string[]]$ArgList,
        [string]$Kind, [switch]$Unicode
    )
    $cmdLine = "$Exe $($ArgList -join ' ')"
    Write-Log ''
    Write-Log ('=' * 78) 'Cyan'
    Write-Log "STEP $No - $Title" 'Cyan'
    Write-Log "Command : $cmdLine" 'Cyan'
    Write-Log "Started : $(Get-Date -Format 'HH:mm:ss')" 'Cyan'
    Write-Log ('=' * 78) 'Cyan'
    Write-Host 'Running... progress bars show as each stage finishes. Do not close this window.' -ForegroundColor DarkYellow

    $start  = Get-Date
    $all    = New-Object System.Text.StringBuilder
    $oldEnc = [Console]::OutputEncoding
    if ($Unicode) { [Console]::OutputEncoding = [System.Text.Encoding]::Unicode }  # sfc writes UTF-16
    try {
        & $Exe @ArgList 2>&1 | ForEach-Object {
            $raw  = ("$_" -replace "`0", '')
            $line = ($raw -split "`r" | Where-Object { $_.Trim() -ne '' } | Select-Object -Last 1)
            if ($null -eq $line) { $line = '' }
            Write-Host $line
            Add-Content -Path $script:Log -Value $line -Encoding UTF8
            [void]$all.AppendLine($line)
        }
        $code = $LASTEXITCODE
    } catch {
        Write-Log "ERROR: $($_.Exception.Message)" 'Red'
        $code = -1
    } finally {
        [Console]::OutputEncoding = $oldEnc
    }

    $mins   = [math]::Round(((Get-Date) - $start).TotalMinutes, 1)
    $status = Get-StepStatus -Kind $Kind -Text $all.ToString() -Code $code
    $color  = if ($status -like 'OK*') { 'Green' } elseif ($status -like 'PROBLEM*') { 'Yellow' } else { 'Red' }
    Write-Log "Result  : $status   (exit code $code, $mins min)" $color

    [void]$script:Results.Add([pscustomobject]@{
        Step = $No; Title = $Title; Status = $status; ExitCode = $code; Minutes = $mins
    })
}

# ----------------------------- start -----------------------------
$os = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$osName = $os.ProductName
if ([int]$os.CurrentBuild -ge 22000) { $osName = $osName -replace 'Windows 10', 'Windows 11' }  # registry still says Windows 10 on Win11
Clear-Host
Write-Host ''
Write-Host '  WINDOWS REPAIR  -  DISM -> SFC -> CHKDSK' -ForegroundColor Cyan
Write-Host "  $osName  build $($os.CurrentBuild).$($os.UBR)  ($($os.DisplayVersion))" -ForegroundColor Gray
Write-Host "  Logs go to: $LogRoot\$($Stamp)_<mode>\" -ForegroundColor Gray
Write-Host ''
Write-Host '  1 = Full repair      : CheckHealth, ScanHealth, RestoreHealth, sfc /scannow, chkdsk /scan'
Write-Host '  2 = Verify (after restart) : ScanHealth, sfc /verifyonly'
Write-Host '  3 = Clean old components : AnalyzeComponentStore, StartComponentCleanup'
Write-Host '  Q = Quit'
Write-Host ''
$choice = (Read-Host '  Pick 1, 2, 3 or Q').Trim().ToUpper()

$mode = switch ($choice) { '1' { 'full-repair' } '2' { 'verify' } '3' { 'cleanup' } default { $null } }
if (-not $mode) { Write-Host 'Nothing done.'; return }

$LogDir = Join-Path $LogRoot "$($Stamp)_$mode"
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$script:Log = Join-Path $LogDir 'repair_output.log'

Write-Log "Windows Repair - mode: $mode - $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Write-Log "OS: $osName build $($os.CurrentBuild).$($os.UBR) ($($os.DisplayVersion))"
Write-Log "Computer: $env:COMPUTERNAME"

# Pending restart check (results are not reliable while a servicing change waits)
$pending = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
           (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
if ($pending -and $mode -ne 'verify') {
    Write-Log 'WARNING: Windows has a PENDING RESTART. Best: restart first, then run this again.' 'Yellow'
    $go = (Read-Host 'Continue anyway? (Y/N)').Trim().ToUpper()
    if ($go -ne 'Y') { Write-Log 'Stopped by user - restart first.' 'Yellow'; return }
} else {
    Write-Log 'Pending restart: none found.' 'Green'
}

$runStart = Get-Date
switch ($mode) {
    'full-repair' {
        Invoke-Step '1/5' 'DISM CheckHealth (quick flag check)' 'DISM.exe' @('/Online','/Cleanup-Image','/CheckHealth') 'dism'
        Invoke-Step '2/5' 'DISM ScanHealth (full scan, no changes)' 'DISM.exe' @('/Online','/Cleanup-Image','/ScanHealth') 'dism'
        Invoke-Step '3/5' 'DISM RestoreHealth (repair component store via Windows Update)' 'DISM.exe' @('/Online','/Cleanup-Image','/RestoreHealth') 'dism'
        Invoke-Step '4/5' 'SFC scannow (repair system files)' 'sfc.exe' @('/scannow') 'sfc' -Unicode
        Invoke-Step '5/5' 'CHKDSK online scan (read-only, SSD safe)' 'chkdsk.exe' @('C:','/scan') 'chkdsk'
    }
    'verify' {
        Invoke-Step '1/2' 'DISM ScanHealth (confirm store is healthy)' 'DISM.exe' @('/Online','/Cleanup-Image','/ScanHealth') 'dism'
        Invoke-Step '2/2' 'SFC verifyonly (confirm files, no changes)' 'sfc.exe' @('/verifyonly') 'sfc' -Unicode
    }
    'cleanup' {
        Invoke-Step '1/2' 'DISM AnalyzeComponentStore (size report)' 'DISM.exe' @('/Online','/Cleanup-Image','/AnalyzeComponentStore') 'dism'
        Invoke-Step '2/2' 'DISM StartComponentCleanup (remove old components)' 'DISM.exe' @('/Online','/Cleanup-Image','/StartComponentCleanup') 'dism'
    }
}

# ------------------------- save extra logs -------------------------
try {
    Copy-Item 'C:\Windows\Logs\DISM\dism.log' (Join-Path $LogDir 'dism.log') -ErrorAction Stop
} catch { Write-Log "Could not copy dism.log: $($_.Exception.Message)" 'DarkYellow' }
try {
    $sr = Select-String -Path 'C:\Windows\Logs\CBS\CBS.log' -SimpleMatch '[SR]' -ErrorAction Stop |
          ForEach-Object { $_.Line }
    $sr | Set-Content (Join-Path $LogDir 'sfc_details.txt') -Encoding UTF8
} catch { Write-Log "Could not read CBS.log: $($_.Exception.Message)" 'DarkYellow' }

# ----------------------------- summary -----------------------------
$total = [math]::Round(((Get-Date) - $runStart).TotalMinutes, 1)
$table = $Results | Format-Table Step, Status, ExitCode, Minutes, Title -AutoSize -Wrap | Out-String -Width 200
Write-Log ''
Write-Log ('=' * 78) 'Cyan'
Write-Log "SUMMARY - mode: $mode - total $total min" 'Cyan'
Write-Log ('=' * 78) 'Cyan'
Write-Log $table
$table | Set-Content (Join-Path $LogDir 'summary.txt') -Encoding UTF8

$bad = @($Results | Where-Object { $_.Status -notlike 'OK*' })
if ($bad.Count -eq 0) {
    Write-Log 'All steps OK.' 'Green'
} else {
    Write-Log 'Some steps need attention:' 'Yellow'
    foreach ($b in $bad) {
        Write-Log "  - Step $($b.Step): $($b.Status)" 'Yellow'
        if ($b.Status -like '*0x800f081f*') {
            Write-Log '    Fix: Settings > System > Recovery > Fix problems using Windows Update > Reinstall now' 'Yellow'
        }
        if ($b.Status -like '*not fixed*') {
            Write-Log '    Fix: restart, run option 1 again; if it repeats, use Recovery > Reinstall now' 'Yellow'
        }
    }
}
Write-Log ''
Write-Log "Logs saved in: $LogDir" 'Green'
Write-Log '  repair_output.log = everything shown on screen'
Write-Log '  summary.txt       = result per step'
Write-Log '  dism.log          = DISM detail log'
Write-Log '  sfc_details.txt   = SFC [SR] lines from CBS.log'
Start-Process explorer.exe $LogDir

if ($mode -eq 'full-repair') {
    Write-Host ''
    Write-Host 'Next: RESTART the PC, then run this file again and pick 2 (Verify).' -ForegroundColor Cyan
    $r = (Read-Host 'Restart now? (Y/N)').Trim().ToUpper()
    if ($r -eq 'Y') { Write-Log 'Restart chosen by user.'; Restart-Computer -Force }
}
