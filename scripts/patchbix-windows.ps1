#Requires -Version 5.1
<#
.SYNOPSIS
    Checks pending Windows updates and sends the result to Zabbix with zabbix_sender,
    to the OS independent template 'PatchBix - Patch management all OS'.

.DESCRIPTION
    Uses the Windows Update Agent API. Sends the same keys (patch.*) as patchbix-linux.sh on Linux:
      patch.updates.all / security / critical / bugfix / enhancement / definition / servicepacks /
                    updaterollups / drivers / upgrades / kernel / held (hidden updates)
      patch.updates.severity.critical / important / moderate / low (MSRC severity)
      patch.updates.list, patch.history (recent update history, like a log)
      patch.reboot.required, patch.reboot.reason, patch.lastboot
      patch.lastupdate.timestamp, patch.lastupdate.patchday
      patch.os, patch.os.name, patch.os.version, patch.script.version, patch.source (Windows Update / WSUS <server>), patch.source.available
      patch.service.startup, patch.autoupdate (0-4), patch.autoupdate.detail, patch.autoupdate.config
      patch.check.timestamp, patch.check.duration, patch.check.result
    Values that don't exist on Windows (kernel) are sent as 0.

    Run it:
    - from Task Scheduler as SYSTEM, for example every 3 hours, or
    - from the Zabbix agent (item "Patch - Run update check", system.run).

.PARAMETER SenderPath
    Path to zabbix_sender.exe

.PARAMETER ConfigPath
    Zabbix agent config. zabbix_sender takes Hostname and ServerActive from it.

.PARAMETER ZabbixServer
    Optional: Zabbix server / proxy address (instead of ServerActive from the config).

.PARAMETER HostName
    Optional: host name in Zabbix (instead of Hostname from the config). When the config has no
    Hostname (for example HostnameItem=system.hostname), the computer name is used.

.PARAMETER HistoryLines
    Number of lines in the update history item (default 50).

.PARAMETER IncludeDefinitionHistory
    Include definition updates (Microsoft Defender) in the update history and in the last update
    date. They are installed several times a day, so they are left out by default.
    Microsoft Store app updates (for example 9NRZT3Q9R3DL-Microsoft.WindowsAppRuntime) are always left out,
    they are not Windows updates.

.PARAMETER PatchConfig
    Patch settings of the host (default: patchbix.conf in the folder of the agent config).
    The same file format as on Linux:
      MAINTENANCE_WINDOW="crit+sec * 02:00-03:00, * 6 03:00-06:00"
                    when and which updates this script installs itself (-AutoUpdate task):
                    "[<types>] <day> <HH:MM>-<HH:MM>", several separated by commas; types: * or all = all
                    updates (also without types), crit = critical (classification Critical Updates or MSRC
                    severity Critical), sec = security, def = definitions, kernel = Linux only, several joined
                    with +; day: 1-7 = Mon-Sun or Mon..Sun, 1-5, *, 2.3 = 2nd Wednesday, several days
                    joined with + (Tue+Thu = Tuesday and Thursday).
                    The automatic updates need a window and AUTO_UPDATE="true".
      EXCLUDE="KB5034441, Preview"              updates that are not installed (KB number or a part of the title)
      REBOOT="true"                             reboot after updates when needed (false = report only)
      AUTO_UPDATE="true"                        the automatic updates in the window on (default false: the
                                                windows can be set first and turned on later, host by host)
      UPDATE_PACKAGE="KB5143580, KB5137282"     urgent update of these KB numbers: the next -AutoUpdate (task every
                                                15 min) installs them once per value (also outside the window, also
                                                without AUTO_UPDATE and EXCLUDE); KB numbers not offered to the host
                                                (installed, or for another Windows version) are reported. Names that
                                                are not KB numbers are Linux packages and are ignored, so one value
                                                can serve all hosts. To run the same value again, clear it first.
      UPDATE_REBOOT="false"                     reboot after UPDATE_PACKAGE when needed: true = right away, false =
                                                in the maintenance window where the updates run, after them (default;
                                                without AUTO_UPDATE when it opens; never = only report it)
    They are sent to Zabbix (patch.maintenance.*, patch.exclude, patch.updates.excluded,
    patch.reboot.allowed, patch.autoupdate.config) and read by the install job (Ansible) with -ShowConfig.

.PARAMETER ShowConfig
    Print the patch settings as JSON (window active now, next window, exclusions, reboot, auto update)
    and exit. Nothing is checked or sent.

.PARAMETER Update
    Install the updates now (Windows Update: security, critical, update rollups, definitions, updates;
    without EXCLUDE), only in an open maintenance window and only its update types (-Force: all updates,
    also outside a window), send the result to
    Zabbix (patch.install.*), reboot when needed and REBOOT="true", then check.

.PARAMETER AutoUpdate
    For the scheduled task (every 15 min): in an open maintenance window does -Update once per window
    (its update types), otherwise exits right away (log: C:\ProgramData\patchbix\update.log).

.PARAMETER Force
    With -Update: install all updates, also outside a maintenance window.

.PARAMETER UpdatePackage
    Install only these updates now: KB numbers, comma separated ("KB5143580, KB5137282"), also outside a
    maintenance window and also when they are in EXCLUDE (urgent fix, like UPDATE_PACKAGE). KB numbers that
    Windows Update doesn't offer to the host are reported. The result goes to patch.install.*, then the check
    runs. Reboot when needed: -Reboot / UPDATE_REBOOT.

.PARAMETER Reboot
    With -UpdatePackage: true = reboot right away when needed, false = in the next maintenance window (after
    its update run, -AutoUpdate), never = only report it (default: UPDATE_REBOOT).

.PARAMETER ResendInstall
    Send the result of the last install run to Zabbix again, with the time of the run
    (saved in C:\ProgramData\patchbix\install-result.json). For a result that Zabbix didn't keep, for
    example when the host was in a Zabbix maintenance "No data collection" during the install run -
    Zabbix confirms such values as processed and drops them.

.PARAMETER ZabbixConfig
    For the Zabbix agent (UserParameter patch.config): "<window>|<auto update>|<exclude>|<reboot>|<update
    package>|<update reboot>", the values of the host macros {$PATCH.CONF.WINDOW}, {$PATCH.CONF.AUTO_UPDATE},
    {$PATCH.CONF.EXCLUDE}, {$PATCH.CONF.REBOOT}, {$PATCH.CONF.UPDATE_PACKAGE}, {$PATCH.CONF.UPDATE_REBOOT}. The set (non empty) ones are validated and written to
    patchbix-from-zbx-host-macro.cache next to patchbix.conf (only when they changed); its keys win over
    patchbix.conf, which is never changed from Zabbix. Prints OK / ERROR for the item.
    The agent forbids * " ' $ ; | # and other characters in the values, so: window all = all update types
    and 1-7 = every day (instead of *), "none" = no window (no automatic updates); exclude % = wildcard,
    "none" = nothing excluded.

.PARAMETER SendConfig
    Send only the patch settings to Zabbix (started by -ZabbixConfig in the background after a change of
    the host macros, so the dashboards show it right away).

.PARAMETER InstallAgentConfig
    For the setup (administrator): UserParameter patch.config in a file of the agent Include folder
    (the main config gets an Include only when it has none), the macro file, restart of the agent
    service; when the service doesn't run afterwards, the changes are undone.

.EXAMPLE
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File patchbix-windows.ps1

.NOTES
    Author : Dusan Priechodsky
    Source : https://github.com/DuprTECH/PatchBix-Zabbix-Patch-Management-Windows-Linux
    Contact: info@duprtech.sk
    License: MIT
#>
param(
    [string]$SenderPath   = "C:\Program Files\Zabbix Agent 2\zabbix_sender.exe",
    [string]$ConfigPath   = "C:\Program Files\Zabbix Agent 2\zabbix_agent2.conf",
    [string]$ZabbixServer = "",
    [string]$HostName     = "",
    [int]$HistoryLines    = 50,
    [switch]$IncludeDefinitionHistory,
    [string]$PatchConfig  = "",
    [switch]$ShowConfig,
    [switch]$Update,
    [switch]$AutoUpdate,
    [switch]$Force,
    [string]$UpdatePackage,
    [string]$Reboot,
    [switch]$ResendInstall,
    [string]$ZabbixConfig,
    [switch]$InstallAgentConfig,
    [switch]$SendConfig
)

$start = Get-Date

# Version of this script (item patch.script.version), YY.MM.DD[.n] (.n = another change the same day) - change it with every change of the script
$ScriptVersion = '26.12.14'

# Update classification IDs (language independent)
$Classifications = @{
    "e6cf1350-c01b-414d-a61f-263d14d133b4" = "critical"
    "0fa1201d-4330-4fa8-8ae9-b877473b6441" = "security"
    "e0789628-ce08-4437-be74-2495b842f43b" = "definition"
    "68c5b0a3-d1a6-4553-ae49-01d3a7827828" = "servicepacks"
    "28bc880e-0592-4cbf-8f95-c79b17911d5f" = "updaterollups"
    "cd5ffd1e-e932-4e3a-bf74-18bf0b1bbd83" = "bugfix"        # Updates
    "b54e7d24-7add-428f-8b75-90a396fa584f" = "enhancement"   # Feature Packs
    "ebfc1fc5-71a4-4f7b-9aca-3b9a503104a0" = "drivers"
    "3689bdc8-b205-4af4-8d4a-a63924c5e9d5" = "upgrades"      # feature updates (new Windows version)
}
$DefinitionId = "e0789628-ce08-4437-be74-2495b842f43b"

