<#
.SYNOPSIS
    Windows Fleet Health Reporter - read-only local health snapshot for a Windows PC.

.DESCRIPTION
    Collects a small, local health snapshot of this computer:
      * Operating system, version, build, manufacturer/model, memory
      * Uptime and last boot time
      * Fixed-disk free space
      * Pending-reboot indicators
      * Windows Update last successful check / install times
      * Microsoft Defender status (if available)
      * Automatic-start services that are currently stopped

    The report is written to a local JSON file and a readable summary is
    printed to the console.

    SAFETY: This script is strictly READ-ONLY. It does not change any
    setting, start or stop any service, install anything, or send any
    data anywhere. There are no network calls in this script. The only
    file it writes is the JSON report you ask for (skip it with -NoFile).

.PARAMETER OutputPath
    Path of the JSON report to write. Default: .\fleet-health-report.json

.PARAMETER NoFile
    Do not write the JSON file; only print the readable summary.

.PARAMETER PassThru
    Also return the report object to the pipeline (useful for automation
    you control yourself).

.EXAMPLE
    .\health-report.ps1

.EXAMPLE
    .\health-report.ps1 -OutputPath C:\Reports\pc01-health.json

.EXAMPLE
    .\health-report.ps1 -NoFile

.NOTES
    Maintained by OniConnect (https://oniconnectrmm.com) as a free,
    standalone utility. It works completely independently of OniConnect
    and requires no account. MIT licensed - see LICENSE.

    Requires Windows PowerShell 5.1 or PowerShell 7+ on Windows.
    Administrator rights are NOT required, although a few fields may be
    empty on locked-down machines.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$OutputPath = (Join-Path (Get-Location) 'fleet-health-report.json'),

    [Parameter(Mandatory = $false)]
    [switch]$NoFile,

    [Parameter(Mandatory = $false)]
    [switch]$PassThru
)

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

function Invoke-Safe {
    # Runs a script block and returns $null instead of failing the report
    # when a data source is unavailable (e.g. Defender cmdlets missing).
    param([Parameter(Mandatory = $true)][scriptblock]$Block)
    try {
        & $Block
    }
    catch {
        $null
    }
}

function ConvertTo-IsoTime {
    param($Value)
    if ($null -eq $Value) { return $null }
    try {
        ([datetime]$Value).ToString('o')
    }
    catch {
        [string]$Value
    }
}

function Test-RegistryKey {
    param([Parameter(Mandatory = $true)][string]$Path)
    try {
        Test-Path -LiteralPath $Path -ErrorAction Stop
    }
    catch {
        $false
    }
}

function Get-RegistryValue {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name
    )
    Invoke-Safe {
        (Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop).$Name
    }
}

# ---------------------------------------------------------------------------
# Operating system / computer / uptime
# ---------------------------------------------------------------------------

$os = Invoke-Safe { Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop }
$computer = Invoke-Safe { Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop }

$lastBoot = $null
$uptimeHours = $null
if ($null -ne $os -and $null -ne $os.LastBootUpTime) {
    $lastBoot = [datetime]$os.LastBootUpTime
    $uptimeHours = [math]::Round(((Get-Date) - $lastBoot).TotalHours, 2)
}

$totalMemoryGb = $null
if ($null -ne $computer -and $computer.TotalPhysicalMemory) {
    $totalMemoryGb = [math]::Round($computer.TotalPhysicalMemory / 1GB, 2)
}

$operatingSystem = [ordered]@{
    computer_name      = $env:COMPUTERNAME
    caption            = if ($os) { $os.Caption } else { $null }
    version            = if ($os) { $os.Version } else { $null }
    build_number       = if ($os) { $os.BuildNumber } else { $null }
    architecture       = if ($os) { $os.OSArchitecture } else { $null }
    manufacturer       = if ($computer) { $computer.Manufacturer } else { $null }
    model              = if ($computer) { $computer.Model } else { $null }
    domain_or_workgroup = if ($computer) { $computer.Domain } else { $null }
    total_memory_gb    = $totalMemoryGb
    last_boot_time     = ConvertTo-IsoTime $lastBoot
    uptime_hours       = $uptimeHours
}

# ---------------------------------------------------------------------------
# Fixed disks
# ---------------------------------------------------------------------------

