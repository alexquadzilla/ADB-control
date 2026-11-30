param(
    [Parameter(Mandatory=$true)][string]$New,
    [string]$Old = '',
    [Parameter(Mandatory=$true)][string]$PushFile,
    [Parameter(Mandatory=$true)][string]$Meta,
    [string]$Name = 'file',
    [string]$Direction = 'push',
    [int]$Context = 2,
    [int]$MaxLines = 2000
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

function Read-Norm([string]$path) {
    $bytes = [System.IO.File]::ReadAllBytes($path)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $text = [System.Text.Encoding]::UTF8.GetString($bytes)
    $text = $text.TrimStart([char]0xFEFF)
    $hasCrlf = $text.Contains("`r`n")
    $text = $text -replace "`r`n", "`n"
    $text = $text -replace "`r", "`n"
    $nb = [System.Text.Encoding]::UTF8.GetBytes($text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $hash = ([BitConverter]::ToString($sha.ComputeHash($nb))).Replace('-','').ToLower()
    $sha.Dispose()
    $lines = $text.Split([char]10)
    if ($lines.Length -gt 0 -and $lines[$lines.Length-1] -eq '') {
        if ($lines.Length -eq 1) { $lines = @() }
        else { $lines = $lines[0..($lines.Length-2)] }
    }
    return [pscustomobject]@{
        Bytes=$nb; Hash=$hash; Lines=$lines
        Bom=$hasBom; Crlf=$hasCrlf; RawSize=$bytes.Length; NormSize=$nb.Length
    }
}

function Get-Ops([string[]]$a, [string[]]$b) {
    $n = $a.Count; $m = $b.Count
    $stride = $m + 1
    $lcs = New-Object 'int[]' (($n+1)*$stride)
    for ($i=$n-1; $i -ge 0; $i--) {
        $row = $i*$stride; $next = ($i+1)*$stride
        for ($j=$m-1; $j -ge 0; $j--) {
            if ($a[$i] -ceq $b[$j]) { $lcs[$row+$j] = $lcs[$next+$j+1] + 1 }
            else {
                $d = $lcs[$next+$j]; $r = $lcs[$row+$j+1]
                if ($d -ge $r) { $lcs[$row+$j] = $d } else { $lcs[$row+$j] = $r }
            }
        }
    }
    $ops = New-Object System.Collections.ArrayList
    $i=0; $j=0
    while ($i -lt $n -and $j -lt $m) {
        if ($a[$i] -ceq $b[$j]) {
            [void]$ops.Add([pscustomobject]@{T=' ';O=$i+1;N=$j+1;X=$a[$i]}); $i++; $j++
        } elseif ($lcs[(($i+1)*$stride)+$j] -ge $lcs[($i*$stride)+$j+1]) {
            [void]$ops.Add([pscustomobject]@{T='-';O=$i+1;N=0;X=$a[$i]}); $i++
        } else {
            [void]$ops.Add([pscustomobject]@{T='+';O=0;N=$j+1;X=$b[$j]}); $j++
        }
    }
    while ($i -lt $n) { [void]$ops.Add([pscustomobject]@{T='-';O=$i+1;N=0;X=$a[$i]}); $i++ }
    while ($j -lt $m) { [void]$ops.Add([pscustomobject]@{T='+';O=0;N=$j+1;X=$b[$j]}); $j++ }
    return $ops
}

try {
    $nw = Read-Norm $New
    $pushDir = Split-Path -Parent $PushFile
    if ($pushDir -and -not (Test-Path -LiteralPath $pushDir)) {
        New-Item -ItemType Directory -Path $pushDir -Force | Out-Null
    }
    [System.IO.File]::WriteAllBytes($PushFile, $nw.Bytes)

    $isNew = $true
    $od = $null
    if ($Old -ne '' -and (Test-Path -LiteralPath $Old)) {
        $od = Read-Norm $Old
        $isNew = $false
    }

    if ($Direction -eq 'pull') { $lblNew = 'На экране '; $lblOld = 'Локальный ' }
    else                       { $lblNew = 'Локальный '; $lblOld = 'На экране ' }

    Write-Host ""
    Write-Host "=====================================================" -ForegroundColor Cyan
    Write-Host " FILE: $Name" -ForegroundColor Cyan
    Write-Host "=====================================================" -ForegroundColor Cyan

    $crlfTxt = if ($nw.Crlf) { 'CRLF -> LF (исправлено)' } else { 'LF (ок)' }
    $bomTxt  = if ($nw.Bom)  { 'есть -> удалён' } else { 'нет' }
    Write-Host ("  {0}: {1} байт, {2}" -f $lblNew, $nw.RawSize, $crlfTxt)
    Write-Host ("  BOM       : {0}" -f $bomTxt)
    Write-Host ("  К записи  : {0} байт, {1} строк" -f $nw.NormSize, $nw.Lines.Count)
    Write-Host ("  sha256    : {0}" -f $nw.Hash)

    $oldHash = ''; $oldSize = 0; $oldLines = 0
    if ($isNew) {
        Write-Host ("  {0}: ФАЙЛ ОТСУТСТВУЕТ (будет создан)" -f $lblOld) -ForegroundColor Yellow
        $status = 'NEW'; $added = $nw.Lines.Count; $removed = 0
    } else {
        Write-Host ("  {0}: {1} байт, {2} строк" -f $lblOld, $od.NormSize, $od.Lines.Count)
        Write-Host ("  sha256    : {0}" -f $od.Hash)
        $oldHash = $od.Hash; $oldSize = $od.NormSize; $oldLines = $od.Lines.Count
        if ($od.Hash -eq $nw.Hash) {
            $status = 'SAME'; $added = 0; $removed = 0
            Write-Host ""
            Write-Host "  РЕЗУЛЬТАТ: файлы ИДЕНТИЧНЫ - обмен не требуется" -ForegroundColor Green
        } else { $status = 'DIFF' }
    }

    if ($status -eq 'DIFF') {
        $added = 0; $removed = 0
        if ($nw.Lines.Count -gt $MaxLines -or $od.Lines.Count -gt $MaxLines) {
            Write-Host "  Файлы слишком большие для построчного diff." -ForegroundColor Yellow
            $cmp = Compare-Object $od.Lines $nw.Lines
            $added = ($cmp | Where-Object SideIndicator -eq '=>').Count
            $removed = ($cmp | Where-Object SideIndicator -eq '<=').Count
        } else {
            $ops = Get-Ops $od.Lines $nw.Lines
            foreach ($o in $ops) {
                if ($o.T -eq '+') { $added++ } elseif ($o.T -eq '-') { $removed++ }
            }
            $keys = @()
            for ($k=0; $k -lt $ops.Count; $k++) { if ($ops[$k].T -ne ' ') { $keys += $k } }
            $groups = @(); $gs = $null; $ge = $null
            foreach ($k in $keys) {
                $s = [Math]::Max(0, $k - $Context)
                $e = [Math]::Min($ops.Count-1, $k + $Context)
                if ($null -eq $gs) { $gs=$s; $ge=$e }
                elseif ($s -le $ge+1) { $ge = [Math]::Max($ge,$e) }
                else { $groups += ,@($gs,$ge); $gs=$s; $ge=$e }
            }
            if ($null -ne $gs) { $groups += ,@($gs,$ge) }

            Write-Host ""
            Write-Host "  --- ИЗМЕНЕНИЯ (- было, + станет) ---" -ForegroundColor Cyan
            foreach ($g in $groups) {
                $oc=0; $nc=0; $o1=0; $n1=0
                for ($k=$g[0]; $k -le $g[1]; $k++) {
                    if ($ops[$k].T -ne '+') { $oc++; if ($o1 -eq 0) { $o1 = $ops[$k].O } }
                    if ($ops[$k].T -ne '-') { $nc++; if ($n1 -eq 0) { $n1 = $ops[$k].N } }
                }
                Write-Host ("  @@ -{0},{1} +{2},{3} @@" -f $o1,$oc,$n1,$nc) -ForegroundColor DarkCyan
                for ($k=$g[0]; $k -le $g[1]; $k++) {
                    $o = $ops[$k]
                    $num = if ($o.T -eq '+') { $o.N } else { $o.O }
                    $col = switch ($o.T) { '-' { 'Red' } '+' { 'Green' } default { 'DarkGray' } }
                    Write-Host ("{0} {1,4}| {2}" -f $o.T, $num, $o.X) -ForegroundColor $col
                }
            }
            Write-Host ""
            Write-Host ("  ИТОГО: +{0} строк, -{1} строк" -f $added, $removed) -ForegroundColor Yellow
        }
    }

    $risk = 0
    $patterns = @(
        'rm\s+.*?/data/local/tmp/\*(?![\w.])',
        'rm\s+.*?/data/local/tmp/scripts',
        'rm\s+.*?com\.signage\.player/(files|databases)',
        'rm\s+.*?content_cache',
        'rm\s+.*?/data/data/\*/(files|databases)'
    )
    for ($i=0; $i -lt $nw.Lines.Count; $i++) {
        $l = $nw.Lines[$i]
        if ($l -match '^\s*#') { continue }
        foreach ($p in $patterns) {
            if ($l -match $p) {
                $risk++
                Write-Host ("  [RISK] строка {0}: {1}" -f ($i+1), $l.Trim()) -ForegroundColor Red
                break
            }
        }
    }
    if ($risk -gt 0) {
        Write-Host ("  НАЙДЕНО ОПАСНЫХ КОМАНД: {0}" -f $risk) -ForegroundColor Red
    }

    $metaLines = @(
        "STATUS=$status",
        "NEW_HASH=$($nw.Hash)",
        "NEW_SIZE=$($nw.NormSize)",
        "NEW_LINES=$($nw.Lines.Count)",
        "OLD_HASH=$oldHash",
        "OLD_SIZE=$oldSize",
        "OLD_LINES=$oldLines",
        "ADDED=$added",
        "REMOVED=$removed",
        "BOM=$($nw.Bom)",
        "CRLF=$($nw.Crlf)",
        "RISK=$risk"
    )
    Set-Content -LiteralPath $Meta -Value $metaLines -Encoding ASCII

    switch ($status) { 'SAME' { exit 0 } 'DIFF' { exit 1 } 'NEW' { exit 2 } }
}
catch {
    Write-Host "DIFF ERROR: $_" -ForegroundColor Red
    Set-Content -LiteralPath $Meta -Value @('STATUS=ERROR') -Encoding ASCII
    exit 3
}