function Send-ToZabbix {
    param([string[]]$SenderArgs)
    $base = @()
    if ($ConfigPath -and (Test-Path $ConfigPath)) { $base += @("-c", $ConfigPath) }
    if ($ZabbixServer) { $base += @("-z", $ZabbixServer) }
    if ($HostName)     { $base += @("-s", $HostName) }
    & $SenderPath @base @SenderArgs
}

# Host name: zabbix_sender takes Hostname from the agent config, but it can't resolve
# HostnameItem (for example HostnameItem=system.hostname). Without Hostname in the config
# (or its Include files) send the name of system.hostname, that is the computer name.
if (-not $HostName -and $ConfigPath -and (Test-Path $ConfigPath)) {
    $confFiles = @($ConfigPath)
    foreach ($m in (Select-String -Path $ConfigPath -Pattern '^Include=(.+)$')) {
        $inc = $m.Matches[0].Groups[1].Value.Trim()
        if (Test-Path $inc -PathType Container) { $inc = Join-Path $inc '*' }
        $confFiles += @(Get-ChildItem $inc -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    }
    if (-not (Select-String -Path $confFiles -Pattern '^Hostname=' -Quiet)) { $HostName = $env:COMPUTERNAME }
}

function ConvertTo-Epoch([datetime]$Date) {
    ([DateTimeOffset]$Date.ToUniversalTime()).ToUnixTimeSeconds()
}

# Patch day, for example 2.Tue (2nd Tuesday of the month)
function Get-PatchDay([datetime]$Date) {
    "{0}.{1}" -f ([Math]::Floor(($Date.Day - 1) / 7) + 1), $Date.DayOfWeek.ToString().Substring(0, 3)
}

# Quoted value for the zabbix_sender input file
function Q([string]$Value) { '"' + ($Value -replace '\\', '\\' -replace '"', "'") + '"' }

# Windows PowerShell 5.1 doesn't escape double quotes in native arguments, so replace them
function Clean([string]$Value) { $Value -replace '"', "'" }

# Definition update (Microsoft Defender, ...): by the category, or by the title - the entries of the update
# history usually have no categories
function Test-Definition($Entry) {
    try { foreach ($c in $Entry.Categories) { if ("$($c.CategoryID)".ToLower() -eq $DefinitionId) { return $true } } } catch {}
    "$($Entry.Title)" -match 'Security Intelligence Update|Definition Update|KB2267602|KB915597'
}

# Microsoft Store app update in the update history (installed by the Store, not a Windows update):
# by the client application, or by the title <Store product ID>-<package name>
function Test-StoreApp($Entry) {
    "$($Entry.ClientApplicationID)" -match 'Store' -or "$($Entry.Title)" -match '^[0-9A-Z]{12}-[\w.]+$'
}

# ---------------- Patch settings (patchbix.conf) ----------------
if (-not $PatchConfig) {
    $dir = if ($ConfigPath) { Split-Path $ConfigPath -Parent } else { "" }
    if (-not $dir) { $dir = "C:\Program Files\Zabbix Agent 2" }
    $PatchConfig = Join-Path $dir 'patchbix.conf'
    # Older versions (zbx-patch-windows.ps1): the settings and the macro / state files are moved to the
    # PatchBix names (only when the new one doesn't exist yet)
    foreach ($pair in @(@('zbx-patch.conf', 'patchbix.conf'), @('zbx-patch-from-zbx-host-macro.cache', 'patchbix-from-zbx-host-macro.cache'),
                        @('zbx-patch-autoupdate.cache', 'patchbix-autoupdate.cache'))) {
        $old = Join-Path $dir $pair[0]; $new = Join-Path $dir $pair[1]
        if ((Test-Path $old) -and -not (Test-Path $new)) { try { Move-Item $old $new -ErrorAction Stop } catch {} }
    }
}

# Settings from the Zabbix host macros {$PATCH.CONF.*}, written by the agent (-ZabbixConfig);
# a key set there wins over patchbix.conf
$PatchConfigMacro = Join-Path (Split-Path $PatchConfig -Parent) 'patchbix-from-zbx-host-macro.cache'
# How the host updates without the patch settings (OS, Azure Update Manager, SCCM), saved by the full check
$AutoStatePath = Join-Path (Split-Path $PatchConfig -Parent) 'patchbix-autoupdate.cache'

# KEY="value" (also 'value' or value # comment); the last one wins, the macro file last
function Read-PatchConf([string]$Path) {
    $c = [ordered]@{}
    if (-not (Test-Path $Path)) { return $c }
    foreach ($line in Get-Content $Path) {
        if ($line -notmatch '^\s*([A-Za-z_]+)\s*=\s*(.*)$') { continue }
        $key = $Matches[1].ToUpper(); $v = $Matches[2]
        if ($v -match '^"([^"]*)"') { $v = $Matches[1] }
        elseif ($v -match "^'([^']*)'") { $v = $Matches[1] }
        else { $v = $v -replace '#.*$', '' }
        $c[$key] = $v.Trim()
    }
    $c
}
$confFile  = Read-PatchConf $PatchConfig
$confMacro = Read-PatchConf $PatchConfigMacro
$conf = [ordered]@{}
foreach ($k in $confFile.Keys)  { $conf[$k] = $confFile[$k] }
foreach ($k in $confMacro.Keys) { $conf[$k] = $confMacro[$k] }
$macroKeys = (@($confMacro.Keys) | Sort-Object) -join ', '
$maintWindow   = "$($conf['MAINTENANCE_WINDOW'])"
$excludeText   = "$($conf['EXCLUDE'])"
$exclude       = @($excludeText -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$rebootAllowed = if ("$($conf['REBOOT'])" -match '^(no|false|0|off)$') { 0 } else { 1 }
# Automatic updates: the script installs the update types of the maintenance window itself in it (-AutoUpdate
# task) only with a window and AUTO_UPDATE="true" (default false) - the windows can be set first and the
# automatic updates turned on later, host by host
$autoUpdateOn  = "$($conf['AUTO_UPDATE'])" -match '^(yes|true|1|on)$'
$autoInstall   = if ($maintWindow -and $autoUpdateOn) { 1 } else { 0 }

# Reboot of the urgent update: now (true), window (false, default - in the maintenance window, after its
# updates) or no (never - only report it); $null = invalid
function ConvertTo-RebootMode([string]$Value) {
    switch -Regex ($Value.Trim().ToLower()) {
        '^(yes|true|1|on|now)$'       { return 'now' }
        '^(|no|false|0|off|window)$'  { return 'window' }
        '^never$'                     { return 'no' }
    }
    $null
}
# KB numbers of a value (KB5034441, normalized, unique); other names (Linux packages) are left out
function Get-KbList([string]$Value) {
    @($Value -split '[,\s]+' | Where-Object { $_ -match '^KB\d+$' } | ForEach-Object { $_.ToUpper() } | Select-Object -Unique)
}
# Urgent update (UPDATE_PACKAGE, done by -AutoUpdate once per value): on Windows the KB numbers in it, the
# other names are Linux packages - one value (for example a template macro) can serve all hosts
$updatePackageText = "$($conf['UPDATE_PACKAGE'])".Trim()
$updateKbs    = Get-KbList $updatePackageText
$updateReboot = ConvertTo-RebootMode "$($conf['UPDATE_REBOOT'])"
if (-not $updateReboot) { $updateReboot = 'window' }

# The settings that are set, each with its source: [S] = Zabbix host macro, [C] = patchbix.conf (the item
# preprocessing shows them as symbols); empty = nothing set - no automatic updates
# (item patch.config.override, column Config of the dashboards)
$configParts = @()
foreach ($s in @(
        @('MAINTENANCE_WINDOW', 'window', $(if ($maintWindow) { $maintWindow } else { 'none (no automatic updates)' })),
        @('AUTO_UPDATE', 'auto update', $(if ($autoUpdateOn) { 'true' + $(if (-not $maintWindow) { ' (no window - nothing is installed)' }) } else { 'false' })),
        @('EXCLUDE', 'exclude', $(if ($excludeText) { $excludeText } else { '-' })),
        @('REBOOT', 'reboot', $(if ($rebootAllowed) { 'true' } else { 'false' })),
        @('UPDATE_PACKAGE', 'update package', $(if ($updateKbs.Count) { $updateKbs -join ', ' } elseif ($updatePackageText) { "$updatePackageText (no KB numbers - nothing on Windows)" } else { '-' })),
        @('UPDATE_REBOOT', 'update reboot', $(switch ($updateReboot) { 'now' { 'true (right away)' } 'window' { 'false (in the maintenance window)' } default { 'never' } })))) {
    if (-not $s[2]) { continue }
    if ($confMacro.Contains($s[0])) { $configParts += "[S] $($s[1]): $($s[2])" }
    elseif ($confFile.Contains($s[0])) { $configParts += "[C] $($s[1]): $($s[2])" }
}
$configSummary = $configParts -join ', '

# Update excluded by EXCLUDE: KB number, or a part of the title (wildcards allowed)
function Test-Excluded([string]$Title, [string]$Kb) {
    foreach ($p in $exclude) { if ($Kb -eq $p -or $Title -like "*$p*") { return $true } }
    return $false
}

# Update types of a window: * or all = all updates, crit = critical (classification Critical Updates or
# MSRC severity Critical), sec = security, def = definitions, kernel = Linux only (nothing on Windows);
# several joined with +, for example crit+def. Returns the normalized types or $null when invalid.
function ConvertTo-UpdateTypes([string]$Spec) {
    $out = @()
    foreach ($t in ($Spec.ToLower() -split '\+')) {
        if ($t -in '*', 'all') { return '*' }
        if ($t -notin 'crit', 'sec', 'kernel', 'def') { return $null }
        if ($out -notcontains $t) { $out += $t }
    }
    if ($out.Count) { $out -join '+' } else { $null }
}

# Maintenance window "[<types>] <day> <HH:MM>-<HH:MM>, ..." - without types = all updates; day: 3 or Wed
# (1 = Monday ... 7 = Sunday), a range 1-5 / Mon-Fri, * (every day), 2.3 / 2.Wed (2nd Wednesday of the
# month), several joined with + (Tue+Thu); an end lower than the start = the next day. types = update types of the open window(s)
function Get-Maintenance([string]$Spec) {
    $r = @{ active = $false; start = $null; next = $null; error = ''; types = '' }
    if (-not $Spec) { return $r }
    $days = 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'
    function DayNum($n) {
        if ($n -match '^[1-7]$') { return [int]$n }
        for ($i = 0; $i -lt 7; $i++) { if ($days[$i] -eq $n) { return $i + 1 } }; 0
    }
    $wins = @()
    foreach ($w in ($Spec -split ',')) {
        $w = $w.Trim()
        if (-not $w) { continue }
        $ok = $w -match '^(?:(\S+)\s+)?(\S+)\s+(\d{1,2}):(\d{2})-(\d{1,2}):(\d{2})$'
        $types = '*'
        if ($ok) {
            if ($Matches[1]) { $types = ConvertTo-UpdateTypes $Matches[1]; $ok = [bool]$types }
            $d = $Matches[2]; $h1 = [int]$Matches[3]; $m1 = [int]$Matches[4]; $h2 = [int]$Matches[5]; $m2 = [int]$Matches[6]
            $ok = $ok -and $h1 -le 23 -and $h2 -le 23 -and $m1 -le 59 -and $m2 -le 59
        }
        # several days joined with + (Tue+Thu) = one window on each of them
        $parts = @()
        if ($ok) {
            foreach ($p in ($d -split '\+')) {
                $nth = 0; $from = 0; $to = 0
                if ($p -eq '*') { $from = 1; $to = 7 }
                elseif ($p -match '^([1-5])\.(\w+)$') { $nth = [int]$Matches[1]; $from = $to = DayNum $Matches[2] }
                elseif ($p -match '^(\w+)-(\w+)$') { $from = DayNum $Matches[1]; $to = DayNum $Matches[2] }
                elseif ($p) { $from = $to = DayNum $p }
                if (-not ($from -gt 0 -and $to -gt 0)) { $ok = $false; break }
                $parts += [pscustomobject]@{ nth = $nth; from = $from; to = $to; start = $h1 * 60 + $m1; end = $h2 * 60 + $m2; types = $types }
            }
        }
        if (-not $ok) {
            if (-not $r.error) { $r.error = "invalid maintenance window '$w'" }
            continue
        }
        $wins += $parts
    }
    $now = Get-Date
    for ($i = -1; $i -le 62; $i++) {
        $day = $now.Date.AddDays($i)
        if ($r.next -and $day -gt $r.next) { break }
        $dow = [int]$day.DayOfWeek; if ($dow -eq 0) { $dow = 7 }
        foreach ($w in $wins) {
            $match = if ($w.from -le $w.to) { $dow -ge $w.from -and $dow -le $w.to } else { $dow -ge $w.from -or $dow -le $w.to }
            if ($w.nth -and ([Math]::Floor(($day.Day - 1) / 7) + 1) -ne $w.nth) { $match = $false }
            if (-not $match) { continue }
            $s = $day.AddMinutes($w.start); $e = $day.AddMinutes($w.end)
            if ($e -le $s) { $e = $e.AddDays(1) }
            if ($now -ge $s -and $now -lt $e) {
                $r.active = $true
                if (-not $r.start -or $s -lt $r.start) { $r.start = $s }
                $r.types = ConvertTo-UpdateTypes ($(if ($r.types) { "$($r.types)+" }) + $w.types)
            }
            if ($s -gt $now -and (-not $r.next -or $s -lt $r.next)) { $r.next = $s }
        }
    }
    $r
}

# ---------------- Settings from the Zabbix host macros (-ZabbixConfig) ----------------
# Run by the Zabbix agent (UserParameter patch.config). Invalid values: nothing is written, "ERROR: ..."
function Set-MacroConfig([string]$Values) {
    $f = @($Values -split '\|') + @('', '', '', '', '', '')
    $w = $f[0].Trim(); $a = $f[1].Trim(); $e = $f[2].Trim(); $r = $f[3].Trim(); $up = $f[4].Trim(); $ur = $f[5].Trim()
    $keys = @(); $lines = @()
    if ($w) {
        if ($w -in 'none', 'any') { $w = '' }
        if ($w -notmatch '^[0-9A-Za-z .,:+\-]*$') { return "ERROR: invalid {`$PATCH.CONF.WINDOW} '$w'" }
        $err = (Get-Maintenance $w).error
        if ($err) { return "ERROR: {`$PATCH.CONF.WINDOW}: $err" }
        $keys += 'MAINTENANCE_WINDOW'; $lines += "MAINTENANCE_WINDOW=`"$w`""
    }
    if ($a) {
        if ($a -match '^(yes|true|1|on)$') { $a = 'true' }
        elseif ($a -match '^(no|false|0|off)$') { $a = 'false' }
        else { return "ERROR: invalid {`$PATCH.CONF.AUTO_UPDATE} '$a' (true / false)" }
        $keys += 'AUTO_UPDATE'; $lines += "AUTO_UPDATE=`"$a`""
    }
    if ($e) {
        if ($e -eq 'none') { $e = '' }
        if ($e -notmatch '^[0-9A-Za-z ._+:,%\-]*$') { return "ERROR: invalid {`$PATCH.CONF.EXCLUDE} '$e'" }
        $e = $e -replace '%', '*'
        $keys += 'EXCLUDE'; $lines += "EXCLUDE=`"$e`""
    }
    if ($r) {
        if ($r -match '^(yes|true|1|on)$') { $r = 'true' }
        elseif ($r -match '^(no|false|0|off)$') { $r = 'false' }
        else { return "ERROR: invalid {`$PATCH.CONF.REBOOT} '$r' (true / false)" }
        $keys += 'REBOOT'; $lines += "REBOOT=`"$r`""
    }
    if ($up -and $up -ne 'none') {
        if ($up -notmatch '^[0-9A-Za-z ._+:,%\-]*$') { return "ERROR: invalid {`$PATCH.CONF.UPDATE_PACKAGE} '$up'" }
        $up = $up -replace '%', '*'
        $keys += 'UPDATE_PACKAGE'; $lines += "UPDATE_PACKAGE=`"$up`""
    }
    if ($ur) {
        $um = ConvertTo-RebootMode $ur
        if (-not $um) { return "ERROR: invalid {`$PATCH.CONF.UPDATE_REBOOT} '$ur' (true = right away / false = in the maintenance window / never)" }
        $ur = @{ now = 'true'; window = 'false'; no = 'never' }[$um]
        $keys += 'UPDATE_REBOOT'; $lines += "UPDATE_REBOOT=`"$ur`""
    }
    $content = @(
        '# patchbix-from-zbx-host-macro.cache - written by the Zabbix agent from the host macros {$PATCH.CONF.*}'
        '# (item patch.config, patchbix-windows.ps1 -ZabbixConfig). Don''t edit it: it is overwritten when a macro'
        '# changes. The keys here win over patchbix.conf; an empty macro leaves patchbix.conf in effect.'
    ) + $lines
    $summary = if ($keys.Count) { $keys -join ', ' } else { 'no host macros set' }
    if ((Test-Path $PatchConfigMacro) -and ((@(Get-Content $PatchConfigMacro) -join "`n") -eq ($content -join "`n"))) {
        return "OK, unchanged: $summary"
    }
    try { Set-Content -Path $PatchConfigMacro -Value $content -Encoding ASCII -ErrorAction Stop }
    catch { return "ERROR: writing $PatchConfigMacro failed: $($_.Exception.Message)" }
    # Show the new settings in Zabbix right away (the full check runs every 12 h) - in the background,
    # so the agent doesn't wait
    try {
        $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-ConfigPath', "`"$ConfigPath`"",
               '-PatchConfig', "`"$PatchConfig`"", '-SendConfig')
        Start-Process -FilePath 'powershell.exe' -ArgumentList $a -WindowStyle Hidden
    } catch {}
    "OK, written: $summary"
}
if ($PSBoundParameters.ContainsKey('ZabbixConfig')) { Set-MacroConfig $ZabbixConfig; exit 0 }

# State of the automatic runs: C:\ProgramData\patchbix
$stateDir    = Join-Path $env:ProgramData 'patchbix'
$stamp       = Join-Path $stateDir 'last-auto-update'
# UPDATE_PACKAGE done for this value / reboot left for the next maintenance window (UPDATE_REBOOT false)
$pkgStamp    = Join-Path $stateDir 'last-update-package'
$rebootStamp = Join-Path $stateDir 'reboot-in-window'

# A reboot left for the maintenance window that is still due (the host didn't reboot since); an old one is removed
function Test-RebootStamp {
    if (-not (Test-Path $rebootStamp)) { return $false }
    $boot = $null; try { $boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime } catch {}
    if (-not $boot -or (Get-Item $rebootStamp).LastWriteTime -gt $boot) { return $true }
    Remove-Item $rebootStamp -Force -ErrorAction SilentlyContinue
    $false
}

# Urgent update for the dashboards: the KB numbers, the reboot (2 right away, 1 in the maintenance window,
# 0 never) and the reboot left for the maintenance window (start of the window, 0 = none)
function Get-UpdateItemLines($m) {
    $s = 0
    if (Test-RebootStamp) {
        $t = if ($m.active) { $m.start } else { $m.next }
        if ($t) { $s = ConvertTo-Epoch $t }
    }
    "- patch.update.package $(Q $(if ($updateKbs.Count) { $updateKbs -join ', ' } else { '-' }))"
    "- patch.update.reboot $(@{ now = 2; window = 1; no = 0 }[$updateReboot])"
    "- patch.reboot.scheduled $s"
}

# patch.autoupdate and its detail from the base (OS mode 0-2, Azure scheduled patching, SCCM software updates)
# and the patch settings: 0 disabled, 1 OS security, 2 OS all, 3 patch management, 4 OS + patch management,
# 5 Azure Update Manager, 6 Azure + patch management, 7 SCCM, 8 SCCM + patch management
function Get-AutoUpdate($base) {
    $mode = [int]$base.os; $detail = $base.osDetail
    if ($autoInstall) {
        $mode = if ($mode -gt 0) { 4 } else { 3 }
        $detail = "Patch management (maintenance window '$maintWindow'); $detail"
    }
    if ($base.azure) { $mode = if ($autoInstall) { 6 } else { 5 } }
    if ($base.azDetail) { $detail = "$($base.azDetail); $detail" }
    if ($base.sccm -and $mode -lt 5) { $mode = if ($autoInstall) { 8 } else { 7 } }
    if ($base.ccmDetail) { $detail = "$($base.ccmDetail); $detail" }
    $mode, $detail
}

# -SendConfig: only the patch settings (after a change of the host macros, by -ZabbixConfig)
if ($SendConfig) {
    if (-not (Test-Path $SenderPath) -and $ConfigPath) { $SenderPath = Join-Path (Split-Path $ConfigPath -Parent) 'zabbix_sender.exe' }
    $m = Get-Maintenance $maintWindow
    $lines = @(
        "- patch.autoupdate.config $autoInstall",
        "- patch.config.override $(Q $configSummary)",
        "- patch.reboot.allowed $rebootAllowed",
        "- patch.maintenance.window $(Q ($(if ($maintWindow) { $maintWindow } else { '-' }) + $(if ($m.error) { " ($($m.error))" })))",
        "- patch.exclude $(Q $(if ($excludeText.Trim()) { $excludeText.Trim() } else { '-' }))"
    )
    if ($m.next) { $lines += "- patch.maintenance.next $(ConvertTo-Epoch $m.next)" }
    $lines += Get-UpdateItemLines $m
    # Automatic updates with the new settings (the base from the last full check)
    if (Test-Path $AutoStatePath) {
        try {
            $mode, $detail = Get-AutoUpdate (Get-Content $AutoStatePath -Raw | ConvertFrom-Json)
            $lines += "- patch.autoupdate $mode", "- patch.autoupdate.detail $(Q $detail)"
        } catch {}
    }
    $tmp = [System.IO.Path]::GetTempFileName()
    try {
        [System.IO.File]::WriteAllLines($tmp, [string[]]$lines, (New-Object System.Text.UTF8Encoding $false))
        Send-ToZabbix -SenderArgs @("-i", $tmp)
    } finally {
        Remove-Item $tmp -ErrorAction SilentlyContinue
    }
    exit 0
}

# ---------------- -InstallAgentConfig (administrator, run by the setup) ----------------
function Install-AgentConfig {
    if (-not (Test-Path $ConfigPath)) { Write-Warning "Zabbix agent config not found: $ConfigPath - UserParameter not installed"; return 1 }
    $confDir = Split-Path $ConfigPath -Parent
    $agent2  = (Split-Path $ConfigPath -Leaf) -like '*agent2*'
    # Service of this agent: its command line has the config, otherwise by name
    $svc = Get-CimInstance Win32_Service -Filter "Name LIKE 'Zabbix Agent%'" -ErrorAction SilentlyContinue |
        Where-Object { $_.PathName -like "*$ConfigPath*" } | Select-Object -First 1
    if (-not $svc) {
        $name = if ($agent2) { 'Zabbix Agent 2' } else { 'Zabbix Agent' }
        $svc = Get-CimInstance Win32_Service -Filter "Name = '$name'" -ErrorAction SilentlyContinue
    }
    if (-not $svc) { Write-Warning 'Zabbix agent service not found - UserParameter not installed'; return 1 }
    # Include folder: the first absolute Include=<folder>\*.conf (not the agent 2 plugins), otherwise <config folder>\<agent>.d
    $incDir = $null
    foreach ($m in (Select-String -Path $ConfigPath -Pattern '^\s*Include\s*=\s*(.+?)\s*$')) {
        $inc = $m.Matches[0].Groups[1].Value
        if ($inc -notmatch '^[A-Za-z]:\\' -or $inc -like '*\plugins.d\*') { continue }
        if ($inc -like '*\`*.conf') { $incDir = Split-Path $inc -Parent; break }
        if (Test-Path $inc -PathType Container) { $incDir = $inc.TrimEnd('\'); break }
    }
    $changed = $false; $backup = $null
    if (-not $incDir) {
        $incDir = Join-Path $confDir $(if ($agent2) { 'zabbix_agent2.d' } else { 'zabbix_agentd.d' })
        $backup = "$ConfigPath.patchbix.bak"
        Copy-Item $ConfigPath $backup -Force
        Add-Content -Path $ConfigPath -Encoding ASCII -Value @('', '# Added by patchbix-windows.ps1 (UserParameter patch.config)', "Include=$incDir\*.conf")
        Write-Host "Include=$incDir\*.conf added to $ConfigPath"
        $changed = $true
    }
    New-Item -ItemType Directory -Force $incDir | Out-Null
    # Older versions (zbx-patch-windows.ps1): their UserParameter (the same key - the agent wouldn't start),
    # scheduled tasks and check script are removed
    $oldUp = Join-Path $incDir 'zbx-patch-userparameter.conf'
    if (Test-Path $oldUp) {
        Remove-Item $oldUp, "$oldUp.bak" -Force -ErrorAction SilentlyContinue
        Write-Host "Removed the UserParameter of the older version: $oldUp"
        $changed = $true
    }
    foreach ($t in 'Zabbix patch check', 'Zabbix patch auto update') {
        if (Get-ScheduledTask -TaskName $t -ErrorAction SilentlyContinue) {
            Unregister-ScheduledTask -TaskName $t -Confirm:$false -ErrorAction SilentlyContinue
            Write-Host "Removed the scheduled task of the older version: $t"
        }
    }
    $oldScript = Join-Path (Split-Path $PSCommandPath -Parent) 'zbx-patch-windows.ps1'
    if (Test-Path $oldScript) { Remove-Item $oldScript -Force -ErrorAction SilentlyContinue; Write-Host "Removed the check script of the older version: $oldScript" }
    $upFile = Join-Path $incDir 'patchbix-userparameter.conf'
    $content = @(
        '# Settings from the Zabbix host macros {$PATCH.CONF.*} - installed by patchbix-windows.ps1'
        "UserParameter=patch.config[*],powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -ConfigPath `"$ConfigPath`" -ZabbixConfig `"`$1|`$2|`$3|`$4|`$5|`$6`""
    )
    $upBackup = $null
    if (-not ((Test-Path $upFile) -and ((@(Get-Content $upFile) -join "`n") -eq ($content -join "`n")))) {
        if (Test-Path $upFile) { $upBackup = "$upFile.bak"; Copy-Item $upFile $upBackup -Force }
        Set-Content -Path $upFile -Value $content -Encoding ASCII
        Write-Host "UserParameter patch.config: $upFile"
        $changed = $true
    }
    if (-not (Test-Path $PatchConfigMacro)) {
        Set-Content -Path $PatchConfigMacro -Encoding ASCII -Value '# patchbix-from-zbx-host-macro.cache - written by the Zabbix agent from the host macros {$PATCH.CONF.*}'
    }
    Write-Host "Settings from the host macros: $PatchConfigMacro"
    if (-not $changed) { Write-Host 'Agent config unchanged'; return 0 }
    # Restart the agent; when it doesn't run afterwards, undo the changes
    function Restart-Agent {
        try { Restart-Service -Name $svc.Name -Force -ErrorAction Stop } catch {}
        Start-Sleep -Seconds 3
        (Get-Service -Name $svc.Name).Status -eq 'Running'
    }
    if (Restart-Agent) {
        Write-Host "Agent restarted: $($svc.Name)"
        foreach ($b in $upBackup, $backup) { if ($b) { Remove-Item $b -Force -ErrorAction SilentlyContinue } }
        return 0
    }
    Write-Warning "$($svc.Name) doesn't run after the restart - the changes are undone"
    if ($upBackup) { Move-Item $upBackup $upFile -Force } else { Remove-Item $upFile -Force -ErrorAction SilentlyContinue }
    if ($backup) { Move-Item $backup $ConfigPath -Force }
    if (-not (Restart-Agent)) { Write-Warning "$($svc.Name) doesn't run even after undoing the changes - check it" }
    return 1
}
if ($InstallAgentConfig) { exit (Install-AgentConfig | Select-Object -Last 1) }

