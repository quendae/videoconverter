# Silnik: ffmpeg (pobieranie/aktualizacja), skan jakości, konwersja. Bez interfejsu.
# $S to wspólny stan z oknem: Enc, Target, Stop, Status, Proc, Encoders, Rows, Convert.

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$AppDir = Join-Path $env:LOCALAPPDATA 'VideoConverter'
$Work = Join-Path $AppDir "tmp-$PID"
$Clips = 5

# Kolejność = priorytet: karty dedykowane, potem zintegrowana, na końcu procesor.
$EncoderDefs = @(
    @{ Id = 'hevc_nvenc'; Name = 'Karta NVIDIA (szybko)'; Pix = 'p010le'; Args = '-c:v hevc_nvenc -preset p7 -tune hq -profile:v main10 -rc vbr -b:v 0 -cq {0}' }
    @{ Id = 'hevc_amf'; Name = 'Karta AMD Radeon (szybko)'; Pix = 'p010le'; Args = '-c:v hevc_amf -usage transcoding -quality quality -profile:v main10 -rc cqp -qp_i {0} -qp_p {0}' }
    @{ Id = 'hevc_qsv'; Name = 'Grafika Intel (szybko)'; Pix = 'p010le'; Args = '-c:v hevc_qsv -preset veryslow -global_quality {0}' }
    @{ Id = 'libx265'; Name = 'Procesor x265 (bardzo wolno)'; Pix = 'yuv420p10le'; Args = '-c:v libx265 -preset fast -crf {0} -x265-params log-level=error' }
)

function Update-FFmpeg {
    New-Item -ItemType Directory -Force $AppDir | Out-Null
    $have = Get-ChildItem $AppDir -Directory -Filter 'ffmpeg-*' |
        Where-Object { Test-Path "$($_.FullName)\ffprobe.exe" } | Sort-Object LastWriteTime | Select-Object -Last 1
    try {
        $S.Status = 'Sprawdzam aktualizacje ffmpeg...'
        $rel = Invoke-RestMethod 'https://api.github.com/repos/GyanD/codexffmpeg/releases/latest' -TimeoutSec 15 -Headers @{ 'User-Agent' = 'videoconverter' }
        $dir = Join-Path $AppDir "ffmpeg-$($rel.tag_name)"
        if (-not (Test-Path "$dir\ffprobe.exe")) {
            $asset = $rel.assets | Where-Object name -like '*essentials_build.zip' | Select-Object -First 1
            $S.Status = "Pobieram ffmpeg $($rel.tag_name) ($([int]($asset.size / 1MB)) MB)..."
            $new = "$dir.new-$PID"
            New-Item -ItemType Directory -Force $new | Out-Null
            try {
                & "$env:SystemRoot\System32\curl.exe" -sSfL --retry 3 -o "$new\ff.zip" $asset.browser_download_url
                if ($LASTEXITCODE) { throw "pobieranie nie powiodło się (curl $LASTEXITCODE)" }
                if ("sha256:$((Get-FileHash "$new\ff.zip").Hash)" -ne $asset.digest) { throw 'suma kontrolna się nie zgadza' }
                & "$env:SystemRoot\System32\tar.exe" -xf "$new\ff.zip" -C $new --strip-components=2 '*/bin/ffmpeg.exe' '*/bin/ffprobe.exe'
                if ($LASTEXITCODE) { throw 'nie udało się rozpakować archiwum' }
                Remove-Item "$new\ff.zip"
                Move-Item $new $dir
            }
            finally { if (Test-Path $new) { Remove-Item $new -Recurse -Force } }
            # Stara wersja może być używana przez drugie okno; wtedy zniknie przy następnej aktualizacji.
            if ($have) { try { Remove-Item $have.FullName -Recurse -Force } catch { } }
        }
        $have = Get-Item $dir
    }
    catch {
        if (-not $have) { throw "Nie mam ffmpeg i nie mogę go pobrać: $($_.Exception.Message)" }
        $S.Note = 'brak połączenia, używam pobranej wersji'
    }
    $script:FFmpeg = "$($have.FullName)\ffmpeg.exe"
    $script:FFprobe = "$($have.FullName)\ffprobe.exe"
    $S.Version = $have.Name
}

