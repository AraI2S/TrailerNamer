# Bounded seeks, in-memory gray frames and actual decoded timestamps.
function New-ARResult([string]$state, [string]$message, $samples = @()) {
    [pscustomobject]@{ state = $state; message = $message; samples = @($samples) }
}

function Initialize-ARAnalyzer {
    if (-not ('TrailerNamerActiveAR' -as [type])) {
        Add-Type -Path (Join-Path $tool 'ActiveAR.cs') -ErrorAction Stop
    }
}

function Read-ARFrame([string]$exe, [string]$path, [int]$stream, [double]$time, [int]$timeoutMs, [string]$mode,
    [Threading.CancellationToken]$cancellation = [Threading.CancellationToken]::None) {
    $cancellation.ThrowIfCancellationRequested()
    $p = New-Object Diagnostics.Process
    $mem = New-Object IO.MemoryStream
    $culture = [Globalization.CultureInfo]::InvariantCulture
    try {
        $at = $time.ToString('0.000', $culture)
        $videoFilter = 'scale=320:180:flags=area,format=gray,showinfo=checksum=0'
        $seekOptions = switch ($mode) {
            'keyframe' { '-threads 1 -skip_frame nokey -noaccurate_seek' }
            'keyframe-hardware' { '-threads 1 -hwaccel auto -skip_frame nokey -noaccurate_seek' }
            'precise-hardware' { '-threads 2 -hwaccel auto' }
            default { '-threads 4' }
        }
        if ($mode -like 'd3d11-*') {
            $seekOptions = '-threads 2 -hwaccel d3d11va -hwaccel_output_format d3d11'
            $videoFilter = 'hwdownload,format=' + $mode.Substring(6) + ',' + $videoFilter
        }
        $p.StartInfo.FileName = $exe
        $p.StartInfo.Arguments = '-nostdin -hide_banner -loglevel info -copyts -start_at_zero ' +
            $seekOptions + ' -ss ' + $at + ' -noautorotate -i "' + $path + '" -map 0:' + $stream +
            ' -an -sn -dn -filter_threads 1 -vf "' + $videoFilter + '"' +
            ' -frames:v 1 -pix_fmt gray -threads:v 1 -f rawvideo pipe:1'
        $p.StartInfo.UseShellExecute = $false
        $p.StartInfo.CreateNoWindow = $true
        $p.StartInfo.RedirectStandardOutput = $true
        $p.StartInfo.RedirectStandardError = $true
        [void]$p.Start()
        $copy = $p.StandardOutput.BaseStream.CopyToAsync($mem)
        $stderr = $p.StandardError.ReadToEndAsync()
        $wait = [Diagnostics.Stopwatch]::StartNew()
        while (-not $p.WaitForExit([Math]::Max(0, [Math]::Min(100, $timeoutMs - [int]$wait.ElapsedMilliseconds)))) {
            if ($cancellation.IsCancellationRequested -or $wait.ElapsedMilliseconds -ge $timeoutMs) {
                try { $p.Kill(); [void]$p.WaitForExit(150) } catch {}
                $cancellation.ThrowIfCancellationRequested()
                return [pscustomobject]@{ ok = $false; reason = 'seek timeout' }
            }
        }
        if (-not $copy.Wait(150) -or -not $stderr.Wait(150)) {
            return [pscustomobject]@{ ok = $false; reason = 'pipe timeout' }
        }
        if ($p.ExitCode -ne 0 -or $mem.Length -ne 57600) {
            return [pscustomobject]@{ ok = $false; reason = 'FFmpeg did not return one complete gray frame' }
        }
        if ($stderr.Result -notmatch 'n:\s*0\s+pts:\s*-?\d+\s+pts_time:(-?[\d.eE+\-]+)') {
            return [pscustomobject]@{ ok = $false; reason = 'missing decoded timestamp' }
        }
        $actual = [double]::Parse($Matches[1], $culture)
        return [pscustomobject]@{ ok = $true; bytes = $mem.ToArray(); time = $actual }
    } catch {
        return [pscustomobject]@{ ok = $false; reason = $_.Exception.Message }
    } finally {
        $p.Dispose()
        $mem.Dispose()
    }
}

