# Test silnika na sztucznym filmie: skan, konwersja, zachowanie oryginalu, zatrzymanie.
# Uruchom: powershell -ExecutionPolicy Bypass -File test.ps1
$S = @{ Stop = $false }
. "$PSScriptRoot\engine.ps1"
function Assert($ok, $what) { if (-not $ok) { throw "NIE: $what" }; "ok: $what" }

Update-FFmpeg
Assert (Test-Path $FFprobe) "ffmpeg jest ($($S.Version))"
$enc = @(Get-Encoders)
Assert ($enc[-1].Id -eq 'libx265') "kodery: $($enc.Id -join ', ')"

$dir = Join-Path $env:TEMP "vc test $PID"   # spacja w nazwie celowo
New-Item -ItemType Directory $dir | Out-Null
try {
    $src = "$dir\próbka 'a' [1].mp4"
    [void](Invoke-Tool $FFmpeg "-v error -f lavfi -i testsrc2=s=1280x720:r=30:d=8 -f lavfi -i sine=d=8 -vf noise=alls=12:allf=t -c:v libx264 -preset ultrafast -crf 5 -c:a aac -shortest `"$src`"")
    $hash = (Get-FileHash -LiteralPath $src).Hash
    $i = Get-VideoInfo $src
    Assert ($i.Codec -eq 'h264' -and $i.Width -eq 1280 -and [Math]::Abs($i.Fps - 30) -lt 0.1) 'odczyt parametrow'

    $good = Test-Quality $src $i $enc[0] 18; $bad = Test-Quality $src $i $enc[0] 40
    Assert ($good.Vmaf -gt $bad.Vmaf -and $good.Mbps -gt $bad.Mbps) ('VMAF rozroznia jakosc: {0:N1} > {1:N1}' -f $good.Vmaf, $bad.Vmaf)

    $script:scan = @()
    $opt = @(Find-Options $src $i $enc[0] 98, 96, 93 { param($x, $stage) $script:scan += [double]$x })
    $sorted = @($script:scan | Sort-Object)
    Assert ($script:scan.Count -gt 12 -and "$sorted" -eq "$($script:scan)" -and $sorted[-1] -le 1) "postep analizy plynny i tylko w przod ($($script:scan.Count) krokow)"
    Assert ($opt.Count -eq 3 -and $opt[0].Q -le $opt[1].Q -and $opt[1].Q -le $opt[2].Q -and $opt[0].Size -ge $opt[2].Size) "opcje jakosci: Q $($opt.Q -join ', ')"
    $real = Test-Quality $src $i $enc[0] $opt[1].Q
    Assert ([Math]::Abs($real.Vmaf - $opt[1].Vmaf) -lt 1.5) ('prognoza zgodna z pomiarem: {0:N1} i {1:N1}' -f $opt[1].Vmaf, $real.Vmaf)

    $script:seen = @()
    $new = Convert-Video $src $i $enc[0] 28 { param($f) $script:seen += $f }
    Assert ($new.Codec -eq 'hevc' -and $new.Audio[0] -eq 'aac' -and $new.Size -lt $i.Size) 'wynik to mniejszy HEVC z dzwiekiem'
    Assert ($script:seen[-1] -gt 0.9 -and @($script:seen | Where-Object { $_ -gt 0.05 -and $_ -lt 0.95 }).Count) 'postep rosnie stopniowo do konca'
    Assert ((Get-FileHash -LiteralPath $src).Hash -eq $hash) 'oryginal nietkniety'
    $again = try { Convert-Video $src $i $enc[0] 28 {}; 'nadpisal' } catch { $_.Exception.Message }
    Assert ($again -match 'istnieje') 'nie nadpisuje gotowego pliku'

    $short = "$dir\krotki.mp4"
    [void](Invoke-Tool $FFmpeg "-v error -i `"$src`" -t 2 -c:v libx264 -preset ultrafast -crf 5 `"$short`"")
    Assert ((Test-Quality $short (Get-VideoInfo $short) $enc[0] 18).Vmaf -gt 80) 'skan dziala dla filmu 2 s'
    Remove-Item -LiteralPath $short, (Get-OutputPath $src)
    $msg = try { Convert-Video $src $i $enc[0] 28 { $S.Stop = $true }; 'nie zatrzymal' } catch { $_.Exception.Message }
    $S.Stop = $false
    Assert ($msg -eq 'Zatrzymano' -and @(Get-ChildItem $dir).Count -eq 1) 'zatrzymanie sprzata po sobie'
}
finally { Remove-Item $dir, $Work -Recurse -Force }
'Wszystko dziala.'