$maint = Get-Maintenance $maintWindow

if ($ShowConfig) {
    [pscustomobject]@{
        config             = $PatchConfig
        config_found       = [bool](Test-Path $PatchConfig)
        maintenance_window = $maintWindow
        maintenance_active = $maint.active
        maintenance_next   = if ($maint.next) { ConvertTo-Epoch $maint.next } else { $null }
        maintenance_error  = $maint.error
        exclude            = $exclude
        reboot_allowed     = [bool]$rebootAllowed
        auto_update        = [bool]$autoInstall
        auto_update_set    = [bool]$autoUpdateOn
        maintenance_types  = $maint.types
        update_package     = $updateKbs -join ', '
        update_reboot      = $updateReboot
        macro_config       = $PatchConfigMacro
        macro_keys         = $macroKeys
        config_summary     = $configSummary
    } | ConvertTo-Json -Compress
    exit 0
}

# Older versions: C:\ProgramData\zbx-patch
$oldStateDir = Join-Path $env:ProgramData 'zbx-patch'
if ((Test-Path $oldStateDir) -and -not (Test-Path $stateDir)) { try { Move-Item $oldStateDir $stateDir -ErrorAction Stop } catch {} }
$logFile  = $null
function Get-AutoStamp { $v = 0; try { $v = [long](Get-Content $stamp -ErrorAction Stop | Select-Object -First 1) } catch {}; $v }

