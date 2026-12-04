<#
.SYNOPSIS
    PowerShell-Nachbau des "Intune Network Drive Mapping Tool" (Weatherlights).

.DESCRIPTION
    Liest die Laufwerkszuordnungen aus zwei Quellen (gleicher Aufbau):
      HKCU\Software\Policies\DriveMapping   ADMX-Vorlage (ADMX\DriveMapping.admx)
      HKCU\Software\DriveMapping            Plattformskripte aus DriveMapping-Generator.html
    Je Quelle:
      ...\                                  Enabled, MapPersistent, RetryCount, RetryDelaySec
      ...\Drives\<X>                        Path
    Laufwerke beider Quellen werden zusammengeführt; bei gleichem Buchstaben
    und bei den Einstellungen gewinnt die ADMX-Richtlinie.
    Der alte Key des Original-Tools (weatherlights.com) wird nicht mehr gelesen.
    Fallback: die Liste $FallbackMappings unten.

    Modi:
      (ohne Parameter)  Laufwerke verbinden (läuft im Benutzerkontext)
      -Install          Skript nach C:\ProgramData\DriveMapping kopieren und
                        Aufgabe registrieren (als SYSTEM / Admin ausführen)
      -Uninstall        Aufgabe, Startmenü-Verknüpfung und Skript entfernen
      -ShowResult       Wie ohne Parameter, zeigt am Ende ein Ergebnisfenster
                        (wird von der Startmenü-Verknüpfung genutzt)

    Das Skript schreibt und löscht keine Registry-Werte. Welche Laufwerke es
    verbunden hat, merkt es sich in %LOCALAPPDATA%\DriveMapping\Managed.json.
    Fällt ein Buchstabe aus der Konfiguration, trennt es ihn beim nächsten Lauf,
    aber nur, wenn er noch auf den gemerkten Pfad zeigt. Andere Laufwerke
    fasst es nicht an.
#>
[CmdletBinding()]
param(
    [switch]$Install,
    [switch]$Uninstall,
    [switch]$ShowResult
)

# ---------------------------------------------------------------------------
# Einstellungen
# ---------------------------------------------------------------------------
$PolicyRoot   = 'HKCU:\Software\Policies\DriveMapping'   # ADMX-Vorlage
$ConfigRoot   = 'HKCU:\Software\DriveMapping'            # Plattformskripte
$InstallDir   = Join-Path $env:ProgramData 'DriveMapping'
$TaskName     = 'Network Drive Mapping'
$LogFile      = Join-Path $env:LOCALAPPDATA 'DriveMapping\DriveMapping.log'
$LogMaxKB     = 256   # Höchstgröße des Logs; darüber werden die ältesten Zeilen verworfen
$StateFile    = Join-Path $env:LOCALAPPDATA 'DriveMapping\Managed.json'   # vom Skript verbundene Laufwerke
# Startmenü für alle Benutzer (C:\ProgramData\Microsoft\Windows\Start Menu\Programs)
$ShortcutPath = Join-Path ([Environment]::GetFolderPath('CommonPrograms')) 'Netzlaufwerke verbinden.lnk'

# Wird nur genutzt, wenn keine Policy-Keys vorhanden sind.
# Umgebungsvariablen wie %USERNAME% werden aufgelöst.
$FallbackMappings = @(
    # @{ Letter = 'H'; Path = '\\fileserver\home$\%USERNAME%' }
    # @{ Letter = 'S'; Path = '\\fileserver\shares' }
)

$Defaults = @{
    Persistent    = $false   # MapPersistent
    RetryCount    = 10       # Anzahl Versuche, bis der Server erreichbar ist
    RetryDelaySec = 6        # Wartezeit zwischen Versuchen
}

# ---------------------------------------------------------------------------
# Hilfsfunktionen
# ---------------------------------------------------------------------------
function Write-Log {
    param([string]$Message, [ValidateSet('INFO','WARN','ERROR')][string]$Level = 'INFO')
    $dir = Split-Path $LogFile
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    if ((Test-Path $LogFile) -and (Get-Item $LogFile).Length -gt $LogMaxKB * 1KB) {
        # Nur die neuere Hälfte behalten, damit das Log nie über $LogMaxKB wächst
        $lines = @(Get-Content -Path $LogFile -Encoding UTF8)
        $keep  = $lines | Select-Object -Last ([math]::Floor($lines.Count / 2))
        Set-Content -Path $LogFile -Value $keep -Encoding UTF8
    }
    # Rotationsdatei früherer Versionen aufräumen
    if (Test-Path "$LogFile.old") { Remove-Item "$LogFile.old" -Force -ErrorAction SilentlyContinue }
    "{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}" -f (Get-Date), $Level, $Message | Add-Content -Path $LogFile -Encoding UTF8
}