function Get-ARSupport($samples, [string]$kind, [double]$separation, [double]$boundary) {
    $group = @($samples | Where-Object {
        $_.kind -eq $kind -and $(if ($kind -eq 'TALL') { $_.ratio -le $boundary } else { $_.ratio -ge $boundary })
    })
    for ($i = 0; $i -lt $group.Count; $i++) {
        for ($j = $i + 1; $j -lt $group.Count; $j++) {
            if ([Math]::Abs($group[$i].time - $group[$j].time) -ge $separation -and
                [Math]::Abs($group[$i].ratio - $group[$j].ratio) -le .09) { return $true }
        }
    }
    return $false
}

function Test-ARMixedEvidence($samples, [double]$separation) {
    foreach ($boundary in @($samples | Where-Object kind -eq 'TALL' | Select-Object -ExpandProperty ratio -Unique)) {
        if ((Get-ARSupport $samples 'WIDE' $separation ($boundary + .16)) -and
            (Get-ARSupport $samples 'TALL' $separation $boundary)) { return $true }
    }
    return $false
}

function Get-ARFollowUpFractions($samples, [double]$duration) {
    $landed = @($samples | Where-Object { $null -ne $_.time })
    if ($landed.Count -lt 4) { return }
    $offsets = @($landed | ForEach-Object { [Math]::Abs($_.time - $_.requested) } | Sort-Object)
    if ($offsets[[int][Math]::Floor($offsets.Count / 2)] -gt [Math]::Max(.7, $duration * .02)) { return }
    $times = @($duration * .04) + @($landed | Sort-Object time | Select-Object -ExpandProperty time) + @($duration * .96)
    $gaps = for ($i = 1; $i -lt $times.Count; $i++) {
        $gap = $times[$i] - $times[$i - 1]
        if ($gap -ge [Math]::Max(1.5, $duration * .045)) {
            [pscustomobject]@{ width = $gap; midpoint = ($times[$i] + $times[$i - 1]) / 2 / $duration }
        }
    }
    $gaps | Sort-Object width -Descending | Select-Object -First 10 -ExpandProperty midpoint
}

function Get-ARNearbyFractions($samples, [double]$duration, [double]$separation) {
    $kind = if (Get-ARSupport $samples 'TALL' $separation 2.07) { 'WIDE' } else { 'TALL' }
    $confirmed = @($samples | Where-Object kind -eq $kind | Select-Object -ExpandProperty time)
    $candidates = $samples | Where-Object {
        $_.kind -eq 'UNCERTAIN' -and $_.reason -like 'insufficient picture*' -and
        $(if ($kind -eq 'WIDE') { $_.ratio -ge 2.10 -and $_.ratio -le 2.75 }
          else { $_.ratio -ge 1.74 -and $_.ratio -le 2.07 })
    }
    foreach ($candidate in $candidates) {
        $time = $candidate.time + .85
        if ($time -ge $duration * .965 -or @($confirmed | Where-Object { [Math]::Abs($_ - $time) -lt $separation }).Count) { continue }
        $time / $duration
    }
}