# -UpdatePackage: only these KB numbers now (urgent fix), reboot by -Reboot or UPDATE_REBOOT
$kbRun = $false; $pendingReboot = $false
if ($PSBoundParameters.ContainsKey('UpdatePackage')) {
    $updateKbs = Get-KbList $UpdatePackage
    if (-not $updateKbs.Count) { Write-Warning "-UpdatePackage: no KB numbers in '$UpdatePackage' (KB5034441, comma separated)"; exit 1 }
    if ($Reboot) {
        $updateReboot = ConvertTo-RebootMode $Reboot
        if (-not $updateReboot) { Write-Warning '-Reboot true|false|never'; exit 1 }
    }
    $kbRun = $true; $Update = $true
}

if ($AutoUpdate) {
    # 1. Urgent update (UPDATE_PACKAGE, {$PATCH.CONF.UPDATE_PACKAGE}): its KB numbers right away, once per value,
    #    also outside the window and without AUTO_UPDATE; a cleared value can be set again
    $kbValue = $updateKbs -join ', '
    $lastKb  = ''; try { $lastKb = "$(Get-Content $pkgStamp -ErrorAction Stop | Select-Object -First 1)".Trim() } catch {}
    if (-not $kbValue) {
        Remove-Item $pkgStamp -Force -ErrorAction SilentlyContinue
    } elseif ($lastKb -ne $kbValue) {
        New-Item -ItemType Directory -Force $stateDir | Out-Null
        Set-Content -Path $pkgStamp -Value $kbValue
        $logFile = Join-Path $stateDir 'update.log'
        Start-Transcript -Path $logFile -Append | Out-Null
        Write-Output ("=== {0:yyyy-MM-dd HH:mm} update of '{1}' (UPDATE_PACKAGE), reboot: {2}" -f (Get-Date), $kbValue,
            @{ now = 'right away'; window = 'in the maintenance window'; no = 'never' }[$updateReboot])
        $kbRun = $true; $Update = $true
    }
}
if ($AutoUpdate -and -not $kbRun) {
    # 2. A reboot left for the maintenance window (UPDATE_REBOOT false): in the window where the updates run,
    #    after them - with the automatic updates once after the update run of the window, without them when
    #    the window opens (not when the host rebooted meanwhile)
    if (Test-RebootStamp) {
        if ($maint.active -and $autoInstall -and (Get-AutoStamp) -lt (ConvertTo-Epoch $maint.start)) {
            $pendingReboot = $true   # the update run below reboots after the updates
        } elseif ($maint.active) {
            Remove-Item $rebootStamp -Force -ErrorAction SilentlyContinue
            $logFile = Join-Path $stateDir 'update.log'
            Start-Transcript -Path $logFile -Append | Out-Null
            Write-Output ("=== {0:yyyy-MM-dd HH:mm} reboot in the maintenance window '{1}' (after the urgent update)" -f (Get-Date), $maintWindow)
            shutdown.exe /r /t 120 /c "Reboot in the maintenance window (patchbix-windows.ps1)"
            if ($LASTEXITCODE -eq 0) {
                Send-ToZabbix -SenderArgs @('-k', 'patch.reboot.required', '-o', 0) | Out-Null
                Send-ToZabbix -SenderArgs @('-k', 'patch.reboot.scheduled', '-o', 0) | Out-Null
                Write-Output 'Rebooting in 2 minutes (cancel: shutdown /a).'
            } else {
                Write-Warning 'The reboot failed (shutdown /r), reboot the host by hand'
            }
            Stop-Transcript | Out-Null
            exit 0
        }
    }
    # 3. Automatic updates in the maintenance window
    if (-not ($autoInstall -and $maint.active)) { exit 0 }
    if ((Get-AutoStamp) -ge (ConvertTo-Epoch $maint.start)) { exit 0 }
    New-Item -ItemType Directory -Force $stateDir | Out-Null
    Set-Content -Path $stamp -Value (ConvertTo-Epoch (Get-Date))
    $logFile = Join-Path $stateDir 'update.log'
    Start-Transcript -Path $logFile -Append | Out-Null
    Write-Output ("=== {0:yyyy-MM-dd HH:mm} automatic update in the maintenance window '{1}'" -f (Get-Date), $maintWindow)
    $Update = $true
}
if ($maint.error) { Write-Warning "${PatchConfig}: $($maint.error)" }