function Show-Result {
    # Nur bei manuellem Start über die Verknüpfung (-ShowResult)
    param([string]$Text, [switch]$IsError)
    if (-not $ShowResult) { return }
    $icon = if ($IsError) { 48 } else { 64 }   # 48 = Warnung, 64 = Info
    $shell = New-Object -ComObject WScript.Shell
    [void]$shell.Popup($Text, 30, 'Netzlaufwerke', $icon)   # schließt nach 30 s von selbst
}

function Get-ManagedState {
    # Buchstabe -> UNC-Pfad der Laufwerke, die dieses Skript verbunden hat
    $state = @{}
    if (Test-Path $StateFile) {
        try {
            $obj = Get-Content -Path $StateFile -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $obj.PSObject.Properties) { $state[$p.Name.ToUpper()] = [string]$p.Value }
        } catch {
            Write-Log "Statusdatei $StateFile ist nicht lesbar und wird neu angelegt: $($_.Exception.Message)" 'WARN'
        }
    }
    return $state
}

function Save-ManagedState {
    param([hashtable]$State)
    $dir = Split-Path $StateFile
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $sorted = [ordered]@{}
    foreach ($k in ($State.Keys | Sort-Object)) { $sorted[$k] = $State[$k] }
    ([pscustomobject]$sorted | ConvertTo-Json) | Set-Content -Path $StateFile -Encoding UTF8
}

function Get-PolicyValue {
    # ADMX-Richtlinie vor Plattformskript-Konfiguration vor Standardwert
    param([string]$Name, $Default)
    foreach ($root in $PolicyRoot, $ConfigRoot) {
        $v = (Get-ItemProperty -Path $root -Name $Name -ErrorAction SilentlyContinue).$Name
        if ($null -ne $v) { return $v }
    }
    return $Default
}

function Get-DriveMappings {
    # Buchstabe -> Laufwerk; ConfigRoot zuerst, PolicyRoot überschreibt gleiche Buchstaben
    $byLetter = [ordered]@{}
    foreach ($root in $ConfigRoot, $PolicyRoot) {
        $drivesKey = Join-Path $root 'Drives'
        if (-not (Test-Path $drivesKey)) { continue }
        foreach ($key in Get-ChildItem $drivesKey) {
            $props = Get-ItemProperty $key.PSPath
            if ($props.Path) {
                $letter = $key.PSChildName.TrimEnd(':').ToUpper()
                $byLetter[$letter] = [pscustomobject]@{ Letter = $letter; Path = $props.Path; Source = $root }
            }
        }
    }
    if ($byLetter.Count -gt 0) { return @($byLetter.Values) }

    # Fallback
    $list = @()
    foreach ($m in $FallbackMappings) {
        $list += [pscustomobject]@{ Letter = $m.Letter.ToUpper(); Path = $m.Path; Source = 'Fallback' }
    }
    return $list
}

function Test-SmbReachable {
    param([string]$Server, [int]$TimeoutMs = 2000)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $ar = $client.BeginConnect($Server, 445, $null, $null)
        if ($ar.AsyncWaitHandle.WaitOne($TimeoutMs) -and $client.Connected) { return $true }
        return $false
    } catch { return $false }
    finally { $client.Close() }
}

function Get-CurrentMappings {
    # Liefert Hashtable Buchstabe -> UNC-Pfad der aktuell verbundenen Laufwerke
    $result = @{}
    $net = New-Object -ComObject WScript.Network
    $drives = $net.EnumNetworkDrives()
    for ($i = 0; $i -lt $drives.Count(); $i += 2) {
        $letter = $drives.Item($i).TrimEnd(':').ToUpper()
        if ($letter) { $result[$letter] = $drives.Item($i + 1) }
    }
    return $result
}

