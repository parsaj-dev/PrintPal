<#
.SYNOPSIS
    Set up the D450 label printer as two Windows printers: one for normal 4x6
    rolls and one for FedEx 4x6.75 doc-tab rolls.

.DESCRIPTION
    What it does (Setup, the default):
      1. Renames "D450 Printer" to "D450 (Thermal 4x6)". Nothing else about it
         changes.
      2. Adds "Thermal 4x6.75": the same driver on the same USB port, so both
         names print to the same physical printer.
      3. Adds a Windows paper size "4x6.75 Label" (101.6 x 171.45 mm), copies the
         4x6 printer's settings (darkness, speed, ...) to the new printer and
         sets its default paper to 4x6.75.
      4. Points PrintPal's saved printer at the new 4x6 name, so PrintPal
         keeps working.

    Safety:
      * Checks everything first and changes nothing until you type YES.
      * Backs up the printer details and PrintPal's config before any change.
      * If renaming or adding the printer fails, the changes already made are
        undone and the printer is left as it was.
      * Paper size and PrintPal steps never undo the printers: if one of them
        fails, the report says exactly what to do by hand.
      * Safe to run twice: finished steps are skipped.
      * -Undo puts everything back (4x6 name back, extra printer removed,
        PrintPal config restored).

    Every run writes a report (and a full log) into a folder on the Desktop.

    Run it: right-click the file > "Run with PowerShell". It asks for admin
    rights itself.

.PARAMETER Undo
    Reverse a previous setup.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\setup_d450_labels.ps1
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\setup_d450_labels.ps1 -Undo
#>
[CmdletBinding()]
param(
    [switch] $Undo,
    # Internal: passed along when the script re-launches itself as admin, so
    # the report and PrintPal's config are the signed-in user's, not the admin's.
    [string] $UserAppData,
    [string] $UserDesktop
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version 2

$OldName    = "D450 Printer"
$NewName    = "D450 (Thermal 4x6)"
$LongName   = "Thermal 4x6.75"
$FormName   = "4x6.75 Label"
$FormWidthMm  = 101.6     # 4 in
$FormHeightMm = 171.45    # 6.75 in

# --- self-elevate ------------------------------------------------------------
function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal $id).IsInRole(
        [Security.Principal.WindowsBuiltinRole]::Administrator)
}
if (-not $UserAppData) { $UserAppData = $env:APPDATA }
if (-not $UserDesktop) { $UserDesktop = [Environment]::GetFolderPath("Desktop") }

if (-not (Test-Admin)) {
    Write-Host "Asking for administrator rights (needed to rename and add printers)..."
    $argList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"",
                 "-UserAppData", "`"$UserAppData`"", "-UserDesktop", "`"$UserDesktop`"")
    if ($Undo) { $argList += "-Undo" }
    try {
        Start-Process powershell -Verb RunAs -ArgumentList $argList | Out-Null
    } catch {
        Write-Host "Administrator rights were not granted. Nothing was changed." -ForegroundColor Yellow
        Read-Host "Press Enter to close"
    }
    return
}

# --- report ------------------------------------------------------------------
$stamp     = Get-Date -Format "yyyy-MM-dd_HHmmss"
$mode      = if ($Undo) { "undo" } else { "setup" }
$ReportDir = Join-Path $UserDesktop "D450-label-printers-$mode-$stamp"
New-Item -ItemType Directory -Path $ReportDir -Force | Out-Null
$ReportFile = Join-Path $ReportDir "REPORT.txt"
try { Start-Transcript -Path (Join-Path $ReportDir "full-log.txt") | Out-Null } catch { }

$Results = New-Object System.Collections.ArrayList   # step lines for the report
$Manual  = New-Object System.Collections.ArrayList   # things left for a human

$script:Problems = 0
function Add-Result([string] $status, [string] $text) {
    if ($status -eq "FAILED" -or $status -eq "NEEDS-HAND") { $script:Problems++ }
    [void] $Results.Add(("{0,-11} {1}" -f $status, $text))
    $color = switch ($status) {
        "OK"          { "Green" }
        "SKIPPED"     { "Gray" }
        "FAILED"      { "Red" }
        "UNDONE"      { "Yellow" }
        "NEEDS-HAND"  { "Yellow" }
        default       { "White" }
    }
    Write-Host ("  [{0}] {1}" -f $status, $text) -ForegroundColor $color
}

