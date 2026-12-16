<#
.SYNOPSIS
    Serves the Astrial H15 operating system image over TFTP from a Windows PC.

.DESCRIPTION
    Normally started by astrial-h15-first-flash.sh from WSL. It can be run by hand too:

        powershell -ExecutionPolicy Bypass -File astrial_h15_tftp_windows.ps1 `
            -Wic C:\path\to\core-image-hailo-dev-astrial-h15-vX.Y.Z.wic `
            -ServerScript C:\path\to\tftp_server_windows.py `
            -TftpyDir C:\path\to\tftpy

    What it does:
      1. Downloads Python (embeddable, not installed) into %LOCALAPPDATA%\Astrial, once.
      2. Chooses the network adapter connected to the board.
      3. With one administrator permission request: adds the address 10.0.0.2 to that
         adapter, opens a firewall rule for the Python it downloaded, and starts the server
         in its own window.
      4. When the server stops (Ctrl+C in its window, or the installer asks), removes
         the address and the rule it added.

    Nothing else on the PC is changed. If the window is closed in the middle, run it again
    with -Cleanup.

.PARAMETER Wic        Image to serve, offered to the board as core-image-hailo-dev-astrial-h15.wic
.PARAMETER Swu        Update package, offered as hailo-update-image-astrial-h15.swu (optional)
.PARAMETER Adapter    Name of the network adapter connected to the board (asked when not given)
.PARAMETER IpAddress  Address of this PC on the board network (the board uses 10.0.0.1)
.PARAMETER Port       UDP port (the boot menu of the board uses 69)
.PARAMETER Yes        Do not ask for confirmation when there is a single candidate adapter
.PARAMETER Cleanup    Remove what a previous run added and did not remove
#>
[CmdletBinding()]
param(
    [string]$Wic,
    [string]$Swu,
    [string]$ServerScript,
    [string]$TftpyDir,
    [string]$Adapter,
    [string]$IpAddress = '10.0.0.2',
    [int]$Port = 69,
    [string]$RunDir = (Join-Path $env:LOCALAPPDATA 'Astrial\run'),
    [switch]$Yes,
    [switch]$Cleanup,
    [switch]$Elevated
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$PythonVersion = '3.12.10'
$PythonSha256  = '4acbed6dd1c744b0376e3b1cf57ce906f9dc9e95e68824584c8099a63025a3c3'
$PythonUrl     = "https://www.python.org/ftp/python/$PythonVersion/python-$PythonVersion-embed-amd64.zip"
$RuleName      = 'Astrial H15 TFTP (temporary)'

$Base      = Join-Path $env:LOCALAPPDATA 'Astrial'
$PyDir     = Join-Path $Base "python-$PythonVersion"
$PyExe     = Join-Path $PyDir 'python.exe'
$StateFile = Join-Path $RunDir 'state.json'
$ReadyFile = Join-Path $RunDir 'ready'
$FailedFile  = Join-Path $RunDir 'failed'
$StopFile    = Join-Path $RunDir 'stop'
$StoppedFile = Join-Path $RunDir 'stopped'

function Fail([string]$Message) {
    Write-Host ''
    Write-Host "[error] $Message" -ForegroundColor Red
    exit 1
}

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Confirm-Choice([string]$Question) {
    if ($Yes) { return $true }
    $answer = Read-Host "$Question [Y/n]"
    return ($answer -eq '' -or $answer -match '^[Yy]')
}

# Undo what a previous run added. Needs administrator rights.
function Invoke-Undo {
    if (Test-Path -LiteralPath $StateFile) {
        $state = Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json
        if ($state.addedIp) {
            Remove-NetIPAddress -InterfaceAlias $state.adapter -IPAddress $state.ip -Confirm:$false -ErrorAction SilentlyContinue
        }
        if ($state.restoreDhcp) {
            Set-NetIPInterface -InterfaceAlias $state.adapter -AddressFamily IPv4 -Dhcp Enabled -ErrorAction SilentlyContinue
        }
        Remove-Item -LiteralPath $StateFile -Force -ErrorAction SilentlyContinue
    }
    Remove-NetFirewallRule -DisplayName $RuleName -ErrorAction SilentlyContinue
}

# A click in a console window starts "select" mode, which pauses the program writing to it:
# with a transfer of 20 minutes that would stop the server. Turn the mode off for this window.
function Disable-QuickEdit {
    Add-Type -Namespace Astrial -Name Console -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int handle);
[DllImport("kernel32.dll")] public static extern bool GetConsoleMode(IntPtr handle, out uint mode);
[DllImport("kernel32.dll")] public static extern bool SetConsoleMode(IntPtr handle, uint mode);
'@
    $handle = [Astrial.Console]::GetStdHandle(-10)
    $mode = 0
    if ([Astrial.Console]::GetConsoleMode($handle, [ref]$mode)) {
        # ENABLE_EXTENDED_FLAGS (0x80) on, ENABLE_QUICK_EDIT_MODE (0x40) off
        [void][Astrial.Console]::SetConsoleMode($handle, (($mode -bor 0x80) -band (-bnot 0x40)))
    }
}

function Start-Elevated([string[]]$ScriptArguments) {
    $list = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"") + $ScriptArguments
    try {
        return Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $list -PassThru
    } catch {
        Fail 'Administrator permission was not given. Without it the board network cannot be set up: write the image to a microSD card instead.'
    }
}

# ---------------------------------------------------------------- cleanup only
if ($Cleanup) {
    if (-not (Test-Admin)) {
        $p = Start-Elevated @('-Cleanup', '-RunDir', "`"$RunDir`"")
        $p.WaitForExit()
        exit 0
    }
    Invoke-Undo
    Write-Host 'Done: the address and the firewall rule added by this script are removed.'
    exit 0
}