# ---------------------------------------------------------------------------
# Installation / Deinstallation (als SYSTEM bzw. Admin, z. B. Intune-Plattformskript)
# ---------------------------------------------------------------------------
if ($Install) {
    New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
    $target = Join-Path $InstallDir 'Invoke-DriveMapping.ps1'
    Copy-Item -Path $PSCommandPath -Destination $target -Force

    # Ohne sichtbares Fenster: conhost --headless (Win10 21H2+/Win11), sonst Fallback
    $psArgs = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$target`""
    $conhost = Join-Path $env:windir 'System32\conhost.exe'
    $action = New-ScheduledTaskAction -Execute $conhost -Argument "--headless powershell.exe $psArgs"

    # Trigger 1: Anmeldung (jeder Benutzer)
    $tLogon = New-ScheduledTaskTrigger -AtLogOn
    $tLogon.Delay = 'PT15S'

    # Trigger 2: Netzwerkverbindung hergestellt (NetworkProfile, Event 10000)
    $cls = Get-CimClass -Namespace Root/Microsoft/Windows/TaskScheduler -ClassName MSFT_TaskEventTrigger
    $tNet = New-CimInstance -CimClass $cls -ClientOnly
    $tNet.Enabled = $true
    $tNet.Delay = 'PT10S'
    $tNet.Subscription = '<QueryList><Query Id="0" Path="Microsoft-Windows-NetworkProfile/Operational"><Select Path="Microsoft-Windows-NetworkProfile/Operational">*[System[EventID=10000]]</Select></Query></QueryList>'

    # Läuft im Kontext des angemeldeten Benutzers (Gruppe "Benutzer", SID-basiert = sprachunabhängig)
    $principal = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Limited
    $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
                    -ExecutionTimeLimit (New-TimeSpan -Minutes 10) -MultipleInstances IgnoreNew -StartWhenAvailable

    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger @($tLogon, $tNet) `
        -Principal $principal -Settings $settings -Force | Out-Null

    # Startmenü-Verknüpfung: startet das Skript im Benutzerkontext mit Ergebnisfenster
    $wsh = New-Object -ComObject WScript.Shell
    $lnk = $wsh.CreateShortcut($ShortcutPath)
    $lnk.TargetPath       = $conhost
    $lnk.Arguments        = "--headless powershell.exe $psArgs -ShowResult"
    $lnk.WorkingDirectory = $InstallDir
    $lnk.IconLocation     = "$env:SystemRoot\System32\shell32.dll,9"
    $lnk.Description      = 'Netzlaufwerke erneut verbinden'
    $lnk.Save()

    Write-Output "Installiert: $target, Aufgabe '$TaskName' registriert, Verknüpfung $ShortcutPath angelegt."
    exit 0
}

if ($Uninstall) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item -Path $ShortcutPath -Force -ErrorAction SilentlyContinue
    Remove-Item -Path $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Output "Aufgabe '$TaskName', Verknüpfung und $InstallDir entfernt."
    exit 0
}

# ---------------------------------------------------------------------------
# Laufwerke verbinden (Benutzerkontext)
# ---------------------------------------------------------------------------
$enabled = Get-PolicyValue -Name 'Enabled' -Default $null
if ($null -ne $enabled -and [int]$enabled -eq 0) {
    Write-Log 'Policy "Enabled" = 0, nichts zu tun.'
    Show-Result 'Die Laufwerkszuordnung ist für dieses Gerät deaktiviert.' -IsError
    exit 0
}

$persistent = [bool][int](Get-PolicyValue -Name 'MapPersistent' -Default ([int]$Defaults.Persistent))
$retryCount = [int](Get-PolicyValue -Name 'RetryCount' -Default $Defaults.RetryCount)
$retryDelay = [int](Get-PolicyValue -Name 'RetryDelaySec' -Default $Defaults.RetryDelaySec)
$mappings   = @(Get-DriveMappings)
$net        = New-Object -ComObject WScript.Network
$done       = [System.Collections.Generic.List[string]]::new()   # für das Ergebnisfenster
$skipped    = [System.Collections.Generic.List[string]]::new()
$removed    = [System.Collections.Generic.List[string]]::new()
$connected  = @{}                                                # Buchstabe -> Pfad, in diesem Lauf verbunden

# ---------------------------------------------------------------------------
# Nicht mehr konfigurierte Laufwerke trennen
# Nur Buchstaben aus der Statusdatei, und nur wenn sie noch auf den gemerkten
# Pfad zeigen. Vom Benutzer selbst verbundene Laufwerke bleiben unberührt.
# ---------------------------------------------------------------------------
$managed    = Get-ManagedState
$configured = @{}
foreach ($m in $mappings) { $configured[$m.Letter] = $true }
$current    = Get-CurrentMappings

