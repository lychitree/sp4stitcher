#requires -Version 5.1

<#
.SYNOPSIS
    Adds Microsoft's Surface Pro 4 drivers to a Windows 10 or 11 ISO, so the
    keyboard, trackpad, and touch have drivers during Windows setup.

.DESCRIPTION
    A Windows ISO holds two copies of Windows, and drivers in one do not help
    the other:

      boot.wim     runs the setup screens    gets input-related drivers only
      install.wim  the Windows it installs   gets every driver except firmware

    Two windows ask for the ISO to use and where to save the new one. The
    original ISO is never changed. Temporary files are deleted at the end, and
    anything left by a run that was closed partway is deleted by the next one.

    Downloads, both from Microsoft: the Surface Pro 4 driver package (signature
    checked) and the oscdimg ISO tool (SHA-256 checked).

.PARAMETER Iso
    The Windows ISO to add drivers to. Asks if left out.

.PARAMETER Out
    Where to save the new ISO: a file or a folder. Asks if left out.
    With both -Iso and -Out there are no windows to click.

.PARAMETER Work
    Folder for downloads and temporary files. Must be on an NTFS drive.

.PARAMETER Elevated
    Set by the script when it reopens itself as administrator. Not for you.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\sp4stitcher.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\sp4stitcher.ps1 -Iso C:\in.iso -Out E:\out.iso

.LINK
    https://www.microsoft.com/en-us/download/details.aspx?id=49498
#>
param(
    [string]$Iso,
    [string]$Out,
    [string]$Work = 'C:\sp4',
    [switch]$Elevated
)
$ErrorActionPreference = 'Stop'
# Commands that live in modules (Get-FileHash, Mount-DiskImage, Get-Volume...) do not
# see the line above when this is started as .\sp4stitcher.ps1, so tell them directly.
$PSDefaultParameterValues = @{ '*:ErrorAction' = 'Stop' }
$ProgressPreference    = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$MsiPage = 'https://www.microsoft.com/en-us/download/details.aspx?id=49498'
$MsiUrl  = 'https://download.microsoft.com/download/6/a/c/6acb37c4-e4c1-4e0e-bbae-ac7a0c303593/SurfacePro4_Win10_18362_21.061.12819.0.msi'
# URL and hash are from Microsoft's winget manifest for OSCDIMG 2.56
$OscUrl  = 'https://msdl.microsoft.com/download/symbols/oscdimg.exe/688CABB065000/oscdimg.exe'
$OscHash = '2000160B2C5044691B2F9A0AC308E5207F273D4880A572457AF16D05886BA861'

$WindowDelay = 1500   # milliseconds to read the text before a window covers it

$InputClasses = @(
    '4d36e97d-e325-11ce-bfc1-08002be10318'   # System (chipset, GPIO, I2C, Management Engine)
    '745a17a0-74d3-11d0-b6fe-00a0c90f57da'   # HIDClass (touch, Type Cover)
    '4d36e96b-e325-11ce-bfc1-08002be10318'   # Keyboard
    '4d36e96f-e325-11ce-bfc1-08002be10318'   # Mouse
    '36fc9e60-c465-11cf-8056-444553540000'   # USB
)
$FirmwareClass = 'f2e7dd72-6468-4e36-b6f1-6488f42c1b52'

# ---- console and windows -----------------------------------------------------
function Say([string]$Text) { Write-Host "`n== $(Get-Date -Format t)  $Text" -ForegroundColor Cyan }

function Show-Bar([string]$Label, [double]$Percent, [string]$Note) {
    # Redraws one line in place. Finish with Write-Host '' to move on.
    $Percent = [math]::Max(0, [math]::Min(100, $Percent))
    $filled  = [int][math]::Floor($Percent / 100 * 30)
    $line    = '   {0,-20} [{1}{2}] {3,3}%  {4}' -f $Label, ('#' * $filled), ('-' * (30 - $filled)), [int][math]::Floor($Percent), $Note
    if ($line -ne $script:lastBar) {
        Write-Host "`r$line" -NoNewline -ForegroundColor Gray
        $script:lastBar = $line
    }
}