$disks = @()
$logicalDisks = Invoke-Safe {
    Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop
}
foreach ($disk in @($logicalDisks)) {
    if ($null -eq $disk) { continue }
    $sizeGb = $null
    $freeGb = $null
    $freePercent = $null
    if ($disk.Size -and $disk.Size -gt 0) {
        $sizeGb = [math]::Round($disk.Size / 1GB, 2)
        $freeGb = [math]::Round($disk.FreeSpace / 1GB, 2)
        $freePercent = [math]::Round(($disk.FreeSpace / $disk.Size) * 100, 1)
    }
    $disks += [ordered]@{
        drive        = $disk.DeviceID
        volume_name  = $disk.VolumeName
        file_system  = $disk.FileSystem
        size_gb      = $sizeGb
        free_gb      = $freeGb
        free_percent = $freePercent
    }
}

# ---------------------------------------------------------------------------
# Pending reboot indicators (registry reads only)
# ---------------------------------------------------------------------------

$pendingFileRename = Get-RegistryValue `
    -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' `
    -Name 'PendingFileRenameOperations'

$pendingReboot = [ordered]@{
    component_based_servicing = Test-RegistryKey 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
    windows_update            = Test-RegistryKey 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    pending_file_rename       = ($null -ne $pendingFileRename -and @($pendingFileRename).Count -gt 0)
}
$pendingReboot['any'] = [bool](
    $pendingReboot.component_based_servicing -or
    $pendingReboot.windows_update -or
    $pendingReboot.pending_file_rename
)

# ---------------------------------------------------------------------------
# Windows Update last check / install (registry reads only)
# ---------------------------------------------------------------------------

$wuDetectPath = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\Results\Detect'
$wuInstallPath = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\Results\Install'
$wuService = Invoke-Safe { Get-Service -Name 'wuauserv' -ErrorAction Stop }

$windowsUpdate = [ordered]@{
    last_successful_check   = Get-RegistryValue -Path $wuDetectPath -Name 'LastSuccessTime'
    last_successful_install = Get-RegistryValue -Path $wuInstallPath -Name 'LastSuccessTime'
    update_service_status   = if ($wuService) { [string]$wuService.Status } else { $null }
    update_service_startup  = if ($wuService) { [string]$wuService.StartType } else { $null }
}

# ---------------------------------------------------------------------------
# Microsoft Defender status (if the Defender module is present)
# ---------------------------------------------------------------------------

$defenderStatus = Invoke-Safe { Get-MpComputerStatus -ErrorAction Stop }
if ($null -ne $defenderStatus) {
    $defender = [ordered]@{
        available                       = $true
        antivirus_enabled               = [bool]$defenderStatus.AntivirusEnabled
        real_time_protection_enabled    = [bool]$defenderStatus.RealTimeProtectionEnabled
        tamper_protection_enabled       = [bool]$defenderStatus.IsTamperProtected
        signature_last_updated          = ConvertTo-IsoTime $defenderStatus.AntivirusSignatureLastUpdated
        signature_version               = $defenderStatus.AntivirusSignatureVersion
        last_quick_scan_end             = ConvertTo-IsoTime $defenderStatus.QuickScanEndTime
        last_full_scan_end              = ConvertTo-IsoTime $defenderStatus.FullScanEndTime
    }
}
else {
    $defender = [ordered]@{
        available = $false
        note      = 'Defender status unavailable (module missing, third-party antivirus in use, or access restricted).'
    }
}

# ---------------------------------------------------------------------------
# Automatic-start services that are currently stopped
# Note: some of these are trigger-started and legitimately stopped when
# idle, so treat this list as "worth a look", not automatically "broken".
# ---------------------------------------------------------------------------