function Get-PrinterOrNull([string] $name) {
    try { return (Get-Printer -Name $name -ErrorAction Stop) } catch { return $null }
}

function Describe-Printer([string] $name) {
    $p = Get-PrinterOrNull $name
    if (-not $p) { return "  $name : (not installed)" }
    $paper = Get-PaperText $name
    return ("  {0}`r`n      driver: {1}`r`n      port:   {2}`r`n      paper:  {3}`r`n      default printer: {4}" -f `
        $p.Name, $p.DriverName, $p.PortName, $paper, (Test-IsDefault $name))
}

function Test-IsDefault([string] $name) {
    try {
        $d = Get-CimInstance -ClassName Win32_Printer -Filter "Default=TRUE" -ErrorAction Stop
        if ($d -and $d.Name -eq $name) { return "yes" }
        return "no"
    } catch { return "unknown" }
}

function Write-Report([string] $headline) {
    $lines = New-Object System.Collections.ArrayList
    [void] $lines.Add("D450 label printer $mode -- $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') on $env:COMPUTERNAME")
    [void] $lines.Add("")
    [void] $lines.Add("RESULT: $headline")
    [void] $lines.Add("")
    [void] $lines.Add("Steps:")
    foreach ($r in $Results) { [void] $lines.Add("  $r") }
    [void] $lines.Add("")
    [void] $lines.Add("Printers now:")
    foreach ($n in @($OldName, $NewName, $LongName)) {
        try { [void] $lines.Add((Describe-Printer $n)) } catch { [void] $lines.Add("  $n : (could not read)") }
    }
    if ($Manual.Count -gt 0) {
        [void] $lines.Add("")
        [void] $lines.Add("Still to do by hand:")
        $i = 1
        foreach ($m in $Manual) { [void] $lines.Add("  $i. $m"); $i++ }
    }
    [void] $lines.Add("")
    [void] $lines.Add("Backups and full log: $ReportDir")
    $text = ($lines -join "`r`n")
    Write-Host ""
    Write-Host $text
    try {
        [System.IO.File]::WriteAllText($ReportFile, $text, (New-Object System.Text.UTF8Encoding($false)))
        return $true
    } catch {
        Write-Host "Could not save the report file: $($_.Exception.Message). Take a photo of this window." -ForegroundColor Red
        return $false
    }
}

function Finish([string] $headline) {
    $saved = $false
    try { $saved = Write-Report $headline } catch { Write-Host "RESULT: $headline"; $Results | ForEach-Object { Write-Host "  $_" } }
    try { Stop-Transcript | Out-Null } catch { }
    Write-Host ""
    if ($saved) { Write-Host "Report saved to: $ReportFile" -ForegroundColor Cyan }
    Read-Host "Press Enter to close"
    if ($script:Problems -gt 0) { exit 1 }
    exit 0
}

# --- paper size helpers (System.Printing print tickets) ----------------------
$PrintingOk = $true
try {
    Add-Type -AssemblyName System.Printing
    Add-Type -AssemblyName ReachFramework
} catch { $PrintingOk = $false }

function Open-Queue([string] $name, [bool] $admin) {
    $server = New-Object System.Printing.LocalPrintServer
    if ($admin) {
        return New-Object System.Printing.PrintQueue($server, $name,
            [System.Printing.PrintSystemDesiredAccess]::AdministratePrinter)
    }
    return New-Object System.Printing.PrintQueue($server, $name)
}

# Default paper of a printer as "W x H in", read from its default print ticket.
function Get-PaperText([string] $name) {
    if (-not $PrintingOk) { return "(could not read)" }
    try {
        $q = Open-Queue $name $false
        $s = $q.DefaultPrintTicket.PageMediaSize
        $q.Dispose()
        if (-not $s -or -not $s.Width -or -not $s.Height) { return "(not reported by driver)" }
        return ("{0:0.##} x {1:0.##} in" -f ($s.Width / 96), ($s.Height / 96))
    } catch { return "(could not read)" }
}

function Get-PaperInches([string] $name) {
    $q = Open-Queue $name $false
    $s = $q.DefaultPrintTicket.PageMediaSize
    $q.Dispose()
    if (-not $s -or -not $s.Width -or -not $s.Height) { return $null }
    return @(($s.Width / 96), ($s.Height / 96))
}

# Windows paper sizes ("forms") via winspool.
$FormsCode = @"
using System;
using System.Runtime.InteropServices;
public static class D450Forms {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct FORM_INFO_1 {
        public uint Flags;
        public string pName;
        public int Width; public int Height;                         // SIZEL, 1/1000 mm
        public int Left; public int Top; public int Right; public int Bottom;  // RECTL
    }
    [StructLayout(LayoutKind.Sequential)]
    public struct PRINTER_DEFAULTS { public IntPtr pDatatype; public IntPtr pDevMode; public int DesiredAccess; }

    [DllImport("winspool.drv", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool OpenPrinter(string name, out IntPtr h, ref PRINTER_DEFAULTS d);
    [DllImport("winspool.drv", SetLastError = true)]
    static extern bool ClosePrinter(IntPtr h);
    [DllImport("winspool.drv", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool AddForm(IntPtr h, int level, ref FORM_INFO_1 form);
    [DllImport("winspool.drv", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool DeleteForm(IntPtr h, string name);

    const int SERVER_ALL_ACCESS = 0x000F0003;

    static IntPtr OpenServer() {
        PRINTER_DEFAULTS d = new PRINTER_DEFAULTS();
        d.DesiredAccess = SERVER_ALL_ACCESS;
        IntPtr h;
        if (!OpenPrinter(null, out h, ref d)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        return h;
    }

    // 0 = added, 1 = already existed. Throws on any other failure.
    public static int Add(string name, int widthUm, int heightUm) {
        IntPtr h = OpenServer();
        try {
            FORM_INFO_1 f = new FORM_INFO_1();
            f.Flags = 0;   // FORM_USER
            f.pName = name;
            f.Width = widthUm; f.Height = heightUm;
            f.Left = 0; f.Top = 0; f.Right = widthUm; f.Bottom = heightUm;
            if (AddForm(h, 1, ref f)) return 0;
            int err = Marshal.GetLastWin32Error();
            if (err == 80 || err == 183) return 1;   // ERROR_FILE_EXISTS / ERROR_ALREADY_EXISTS
            throw new System.ComponentModel.Win32Exception(err);
        } finally { ClosePrinter(h); }
    }

    public static bool Delete(string name) {
        IntPtr h = OpenServer();
        try { return DeleteForm(h, name); } finally { ClosePrinter(h); }
    }
}
"@
$FormsOk = $true
try { Add-Type -TypeDefinition $FormsCode -Language CSharp } catch { $FormsOk = $false }

# --- PrintPal config helpers --------------------------------------------------
$PrintPalConfig = Join-Path $UserAppData "PrintPal\config.toml"

# Swap one printer name for another in PrintPal's printer fields only. Returns
# the number of lines changed. Written as UTF-8 without a BOM (PrintPal's TOML
# reader would reject a BOM).
function Update-PrintPalPrinter([string[]] $from, [string] $to) {
    if (-not (Test-Path $PrintPalConfig)) { return -1 }
    $text = [System.IO.File]::ReadAllText($PrintPalConfig)
    $count = 0
    $out = foreach ($line in ($text -split "`r?`n", 0)) {
        $m = [regex]::Match($line, '^(\s*(printer|thermal_printer|paper_printer)\s*=\s*)"(.*)"\s*$')
        if ($m.Success -and ($from -contains $m.Groups[3].Value)) {
            $count++
            $m.Groups[1].Value + '"' + $to + '"'
        } else { $line }
    }
    if ($count -gt 0) {
        $tmp = "$PrintPalConfig.d450-$PID.tmp"
        [System.IO.File]::WriteAllText($tmp, ($out -join "`n"), (New-Object System.Text.UTF8Encoding($false)))
        Move-Item -LiteralPath $tmp -Destination $PrintPalConfig -Force
    }
    return $count
}