function Invoke-WithBar([string]$Label, [string]$Exe, [string[]]$Arguments, [double]$TotalBytes) {
    # Runs a Windows tool and shows its percentage as one bar. Check $LASTEXITCODE after.
    # With $TotalBytes it is robocopy, which counts each file from 0 to 100 separately.
    # Everything else the tool says is kept, and only shown if the script has to stop.
    $said = @(); $before = 0.0; $size = 0.0
    $script:lastBar = ''
    Show-Bar $Label 0
    & $Exe @Arguments | ForEach-Object {
        $text = "$_"
        if ($text -match '^[\s\[=]*(\d+(?:[.,]\d+)?)%') {
            $percent = [double]($Matches[1] -replace ',', '.')
            if ($TotalBytes) { $percent = ($before + $size * $percent / 100) / $TotalBytes * 100 }
            Show-Bar $Label $percent
        }
        elseif ($TotalBytes -and $text -match '\s(\d+)\s+[A-Za-z]:\\') { $before += $size; $size = [double]$Matches[1] }
        elseif ($text.Trim()) { $said += $text.Trim() }
    }
    $ok = if ($TotalBytes) { $LASTEXITCODE -lt 8 } else { $LASTEXITCODE -eq 0 }
    if ($ok) { Show-Bar $Label 100 } else { $script:toolOutput = $said }
    Write-Host ''
}

function Show-Splash {
    try { Clear-Host } catch { Write-Verbose 'No console to clear.' }   # fails when output goes to a file
    Write-Host @'

   ###   ####      #      ###   #####   ###   #####   ###   #   #  #####  ####
  #   #  #   #    ##     #   #    #      #      #    #   #  #   #  #      #   #
  #      #   #   # #     #        #      #      #    #      #   #  #      #   #
   ###   ####   #  #      ###     #      #      #    #      #####  ####   ####
      #  #      #####        #    #      #      #    #      #   #  #      # #
  #   #  #         #     #   #    #      #      #    #   #  #   #  #      #  #
   ###   #         #      ###     #     ###     #     ###   #   #  #####  #   #
'@ -ForegroundColor Cyan
    Write-Host "  -lychi (2026)`n" -ForegroundColor Gray
    Write-Host '  Surface Pro 4 drivers, stitched into your Windows ISO'
}

function Disable-ClickToPause {
    # Turns off QuickEdit for this window so a click cannot freeze the script.
    try {
        Add-Type -Namespace Sp4 -Name Con -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int h);
[DllImport("kernel32.dll")] public static extern bool GetConsoleMode(IntPtr h, out uint m);
[DllImport("kernel32.dll")] public static extern bool SetConsoleMode(IntPtr h, uint m);
[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);
'@
        [void][Sp4.Con]::SetThreadExecutionState([uint32]2147483649)   # no idle sleep while this runs
        $h = [Sp4.Con]::GetStdHandle(-10); $m = [uint32]0
        if ([Sp4.Con]::GetConsoleMode($h, [ref]$m)) {
            $script:oldMode = $m
            [void][Sp4.Con]::SetConsoleMode($h, [uint32](($m -bor 0x80) -band (-bnot 0x40)))
        }
    } catch { Write-Host '   Could not turn off click-to-pause. Do not click inside this window.' -ForegroundColor Yellow }
}

function Restore-Console {
    try {
        [void][Sp4.Con]::SetThreadExecutionState([uint32]2147483648)
        if ($null -ne $script:oldMode) { [void][Sp4.Con]::SetConsoleMode([Sp4.Con]::GetStdHandle(-10), $script:oldMode) }
    }
    catch { Write-Verbose 'There were no console settings to restore.' }
}

function Wait-ForReader([string]$Text) {
    Say $Text
    Start-Sleep -Milliseconds $WindowDelay
}