# One run at a time (the check, the update and the scheduled tasks can overlap)
$mutex = New-Object System.Threading.Mutex($false, 'Global\patchbix-windows')
try { [void]$mutex.WaitOne([TimeSpan]::FromMinutes(30)) } catch [System.Threading.AbandonedMutexException] {}

# Pending reboot: Windows Update or Component Based Servicing (used by the install and by the check)
function Get-RebootReasons {
    $r = @()
    try {
        if ((New-Object -ComObject Microsoft.Update.SystemInfo).RebootRequired) { $r += "Windows Update" }
    } catch {}
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') {
        if ($r -notcontains "Windows Update") { $r += "Windows Update" }
    }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') {
        $r += "Component Based Servicing"
    }
    $r
}

# ---------------- Result of the install run (patch.install.*) ----------------
# Saved in install-result.json, so -ResendInstall can send it again. The values are sent with the time
# of the run (-T); the list of the installed updates is multi-line, so it is sent separately.
# The response of zabbix_sender goes to the output (update.log): Zabbix answers "processed" also for
# values it drops (host in a maintenance "No data collection").
$installResultPath = Join-Path $stateDir 'install-result.json'
function Send-InstallResult($Run) {
    $lines = @(
        "- patch.install.timestamp $($Run.clock) $($Run.clock)",
        "- patch.install.status $($Run.clock) $($Run.status)",
        "- patch.install.count $($Run.clock) $($Run.count)",
        "- patch.install.failed $($Run.clock) $($Run.failed)",
        "- patch.install.result $($Run.clock) $(Q $Run.result)"
    )
    $tmp = [System.IO.Path]::GetTempFileName()
    try {
        [System.IO.File]::WriteAllLines($tmp, [string[]]$lines, (New-Object System.Text.UTF8Encoding $false))
        Send-ToZabbix -SenderArgs @('-T', '-i', $tmp) | Out-Host
    } finally {
        Remove-Item $tmp -ErrorAction SilentlyContinue
    }
    Send-ToZabbix -SenderArgs @('-k', 'patch.install.list', '-o', $Run.list) | Out-Host
}
if ($ResendInstall) {
    if (-not (Test-Path $installResultPath)) { Write-Output "No saved install run result ($installResultPath)"; exit 1 }
    $run = Get-Content $installResultPath -Raw | ConvertFrom-Json
    Write-Output ("Sending the install run result of {0:yyyy-MM-dd HH:mm} again: {1}" -f [DateTimeOffset]::FromUnixTimeSeconds($run.clock).LocalDateTime, $run.result)
    Send-InstallResult $run
    exit 0
}