function Stop-PrintPalIfRunning {
    # Only the main app saves its settings; the virtual printer's watcher
    # (PrintPalWatcher.exe / PrintPalPort.exe) does not, so it is left alone.
    $running = @(Get-Process -Name "PrintPal" -ErrorAction SilentlyContinue)
    if ($running.Count -eq 0) { return $false }
    Write-Host ""
    Write-Host "PrintPal is open. It must be closed so it doesn't overwrite its printer setting." -ForegroundColor Yellow
    $a = Read-Host "Close PrintPal now? (Y/N)"
    if ($a -notmatch '^[Yy]') { return $null }
    $running | Stop-Process -Force
    Start-Sleep -Milliseconds 800
    return $true
}

# =============================================================================
Write-Host ""
Write-Host "D450 label printers -- $mode" -ForegroundColor Cyan
Write-Host "Report folder: $ReportDir"
Write-Host ""

# --- preflight ---------------------------------------------------------------
try {
    $spooler = Get-Service -Name Spooler
    if ($spooler.Status -ne "Running") {
        Add-Result "FAILED" "The Windows print spooler is not running ($($spooler.Status)). Nothing was changed."
        [void] $Manual.Add("Restart the PC (or start the 'Print Spooler' service) and run this again.")
        Finish "STOPPED before any change."
    }
    if (-not (Get-Command Get-Printer -ErrorAction SilentlyContinue)) {
        Add-Result "FAILED" "This Windows has no printer PowerShell commands (needs Windows 8 or newer). Nothing was changed."
        Finish "STOPPED before any change."
    }
} catch {
    Add-Result "FAILED" "Pre-check failed: $($_.Exception.Message). Nothing was changed."
    Finish "STOPPED before any change."
}