function Show-Picker([string]$Lead, [string]$Type, [hashtable]$Settings) {
    # Returns the chosen path, or nothing if Cancel was clicked.
    Wait-ForReader $Lead
    Add-Type -AssemblyName System.Windows.Forms
    $owner  = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true }   # keeps the window in front
    $picker = New-Object "System.Windows.Forms.$Type" -Property $Settings
    try { if ("$($picker.ShowDialog($owner))" -eq 'OK') { $picker.FileName } }
    finally { $picker.Dispose(); $owner.Dispose() }
}

# ---- paths and drives --------------------------------------------------------
function Get-FullPath([string]$Path) {
    $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path).TrimEnd('\')
}

function Get-Letter([string]$Path) {
    if ($Path -match '^([A-Za-z]):') { return $Matches[1] }
    throw "Pick a location on a drive with a letter, not a network path: $Path"
}

function Get-Drive([string]$Path) {
    $letter = Get-Letter $Path
    try { Get-Volume -DriveLetter $letter }
    catch { throw "Windows does not see ${letter}: as a normal local drive. Mapped network drives do not work here." }
}

function Get-Room([string]$Path) {
    # Free space for a file at this path, counting the file it would replace.
    $room = (Get-Drive $Path).SizeRemaining
    if (Test-Path -LiteralPath $Path) { $room += (Get-Item -LiteralPath $Path).Length }
    $room
}

# ---- ISOs, downloads, and drivers --------------------------------------------
function Mount-Iso([string]$Path) {
    # Returns the drive letter.
    try { $image = Mount-DiskImage -ImagePath $Path -PassThru }
    catch { throw "Windows could not open $Path as a disc ($($_.Exception.Message)). Copy it to a normal folder on this PC and pick that copy." }
    foreach ($try in 1..20) {   # the letter can take a moment to appear
        $letter = ($image | Get-Volume -ErrorAction SilentlyContinue).DriveLetter
        if ($letter) { return $letter }
        Start-Sleep -Milliseconds 500
    }
    Dismount-DiskImage -ImagePath $Path | Out-Null
    throw "Windows opened $Path but gave it no drive letter."
}

function Test-Iso([string]$Root) {
    # Stops if this is not an ISO the drivers fit. Returns the number of editions.
    foreach ($f in 'sources\boot.wim', 'boot\etfsboot.com', 'efi\microsoft\boot\efisys.bin') {
        if (-not (Test-Path -LiteralPath "$Root\$f")) { throw "This ISO is not laid out like a normal Windows ISO. Missing: $f" }
    }
    $image = 'install.wim', 'install.esd' | ForEach-Object { "$Root\sources\$_" } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $image) { throw 'This ISO has no sources\install.wim or install.esd.' }
    $info = Get-WindowsImage -ImagePath $image -Index 1
    if ("$($info.Architecture)" -in '0', '5', '12', 'x86', 'ARM', 'ARM64') { throw 'This is not a 64-bit Intel/AMD (x64) Windows ISO. The Surface Pro 4 drivers need x64.' }
    $ver = $info.Version -as [version]
    if ($ver -and ($ver.Major -lt 10 -or $ver.Build -lt 18362)) { throw "This ISO is Windows $ver. The driver package needs Windows 10 version 1903 (10.0.18362) or newer." }
    @(Get-WindowsImage -ImagePath $image).Count
}

function Get-Download([string]$Url, [string]$File, [string]$Help) {
    try {
        Invoke-WebRequest -Uri $Url -OutFile "$File.part" -UseBasicParsing
        Move-Item -LiteralPath "$File.part" -Destination $File -Force
    }
    catch { throw "Download failed: $Url ($($_.Exception.Message)). $Help" }
}

function Get-InfList([string]$Root) {
    foreach ($f in Get-ChildItem -LiteralPath $Root -Recurse -File -Filter *.inf) {
        $text  = Get-Content -LiteralPath $f.FullName -Raw
        $class = ''
        if ($text -match '(?im)^\s*ClassGuid\s*=\s*"?\{?([0-9a-f-]{36})') { $class = $Matches[1].ToLower() }
        [pscustomobject]@{
            Name = $f.Name; Path = $f.FullName; Class = $class
            Firmware = ($class -eq $FirmwareClass) -or ($f.Name -match 'FwUpdate')
        }
    }
}