# Uruchamia program, zwraca stdout; $OnLine dostaje każdą linię na bieżąco.
function Invoke-Tool([string]$Exe, [string]$Arguments, [scriptblock]$OnLine) {
    New-Item -ItemType Directory -Force $Work | Out-Null
    $i = New-Object Diagnostics.ProcessStartInfo $Exe, $Arguments
    $i.UseShellExecute = $false; $i.CreateNoWindow = $true; $i.WorkingDirectory = $Work
    $i.RedirectStandardOutput = $true; $i.RedirectStandardError = $true
    $i.StandardOutputEncoding = $i.StandardErrorEncoding = [Text.Encoding]::UTF8
    $p = [Diagnostics.Process]::Start($i)
    $S.Proc = $p
    try {
        try { $p.PriorityClass = 'BelowNormal' } catch { }
        $err = $p.StandardError.ReadToEndAsync()
        $out = New-Object Text.StringBuilder
        while ($null -ne ($line = $p.StandardOutput.ReadLine())) {
            if ($S.Stop) { $p.Kill(); break }
            if ($OnLine) { & $OnLine $line } else { [void]$out.AppendLine($line) }
        }
        $p.WaitForExit()
        if ($S.Stop) { throw 'Zatrzymano' }
        if ($p.ExitCode) { throw (($err.Result.Trim() -split "`n")[-1]) }
        $out.ToString()
    }
    finally { $S.Proc = $null; $p.Dispose() }
}

function Get-Encoders {
    $S.Status = 'Sprawdzam kartę graficzną...'
    foreach ($e in $EncoderDefs) {
        try {
            [void](Invoke-Tool $FFmpeg "-v error -f lavfi -i testsrc2=s=1280x720:d=0.3 -vf format=$($e.Pix) $($e.Args -f 24) -f null -")
            $e
        }
        catch { if ($S.Stop) { throw } }
    }
}