# Back up what is there now, whatever happens next.
try {
    Get-Printer | Select-Object Name, DriverName, PortName, Shared, ShareName, Location, Comment |
        Export-Csv -NoTypeInformation -Path (Join-Path $ReportDir "printers-before.csv")
    foreach ($n in @($OldName, $NewName, $LongName)) {
        if (Get-PrinterOrNull $n) {
            $safe = ($n -replace '[^A-Za-z0-9.]+', '_')
            Get-PrintConfiguration -PrinterName $n -ErrorAction SilentlyContinue |
                Select-Object * | Out-File (Join-Path $ReportDir "settings-before-$safe.txt")
            if ($PrintingOk) {
                try {
                    $q = Open-Queue $n $false
                    $ms = $q.DefaultPrintTicket.GetXmlStream()
                    $fs = [System.IO.File]::Create((Join-Path $ReportDir "printticket-before-$safe.xml"))
                    $ms.WriteTo($fs); $fs.Close(); $q.Dispose()
                } catch { }
            }
        }
    }
    if (Test-Path $PrintPalConfig) {
        Copy-Item -LiteralPath $PrintPalConfig -Destination (Join-Path $ReportDir "printpal-config-before.toml")
    }
    Add-Result "OK" "Backed up the current printers and PrintPal settings to the report folder."
} catch {
    Add-Result "FAILED" "Could not write the backup: $($_.Exception.Message). Nothing was changed."
    Finish "STOPPED before any change."
}