function Add-ImageDriver([string]$Wim, [int]$Index, [object[]]$Infs) {
    # Returns $false if DISM cannot mount the image at all.
    Invoke-WithBar 'Opening the image' dism.exe @('/English', '/Mount-Image', "/ImageFile:$Wim", "/Index:$Index", "/MountDir:$mount")
    if ($LASTEXITCODE -ne 0) {
        & dism.exe /English /Cleanup-Mountpoints | Out-Null
        return $false
    }
    $added = 0; $failed = @(); $count = 0
    $script:lastBar = ''
    try {
        foreach ($inf in $Infs) {
            Show-Bar 'Adding drivers' ($count / $Infs.Count * 100) "$count of $($Infs.Count)"
            & dism.exe /English "/Image:$mount" /Add-Driver "/Driver:$($inf.Path)" | Out-Null
            if ($LASTEXITCODE -eq 0) { $added++ }
            elseif ($LASTEXITCODE -eq 112) { throw "The drive holding $Work is full." }
            else { $failed += "$(Split-Path -Leaf $Wim) image ${Index}: $($inf.Name) (code $LASTEXITCODE)" }
            $count++
        }
        Show-Bar 'Adding drivers' 100 "$count of $($Infs.Count)"
        Write-Host ''
        if ($added -eq 0) { throw 'No driver could be added to this image.' }
    }
    catch {
        Write-Host ''
        Invoke-WithBar 'Closing the image' dism.exe @('/English', '/Unmount-Image', "/MountDir:$mount", '/Discard')
        throw
    }
    $script:notAdded += $failed
    foreach ($try in 1..3) {
        # Antivirus or Explorer can hold a file open for a moment, so try more than once.
        Invoke-WithBar 'Saving the image' dism.exe @('/English', '/Unmount-Image', "/MountDir:$mount", '/Commit')
        $code = $LASTEXITCODE
        if ($code -eq 0) { break }
        if ($try -lt 3) { Write-Host '   Something is still using the files. Trying again in 15 seconds.' -ForegroundColor Yellow; Start-Sleep -Seconds 15 }
    }
    if ($code -ne 0) {
        $said = $script:toolOutput
        Invoke-WithBar 'Closing the image' dism.exe @('/English', '/Unmount-Image', "/MountDir:$mount", '/Discard')
        $script:toolOutput = $said
        throw "Saving the image failed (DISM code $code)."
    }
    if ($failed.Count) { Write-Host "   $($failed.Count) could not be added. They are listed at the end." -ForegroundColor Yellow }
    $script:toolOutput = @()
    return $true
}

# Some ISOs (tiny11) use recovery compression here, which DISM cannot mount.
# When the mount is refused, it is unpacked to a normal WIM and stays that way.
function Convert-Install([string]$From) {
    Say 'This ISO is compressed in a way that has to be undone first. This is the slow part.'
    $tmp = "$job\plain.wim"
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    foreach ($i in @(Get-WindowsImage -ImagePath $From).ImageIndex) {
        Invoke-WithBar 'Unpacking' dism.exe @('/English', '/Export-Image', "/SourceImageFile:$From", "/SourceIndex:$i", "/DestinationImageFile:$tmp", '/Compress:max')
        if ($LASTEXITCODE -ne 0) { throw "Unpacking the Windows image failed (DISM code $LASTEXITCODE)." }
    }
    Move-Item -LiteralPath $tmp -Destination $install -Force
    if ($From -ne $install) { Remove-Item -LiteralPath $From -Force }
}