# --------------------------------------------------- elevated: the server itself
if ($Elevated) {
    if (-not (Test-Admin)) { Fail 'Not running as administrator.' }
    $Host.UI.RawUI.WindowTitle = 'Astrial H15 TFTP server'
    Disable-QuickEdit
    $proc = $null
    try {
        Remove-Item -LiteralPath $FailedFile, $StopFile, $StoppedFile, $ReadyFile -Force -ErrorAction SilentlyContinue
        Invoke-Undo   # leftovers of a run that was closed in the middle

        $ipif  = Get-NetIPInterface -InterfaceAlias $Adapter -AddressFamily IPv4
        $has   = Get-NetIPAddress -InterfaceAlias $Adapter -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                 Where-Object { $_.IPAddress -eq $IpAddress }
        $state = [ordered]@{ adapter = $Adapter; ip = $IpAddress; addedIp = $false; restoreDhcp = $false }
        if (-not $has) {
            $state.addedIp = $true
            $state.restoreDhcp = ($ipif.Dhcp -eq 'Enabled')
        }
        # Written before the changes, so a run closed in the middle can still be undone.
        ($state | ConvertTo-Json) | Set-Content -LiteralPath $StateFile -Encoding ASCII

        if ($state.restoreDhcp) {
            Set-NetIPInterface -InterfaceAlias $Adapter -AddressFamily IPv4 -Dhcp Disabled
        }
        if ($state.addedIp) {
            New-NetIPAddress -InterfaceAlias $Adapter -IPAddress $IpAddress -PrefixLength 24 | Out-Null
            Write-Host "Added $IpAddress/24 to '$Adapter'."
        } else {
            Write-Host "'$Adapter' already has $IpAddress."
        }

        New-NetFirewallRule -DisplayName $RuleName -Direction Inbound -Action Allow -Protocol UDP `
            -Program $PyExe -Profile Any | Out-Null
        Write-Host 'Opened the firewall for the TFTP server (removed when it stops).'

        $serverArguments = @('-u', "`"$ServerScript`"", '--ip', $IpAddress, '--port', $Port,
                             '--serve', "`"core-image-hailo-dev-astrial-h15.wic=$Wic`"")
        if ($Swu) { $serverArguments += @('--serve', "`"hailo-update-image-astrial-h15.swu=$Swu`"") }
        Write-Host ''
        $proc = Start-Process -FilePath $PyExe -ArgumentList $serverArguments -NoNewWindow -PassThru

        $deadline = (Get-Date).AddSeconds(20)
        while ((Get-Date) -lt $deadline -and -not $proc.HasExited) {
            if (Get-NetUDPEndpoint -LocalPort $Port -OwningProcess $proc.Id -ErrorAction SilentlyContinue) { break }
            Start-Sleep -Milliseconds 300
        }
        if ($proc.HasExited) { throw "The server stopped at once (exit code $($proc.ExitCode)). See the messages above." }
        Set-Content -LiteralPath $ReadyFile -Value 'ready' -Encoding ASCII

        while (-not $proc.HasExited -and -not (Test-Path -LiteralPath $StopFile)) { Start-Sleep -Seconds 1 }
    } catch {
        Write-Host ''
        Write-Host "[error] $($_.Exception.Message)" -ForegroundColor Red
        Set-Content -LiteralPath $FailedFile -Value $_.Exception.Message -Encoding ASCII
        Read-Host 'Press Enter to close this window'
    } finally {
        if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
        Invoke-Undo
        Set-Content -LiteralPath $StoppedFile -Value 'stopped' -Encoding ASCII -ErrorAction SilentlyContinue
        Write-Host 'TFTP server stopped, address and firewall rule removed.'
        Start-Sleep -Seconds 2
    }
    exit 0
}