function Get-VideoInfo([string]$Path) {
    $j = Invoke-Tool $FFprobe "-v error -show_format -show_streams -of json `"$Path`"" | ConvertFrom-Json
    $v = $j.streams | Where-Object { $_.codec_type -eq 'video' -and -not $_.disposition.attached_pic } | Select-Object -First 1
    if (-not $v) { throw 'To nie jest plik wideo' }
    $n, $d = $v.avg_frame_rate -split '/'
    if (-not [double]$n -or -not [double]$d) { $n, $d = $v.r_frame_rate -split '/' }
    $size = (Get-Item -LiteralPath $Path).Length
    $sec = [double]::Parse($j.format.duration, [Globalization.CultureInfo]::InvariantCulture)
    [pscustomobject]@{
        Codec = $v.codec_name; Width = [int]$v.width; Height = [int]$v.height; Fps = [double]$n / [double]$d
        Seconds = $sec; Size = $size; Mbps = $size * 8 / $sec / 1e6
        Audio = @($j.streams | Where-Object codec_type -eq 'audio' | ForEach-Object codec_name)
        # Bity na piksel: pozwala porównać filmy o różnej rozdzielczości.
        Bpp = $size * 8 / $sec / ($v.width * $v.height * ([double]$n / [double]$d))
    }
}

function Get-Num([double]$x) { $x.ToString('0.###', [Globalization.CultureInfo]::InvariantCulture) }

# Uruchamia ffmpeg i zgłasza postęp jako ułamek 0-1 z $Seconds sekund materiału.
function Invoke-FFmpeg([string]$Arguments, [double]$Seconds, [scriptblock]$OnShare) {
    [void](Invoke-Tool $FFmpeg "-y -v error -progress pipe:1 $Arguments" {
            param($line)
            if ($line -match '^out_time_us=(\d+)') { & $OnShare ([Math]::Min(1.0, [double]$Matches[1] / 1e6 / $Seconds)) }
        })
}

# Koduje $Clips krótkich fragmentów i porównuje z oryginałem. Zwraca przepływność i VMAF najgorszego fragmentu.
# $OnTest dostaje ułamek 0-1 i opis etapu.
function Test-Quality([string]$Path, $Info, $Enc, [int]$Q, [scriptblock]$OnTest = {}) {
    # 1.0, nie 1: inaczej PowerShell wybiera Min(int, int) i zaokrągla.
    $len = [Math]::Min(1.0, $Info.Seconds / $Clips)
    $in = (0..($Clips - 1) | ForEach-Object { "-ss $(Get-Num ($Info.Seconds * ($_ + 0.5) / $Clips - $len / 2)) -t $(Get-Num $len) -i `"$Path`"" }) -join ' '
    $src = -join (0..($Clips - 1) | ForEach-Object { "[$_`:V:0]" })
    $ref = -join (1..$Clips | ForEach-Object { "[$_`:V:0]" })
    $model = if ($Info.Height -gt 1440) { 'vmaf_4k_v0.6.1' } else { 'vmaf_v0.6.1' }
    # Te same znaczniki czasu po obu stronach porównania; $ms daje prawdziwe tempo, potrzebne do postępu.
    $ms = [Math]::Max(1, [int](1000 / $Info.Fps))
    & $OnTest 0 'koduję próbkę'
    Invoke-FFmpeg "$in -filter_complex `"${src}concat=n=$Clips,format=$($Enc.Pix)[v]`" -map [v] -fps_mode passthrough $($Enc.Args -f $Q) sample.mkv" ($len * $Clips) {
        param($x) & $OnTest ($x / 2) 'koduję próbkę'
    }
    & $OnTest 0.5 'porównuję z oryginałem'
    Invoke-FFmpeg ("-i sample.mkv $in -filter_complex `"[0:v]format=yuv420p10le,settb=1/1000,setpts=N*$ms[a];" +
            "${ref}concat=n=$Clips,format=yuv420p10le,settb=1/1000,setpts=N*$ms[b];" +
            "[a][b]libvmaf=model=version=${model}:n_threads=$([Environment]::ProcessorCount):n_subsample=6:log_fmt=json:log_path=vmaf.json`" -f null -") ($len * $Clips) { param($x) & $OnTest (0.5 + $x / 2) 'porównuję z oryginałem' }
    $frames = @((Get-Content "$Work\vmaf.json" -Raw | ConvertFrom-Json).frames)
    $total = $frames[-1].frameNum + 1
    $worst = ($frames | Group-Object { [Math]::Floor($_.frameNum * $Clips / $total) } |
            ForEach-Object { ($_.Group | ForEach-Object { $_.metrics.vmaf } | Measure-Object -Average).Average } | Measure-Object -Minimum).Minimum
    [pscustomobject]@{ Q = $Q; Vmaf = $worst; Mbps = (Get-Item "$Work\sample.mkv").Length * 8 / ($len * $Clips) / 1e6 }
}

# Mierzy kilka stopni kompresji i dla każdej docelowej jakości wybiera najmocniejszy, który ją trzyma.
# Między pomiarami wartości są interpolowane, więc jedna analiza wystarcza na wszystkie opcje.
function Find-Options([string]$Path, $Info, $Enc, [double[]]$Targets, [scriptblock]$OnScan = {}) {
    $goal = $Targets | Measure-Object -Minimum -Maximum
    # Zwykle wystarczą 3-4 próby z 5; pasek przeskakuje wtedy do przodu, nigdy do tyłu.
    $step = @{ N = 0 }
    $report = { param($part, $stage) & $OnScan (($step.N + $part) / 5) $stage }
    $pts = @(foreach ($q in 20, 24, 28) { Test-Quality $Path $Info $Enc $q $report; $step.N++ })
    if ($pts[0].Vmaf -lt $goal.Maximum) { $pts = @(Test-Quality $Path $Info $Enc 14 $report) + $pts }
    $step.N++
    if ($pts[-1].Vmaf -ge $goal.Minimum) { $pts += Test-Quality $Path $Info $Enc 32 $report }
    foreach ($target in $Targets) {
        $pick = $pts[0]
        for ($n = 1; $n -lt $pts.Count; $n++) {
            $a = $pts[$n - 1]; $b = $pts[$n]
            foreach ($q in $a.Q..$b.Q) {
                $x = ($q - $a.Q) / ($b.Q - $a.Q)
                $vmaf = $a.Vmaf + $x * ($b.Vmaf - $a.Vmaf)
                if ($vmaf -ge $target) { $pick = [pscustomobject]@{ Q = $q; Vmaf = $vmaf; Mbps = $a.Mbps * [Math]::Pow($b.Mbps / $a.Mbps, $x) } }
            }
        }
        $size = [Math]::Min([double]$Info.Size, ($pick.Mbps + 0.32) * 1e6 / 8 * $Info.Seconds)
        [pscustomobject]@{ Target = $target; Q = $pick.Q; Vmaf = $pick.Vmaf; Mbps = $pick.Mbps; Size = $size }
    }
}