# =============================================================================
if ($Undo) {
    $short = Get-PrinterOrNull $NewName
    $long  = Get-PrinterOrNull $LongName
    $orig  = Get-PrinterOrNull $OldName
    Write-Host "This will:"
    if ($short -and -not $orig) { Write-Host "  - rename '$NewName' back to '$OldName'" }
    if ($long)  { Write-Host "  - remove '$LongName'" }
    Write-Host "  - point PrintPal back at '$OldName'"
    if ((Read-Host "Type YES to go ahead") -ne "YES") {
        Add-Result "SKIPPED" "You did not confirm. Nothing was changed."
        Finish "CANCELLED, nothing changed."
    }
    $closed = Stop-PrintPalIfRunning

    $failed = $false
    if ($short -and -not $orig) {
        try { Rename-Printer -Name $NewName -NewName $OldName; Add-Result "OK" "Renamed '$NewName' back to '$OldName'." }
        catch { $failed = $true; Add-Result "FAILED" "Rename back failed: $($_.Exception.Message)"
                [void] $Manual.Add("Settings > Printers & scanners > '$NewName' > Printer properties: rename it to '$OldName'.") }
    } elseif ($orig) {
        Add-Result "SKIPPED" "'$OldName' already exists."
    } else {
        Add-Result "SKIPPED" "Neither '$NewName' nor '$OldName' is installed."
    }

    if ($long) {
        $base = Get-PrinterOrNull $OldName
        if (-not $base) { $base = Get-PrinterOrNull $NewName }
        if (-not $base) {
            Add-Result "NEEDS-HAND" "The D450 itself was not found, so '$LongName' was left alone to be safe."
            [void] $Manual.Add("If '$LongName' is not wanted: Settings > Printers & scanners > '$LongName' > Remove.")
        } elseif ($long.PortName -ne $base.PortName -or $long.DriverName -ne $base.DriverName) {
            Add-Result "SKIPPED" "'$LongName' uses a different port or driver than the D450, so this script did not make it. Left alone."
        } else {
            try { Remove-Printer -Name $LongName; Add-Result "OK" "Removed '$LongName'." }
            catch { $failed = $true; Add-Result "FAILED" "Could not remove '$LongName': $($_.Exception.Message)"
                    [void] $Manual.Add("Settings > Printers & scanners > '$LongName' > Remove.") }
        }
    } else {
        Add-Result "SKIPPED" "'$LongName' is not installed."
    }

    if (-not (Get-PrinterOrNull $OldName)) {
        Add-Result "NEEDS-HAND" "'$OldName' does not exist, so PrintPal's printer setting was not changed."
        [void] $Manual.Add("In PrintPal's Settings, pick the D450 as the printer.")
    } elseif ($null -eq $closed) {
        Add-Result "NEEDS-HAND" "PrintPal was left open, so its printer setting was not changed."
        [void] $Manual.Add("In PrintPal's Settings, pick '$OldName' as the printer.")
    } else {
        try {
            $n = (Update-PrintPalPrinter @($NewName, $LongName) $OldName)
            if ($n -lt 0) { Add-Result "SKIPPED" "PrintPal has no settings file on this account." }
            elseif ($n -gt 0) { Add-Result "OK" "PrintPal now prints to '$OldName'." }
            else { Add-Result "SKIPPED" "PrintPal was not set to either new name; left as is." }
        } catch { Add-Result "NEEDS-HAND" "Could not update PrintPal's settings: $($_.Exception.Message)"
                  [void] $Manual.Add("In PrintPal's Settings, pick '$OldName' as the printer.") }
        if ($closed) { [void] $Manual.Add("Open PrintPal again.") }
    }
    Add-Result "SKIPPED" "Left the '$FormName' paper size in Windows (harmless, no printer uses it by default)."
    [void] $Manual.Add("Load a normal 4x6 roll and hold the Feed button so the printer re-learns 4x6.")
    if ($failed -or $script:Problems -gt 0) { Finish "PARTLY UNDONE -- see the steps below." }
    Finish "UNDONE. Back to one printer, '$OldName'."
}

# =============================================================================
# Setup. Work out where we stand (so a second run just finishes the job).
$orig  = Get-PrinterOrNull $OldName
$short = Get-PrinterOrNull $NewName
$long  = Get-PrinterOrNull $LongName

if ($orig -and $short) {
    Add-Result "FAILED" "Both '$OldName' and '$NewName' exist; not sure which is the real D450. Nothing was changed."
    [void] $Manual.Add("Remove the extra one (or send this report to Parsa) and run again.")
    Finish "STOPPED before any change."
}
$base = if ($orig) { $orig } else { $short }
if (-not $base) {
    $similar = @(Get-Printer | Where-Object { $_.Name -match 'D450|Phomemo' } | ForEach-Object { $_.Name })
    Add-Result "FAILED" ("No printer named '$OldName' was found. Nothing was changed." +
        $(if ($similar.Count) { " Similar printers: " + ($similar -join ", ") } else { "" }))
    [void] $Manual.Add("Check the D450's exact name in Settings > Printers & scanners and tell Parsa.")
    Finish "STOPPED before any change."
}
if ($long -and ($long.PortName -ne $base.PortName -or $long.DriverName -ne $base.DriverName)) {
    Add-Result "FAILED" "A printer called '$LongName' already exists but uses a different port or driver ($($long.DriverName) on $($long.PortName)). Nothing was changed."
    [void] $Manual.Add("Remove or rename the existing '$LongName' printer and run again.")
    Finish "STOPPED before any change."
}