# ---------------- Install updates (-Update) ----------------
# Like the Ansible playbook: security, critical, update rollups, definitions and updates without EXCLUDE,
# reboot when needed and allowed; the result goes to the patch.install.* items.
# Urgent update ($kbRun: -UpdatePackage / UPDATE_PACKAGE): only its KB numbers, also outside the window and
# also when they are in EXCLUDE or hidden; the reboot by UPDATE_REBOOT (-Reboot)
function Install-Updates {
    # Only in an open maintenance window and only its update types; -Force = all updates, also outside
    if ($kbRun) { $types = 'kb' }
    elseif ($Force) { $types = '*' }
    elseif ($maint.active) { $types = $maint.types }
    elseif (-not $maintWindow) {
        Write-Host 'SKIPPED: no maintenance window - updates are installed only in a maintenance window. Install now with -Force.'
        return 'skipped'
    } else {
        $next = if ($maint.next) { '{0:yyyy-MM-dd HH:mm}' -f $maint.next } else { '-' }
        Write-Host "SKIPPED: outside the maintenance window '$maintWindow', next window: $next. Install now with -Force."
        return 'skipped'
    }
    $typeList = @($types -split '\+')
    Write-Host "Update types: $(if ($kbRun) { "KB numbers: $($updateKbs -join ', ')" } elseif ($types -eq '*') { 'all' } else { $types })"
    $install = @('e6cf1350-c01b-414d-a61f-263d14d133b4', '0fa1201d-4330-4fa8-8ae9-b877473b6441', 'e0789628-ce08-4437-be74-2495b842f43b',
                 '28bc880e-0592-4cbf-8f95-c79b17911d5f', 'cd5ffd1e-e932-4e3a-bf74-18bf0b1bbd83')
    $installed = @(); $failed = @(); $err = ''; $needReboot = $false; $offered = @()
    Write-Host '=== Searching for updates'
    try {
        $session = New-Object -ComObject Microsoft.Update.Session
        $criteria = if ($kbRun) { "IsInstalled=0 and Type='Software'" } else { "IsInstalled=0 and IsHidden=0 and Type='Software'" }
        $found   = $session.CreateUpdateSearcher().Search($criteria).Updates
        $coll    = New-Object -ComObject Microsoft.Update.UpdateColl
        foreach ($u in $found) {
            $ok = $false
            $cats = @(foreach ($cat in $u.Categories) { "$($cat.CategoryID)".ToLower() })
            if ($kbRun) {
                # only the KB numbers of the urgent update (also when hidden or in EXCLUDE)
                $hit = @(foreach ($id in $u.KBArticleIDs) { if ($updateKbs -contains "KB$id") { "KB$id".ToUpper() } })
                if (-not $hit.Count) { continue }
                $offered += $hit
                if ($u.IsHidden) { try { $u.IsHidden = $false; Write-Host "Unhidden: $($u.Title)" } catch {} }
                if (-not $u.EulaAccepted) { $u.AcceptEula() }
                [void]$coll.Add($u)
                continue
            }
            if ($types -eq '*') { $ok = @($cats | Where-Object { $install -contains $_ }).Count -gt 0 }
            else {
                # crit = classification Critical Updates or MSRC severity Critical, sec = Security Updates, def = definitions
                if ($typeList -contains 'crit' -and ($cats -contains 'e6cf1350-c01b-414d-a61f-263d14d133b4' -or "$($u.MsrcSeverity)" -eq 'Critical')) { $ok = $true }
                if ($typeList -contains 'sec' -and $cats -contains '0fa1201d-4330-4fa8-8ae9-b877473b6441') { $ok = $true }
                if ($typeList -contains 'def' -and $cats -contains 'e0789628-ce08-4437-be74-2495b842f43b') { $ok = $true }
            }
            if (-not $ok) { continue }
            $kb = if ($u.KBArticleIDs.Count -gt 0) { 'KB' + $u.KBArticleIDs.Item(0) } else { '-' }
            if ($exclude.Count -gt 0 -and (Test-Excluded $u.Title $kb)) { Write-Host "Excluded: $($u.Title)"; continue }
            if (-not $u.EulaAccepted) { $u.AcceptEula() }
            [void]$coll.Add($u)
        }
        if ($coll.Count -gt 0) {
            for ($i = 0; $i -lt $coll.Count; $i++) { Write-Host "  $($coll.Item($i).Title)" }
            Write-Host "=== Downloading and installing $($coll.Count) updates"
            $dl = $session.CreateUpdateDownloader(); $dl.Updates = $coll; [void]$dl.Download()
            $inst = $session.CreateUpdateInstaller(); $inst.Updates = $coll
            $res = $inst.Install()
            for ($i = 0; $i -lt $coll.Count; $i++) {
                # 2 = succeeded, 3 = succeeded with errors
                if ($res.GetUpdateResult($i).ResultCode -in 2, 3) { $installed += $coll.Item($i).Title } else { $failed += $coll.Item($i).Title }
            }
            $needReboot = [bool]$res.RebootRequired
        } else {
            Write-Host 'No updates to install.'
        }
    } catch {
        $err = $_.Exception.Message
    }
    # Same detection as the check (patch.reboot.required), also a reboot left over from an earlier install
    if (@(Get-RebootReasons).Count -gt 0) { $needReboot = $true }
    # Reboot: '' = REBOOT (-Update), now, window (now when the window is open and its update run is done,
    # otherwise in the window - -AutoUpdate) or no; the urgent update takes UPDATE_REBOOT (-Reboot)
    $rmode = if ($kbRun) { $updateReboot } else { '' }
    $doReboot = $false; $later = $false
    if ($pendingReboot) {
        # the reboot left for this window after the urgent update - also when nothing else needs it
        $needReboot = $true; $doReboot = $true
    } elseif (-not $err -and $needReboot) {
        switch ($rmode) {
            ''       { $doReboot = [bool]$rebootAllowed }
            'now'    { $doReboot = $true }
            'window' {
                if ($maint.active -and (-not $autoInstall -or (Get-AutoStamp) -ge (ConvertTo-Epoch $maint.start))) { $doReboot = $true }
                elseif ($maintWindow -and -not $maint.error) {
                    try {
                        New-Item -ItemType Directory -Force $stateDir | Out-Null
                        Set-Content -Path $rebootStamp -Value (ConvertTo-Epoch (Get-Date)) -ErrorAction Stop
                        $later = $true
                    } catch {}
                }
            }
        }
    }
    $rb = if ($doReboot) { ', rebooting' } elseif ($needReboot) {
        if ($later -and $maint.active) { ', reboot in this maintenance window after its updates' }
        elseif ($later) { ", reboot in the maintenance window$(if ($maint.next) { ' {0:yyyy-MM-dd HH:mm}' -f $maint.next })$(if ($autoInstall) { ' after its updates' })" }
        elseif ($rmode -eq 'window') { ', reboot required (no maintenance window - reboot by hand)' }
        else { ', reboot required' }
    } else { '' }
    $result = if ($err) { "FAILED: $err" } else { "OK, installed $($installed.Count), failed $($failed.Count)$rb" }
    if ($kbRun) {
        $notOffered = @($updateKbs | Where-Object { $offered -notcontains $_ })
        $result += " (KB update: $($updateKbs -join ' ')$(if ($notOffered.Count) { ", not offered (installed or not for this Windows): $($notOffered -join ' ')" }))"
    }
    $list = @($installed | ForEach-Object { "Install  $_" }) + @($failed | ForEach-Object { "Failed  $_" })
    Write-Host '=== Result'
    $list | ForEach-Object { Write-Host $_ }
    Write-Host $result
    $status = if ($err -or $failed.Count -gt 0) { 1 } else { 0 }
    $text   = if ($list.Count -gt 0) { $list -join "`n" } else { 'No updates installed' }
    $run = [ordered]@{ clock = (ConvertTo-Epoch (Get-Date)); status = $status; count = $installed.Count; failed = $failed.Count
                       list = (Clean $text); result = (Clean $result) }
    try {
        New-Item -ItemType Directory -Force $stateDir | Out-Null
        [System.IO.File]::WriteAllText($installResultPath, ($run | ConvertTo-Json), (New-Object System.Text.UTF8Encoding $false))
    } catch {}
    Write-Host '=== Sending the result to Zabbix'
    Send-InstallResult $run
    if ($doReboot) {
        Remove-Item $rebootStamp -Force -ErrorAction SilentlyContinue
        Send-ToZabbix -SenderArgs @('-k', 'patch.reboot.required', '-o', 0) | Out-Null
        Send-ToZabbix -SenderArgs @('-k', 'patch.reboot.scheduled', '-o', 0) | Out-Null
        # The check runs again after the reboot (startup trigger of the task "PatchBix check")
        shutdown.exe /r /t 120 /c "Reboot after the update (patchbix-windows.ps1)"
        Write-Host 'Rebooting in 2 minutes (cancel: shutdown /a).'
        return 'reboot'
    }
    if ($needReboot -and -not $err -and $rmode -eq '') { Write-Warning "A reboot is required, but REBOOT=`"false`" in $PatchConfig" }
    return 'done'
}
if ($Update) {
    $updateResult = Install-Updates
    if ($updateResult -in 'skipped', 'reboot') {
        if ($logFile) { Stop-Transcript | Out-Null }
        exit 0
    }
    Write-Output '=== Update check'
}

$counts = [ordered]@{
    all = 0; security = 0; critical = 0; bugfix = 0; enhancement = 0; definition = 0; servicepacks = 0
    updaterollups = 0; drivers = 0; upgrades = 0; kernel = 0; held = 0
}
$severity = [ordered]@{ critical = 0; important = 0; moderate = 0; low = 0 }
$list     = New-Object System.Collections.Generic.List[string]
$history  = New-Object System.Collections.Generic.List[string]
$result   = "OK"
$searchOk = 1
$lastUpdate = $null
$excluded = 0

# ---------------- OS ----------------
$os = Get-CimInstance Win32_OperatingSystem
$cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
$osVersion = "$($os.Version).$($cv.UBR)"
if ($cv.DisplayVersion) { $osVersion += " ($($cv.DisplayVersion))" }
$lastBoot = ConvertTo-Epoch $os.LastBootUpTime

# ---------------- Pending updates ----------------
try {
    $session  = New-Object -ComObject Microsoft.Update.Session
    $searcher = $session.CreateUpdateSearcher()
    $found    = $searcher.Search("IsInstalled=0 and IsHidden=0")

    foreach ($u in $found.Updates) {
        $counts.all++
        $category = "other"
        foreach ($c in $u.Categories) {
            $id = "$($c.CategoryID)".ToLower()
            if ($Classifications.ContainsKey($id)) { $category = $Classifications[$id]; break }
        }
        if ($category -eq "other" -and $u.Type -eq 2) { $category = "drivers" }
        if ($counts.Contains($category)) { $counts[$category]++ }

        $tag = "[$category]"
        $sev = "$($u.MsrcSeverity)"
        if ($sev -and $severity.Contains($sev.ToLower())) {
            $severity[$sev.ToLower()]++
            $tag += " [$sev]"
        }
        $kb = if ($u.KBArticleIDs.Count -gt 0) { "KB" + $u.KBArticleIDs.Item(0) } else { "-" }
        $line = "$tag $kb - $($u.Title)"
        if ($exclude.Count -gt 0 -and (Test-Excluded $u.Title $kb)) { $excluded++; $line += " (excluded)" }
        $list.Add((Clean $line))
    }

    # Hidden updates (the counterpart of held / version locked packages on Linux)
    try {
        $searcher.Online = $false
        $counts.held = $searcher.Search("IsInstalled=0 and IsHidden=1").Updates.Count
    } catch {}
} catch {
    $searchOk = 0
    $result   = "ERROR: update search failed: $($_.Exception.Message)"
}

# ---------------- Update history ----------------
try {
    if (-not $searcher) { $searcher = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher() }
    $total = $searcher.GetTotalHistoryCount()
    if ($total -gt 0) {
        $ops     = @{ 1 = "Install"; 2 = "Uninstall"; 3 = "Other" }
        $results = @{ 0 = "Not started"; 1 = "In progress"; 2 = "Succeeded"; 3 = "Succeeded with errors"; 4 = "Failed"; 5 = "Aborted" }
        foreach ($e in $searcher.QueryHistory(0, [Math]::Min($total, 1000))) {
            if (-not $e.Title) { continue }
            if (-not $IncludeDefinitionHistory -and (Test-Definition $e)) { continue }
            if (Test-StoreApp $e) { continue }
            $date = [DateTime]::SpecifyKind($e.Date, [DateTimeKind]::Utc).ToLocalTime()
            if (-not $lastUpdate -and $e.Operation -eq 1 -and $e.ResultCode -in 2, 3) { $lastUpdate = $date }
            if ($history.Count -lt $HistoryLines) {
                $history.Add((Clean ("{0:yyyy-MM-dd HH:mm}  {1}  {2}  {3}" -f $date, $ops[[int]$e.Operation], $results[[int]$e.ResultCode], $e.Title)))
            }
        }
    }
} catch {}

# Fallback (no Windows Update history, for example updates installed offline): installed hotfixes
if ($history.Count -eq 0) {
    try {
        $hotfixes = Get-HotFix | Where-Object { $_.InstalledOn } | Sort-Object InstalledOn -Descending
        foreach ($h in ($hotfixes | Select-Object -First $HistoryLines)) {
            $history.Add((Clean ("{0:yyyy-MM-dd}  Install  {1}  {2}" -f $h.InstalledOn, $h.HotFixID, $h.Description)))
        }
        if (-not $lastUpdate -and $hotfixes) { $lastUpdate = @($hotfixes)[0].InstalledOn }
    } catch {}
}

# ---------------- Reboot ----------------
$rebootRequired = 0
$reasons = @(Get-RebootReasons)
if ($reasons.Count -gt 0) { $rebootRequired = 1 }
$rebootReason = if ($reasons.Count -gt 0) { "Pending: " + ($reasons -join ", ") } else { "-" }

# ---------------- Windows Update service and automatic updates ----------------
# Same values as service.info[wuauserv,startup]: 0 auto, 1 auto (delayed), 2 manual, 3 disabled, 4 unknown
$startup = 4
$svc = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\wuauserv' -ErrorAction SilentlyContinue
switch ($svc.Start) {
    2 { $startup = if ($svc.DelayedAutostart -eq 1) { 1 } else { 0 } }
    3 { $startup = 2 }
    4 { $startup = 3 }
}
# Automatic updates: 0 disabled (nothing is installed automatically), 2 OS installs all updates,
# 3 patch management (a maintenance window and AUTO_UPDATE="true" - this script installs the updates),
# 4 OS + patch management. 1 (OS security only) is used on Linux only.
# The policy (GPO / registry): NoAutoUpdate, AUOptions 2 notify, 3 download only, 4 download and install,
# 5 local admin chooses, 7 download only and notify (Server 2016+). Without a policy: Windows client installs
# automatically, Windows Server is counted as no automatic install. WSUS installs only approved updates.
$wuPol  = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' -ErrorAction SilentlyContinue
$auPol  = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' -ErrorAction SilentlyContinue
$wsus   = if ($auPol.UseWUServer -eq 1 -and $wuPol.WUServer) { "$($wuPol.WUServer)" } else { '' }
$level  = $null
try { $level = (New-Object -ComObject Microsoft.Update.AutoUpdate).Settings.NotificationLevel } catch {}
$isServer = $os.ProductType -ne 1
$autoUpdateMode = 0
if ($startup -eq 3) {
    $autoDetail = 'service wuauserv disabled'
} elseif ($auPol.NoAutoUpdate -eq 1) {
    $autoDetail = 'disabled by policy (NoAutoUpdate=1)'
} elseif ($null -ne $auPol.AUOptions) {
    switch ([int]$auPol.AUOptions) {
        2 { $autoDetail = 'notify before download (AUOptions 2)' }
        3 { $autoDetail = 'download only, notify to install (AUOptions 3)' }
        4 { $autoDetail = 'download and install automatically (AUOptions 4)'; $autoUpdateMode = 2 }
        5 {
            $autoDetail = 'local admin chooses (AUOptions 5)'
            if ($level -eq 4) { $autoDetail += ': install automatically'; $autoUpdateMode = 2 }
        }
        7 { $autoDetail = 'download only, notify to install and restart (AUOptions 7)' }
        default { $autoDetail = "policy AUOptions $($auPol.AUOptions)" }
    }
} elseif ($level -eq 4 -or ($level -in $null, 0 -and -not $isServer)) {
    $autoDetail = 'not configured: Windows installs automatically'; $autoUpdateMode = 2
} elseif ($level -in 1, 2, 3) {
    $autoDetail = "not configured by policy: $(@{1 = 'disabled'; 2 = 'notify before download'; 3 = 'download only'}[[int]$level])"
} else {
    $autoDetail = 'not configured (Windows Server: no automatic install)'
}
$autoDetail = "Windows Update: $autoDetail"
if ($wsus) { $autoDetail += "; WSUS $wsus (approved updates only)" }
$autoBase = @{ os = $autoUpdateMode; osDetail = $autoDetail; azure = $false; azDetail = ''; sccm = $false; ccmDetail = '' }

# Azure Arc / Azure Update Manager. Scheduled patching (maintenance configuration) runs the extension
# Microsoft.SoftwareUpdateManagement.WindowsOsUpdateExtension: its last RuntimeSettings\<n>.settings has the run
# (startTime, classificationsToInclude, maximumDuration, rebootSettings), Status\<n>.status the result. A run in
# the last 35 days = scheduled patching is active: 5 Azure Update Manager, 6 Azure Update Manager + patch management.
# The periodic assessment only is Microsoft.CPlat.Core.WindowsPatchExtension with assessmentMode AutomaticByPlatform.
$azDetail = ''
$himds = Get-Service -Name 'himds' -ErrorAction SilentlyContinue
if ($himds) {
    $arc = if ($himds.Status -eq 'Running') { 'connected' } else { 'agent not running' }
    $plugins = 'C:\Packages\Plugins'
    $settings = Get-ChildItem "$plugins\Microsoft.SoftwareUpdateManagement.WindowsOsUpdateExtension\*\RuntimeSettings\*.settings" -ErrorAction SilentlyContinue |
        Where-Object { $_.BaseName -match '^\d+$' } | Sort-Object { [int]$_.BaseName } | Select-Object -Last 1
    if ($settings) {
        $cfg = $null
        try { $cfg = ((Get-Content $settings.FullName -Raw | ConvertFrom-Json).runtimeSettings[0].handlerSettings.publicSettings.updateConfiguration) } catch {}
        $when = $null; try { $when = ([datetime]$cfg.startTime).ToLocalTime() } catch {}
        $statusFile = Join-Path (Join-Path (Split-Path (Split-Path $settings.FullName -Parent) -Parent) 'Status') "$($settings.BaseName).status"
        $st = ''; $inst = ''
        if (Test-Path $statusFile) {
            $raw = Get-Content $statusFile -Raw -ErrorAction SilentlyContinue
            if ($raw -match '"status"\s*:\s*"([A-Za-z]+)"') { $st = $Matches[1] }
            if ($raw -match 'installedPatchCount\W*(\d+)') { $inst = $Matches[1] }
        }
        if ($when -and ((Get-Date) - $when).TotalDays -le 35) {
            $cls = if ($cfg.classificationsToInclude) { @($cfg.classificationsToInclude) -join '+' } else { 'all' }
            $autoBase.azure = $true
            $azDetail = "Azure Update Manager (Arc $arc): scheduled patching, last run $('{0:yyyy-MM-dd HH:mm}' -f $when) ($cls, reboot $($cfg.rebootSettings), $($cfg.maximumDuration) min, $(if ($st) { $st } else { '?' })$(if ($inst) { ", installed $inst" }))"
        } else {
            $azDetail = "Azure Update Manager (Arc $arc): no scheduled run in the last 35 days (last $(if ($when) { '{0:yyyy-MM-dd HH:mm}' -f $when } else { '?' }))"
        }
    } elseif ((Test-Path "$plugins\Microsoft.CPlat.Core.WindowsPatchExtension") -and
              @(Get-ChildItem "$plugins\Microsoft.CPlat.Core.WindowsPatchExtension\*\RuntimeSettings\*.settings" -ErrorAction SilentlyContinue |
                Where-Object { (Get-Content $_.FullName -Raw -ErrorAction SilentlyContinue) -match '"assessmentMode"\s*:\s*"AutomaticByPlatform"' }).Count -gt 0) {
        $azDetail = "Azure Arc ($arc): Update Manager periodic assessment only"
    } else {
        $azDetail = "Azure Arc ($arc)"
    }
}
$autoBase.azDetail = $azDetail

# SCCM / ConfigMgr client (CcmExec): software updates enabled in the client settings
# (CCM_SoftwareUpdatesClientConfig.Enabled) = SCCM deploys and installs the updates: 7 SCCM, 8 SCCM + patch management.
# The client with software updates disabled doesn't change the value, it is shown in the detail.
$ccmDetail = ''
$ccm = Get-Service -Name 'CcmExec' -ErrorAction SilentlyContinue
if ($ccm) {
    $site = $null; $sum = $null
    try { $site = Get-CimInstance -Namespace 'root\ccm' -ClassName 'SMS_Authority' -ErrorAction Stop | Select-Object -First 1 } catch {}
    try { $sum = Get-CimInstance -Namespace 'root\ccm\Policy\Machine\ActualConfig' -ClassName 'CCM_SoftwareUpdatesClientConfig' -ErrorAction Stop | Select-Object -First 1 } catch {}
    $where = @()
    if ($site.Name) { $where += "site $($site.Name -replace '^SMS:', '')" }
    if ($site.CurrentManagementPoint) { $where += "MP $($site.CurrentManagementPoint)" }
    $where = if ($where) { " ($($where -join ', '))" } else { '' }
    if ($ccm.Status -ne 'Running') {
        $ccmDetail = "SCCM client$where`: service not running"
    } elseif ($sum -and $sum.Enabled) {
        $deployed = @()
        try { $deployed = @(Get-CimInstance -Namespace 'root\ccm\ClientSDK' -ClassName 'CCM_SoftwareUpdate' -ErrorAction Stop) } catch {}
        $next = $deployed | Where-Object { $_.Deadline } | Sort-Object Deadline | Select-Object -First 1
        $autoBase.sccm = $true
        $ccmDetail = "SCCM / ConfigMgr$where`: software updates enabled, $($deployed.Count) deployed updates pending" +
            $(if ($next) { ", next deadline $('{0:yyyy-MM-dd HH:mm}' -f ([datetime]$next.Deadline))" })
    } else {
        $ccmDetail = "SCCM client$where`: software updates disabled"
    }
}
$autoBase.ccmDetail = $ccmDetail
# Kept for -SendConfig: a change of AUTO_UPDATE (host macro) updates patch.autoupdate right away
try { $autoBase | ConvertTo-Json -Compress | Set-Content -Path $AutoStatePath -Encoding UTF8 -ErrorAction Stop } catch {}
$autoUpdateMode, $autoDetail = Get-AutoUpdate $autoBase
$source = if ($wsus) { "WSUS $wsus" } else { 'Windows Update' }

