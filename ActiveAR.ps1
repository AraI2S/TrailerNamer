# TrailerNamer optional, bounded active-image survey (Windows PowerShell 5.1).
# No full video decode, disk screenshots, or output media files.
function New-ARResult([string]$state,[string]$message,$samples=@()) {
    return [pscustomobject]@{state=$state;message=$message;samples=@($samples)}
}
function Initialize-ARAnalyzer {
    if(-not ('TrailerNamerActiveAR' -as [type])){
        Add-Type -Path (Join-Path $tool 'ActiveAR.cs') -ErrorAction Stop
    }
}
function Read-ARFrame([string]$exe,[string]$path,[int]$stream,[double]$time,[int]$timeoutMs) {
    $p=New-Object Diagnostics.Process
    $mem=New-Object IO.MemoryStream
    try {
        $at=$time.ToString('0.000',[Globalization.CultureInfo]::InvariantCulture)
        $p.StartInfo.FileName=$exe
        $p.StartInfo.Arguments='-nostdin -hide_banner -loglevel error -threads 4 -ss '+$at+' -noautorotate -i "'+$path+'" -map 0:'+$stream+' -an -sn -dn -frames:v 1 -filter_threads 1 -vf "scale=320:180:flags=area,format=gray" -pix_fmt gray -threads:v 1 -f rawvideo pipe:1'
        $p.StartInfo.UseShellExecute=$false; $p.StartInfo.CreateNoWindow=$true
        $p.StartInfo.RedirectStandardOutput=$true;$p.StartInfo.RedirectStandardError=$true
        [void]$p.Start()
        $out=$p.StandardOutput.BaseStream.CopyToAsync($mem);$err=$p.StandardError.ReadToEndAsync()
        if(-not $p.WaitForExit($timeoutMs)){try{$p.Kill();[void]$p.WaitForExit(250)}catch{};return [pscustomobject]@{ok=$false;reason='seek timeout';bytes=$null}}
        if(-not $out.Wait(250) -or -not $err.Wait(250)){return [pscustomobject]@{ok=$false;reason='pipe timeout';bytes=$null}}
        # Suppress task return values: PowerShell must not leak them into the byte array.
        [void]$out.GetAwaiter().GetResult()
        if($p.ExitCode -ne 0){return [pscustomobject]@{ok=$false;reason=('FFmpeg exit '+$p.ExitCode);bytes=$null}}
        [byte[]]$payload=$mem.ToArray()
        if($payload.Length -ne 57600){return [pscustomobject]@{ok=$false;reason=('gray bytes '+$payload.Length);bytes=$null}}
        return [pscustomobject]@{ok=$true;reason='';bytes=$payload}
    } catch {return [pscustomobject]@{ok=$false;reason=$_.Exception.Message;bytes=$null}}
    finally {$p.Dispose();$mem.Dispose()}
}
function Get-ARSupport($samples,[string]$kind,[double]$separation) {
    $group=@($samples | Where-Object {$_.kind -eq $kind})
    # A pair must have similar active ratios and be at separated timestamps.
    for($i=0;$i -lt $group.Count;$i++){
        for($j=$i+1;$j -lt $group.Count;$j++){
            if([Math]::Abs($group[$i].time-$group[$j].time) -ge $separation -and [Math]::Abs($group[$i].ratio-$group[$j].ratio) -le 0.10){return $true}
        }
    }
    return $false
}
function Get-ARSurvey([string]$path,$probe) {
    if(-not $probe.ok){return (New-ARResult 'SKIPPED' '缺少实际视频元数据。')}
    $dar=Get-Dar $probe.video
    if($dar -lt 1.73 -or $dar -gt 2.07){return (New-ARResult 'SKIPPED' '非本轮自动抽样的高容器范围；沿用已有规则。')}
    $cmd=Get-Command ffmpeg.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if(-not $cmd){$cmd=Get-Command ffmpeg -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1}
    if(-not $cmd){return (New-ARResult 'UNAVAILABLE' '找不到 FFmpeg；有效画幅未核验。')}
    $duration=0.0
    foreach($value in @($probe.video.duration,$probe.format.duration)){
        $d=0.0
        if([double]::TryParse([string]$value,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$d) -and $d -gt 0 -and -not [double]::IsInfinity($d) -and -not [double]::IsNaN($d)){$duration=$d;break}
    }
    if($duration -lt 8){return (New-ARResult 'SKIPPED' '时长未知或不足 8 秒，不进行自动扩展画幅推断。')}
    $watch=[Diagnostics.Stopwatch]::StartNew()
    $samples=New-Object 'System.Collections.Generic.List[object]'
    try {Initialize-ARAnalyzer} catch {return (New-ARResult 'UNAVAILABLE' ('有效画幅分析器无法启动：'+$_.Exception.Message))}
    $fractions=@(.10,.34,.58,.82,.22,.46,.70,.90,.16,.40,.64,.76)
    $sep=[Math]::Max(1.0,$duration*.07)
    $limit=30000
    for($i=0;$i -lt $fractions.Count;$i++){
        $remaining=$limit-[int]$watch.ElapsedMilliseconds
        if($remaining -lt 800){break}
        $time=[Math]::Round($duration*$fractions[$i],3)
        Write-Progress -Activity 'TrailerNamer' -Status ('有效画幅抽样 {0}/{1}（最多约 30 秒，证据充分即结束）' -f ($i+1),$fractions.Count) -PercentComplete ([Math]::Min(82,25+[int](57*($i+1)/$fractions.Count)))
        $frame=Read-ARFrame $cmd.Source $path ([int]$probe.video.index) $time ([Math]::Min(5000,$remaining))
        if($frame.ok){
            $r=[TrailerNamerActiveAR]::Inspect([byte[]]$frame.bytes,320,180,$dar)
            $samples.Add([pscustomobject]@{time=$time;kind=$r.Kind;ratio=$r.Ratio;reason=$r.Reason})
        }else{$samples.Add([pscustomobject]@{time=$time;kind='FAILED';ratio=0.0;reason=$frame.reason})}
        if((Get-ARSupport $samples 'TALL' $sep) -and (Get-ARSupport $samples 'WIDE' $sep)){break}
    }
    $a=@($samples.ToArray());$t=@($a|Where-Object {$_.kind -eq 'TALL'}).Count;$w=@($a|Where-Object {$_.kind -eq 'WIDE'}).Count;$f=@($a|Where-Object {$_.kind -eq 'FAILED'}).Count
    $summary=('有效画幅：{0} 次抽样，1.85/1.90 候选 {1}，宽画幅候选 {2}，失败 {3}，耗时 {4:F1} 秒。' -f $a.Count,$t,$w,$f,$watch.Elapsed.TotalSeconds)
    if((Get-ARSupport $a 'TALL' $sep) -and (Get-ARSupport $a 'WIDE' $sep)){
        return (New-ARResult 'MIXED' ($summary+' 多处有效画幅变化证据，建议 IMAX；请核对是否为正片镜头的扩展而非字卡或普通构图变化。') $a)
    }
    if($a.Count -eq 0 -or $f -eq $a.Count){return (New-ARResult 'UNAVAILABLE' ($summary+' 未取得可用截图。') $a)}
    return (New-ARResult 'INCONCLUSIVE' ($summary+' 未建立充分的混合画幅证据；不自动添加或删除 IMAX。') $a)
}
function Test-ARAnalyzer {
    Initialize-ARAnalyzer
    # Generate deterministic bright, textured synthetic images with exact black borders.
    foreach($c in @(@('TALL',0,0,1.9),@('WIDE',18,0,1.9),@('UNCERTAIN',0,35,1.9),@('UNCERTAIN',90,0,1.9),@('TALL',6,0,(16.0/9.0)),@('WIDE',23,0,(16.0/9.0)))){
        [byte[]]$pixels=New-Object byte[] 57600
        $top=[int]$c[1];$side=[int]$c[2]
        for($y=$top;$y -lt 180-$top;$y++){for($x=$side;$x -lt 320-$side;$x++){$pixels[$y*320+$x]=[byte](60+(($x*17+$y*31)%170))}}
        $r=[TrailerNamerActiveAR]::Inspect($pixels,320,180,[double]$c[3])
        if($r.Kind -ne $c[0]){throw ('ActiveAR synthetic test failed: expected '+$c[0]+' got '+$r.Kind+' / '+$r.Reason)}
        Write-Host ('PASS AR: '+$r.Kind+' '+$r.Ratio.ToString('F3'))
    }
    $pair=@([pscustomobject]@{kind='TALL';time=10;ratio=1.90},[pscustomobject]@{kind='TALL';time=35;ratio=1.89},[pscustomobject]@{kind='WIDE';time=45;ratio=2.39},[pscustomobject]@{kind='WIDE';time=70;ratio=2.38})
    if(-not (Get-ARSupport $pair 'TALL' 10) -or -not (Get-ARSupport $pair 'WIDE' 10) -or (Get-ARSupport $pair 'TALL' 30)){throw 'ActiveAR repeated-evidence test failed'}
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
        $p.StartInfo.Arguments='-nostdin -v error -y -f lavfi -i testsrc2=size=320x180:rate=12:duration=12 -vf "'+$vf+'" -c:v mpeg4 -q:v 2 "'+$temp+'"'
        $p.StartInfo.UseShellExecute=$false;$p.StartInfo.CreateNoWindow=$true
        [void]$p.Start()
        if(-not $p.WaitForExit(10000)){try{$p.Kill();[void]$p.WaitForExit(250)}catch{};throw 'AR media fixture creation timeout'}
        if($p.ExitCode -ne 0){throw 'AR media fixture creation failed'}
        $probe=Get-Probe $temp
        if(-not $probe.ok){Write-Host ('SKIP AR media fixture: '+$probe.error);return}
        try{$result=Get-ARSurvey $temp $probe}finally{Write-Progress -Activity 'TrailerNamer' -Completed}
        foreach($sample in $result.samples){Write-Host ('AR fixture: '+$sample.time+' '+$sample.kind+' '+$sample.ratio)}
        if($result.state -ne 'MIXED'){throw ('AR media fixture expected MIXED; got '+$result.state+'; '+$result.message)}
        Write-Host 'PASS AR: native FFprobe + FFmpeg gray pipe + C# classifier + repeated-evidence survey'
    }finally{$p.Dispose();if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue}}
}