# ------------------------------------------------- normal user: prepare and start
if (-not $Wic -or -not (Test-Path -LiteralPath $Wic)) { Fail "Image not found: $Wic" }
if ($Swu -and -not (Test-Path -LiteralPath $Swu)) { Fail "Update package not found: $Swu" }
if (-not $ServerScript -or -not (Test-Path -LiteralPath $ServerScript)) { Fail "Server script not found: $ServerScript" }
if (-not $TftpyDir -or -not (Test-Path -LiteralPath $TftpyDir)) { Fail "tftpy folder not found: $TftpyDir" }
if ($env:PROCESSOR_ARCHITECTURE -ne 'AMD64') {
    Fail "This script supports 64-bit Intel/AMD Windows only. Write the image to a microSD card instead."
}
New-Item -ItemType Directory -Force -Path $RunDir | Out-Null

# 1. Python, once
if (-not (Test-Path -LiteralPath $PyExe)) {
    Write-Host "Downloading Python $PythonVersion (11 MB). It is kept in $Base and not installed."
    $zip = Join-Path $env:TEMP "python-$PythonVersion-embed-amd64.zip"
    [Net.WebRequest]::DefaultWebProxy.Credentials = [Net.CredentialCache]::DefaultNetworkCredentials
    try { Invoke-WebRequest -UseBasicParsing -Uri $PythonUrl -OutFile $zip }
    catch { Fail "Cannot download Python from python.org: $($_.Exception.Message)`nCheck the connection or the proxy, or write the image to a microSD card instead." }
    if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $PythonSha256.ToUpper()) {
        Remove-Item -LiteralPath $zip -Force
        Fail 'The downloaded Python does not match the expected checksum, so it was discarded.'
    }
    Remove-Item -LiteralPath $PyDir -Recurse -Force -ErrorAction SilentlyContinue
    Expand-Archive -LiteralPath $zip -DestinationPath $PyDir -Force
    Remove-Item -LiteralPath $zip -Force
}
# tftpy is plain Python: the copy installed on the Linux side is used.
Remove-Item -LiteralPath (Join-Path $PyDir 'tftpy') -Recurse -Force -ErrorAction SilentlyContinue
Copy-Item -LiteralPath $TftpyDir -Destination (Join-Path $PyDir 'tftpy') -Recurse -Force
& $PyExe -c 'import tftpy'
if ($LASTEXITCODE -ne 0) { Fail 'Python cannot load tftpy.' }

# 2. Is something already serving TFTP?
$busy = Get-NetUDPEndpoint -LocalPort $Port -ErrorAction SilentlyContinue | Select-Object -First 1
if ($busy) {
    $owner = Get-Process -Id $busy.OwningProcess -ErrorAction SilentlyContinue
    $name = if ($owner) { "$($owner.ProcessName) (PID $($owner.Id))" } else { "PID $($busy.OwningProcess)" }
    Fail "UDP port $Port is already used by $name. If it is another TFTP server, stop it and run this again."
}