$stoppedAutoServices = @()
$services = Invoke-Safe {
    Get-CimInstance -ClassName Win32_Service `
        -Filter "StartMode='Auto' AND State<>'Running'" -ErrorAction Stop |
        Sort-Object -Property Name
}
foreach ($service in @($services)) {
    if ($null -eq $service) { continue }
    $stoppedAutoServices += [ordered]@{
        name         = $service.Name
        display_name = $service.DisplayName
        state        = $service.State
        start_mode   = $service.StartMode
    }
}
# Keep the report small and readable: first 20, with the true total kept.
$stoppedAutoTotal = $stoppedAutoServices.Count
if ($stoppedAutoTotal -gt 20) {
    $stoppedAutoServices = @($stoppedAutoServices[0..19])
}

# ---------------------------------------------------------------------------
# Assemble report
# ---------------------------------------------------------------------------

$report = [ordered]@{
    schema_version       = 1
    generated_at         = (Get-Date).ToString('o')
    tool                 = 'windows-fleet-health-reporter'
    operating_system     = $operatingSystem
    disks                = $disks
    pending_reboot       = $pendingReboot
    windows_update       = $windowsUpdate
    defender             = $defender
    stopped_auto_services = [ordered]@{
        total  = $stoppedAutoTotal
        listed = $stoppedAutoServices.Count
        items  = $stoppedAutoServices
    }
}

# ---------------------------------------------------------------------------
# Write JSON (local file only - nothing is sent anywhere)
# ---------------------------------------------------------------------------

$writtenPath = $null
if (-not $NoFile) {
    $parent = Split-Path -Path $OutputPath -Parent
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $json = $report | ConvertTo-Json -Depth 6
    Set-Content -LiteralPath $OutputPath -Value $json -Encoding UTF8
    $writtenPath = (Resolve-Path -LiteralPath $OutputPath).Path
}

# ---------------------------------------------------------------------------
# Readable summary
# ---------------------------------------------------------------------------

Write-Host ''
Write-Host '=== Windows Fleet Health Report ===' -ForegroundColor Cyan
Write-Host ("Computer      : {0}" -f $operatingSystem.computer_name)
if ($operatingSystem.caption) {
    Write-Host ("OS            : {0} (build {1}, {2})" -f $operatingSystem.caption, $operatingSystem.build_number, $operatingSystem.architecture)
}
if ($null -ne $uptimeHours) {
    Write-Host ("Uptime        : {0} hours (last boot {1})" -f $uptimeHours, $operatingSystem.last_boot_time)
}
if ($null -ne $totalMemoryGb) {
    Write-Host ("Memory        : {0} GB" -f $totalMemoryGb)
}

foreach ($disk in $disks) {
    $line = "Disk {0}       : {1} GB free of {2} GB ({3}% free)" -f $disk.drive, $disk.free_gb, $disk.size_gb, $disk.free_percent
    if ($null -ne $disk.free_percent -and $disk.free_percent -lt 15) {
        Write-Host $line -ForegroundColor Yellow
        Write-Host '                WARNING: less than 15% free space.' -ForegroundColor Yellow
    }
    else {
        Write-Host $line
    }
}

if ($pendingReboot.any) {
    Write-Host 'Pending reboot: YES - a restart is pending.' -ForegroundColor Yellow
}
else {
    Write-Host 'Pending reboot: No'
}

if ($windowsUpdate.last_successful_check) {
    Write-Host ("Windows Update: last successful check {0}" -f $windowsUpdate.last_successful_check)
}
else {
    Write-Host 'Windows Update: last successful check unknown'
}

if ($defender.available) {
    $rtp = if ($defender.real_time_protection_enabled) { 'on' } else { 'OFF' }
    $color = if ($defender.real_time_protection_enabled) { 'Gray' } else { 'Red' }
    Write-Host ("Defender      : antivirus {0}, real-time protection {1}, signatures updated {2}" -f `
        $(if ($defender.antivirus_enabled) { 'on' } else { 'OFF' }), $rtp, $defender.signature_last_updated) -ForegroundColor $color
}
else {
    Write-Host 'Defender      : status unavailable (see JSON note)'
}

Write-Host ("Auto services stopped: {0} (listing {1}; some may be trigger-started and idle by design)" -f $stoppedAutoTotal, $stoppedAutoServices.Count)
foreach ($service in $stoppedAutoServices) {
    Write-Host ("  - {0} ({1})" -f $service.name, $service.display_name)
}

if ($writtenPath) {
    Write-Host ''
    Write-Host ("JSON report written to: {0}" -f $writtenPath) -ForegroundColor Green
}
Write-Host 'No data was sent anywhere. This report stayed on this computer.'
Write-Host ''

if ($PassThru) {
    $report
}