function Get-ARSurvey([string]$path, $probe,
    [Threading.CancellationToken]$cancellation = [Threading.CancellationToken]::None) {
    $cancellation.ThrowIfCancellationRequested()
    if (-not $probe.ok) { return (New-ARResult 'SKIPPED' '缺少实际视频元数据。') }
    $dar = Get-Dar $probe.video
    if ($dar -lt 1.73 -or $dar -gt 2.07) {
        return (New-ARResult 'SKIPPED' '容器画幅超出自动调查范围。')
    }
    $command = Get-Command ffmpeg.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $command) { $command = Get-Command ffmpeg -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1 }
    if (-not $command) { return (New-ARResult 'UNAVAILABLE' '找不到 FFmpeg；有效画幅未核验。') }
    $duration = 0.0
    foreach ($value in @($probe.video.duration, $probe.format.duration)) {
        $parsed = 0.0
        if ([double]::TryParse([string]$value, [Globalization.NumberStyles]::Float,
            [Globalization.CultureInfo]::InvariantCulture, [ref]$parsed) -and $parsed -gt 0 -and
            -not [double]::IsInfinity($parsed)) { $duration = $parsed; break }
    }
    if ($duration -lt 8) { return (New-ARResult 'SKIPPED' '时长未知或不足 8 秒，未抽查有效画幅。') }

    $clock = [Diagnostics.Stopwatch]::StartNew()
    try { Initialize-ARAnalyzer } catch {
        return (New-ARResult 'UNAVAILABLE' ('有效画幅分析器无法启动：' + $_.Exception.Message))
    }
    $samples = New-Object 'System.Collections.Generic.List[object]'
    $separation = [Math]::Max(1.0, $duration * .07)
    $budget = 15000
    $keyframeBudget = 9000
    $mixed = $false
    $hardwareFailed = $false
    $surfaceMode = ''
    if ([int]$probe.video.width -ge 6000) {
        $surfaceMode = switch ($probe.video.pix_fmt) {
            'yuv420p' { 'd3d11-nv12' }
            'yuv420p10le' { 'd3d11-p010le' }
            default { '' }
        }
    }

    # The first pass covers the runtime quickly. The second checks positions between keyframes.
    $passes = @(
        @{ mode = 'keyframe'; name = 'initial'; fractions = @(.12,.37,.62,.86,.23,.49,.74,.92,.17,.31,.56,.80,.28,.68) }
        @{ mode = 'keyframe'; name = 'gaps' }
        @{ mode = 'precise'; name = 'precise'; fractions = @(.55,.75,.35,.15,.65,.85,.45,.25) }
    )
    foreach ($pass in $passes) {
        $limit = $budget
        $fractions = $pass.fractions
        if ($pass.name -eq 'initial') { $limit = $keyframeBudget }
        if ($pass.name -eq 'gaps') {
            $limit = [Math]::Min($budget - 2500, $clock.ElapsedMilliseconds + 4500)
            $fractions = @(Get-ARFollowUpFractions $samples $duration)
        }
        if ($pass.name -eq 'precise') {
            $nearby = @(Get-ARNearbyFractions $samples $duration $separation | Select-Object -First 2)
            $fractions = $nearby + $fractions
            if (-not @($samples | Where-Object kind -eq 'WIDE').Count) {
                $fractions = @($fractions | Select-Object -First 5)
            }
        }
        foreach ($fraction in $fractions) {
            $cancellation.ThrowIfCancellationRequested()
            $mode = $pass.mode
            $remaining = $limit - [int]$clock.ElapsedMilliseconds
            if ($remaining -lt 500) { break }
            $time = [Math]::Round($duration * $fraction, 3)
            if ($pass.mode -eq 'precise') {
                if (@($samples | Where-Object { $null -ne $_.time -and [Math]::Abs($_.time - $time) -lt .65 }).Count) { continue }
            }
            $hardwareHeight = if ($pass.mode -eq 'keyframe') { 2000 } else { 1080 }
            if (-not $hardwareFailed -and [int]$probe.video.height -ge $hardwareHeight) {
                $mode += '-hardware'
            }
            if ($pass.mode -eq 'precise' -and $surfaceMode) { $mode = $surfaceMode }
            $timeout = if ($pass.mode -eq 'keyframe') { 2250 } else { 2750 }
            $status = '有效画幅抽查 · {0:F1}s 位置 · 已耗时 {1:F1}s' -f $time, $clock.Elapsed.TotalSeconds
            Write-Progress -Activity 'TrailerNamer' -Status $status -PercentComplete ([Math]::Min(82, 25 + [int](57 * $clock.ElapsedMilliseconds / $budget)))
            $frame = Read-ARFrame $command.Source $path ([int]$probe.video.index) $time ([Math]::Min($timeout, $remaining)) $mode $cancellation
            $cancellation.ThrowIfCancellationRequested()
            if (-not $frame.ok -and $mode -like 'd3d11-*' -and $frame.reason -ne 'seek timeout') {
                $surfaceMode = ''
                $remaining = $limit - [int]$clock.ElapsedMilliseconds
                if ($remaining -ge 500) {
                    $mode = if ($hardwareFailed) { 'precise' } else { 'precise-hardware' }
                    $frame = Read-ARFrame $command.Source $path ([int]$probe.video.index) $time ([Math]::Min($timeout, $remaining)) $mode $cancellation
                    $cancellation.ThrowIfCancellationRequested()
                }
            }
            if (-not $frame.ok -and $mode -like '*-hardware' -and $frame.reason -ne 'seek timeout') {
                $hardwareFailed = $true
                $remaining = $limit - [int]$clock.ElapsedMilliseconds
                if ($remaining -ge 500) {
                    $mode = $pass.mode
                    $frame = Read-ARFrame $command.Source $path ([int]$probe.video.index) $time ([Math]::Min($timeout, $remaining)) $mode $cancellation
                    $cancellation.ThrowIfCancellationRequested()
                }
            }
            if (-not $frame.ok) {
                $samples.Add([pscustomobject]@{ requested = $time; time = $null; kind = 'FAILED'; ratio = 0.0; reason = $frame.reason; mode = $mode })
                continue
            }
            if ($frame.time -lt $duration * .035 -or $frame.time -gt $duration * .965) { continue }
            if (@($samples | Where-Object { $null -ne $_.time -and [Math]::Abs($_.time - $frame.time) -lt .08 }).Count) { continue }
            $picture = [TrailerNamerActiveAR]::Inspect([byte[]]$frame.bytes, 320, 180, $dar)
            $samples.Add([pscustomobject]@{ requested = $time; time = $frame.time; kind = $picture.Kind; ratio = $picture.Ratio; reason = $picture.Reason; mode = $mode })
            $mixed = Test-ARMixedEvidence $samples $separation
            if ($mixed) { break }
        }
        if ($mixed) { break }
    }
    $all = @($samples.ToArray())
    $tall = @($all | Where-Object kind -eq 'TALL').Count
    $wide = @($all | Where-Object kind -eq 'WIDE').Count
    $failed = @($all | Where-Object kind -eq 'FAILED').Count
    $summary = '有效画幅：{0} 个不同落点，扩展候选 {1}，宽银幕候选 {2}，取帧失败 {3}，耗时 {4:F1} 秒。' -f ($all.Count - $failed), $tall, $wide, $failed, $clock.Elapsed.TotalSeconds
    if ($mixed) {
        return (New-ARResult 'MIXED' ($summary + ' 两种画幅均有多处证据，建议 IMAX。') $all)
    }
    if ($all.Count -eq $failed) {
        return (New-ARResult 'UNAVAILABLE' ($summary + ' 未取得可用视频帧。') $all)
    }
    return (New-ARResult 'INCONCLUSIVE' ($summary + ' 混合画幅证据不足，保留原命名判断。') $all)
}