# ---- temporary files ----------------------------------------------------------
function Close-Mount {
    # If a run was stopped or closed partway, an image may still be open.
    if (Get-WindowsImage -Mounted | Where-Object { "$($_.Path)".TrimEnd('\') -eq $mount }) {
        Write-Host '   Closing an image that was left open...'
        Invoke-WithBar 'Closing the image' dism.exe @('/English', '/Unmount-Image', "/MountDir:$mount", '/Discard')
        if ($LASTEXITCODE -ne 0) {
            # After a reboot Windows has to reattach the image before it can close it.
            Invoke-WithBar 'Reattaching it' dism.exe @('/English', '/Remount-Image', "/MountDir:$mount")
            Invoke-WithBar 'Closing the image' dism.exe @('/English', '/Unmount-Image', "/MountDir:$mount", '/Discard')
            if ($LASTEXITCODE -ne 0) { throw 'Could not close an image that was left open. Close any window showing its files, restart the PC, and run this again.' }
        }
    }
    & dism.exe /English /Cleanup-Mountpoints | Out-Null
}

function Test-Ours {
    # True if everything in the build folder has a name this script uses.
    $known = 'iso', 'mount', 'plain.wim'
    -not (Get-ChildItem -LiteralPath $job -Force | Where-Object { $known -notcontains $_.Name })
}

function Clear-Build {
    if (Test-Path -LiteralPath $drv) { Remove-Item -LiteralPath $drv -Recurse -Force }
    if (-not (Test-Path -LiteralPath $job)) { return }
    Close-Mount
    Remove-Item -LiteralPath $job -Recurse -Force
}

# ---- start ------------------------------------------------------------------
if (-not [Environment]::Is64BitProcess) { throw 'This is the 32-bit PowerShell. Open the normal "Windows PowerShell" (not the one marked x86) and run this again.' }
$me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    if ($Elevated) { throw 'Windows did not grant administrator rights.' }   # never loop
    if (-not $PSCommandPath) { throw 'Save this script as a file first, then run the file.' }
    Wait-ForReader 'This needs admin rights. Click Yes when Windows asks, and it will carry on in a new window.'
    $relaunch = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Elevated')
    foreach ($n in 'Iso', 'Out', 'Work') {
        if ($PSBoundParameters[$n]) { $relaunch += "-$n", "`"$(Get-FullPath $PSBoundParameters[$n])`"" }
    }
    try { Start-Process powershell.exe -Verb RunAs -ArgumentList $relaunch }
    catch { Write-Host 'No admin rights, so nothing was changed.' -ForegroundColor Yellow }
    return
}
$oldMode = $null; $stopped = $false; $mine = $false; $started = $false; $notAdded = @(); $toolOutput = @(); $lastBar = ''
try {
    Show-Splash
    Disable-ClickToPause
    # Two copies at once would delete each other's working files.
    $lock = New-Object System.Threading.Mutex($false, 'Global\sp4stitcher')
    try { $mine = $lock.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $mine = $true }
    if (-not $mine) { throw 'This script is already running in another window.' }

    $Work = Get-FullPath $Work
    $job  = "$Work\build"; $isoDir = "$job\iso"; $mount = "$job\mount"
    $drv  = "$Work\sp4drv"   # kept short: the driver package has long paths inside
    $fs   = (Get-Drive $Work).FileSystem
    if ($fs -ne 'NTFS') { throw "The working folder must be on an NTFS drive, and $Work is on $fs. Choose another with -Work." }

    if ((Test-Path -LiteralPath $job) -and -not (Test-Ours)) {
        throw "$job already exists and has files in it that are not from this script. Move them, or use a different folder with -Work."
    }

    if (-not $Iso) {
        $Iso = Show-Picker 'Pick the Windows ISO you want to add drivers to.' 'OpenFileDialog' @{
            Title            = 'Pick your Windows ISO'
            Filter           = 'ISO files (*.iso)|*.iso'
            InitialDirectory = "$env:USERPROFILE\Downloads"
        }
        if (-not $Iso) { Write-Host '   Cancelled. Nothing was changed.'; return }
    }
    $source  = Get-Item -LiteralPath $Iso
    $Iso     = $source.FullName
    $newName = "$($source.BaseName)-sp4.iso"

    # Look inside now, before anything is copied.
    Write-Host "   Making sure $($source.Name) will work..."
    $letter = Mount-Iso $Iso
    try { [void](Test-Iso "${letter}:") } finally { Dismount-DiskImage -ImagePath $Iso | Out-Null }

    if (-not $Out) {
        # Start in the Ventoy USB if one is plugged in, otherwise next to the source.
        $usb = Get-Volume | Where-Object { $_.FileSystemLabel -eq 'Ventoy' -and $_.DriveLetter } | Select-Object -First 1
        $Out = Show-Picker 'Now choose where to save the new ISO.' 'SaveFileDialog' @{
            Title            = 'Save the new ISO'
            Filter           = 'ISO files (*.iso)|*.iso'
            DefaultExt       = 'iso'
            FileName         = $newName
            InitialDirectory = $(if ($usb) { "$($usb.DriveLetter):\" } else { Split-Path -Parent $Iso })
        }
        if (-not $Out) { Write-Host '   Cancelled. Nothing was changed.'; return }
    }
    $newIso = Get-FullPath $Out
    if (Test-Path -LiteralPath "$newIso\" -PathType Container) { $newIso = "$newIso\$newName" }   # a folder was given
    if ($newIso -notmatch '\.iso$') { $newIso += '.iso' }
    if ($newIso -eq $Iso) { throw 'The new ISO cannot replace the original. Run this again and give it a different name.' }
    foreach ($f in $Iso, $newIso) {
        if ($f.StartsWith("$Work\build\", [StringComparison]::OrdinalIgnoreCase)) { throw "Do not use $Work\build for your ISOs. The script empties that folder." }
    }
    $outDir = Split-Path -Parent $newIso
    if (-not (Test-Path -LiteralPath $outDir)) { throw "That folder does not exist: $outDir" }
    Write-Host "   Original: $Iso"
    Write-Host "   New ISO:  $newIso"

    if ((Get-Drive $newIso).FileSystem -eq 'FAT32') { throw 'That drive is FAT32, which cannot hold a file over 4 GB. Nothing was changed.' }
    $need = $source.Length + 3GB
    $have = Get-Room $newIso
    if ($have -lt $need) { throw "The new ISO needs $([math]::Ceiling($need / 1GB)) GB free there and has $([math]::Floor($have / 1GB)) GB. Nothing was changed." }
    # Find out now, not in 30 minutes, if the drive is write-protected or the old file is in use.
    try {
        $probe = Join-Path $outDir "sp4-test-$PID.tmp"
        Set-Content -LiteralPath $probe -Value 'test'; Remove-Item -LiteralPath $probe -Force
        if (Test-Path -LiteralPath $newIso) {
            if ((Get-DiskImage -ImagePath $newIso).Attached) { Dismount-DiskImage -ImagePath $newIso | Out-Null }
            [IO.File]::Open($newIso, 'Open', 'ReadWrite', 'None').Dispose()
        }
    }
    catch { throw "Cannot write to $newIso ($($_.Exception.Message)). Nothing was changed." }

    if ((Test-Path -LiteralPath $job) -or (Test-Path -LiteralPath $drv)) { Say 'Deleting what the last run left behind.'; Clear-Build }
    foreach ($d in $isoDir, $mount) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
    $started = $true
    & dism.exe /English /Cleanup-Mountpoints | Out-Null
    $min = $source.Length * 2 + 20GB
    if ((Get-Letter $newIso) -eq (Get-Letter $job)) { $min += $need }   # both on the same drive
    $free = (Get-Drive $job).SizeRemaining
    if ($free -lt $min) { throw "Need $([math]::Ceiling($min / 1GB)) GB free on the drive holding $Work, it has $([math]::Floor($free / 1GB)) GB." }

    # ---- downloads ----------------------------------------------------------
    $osc = "$Work\oscdimg-2.56.exe"
    if (-not (Test-Path -LiteralPath $osc) -or (Get-FileHash -LiteralPath $osc).Hash -ne $OscHash) {
        Say 'Downloading the ISO tool from Microsoft.'
        Get-Download $OscUrl $osc 'Check your internet connection and run this again.'
        $got = (Get-FileHash -LiteralPath $osc).Hash
        if ($got -ne $OscHash) { throw "The ISO tool does not match Microsoft's published hash. Got $got" }
    }
    # The signature also proves the file is complete, so a damaged copy is replaced.
    $msi  = "$Work\SurfacePro4.msi"
    $good = { $sig = Get-AuthenticodeSignature -LiteralPath $msi; $sig.Status -eq 'Valid' -and $sig.SignerCertificate.Subject -match 'O=Microsoft Corporation' }
    if (-not (Test-Path -LiteralPath $msi) -or -not (& $good)) {
        Say 'Downloading the Surface Pro 4 drivers from Microsoft (349 MB).'
        Get-Download $MsiUrl $msi "You can download the .msi yourself from $MsiPage, save it as $msi, and run this again."
        if (-not (& $good)) { throw "The driver package is not validly signed by Microsoft. Delete $msi and run this again." }
    }

    # ---- unpack -------------------------------------------------------------
    Say 'Copying the files out of the ISO. This takes several minutes.'
    $letter = Mount-Iso $Iso
    try {
        $total = (Get-ChildItem -LiteralPath "${letter}:\" -Recurse -File -Force | Measure-Object Length -Sum).Sum
        Invoke-WithBar 'Copying' robocopy.exe @("${letter}:\", $isoDir, '/E', '/A-:R', '/R:1', '/W:1', '/NDL', '/NJH', '/NJS', '/NC', '/BYTES', '/FP') $total
        if ($LASTEXITCODE -ge 8) { throw "Copying the ISO contents failed (robocopy code $LASTEXITCODE)." }
    }
    finally { Dismount-DiskImage -ImagePath $Iso | Out-Null }
    $boot = "$isoDir\sources\boot.wim"; $install = "$isoDir\sources\install.wim"; $esd = "$isoDir\sources\install.esd"
    $editions = Test-Iso $isoDir
    if ($editions -gt 1) { Write-Host "   This ISO has $editions editions of Windows, and each one needs the drivers, so this will take longer." -ForegroundColor Yellow }

    # ---- drivers ------------------------------------------------------------
    Say 'Unpacking the drivers.'
    foreach ($try in 1..10) {
        $p = Start-Process msiexec.exe -ArgumentList "/a `"$msi`" TARGETDIR=`"$drv`" /qn" -Wait -PassThru
        if ($p.ExitCode -ne 1618) { break }
        Write-Host '   Another installer is running. Trying again in 30 seconds.'
        Start-Sleep -Seconds 30
    }
    if ($p.ExitCode -ne 0) { throw "Extracting the drivers failed (msiexec code $($p.ExitCode))." }
    $all      = @(Get-InfList $drv | Where-Object { -not $_.Firmware })
    $forSetup = @($all | Where-Object { $InputClasses -contains $_.Class })
    if ($forSetup.Count -eq 0) { throw "No input drivers were found in $msi. Is it the Surface Pro 4 package?" }

    # ---- setup image --------------------------------------------------------
    $bootImages = @(Get-WindowsImage -ImagePath $boot)
    foreach ($img in $bootImages) {
        Say "Adding drivers to Windows setup, part $($img.ImageIndex) of $($bootImages.Count)."
        if (-not (Add-ImageDriver $boot $img.ImageIndex $forSetup)) { throw 'DISM could not open boot.wim.' }
    }

    # ---- installed Windows --------------------------------------------------
    if (-not (Test-Path -LiteralPath $install)) { Convert-Install $esd }
    foreach ($img in @(Get-WindowsImage -ImagePath $install)) {
        Say "Adding drivers to $($img.ImageName)$(if ($editions -gt 1) { ", edition $($img.ImageIndex) of $editions" })."
        if (-not (Add-ImageDriver $install $img.ImageIndex $all)) {
            Convert-Install $install
            if (-not (Add-ImageDriver $install $img.ImageIndex $all)) { throw 'DISM could not open install.wim.' }
        }
    }

    # ---- ISO ----------------------------------------------------------------
    Say 'Checking both images for disk errors. This takes a few minutes.'
    $bootHash = (Get-FileHash -LiteralPath $boot).Hash
    $instHash = (Get-FileHash -LiteralPath $install).Hash
    $size = (Get-ChildItem -LiteralPath $isoDir -Recurse -File -Force | Measure-Object Length -Sum).Sum + 200MB
    if (-not (Test-Path -LiteralPath $outDir)) { throw "$outDir is gone. Plug the drive back in and run this again." }
    if ((Get-Room $newIso) -lt $size) { throw "The new ISO needs $([math]::Ceiling($size / 1GB)) GB free on its drive. Free up space and run this again." }

    Say "Writing the new ISO to $newIso."
    $isoGood = $false; $mounted = $false
    try {
        if (Test-Path -LiteralPath $newIso) { Remove-Item -LiteralPath $newIso -Force }
        & $osc -m -o -u2 -udfver102 -lWIN_SP4 "-bootdata:2#p0,e,b$isoDir\boot\etfsboot.com#pEF,e,b$isoDir\efi\microsoft\boot\efisys.bin" $isoDir $newIso
        if ($LASTEXITCODE -ne 0) { throw "Building the ISO failed (oscdimg code $LASTEXITCODE)." }

        Say 'Making sure the new ISO was written correctly. This takes a few minutes.'
        $letter = Mount-Iso $newIso; $mounted = $true
        foreach ($check in @(@('boot.wim', $bootHash), @('install.wim', $instHash))) {
            if ((Get-FileHash -LiteralPath "${letter}:\sources\$($check[0])").Hash -ne $check[1]) {
                throw "The new ISO came out damaged ($($check[0])), so it was deleted. Run this again; if it repeats, use a different USB."
            }
        }
        $isoGood = $true
    }
    finally {
        # Also runs on Ctrl+C, so an unfinished ISO is never left looking like a good one.
        if ($mounted) { Dismount-DiskImage -ImagePath $newIso | Out-Null }
        if (-not $isoGood) { Remove-Item -LiteralPath $newIso -Force -ErrorAction SilentlyContinue }
    }
    if ((Test-Path -LiteralPath "$Work\SurfacePro4.msi") -and $outDir.TrimEnd('\') -ne $Work) {
        try { Copy-Item -LiteralPath "$Work\SurfacePro4.msi" -Destination (Join-Path $outDir 'SurfacePro4.msi') -Force }
        catch { Write-Host "   Your ISO is fine, but SurfacePro4.msi could not be copied next to it. You can find it in $Work." -ForegroundColor Yellow }
    }
    Say 'Done. Your new ISO is ready.'
    Write-Host "   $newIso"
    if ((Get-Drive $newIso).FileSystemLabel -eq 'Ventoy') {
        Write-Host '   Eject the USB, boot the Surface from it, and pick this ISO in the Ventoy menu.'
    } else {
        Write-Host '   To use it, copy it to a Ventoy USB, or write it to a USB with Rufus.'
        Write-Host '   Just dragging it onto a regular USB will not work.'
    }
    if ($notAdded.Count) {
        Write-Host "   $($notAdded.Count) drivers could not be added:" -ForegroundColor Yellow
        $notAdded | ForEach-Object { Write-Host "     $_" -ForegroundColor Yellow }
    }
}
catch {
    $stopped = $true
    Write-Host "`nStopped: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "(line $($_.InvocationInfo.ScriptLineNumber))" -ForegroundColor DarkGray
    if ($toolOutput) {
        Write-Host 'What the Windows tool said:' -ForegroundColor DarkGray
        $toolOutput | Select-Object -Last 8 | ForEach-Object { Write-Host "   $_" -ForegroundColor DarkGray }
    }
}
finally {
    if ($started) {
        Say 'Deleting temporary files.'
        try { Clear-Build }
        catch { Write-Host "   Some could not be deleted. The next run will try again, or you can delete $job yourself." -ForegroundColor Yellow }
    }
    Restore-Console
    if ($mine) { $lock.ReleaseMutex() }
    # In here so it also runs after Cancel, or the new window would vanish before it can be read.
    if ($Elevated) { Read-Host "`nPress Enter to close this window" | Out-Null }
}
if ($stopped) { exit 1 }