function Format-Size([double]$b) { if ($b -ge 1e9) { '{0:N1} GB' -f ($b / 1e9) } else { '{0:N0} MB' -f ($b / 1e6) } }

# Łuki wykresu kołowego dla udziału 0-1: Arc od góry w prawo, Rest dopełnia koło z małą przerwą.
# Jednostką jest grubość linii: koło 52 px z linią 7 px ma obwód 20,2.
function Get-Ring([double]$Share, [switch]$Single) {
    $full = 20.2; $gap = 0.3; $arc = $full * [Math]::Max(0.0, [Math]::Min(1.0, $Share))
    if ($Single) { return @{ Arc = "$(Get-Num $arc) 100"; Rest = '0 100' } }
    @{ Arc = "$(Get-Num ([Math]::Max(0.0, $arc - $gap))) 100"; Rest = "$(Get-Num ([Math]::Max(0.0, $full - $arc - $gap))) 100" }
}

# Wpisuje do wiersza prognozę dla wybranej jakości ($S.Target).
function Show-Option($r) {
    $o = $r['Options'] | Where-Object Target -eq $S.Target
    $pct = 100 * $o.Size / $r['Size']
    $r['Q'] = $o.Q; $r['Estimate'] = [double]$o.Size; $r['After'] = [double]$pct
    $r['SizeNew'] = "  →  ok. $(Format-Size $o.Size)"; $r['Saved'] = '−{0:N0}%' -f (100 - $pct); $r['SizeRing'] = Get-Ring (1 - $pct / 100)
    $r['Gain'] = if ($pct -gt 85) { 'Nie warto konwertować' } elseif ($pct -gt 50) { 'Średni zysk' } else { 'Duży zysk' }
    $r['Vmaf'] = '{0:N0}' -f $o.Vmaf; $r['VmafRing'] = Get-Ring ($o.Vmaf / 100) -Single
    $r['State_'] = "Jakość: VMAF $($r['Vmaf']) ze 100"
}
function Get-OutputPath([string]$Path) {
    Join-Path ([IO.Path]::GetDirectoryName($Path)) ([IO.Path]::GetFileNameWithoutExtension($Path) + ' - HEVC.mp4')
}

function Convert-Video([string]$Path, $Info, $Enc, [int]$Q, [scriptblock]$OnProgress) {
    $out = Get-OutputPath $Path
    if (Test-Path -LiteralPath $out) { throw 'Plik wynikowy już istnieje' }
    $part = "$out.part"
    $audio = if (@($Info.Audio | Where-Object { $_ -notin 'aac', 'ac3', 'eac3', 'mp3' }).Count) { '-c:a aac -b:a 320k' } else { '-c:a copy' }
    try {
        Invoke-FFmpeg ("-i `"$Path`" -map 0:V:0 -map 0:a? -vf format=$($Enc.Pix) $($Enc.Args -f $Q) " +
                "-g $([int]($Info.Fps * 5)) -tag:v hvc1 $audio -write_tmcd 0 -movflags +faststart -f mp4 `"$part`"") $Info.Seconds { param($x) & $OnProgress $x }
        $new = Get-VideoInfo $part
        if ([Math]::Abs($new.Seconds - $Info.Seconds) -gt 1) { throw 'Wynik ma inną długość niż oryginał' }
        Move-Item -LiteralPath $part $out
        $new
    }
    finally { if (Test-Path -LiteralPath $part) { Remove-Item -LiteralPath $part -Force } }
}