function Test-ARAnalyzer {
    Initialize-ARAnalyzer
    # Generate deterministic bright, textured synthetic images with exact black borders.
    foreach($c in @(@('TALL',0,0,1.9),@('WIDE',18,0,1.9),@('UNCERTAIN',0,35,1.9),@('UNCERTAIN',90,0,1.9),@('TALL',0,0,(16.0/9.0)),@('TALL',6,0,(16.0/9.0)),@('WIDE',23,0,(16.0/9.0)))){
        [byte[]]$pixels=New-Object byte[] 57600
        $top=[int]$c[1];$side=[int]$c[2]
        for($y=$top;$y -lt 180-$top;$y++){for($x=$side;$x -lt 320-$side;$x++){$pixels[$y*320+$x]=[byte](60+(($x*17+$y*31)%170))}}
        $r=[TrailerNamerActiveAR]::Inspect($pixels,320,180,[double]$c[3])
        if($r.Kind -ne $c[0]){throw ('ActiveAR synthetic test failed: expected '+$c[0]+' got '+$r.Kind+' / '+$r.Reason)}
        Write-Host ('PASS AR: '+$r.Kind+' '+$r.Ratio.ToString('F3'))
    }
    [byte[]]$titleCard = New-Object byte[] 57600
    for ($y = 67; $y -lt 113; $y++) {
        for ($x = 76; $x -lt 244; $x++) {
            if ($y % 11 -lt 3 -and $x % 7 -lt 4) { $titleCard[$y * 320 + $x] = 190 }
        }
    }
    if ([TrailerNamerActiveAR]::Inspect($titleCard,320,180,1.9).Kind -ne 'UNCERTAIN') {
        throw 'A text card must not supply aspect evidence'
    }
    Write-Host 'PASS AR: text card excluded'
    $pair=@([pscustomobject]@{kind='TALL';time=10;ratio=1.90},[pscustomobject]@{kind='TALL';time=35;ratio=1.89},[pscustomobject]@{kind='WIDE';time=45;ratio=2.39},[pscustomobject]@{kind='WIDE';time=70;ratio=2.38})
    if(-not (Test-ARMixedEvidence $pair 10) -or (Test-ARMixedEvidence $pair 30)){throw 'ActiveAR repeated-evidence test failed'}
    $pair[3].time=$pair[2].time
    if(Test-ARMixedEvidence $pair 10){throw 'Repeated decoded timestamp must not count as independent evidence'}
    $pair[3].time=70
    $pair[0].ratio=2.02;$pair[1].ratio=2.02;$pair[2].ratio=2.17;$pair[3].ratio=2.17
    if(Test-ARMixedEvidence $pair 10){throw 'Small aspect differences must not trigger mixed evidence'}
    Write-Host 'PASS AR: separated repeated evidence'
}