# 3. Which adapter is the board on?
if (-not $Adapter) {
    $candidates = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue |
        Where-Object { $_.InterfaceDescription -notmatch 'Wi-?Fi|Wireless|802\.11|Bluetooth' })
    $current = @($candidates | Where-Object {
        Get-NetIPAddress -InterfaceIndex $_.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.IPAddress -eq $IpAddress } })
    if ($current.Count -eq 1) {
        $Adapter = $current[0].Name
        Write-Host "Using '$Adapter': it already has $IpAddress."
    } elseif ($candidates.Count -eq 0) {
        Fail 'No Ethernet adapter found. Connect the cable (or a USB Ethernet adapter) and try again.'
    } elseif ($candidates.Count -eq 1) {
        $Adapter = $candidates[0].Name
        if (-not (Confirm-Choice "Is the board connected to '$Adapter' ($($candidates[0].InterfaceDescription), $($candidates[0].Status))?")) {
            Fail 'Run again with -Adapter "<name>" to choose the adapter.'
        }
    } else {
        Write-Host 'Network adapters:'
        for ($i = 0; $i -lt $candidates.Count; $i++) {
            Write-Host ("  {0}) {1}  ({2}, {3})" -f ($i + 1), $candidates[$i].Name, $candidates[$i].InterfaceDescription, $candidates[$i].Status)
        }
        $pick = Read-Host 'Which one is connected to the board? (number)'
        if ($pick -notmatch '^\d+$' -or [int]$pick -lt 1 -or [int]$pick -gt $candidates.Count) { Fail 'Not a valid choice.' }
        $Adapter = $candidates[[int]$pick - 1].Name
    }
}
$ad = Get-NetAdapter -Name $Adapter -ErrorAction SilentlyContinue
if (-not $ad) { Fail "Adapter not found: $Adapter" }

$addresses = @(Get-NetIPAddress -InterfaceIndex $ad.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue)
if (-not ($addresses | Where-Object { $_.IPAddress -eq $IpAddress })) {
    $ipif = Get-NetIPInterface -InterfaceIndex $ad.ifIndex -AddressFamily IPv4
    $leases = @($addresses | Where-Object { $_.IPAddress -notlike '169.254.*' })
    if ($ipif.Dhcp -eq 'Enabled' -and $leases.Count -gt 0) {
        Fail ("'$Adapter' gets its address from a network ($($leases[0].IPAddress)), and this script does not change that. " +
              "Use a second Ethernet adapter for the board, or give '$Adapter' a fixed address first.")
    }
}
if ($ad.Status -ne 'Up') {
    Write-Host "Note: '$Adapter' shows no link yet. It comes up when the cable is connected and the carrier is powered." -ForegroundColor Yellow
}

# 4. Start the server in an administrator window
Remove-Item -LiteralPath $ReadyFile, $FailedFile, $StopFile, $StoppedFile -Force -ErrorAction SilentlyContinue
Write-Host 'Windows will ask for permission to change the network settings: this is needed once.'
$arguments = @('-Elevated', '-Wic', "`"$Wic`"", '-ServerScript', "`"$ServerScript`"", '-Adapter', "`"$Adapter`"",
               '-IpAddress', $IpAddress, '-Port', $Port, '-RunDir', "`"$RunDir`"")
if ($Swu) { $arguments += @('-Swu', "`"$Swu`"") }
$window = Start-Elevated $arguments

while ($true) {
    if (Test-Path -LiteralPath $ReadyFile) { break }
    if (Test-Path -LiteralPath $FailedFile) { Fail ("The server did not start: " + (Get-Content -LiteralPath $FailedFile -Raw).Trim()) }
    if ($window.HasExited) { Fail 'The server window was closed before the server was ready.' }
    Start-Sleep -Milliseconds 500
}
Write-Host "TFTP server ready: $IpAddress port $Port, in the window that just opened."
exit 0