foreach ($letter in @($managed.Keys)) {
    if ($configured.ContainsKey($letter)) { continue }
    $drive = "$($letter):"
    $was   = $managed[$letter]
    if ($current.ContainsKey($letter) -and $current[$letter].TrimEnd('\') -ieq $was) {
        try {
            $net.RemoveNetworkDrive($drive, $true, $true)
            Write-Log "$drive -> $was ist nicht mehr konfiguriert, getrennt."
            $removed.Add("$drive  $was")
            $managed.Remove($letter)
        }
        catch {
            # bleibt in der Statusdatei, nächster Lauf versucht es erneut
            Write-Log "$drive -> $was ist nicht mehr konfiguriert, Trennen fehlgeschlagen: $($_.Exception.Message)" 'ERROR'
        }
    }
    else {
        Write-Log "$drive ist nicht mehr konfiguriert und nicht mehr mit $was verbunden, nichts zu trennen."
        $managed.Remove($letter)
    }
}

if ($mappings.Count -eq 0) {
    Save-ManagedState $managed
    Write-Log 'Keine Laufwerkszuordnungen konfiguriert.' 'WARN'
    $msg = "Es sind keine Netzlaufwerke konfiguriert.`nBitte an die IT wenden, falls Laufwerke fehlen."
    if ($removed.Count -gt 0) { $msg = "Getrennt (nicht mehr konfiguriert):`n  " + ($removed -join "`n  ") + "`n`n" + $msg }
    Show-Result $msg -IsError
    exit 0
}

Write-Log "Start: $($mappings.Count) Zuordnung(en), Persistent=$persistent, Benutzer=$env:USERNAME"
$pending = [System.Collections.Generic.List[object]]::new()
$mappings | ForEach-Object { $pending.Add($_) }

for ($attempt = 1; $attempt -le $retryCount -and $pending.Count -gt 0; $attempt++) {
    $current = Get-CurrentMappings

    foreach ($m in @($pending)) {
        $path = [Environment]::ExpandEnvironmentVariables($m.Path).TrimEnd('\')
        $drive = "$($m.Letter):"

        # Bereits korrekt verbunden?
        if ($current.ContainsKey($m.Letter) -and $current[$m.Letter].TrimEnd('\') -ieq $path) {
            Write-Log "$drive ist bereits mit $path verbunden."
            $done.Add("$drive  $path")
            $connected[$m.Letter] = $path
            [void]$pending.Remove($m)
            continue
        }

        $server = ($path -replace '^\\\\', '').Split('\')[0]
        if (-not (Test-SmbReachable -Server $server)) {
            Write-Log "Versuch $attempt/${retryCount}: $server (445) nicht erreichbar, $drive wird später erneut versucht." 'WARN'
            continue
        }

        try {
            # Nur den eigenen Buchstaben trennen, wenn er auf ein anderes Ziel zeigt
            if ($current.ContainsKey($m.Letter)) {
                Write-Log "$drive zeigt auf $($current[$m.Letter]), wird getrennt."
                $net.RemoveNetworkDrive($drive, $true, $true)
            }
            elseif (Test-Path "$drive\") {
                Write-Log "$drive ist durch ein lokales Laufwerk belegt, übersprungen." 'ERROR'
                $skipped.Add("$drive  durch ein lokales Laufwerk belegt")
                [void]$pending.Remove($m)
                continue
            }

            # Anmeldung mit den Windows-Anmeldedaten des Benutzers (Kerberos/SSO)
            $net.MapNetworkDrive($drive, $path, $persistent)
            Write-Log "$drive -> $path verbunden."
            $done.Add("$drive  $path")
            $connected[$m.Letter] = $path
            [void]$pending.Remove($m)
        }
        catch {
            Write-Log "Fehler beim Verbinden von $drive -> ${path}: $($_.Exception.Message)" 'ERROR'
        }
    }

    if ($pending.Count -gt 0 -and $attempt -lt $retryCount) { Start-Sleep -Seconds $retryDelay }
}

foreach ($m in $pending) { $skipped.Add("$($m.Letter):  Server nicht erreichbar oder Fehler") }

# Statusdatei: in diesem Lauf verbundene Laufwerke merken. Konfigurierte, aber
# gerade nicht erreichbare Laufwerke behalten ihren bisherigen Eintrag.
foreach ($letter in $connected.Keys) { $managed[$letter] = $connected[$letter] }
Save-ManagedState $managed

$msg = ''
if ($removed.Count -gt 0) { $msg += "Getrennt (nicht mehr konfiguriert):`n  " + ($removed -join "`n  ") + "`n`n" }
if ($done.Count -gt 0)    { $msg += "Verbunden:`n  " + ($done -join "`n  ") + "`n`n" }
if ($skipped.Count -gt 0) { $msg += "Nicht verbunden:`n  " + ($skipped -join "`n  ") + "`n`nIm Büro oder per VPN erneut versuchen. Log: $LogFile" }

if ($pending.Count -gt 0) {
    Write-Log "Nicht verbunden: $(($pending | ForEach-Object { $_.Letter + ':' }) -join ', ')" 'ERROR'
    Show-Result $msg.Trim() -IsError
    exit 1
}
Write-Log 'Fertig.'
Show-Result $msg.Trim() -IsError:($skipped.Count -gt 0)
exit 0