function Test-ARVideo {
    $cmd=Get-Command ffmpeg.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if(-not $cmd){$cmd=Get-Command ffmpeg -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1}
    if(-not $cmd){Write-Host 'SKIP AR media fixture: FFmpeg not found';return}
    $temp=Join-Path ([IO.Path]::GetTempPath()) ('TrailerNamer-AR-test-'+[guid]::NewGuid().ToString('N')+'.mkv')
    $p=New-Object Diagnostics.Process
    try {
        $vf="drawbox=x=0:y=0:w=iw:h=6:color=black:t=fill:enable='lt(mod(t,6),3)',drawbox=x=0:y=ih-6:w=iw:h=6:color=black:t=fill:enable='lt(mod(t,6),3)',drawbox=x=0:y=0:w=iw:h=23:color=black:t=fill:enable='gte(mod(t,6),3)',drawbox=x=0:y=ih-23:w=iw:h=23:color=black:t=fill:enable='gte(mod(t,6),3)'"
        $p.StartInfo.FileName=$cmd.Source
        $p.StartInfo.Arguments='-nostdin -v error -y -f lavfi -i testsrc2=size=320x180:rate=12:duration=12 -vf "'+$vf+'" -c:v mpeg4 -g 12 -sc_threshold 0 -q:v 2 "'+$temp+'"'
        $p.StartInfo.UseShellExecute=$false;$p.StartInfo.CreateNoWindow=$true
        [void]$p.Start()
        if(-not $p.WaitForExit(10000)){try{$p.Kill();[void]$p.WaitForExit(250)}catch{};throw 'AR media fixture creation timeout'}
        if($p.ExitCode -ne 0){throw 'AR media fixture creation failed'}
        $probe=Get-Probe $temp
        if(-not $probe.ok){Write-Host ('SKIP AR media fixture: '+$probe.error);return}
        $key=Read-ARFrame $cmd.Source $temp ([int]$probe.video.index) 1.5 3500 'keyframe'
        $exact=Read-ARFrame $cmd.Source $temp ([int]$probe.video.index) 1.5 3500 'precise'
        if (-not $key.ok -or -not $exact.ok -or [Math]::Abs($key.time - 1) -gt .05 -or [Math]::Abs($exact.time - 1.5) -gt .09) {
            throw 'The keyframe timestamp and requested precise position must be distinguishable'
        }
        Write-Host 'PASS AR: actual keyframe timestamp differs from the precise position'
        try{$result=Get-ARSurvey $temp $probe}finally{Write-Progress -Activity 'TrailerNamer' -Completed}
        foreach($sample in $result.samples){Write-Host ('AR fixture: '+$sample.time+' '+$sample.kind+' '+$sample.ratio)}
        if($result.state -ne 'MIXED'){throw ('AR media fixture expected MIXED; got '+$result.state+'; '+$result.message)}
        Write-Host 'PASS AR: native FFprobe + FFmpeg gray pipe + C# classifier + repeated-evidence survey'
    }finally{$p.Dispose();if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue}}
}