Write-Host "Found the D450: '$($base.Name)', driver '$($base.DriverName)', port '$($base.PortName)'."
Write-Host ""
Write-Host "This will:"
if ($orig) { Write-Host "  1. rename '$OldName' to '$NewName' (nothing else about it changes)" }
else       { Write-Host "  1. (already renamed to '$NewName')" }
if (-not $long) { Write-Host "  2. add '$LongName': same driver, same port '$($base.PortName)'" }
else            { Write-Host "  2. ('$LongName' already exists)" }
Write-Host "  3. give '$LongName' the 4x6 printer's settings with a 4 x 6.75 in paper size"
Write-Host "  4. point PrintPal at '$NewName'"
Write-Host ""
Write-Host "Apps that remembered '$OldName' (FedEx Ship Manager, browsers, ...) will ask you to pick the printer again."
Write-Host ""
if ((Read-Host "Type YES to go ahead") -ne "YES") {
    Add-Result "SKIPPED" "You did not confirm. Nothing was changed."
    Finish "CANCELLED, nothing changed."
}

$closed = Stop-PrintPalIfRunning
if ($null -eq $closed -and (Test-Path $PrintPalConfig) -and
    ([System.IO.File]::ReadAllText($PrintPalConfig) -match [regex]::Escape("`"$OldName`""))) {
    Add-Result "SKIPPED" "PrintPal is open and set to '$OldName'; renaming now would leave it pointing at a missing printer. Nothing was changed."
    [void] $Manual.Add("Close PrintPal (also from the tray) and run this again.")
    Finish "STOPPED before any change."
}

# Undo stack for the two steps that must succeed together.
$rollback = New-Object System.Collections.Stack

# Returns $true when every change was put back.
function Invoke-Rollback {
    $ok = $true
    while ($rollback.Count -gt 0) {
        $step = $rollback.Pop()
        try { & $step.Action | Out-Null; Add-Result "UNDONE" $step.Text }
        catch { $ok = $false
                Add-Result "FAILED" "Could not undo: $($step.Text) -- $($_.Exception.Message)"
                [void] $Manual.Add("By hand: $($step.Text)") }
    }
    return $ok
}
function Stop-WithRollback {
    if (Invoke-Rollback) { Finish "FAILED -- every change was undone, your printer is as it was." }
    Finish "FAILED and NOT fully undone -- see 'Still to do by hand' below, or send this report to Parsa."
}

# Step 1: rename.
if ($orig) {
    try {
        Rename-Printer -Name $OldName -NewName $NewName
        $rollback.Push(@{ Text = "Renamed '$NewName' back to '$OldName'."
                          Action = { Rename-Printer -Name $NewName -NewName $OldName } })
        if (-not (Get-PrinterOrNull $NewName)) { throw "Windows reported success but '$NewName' is not there." }
        Add-Result "OK" "Renamed '$OldName' to '$NewName'."
    } catch {
        Add-Result "FAILED" "Rename failed: $($_.Exception.Message)"
        # The rename may have happened even though it reported an error.
        if ($rollback.Count -eq 0 -and (Get-PrinterOrNull $NewName) -and -not (Get-PrinterOrNull $OldName)) {
            $rollback.Push(@{ Text = "Renamed '$NewName' back to '$OldName'."
                              Action = { Rename-Printer -Name $NewName -NewName $OldName } })
        }
        Stop-WithRollback
    }
} else {
    Add-Result "SKIPPED" "Already named '$NewName'."
}

# Step 2: add the long-label printer.
if (-not $long) {
    try {
        Add-Printer -Name $LongName -DriverName $base.DriverName -PortName $base.PortName
        $rollback.Push(@{ Text = "Removed '$LongName'."; Action = { Remove-Printer -Name $LongName } })
        if (-not (Get-PrinterOrNull $LongName)) { throw "Windows reported success but '$LongName' is not there." }
        Add-Result "OK" "Added '$LongName' (driver '$($base.DriverName)', port '$($base.PortName)')."
    } catch {
        Add-Result "FAILED" "Adding '$LongName' failed: $($_.Exception.Message)"
        # It may have been added even though it reported an error (it did not exist before).
        $top = if ($rollback.Count -gt 0) { $rollback.Peek().Text } else { "" }
        if ($top -ne "Removed '$LongName'." -and (Get-PrinterOrNull $LongName)) {
            $rollback.Push(@{ Text = "Removed '$LongName'."; Action = { Remove-Printer -Name $LongName } })
        }
        Stop-WithRollback
    }
} else {
    Add-Result "SKIPPED" "'$LongName' already exists on the D450's port."
}
$rollback.Clear()   # both printers are in place; from here nothing undoes them

# Step 3: paper size. Never fatal.
$paperDone = $false
if ($FormsOk) {
    try {
        $r = [D450Forms]::Add($FormName, [int]($FormWidthMm * 1000), [int]($FormHeightMm * 1000))
        if ($r -eq 0) { Add-Result "OK" "Added the Windows paper size '$FormName' (101.6 x 171.45 mm)." }
        else          { Add-Result "SKIPPED" "Paper size '$FormName' already exists." }
    } catch { Add-Result "NEEDS-HAND" "Could not add the paper size '$FormName': $($_.Exception.Message)" }
} else {
    Add-Result "NEEDS-HAND" "Could not load the Windows paper-size functions."
}

if ($PrintingOk) {
    try {
        $src = Open-Queue $NewName $false
        $dst = Open-Queue $LongName $true
        $ticket = $src.DefaultPrintTicket.Clone()
        $ticket.PageMediaSize = New-Object System.Printing.PageMediaSize((4.0 * 96), (6.75 * 96))
        $dst.DefaultPrintTicket = $ticket
        $dst.Commit()
        $src.Dispose(); $dst.Dispose()
        $got = Get-PaperInches $LongName
        if ($got -and [math]::Abs($got[0] - 4.0) -lt 0.05 -and [math]::Abs($got[1] - 6.75) -lt 0.05) {
            $paperDone = $true
            Add-Result "OK" "'$LongName' default paper is now 4 x 6.75 in (checked); the 4x6 printer's other settings were copied where the driver allows."
        } elseif ($got) {
            Add-Result "NEEDS-HAND" ("The driver did not take 4 x 6.75 in; '$LongName' paper reads {0:0.##} x {1:0.##} in." -f $got[0], $got[1])
        } else {
            Add-Result "NEEDS-HAND" "The driver does not report its paper size, so 4 x 6.75 in could not be checked."
        }
    } catch {
        Add-Result "NEEDS-HAND" "Setting the paper size failed: $($_.Exception.Message)"
    }
} else {
    Add-Result "NEEDS-HAND" "Could not load the Windows printing library to set the paper size."
}
if (-not $paperDone) {
    [void] $Manual.Add("Control Panel > Devices and Printers > right-click '$LongName' > Printer properties > Advanced > Printing Defaults: " +
        "set the paper/label size to '$FormName' (or the driver's custom size: width 101.6 mm / 4 in, height 171.5 mm / 6.75 in), media type Gap/Label. OK. " +
        "Also copy darkness and speed from '$NewName' if you changed them there.")
}

# Step 4: PrintPal.
if ($null -eq $closed) {
    Add-Result "NEEDS-HAND" "PrintPal was left open, so its printer setting was not changed."
    [void] $Manual.Add("In PrintPal's Settings, pick '$NewName' as the printer.")
} else {
    try {
        $n = Update-PrintPalPrinter $OldName $NewName
        if ($n -lt 0)     { Add-Result "SKIPPED" "PrintPal has no settings file on this account (it will ask on first run)." }
        elseif ($n -gt 0) { Add-Result "OK" "PrintPal now prints to '$NewName'." }
        else              { Add-Result "SKIPPED" "PrintPal was not set to '$OldName'; left as is." }
    } catch {
        Add-Result "NEEDS-HAND" "Could not update PrintPal's settings: $($_.Exception.Message)"
        [void] $Manual.Add("In PrintPal's Settings, pick '$NewName' as the printer.")
    }
    if ($closed) { [void] $Manual.Add("Open PrintPal again.") }
}

[void] $Manual.Add("Re-pick the printer in any other app that used '$OldName' (FedEx Ship Manager, browser, ...).")
[void] $Manual.Add("When you swap rolls: load it and hold the Feed button so the printer re-learns the label length.")
[void] $Manual.Add("Undo any time: run this file again with -Undo (or the undo shortcut), see the top of the file.")

if ($script:Problems -gt 0) {
    Finish "DONE, with steps left to do by hand (listed below). Both printers are installed."
}
Finish "DONE. '$NewName' for normal 4x6 rolls, '$LongName' for FedEx 4x6.75 rolls."
