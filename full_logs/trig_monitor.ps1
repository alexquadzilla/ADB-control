param(
    [Parameter(Mandatory=$true)][string]$AdbPath,
    [Parameter(Mandatory=$true)][string]$Serial,
    [Parameter(Mandatory=$true)][string]$OutputDir,
    [int]$BufferSize     = 4000,
    [int]$PostLines      = 800,
    [int]$Cooldown       = 60,
    [int]$IdleTimeoutSec = 300
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

# ============================================================
#  Паттерны триггеров по сценариям диагностики
# ============================================================
$patterns = @{
    'WiFi-Driver'  = 'cmd queue crashed|NL80211_CMD_TRIGGER_SCAN failed|disconnect failed|deauth|disassociated|RSSI:\s*-(8[5-9]|9[0-9]|1[0-9][0-9])'
    'Storage-IO'   = 'meson-gx-mmc|mmc0:.*timeout|I/O error|blk_update_request|EXT4-fs error'
    'App-Crash'    = 'FATAL EXCEPTION|Fatal signal|ANR in|tombstone|NullPointerException|OutOfMemoryError|IndexOutOfBoundsException'
    'Memory'       = 'oom_reaper|lowmemorykiller|Out of memory|kill.*to free'
    'Kernel'       = 'Kernel panic|Oops|BUG: unable|Call trace:|kernel BUG at'
    'Watchdog'     = 'system_server_watchdog|Watchdog: \*\*\*|watchdog did not stop'
    'Thermal'      = 'thermal.*shutdown|thermal.*throttl|cpu.*overheat|temperature.*critical'
    'Video'        = 'MediaCodec.*error|OMX.*error|decoder.*(error|timeout)|buffer overflow|underrun'
    'Network'      = 'Network is unreachable|Connection refused|DHCP.*(fail|timeout)|no internet'
}
$allPattern = ($patterns.Values -join '|')
$regex = [regex]::new($allPattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)

if (-not (Test-Path -LiteralPath $OutputDir)) {
    New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
}
$liveLog = Join-Path $OutputDir 'triggers_live.log'

$buffer       = [System.Collections.Generic.Queue[string]]::new()
$lastIncident = (Get-Date).AddHours(-1)
$lastLineAt   = Get-Date
$writer       = $null
$currentFile  = ''
$postCount    = -1
$statLines    = 0
$statTriggers = 0
$statFiles    = 0
$proc         = $null
$reader       = $null

function Get-Category([string]$line) {
    foreach ($k in $patterns.Keys) {
        if ($line -match $patterns[$k]) { return $k }
    }
    return 'Other'
}

function Write-Live([string]$text) {
    Add-Content -Encoding UTF8 -LiteralPath $liveLog -Value $text
    $fi = Get-Item -LiteralPath $liveLog -ErrorAction SilentlyContinue
    if ($fi -and $fi.Length -gt 5MB) {
        $tail = Get-Content -LiteralPath $liveLog -Tail 2000 -Encoding UTF8
        Set-Content -Encoding UTF8 -LiteralPath $liveLog -Value $tail
    }
}

Write-Host '====================================================='
Write-Host ' TRIG_MONITOR'
Write-Host '====================================================='
Write-Host "  ADB      : $AdbPath"
Write-Host "  Device   : $Serial"
Write-Host "  Output   : $OutputDir"
Write-Host "  Buffer   : $BufferSize lines"
Write-Host "  Post     : $PostLines lines"
Write-Host "  Cooldown : $Cooldown s"
Write-Host "  Idle exit: $IdleTimeoutSec s (0 = off)"
Write-Host '====================================================='
Write-Host ''

try {
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName               = $AdbPath
    $psi.Arguments              = "-s `"$Serial`" logcat -b main,system,crash,events,kernel -v threadtime"
    $psi.UseShellExecute        = $false
    $psi.RedirectStandardOutput = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.CreateNoWindow         = $true

    $proc   = [System.Diagnostics.Process]::Start($psi)
    $reader = $proc.StandardOutput
    Write-Host '[OK] logcat started, waiting for triggers...'
    Write-Host ''

    $pending = $null
    while ($true) {
        if ($null -eq $pending) { $pending = $reader.ReadLineAsync() }

        if (-not $pending.Wait(5000)) {
            if ($proc.HasExited) {
                Write-Host '[STOP] adb process exited.'
                break
            }
            if ($IdleTimeoutSec -gt 0) {
                $idle = ((Get-Date) - $lastLineAt).TotalSeconds
                if ($idle -gt $IdleTimeoutSec) {
                    Write-Host "[STOP] no log output for $([int]$idle)s - assuming link is dead."
                    break
                }
            }
            continue
        }

        $line    = $pending.Result
        $pending = $null
        if ($null -eq $line) { Write-Host '[STOP] end of logcat stream.'; break }
        if ([string]::IsNullOrWhiteSpace($line)) { continue }

        $lastLineAt = Get-Date
        $statLines++

        $buffer.Enqueue($line)
        while ($buffer.Count -gt $BufferSize) { [void]$buffer.Dequeue() }

        if ($null -ne $writer) {
            $writer.WriteLine($line)
            $postCount++
            if ($postCount % 25 -eq 0) { $writer.Flush() }
            if ($postCount -ge $PostLines) {
                $writer.WriteLine("=== POST-CAPTURE END ($postCount lines) ===")
                $writer.Flush(); $writer.Dispose(); $writer = $null
                Write-Host "  [post-capture done] $currentFile"
                $postCount = -1
            }
        }

        $m = $regex.Match($line)
        if (-not $m.Success) { continue }

        $statTriggers++
        $cat = Get-Category $line
        $now = Get-Date
        Write-Live ("{0} [{1}] {2}" -f $now.ToString('yyyy-MM-dd HH:mm:ss'), $cat, $line)

        if ((($now - $lastIncident).TotalSeconds) -le $Cooldown) { continue }

        if ($null -ne $writer) {
            $writer.WriteLine('=== SUPERSEDED BY NEW INCIDENT ===')
            $writer.Flush(); $writer.Dispose(); $writer = $null
        }

        $lastIncident = $now
        $ts           = $now.ToString('yyyyMMdd_HHmmss')
        $currentFile  = Join-Path $OutputDir "incident_${ts}_${cat}.log"
        $statFiles++

        $header = @(
            "=== INCIDENT $ts ==="
            "Device   : $Serial"
            "Category : $cat"
            "Matched  : $($m.Value)"
            "Time     : $($now.ToString('yyyy-MM-dd HH:mm:ss'))"
            "Trigger  : $line"
            "=== PRE-CONTEXT: last $($buffer.Count) lines ==="
        )
        $pre = $buffer.ToArray()
        Set-Content -Encoding UTF8 -LiteralPath $currentFile -Value ($header + $pre)

        $writer    = [System.IO.StreamWriter]::new($currentFile, $true, [System.Text.UTF8Encoding]::new($false))
        $writer.WriteLine("=== POST-CAPTURE: next $PostLines lines ===")
        $postCount = 0

        Write-Host "  [TRIGGER $cat] $ts"
        Write-Host "    -> $currentFile"
    }
}
catch {
    Write-Host "[ERROR] $($_.Exception.Message)"
    Write-Host 'TRIG_MONITOR: connection lost or adb failed.'
}
finally {
    if ($null -ne $writer) {
        try { $writer.WriteLine('=== MONITOR STOPPED ==='); $writer.Flush(); $writer.Dispose() } catch {}
    }
    if ($null -ne $reader) { try { $reader.Dispose() } catch {} }
    if ($null -ne $proc) {
        try {
            if (-not $proc.HasExited) { $proc.Kill(); $proc.WaitForExit(3000) | Out-Null }
            $proc.Dispose()
        } catch {}
    }
    Write-Host ''
    Write-Host '====================================================='
    Write-Host ' TRIG_MONITOR STOPPED'
    Write-Host '====================================================='
    Write-Host "  Lines processed : $statLines"
    Write-Host "  Triggers matched: $statTriggers"
    Write-Host "  Incident files  : $statFiles"
    Write-Host "  Output          : $OutputDir"
    Write-Host '====================================================='
}