# ---------------- Send ----------------
$lines = @(
    "- patch.os Windows",
    "- patch.os.name $(Q $os.Caption.Trim())",
    "- patch.os.version $(Q $osVersion)",
    "- patch.script.version $ScriptVersion",
    "- patch.source $(Q $source)",
    "- patch.source.available $searchOk",
    "- patch.check.timestamp $(ConvertTo-Epoch (Get-Date))",
    "- patch.check.duration $([int]((Get-Date) - $start).TotalSeconds)",
    "- patch.check.result $(Q $result)",
    "- patch.reboot.required $rebootRequired",
    "- patch.lastboot $lastBoot",
    "- patch.service.startup $startup",
    "- patch.autoupdate $autoUpdateMode",
    "- patch.autoupdate.detail $(Q $autoDetail)",
    # 1 = this script installs the updates in the maintenance window (-AutoUpdate task): a window is set
    "- patch.autoupdate.config $autoInstall",
    "- patch.config.override $(Q $configSummary)",
    "- patch.reboot.allowed $rebootAllowed",
    "- patch.maintenance.window $(Q ($(if ($maintWindow) { $maintWindow } else { '-' }) + $(if ($maint.error) { " ($($maint.error))" })))",
    "- patch.exclude $(Q $(if ($excludeText.Trim()) { $excludeText.Trim() } else { '-' }))"
)
if ($maint.next) { $lines += "- patch.maintenance.next $(ConvertTo-Epoch $maint.next)" }
$lines += Get-UpdateItemLines $maint
if ($lastUpdate) {
    $lines += "- patch.lastupdate.timestamp $(ConvertTo-Epoch $lastUpdate)"
    $lines += "- patch.lastupdate.patchday $(Get-PatchDay $lastUpdate)"
}
if ($searchOk) {
    foreach ($k in $counts.Keys)   { $lines += "- patch.updates.$k $($counts[$k])" }
    foreach ($k in $severity.Keys) { $lines += "- patch.updates.severity.$k $($severity[$k])" }
    $lines += "- patch.updates.excluded $excluded"
}
$tmp = [System.IO.Path]::GetTempFileName()
try {
    [System.IO.File]::WriteAllLines($tmp, [string[]]$lines, (New-Object System.Text.UTF8Encoding $false))
    Send-ToZabbix -SenderArgs @("-i", $tmp)
} finally {
    Remove-Item $tmp -ErrorAction SilentlyContinue
}

# Multi-line text values are sent separately
Send-ToZabbix -SenderArgs @("-k", "patch.reboot.reason", "-o", $rebootReason)
$text = if ($history.Count -gt 0) { $history -join "`n" } else { "No update history found" }
Send-ToZabbix -SenderArgs @("-k", "patch.history", "-o", $text)
if ($searchOk) {
    $text = if ($list.Count -gt 0) { $list -join "`n" } else { "No pending updates" }
    Send-ToZabbix -SenderArgs @("-k", "patch.updates.list", "-o", $text)
}

Write-Output "Pending updates: $($counts.all) (critical $($counts.critical), security $($counts.security), excluded $excluded), reboot required: $rebootRequired, result: $result"
$nextText = if ($maint.next) { " (next {0:yyyy-MM-dd HH:mm})" -f $maint.next } else { "" }
Write-Output "Maintenance window: $(if ($maintWindow) { $maintWindow } else { '-' })$nextText, exclude: $(if ($excludeText) { $excludeText } else { '-' }), reboot allowed: $rebootAllowed, auto update: $autoInstall$(if ($macroKeys) { ", from host macros: $macroKeys" })"
if ($logFile) { Stop-Transcript | Out-Null }
exit 0
