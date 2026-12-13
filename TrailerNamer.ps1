# TrailerNamer 1.1.2 | Windows PowerShell 5.1
param([string]$VideoPath, [switch]$SelfTest, [switch]$SkipAR)
$ErrorActionPreference = 'Stop'
$tool = $PSScriptRoot
. (Join-Path $tool 'ActiveAR.ps1')
# Windows PowerShell 5.1 may return a JSON array as a single pipeline object.
# Assign first, then enumerate the result explicitly in the array expression.
$titleData = Get-Content -LiteralPath (Join-Path $tool 'Titles.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$arData = Get-Content -LiteralPath (Join-Path $tool 'KnownAR.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$script:titles = @($titleData)
$script:arRecords = @($arData)
$script:exts = @('.mkv','.mp4','.mov','.m4v','.avi','.webm','.ts','.m2ts','.mpg','.mpeg','.wmv','.mxf')
function Clean([string]$s) { return (($s -replace '[\p{Cf}\p{Cc}]',' ' -replace '_',' ' -replace '\s+',' ').Trim()) }
function Key([string]$s) { return (($s.Normalize([Text.NormalizationForm]::FormKC) -replace '[^\p{L}\p{Nd}]','').ToLowerInvariant()) }
function Pascal([string]$s) {
    $s = $s -replace '[\u0027\u2018\u2019]',''
    $parts = @([regex]::Matches($s,'[\p{L}\p{Nd}]+') | ForEach-Object { $_.Value })
    $out = foreach($p in $parts) {
        if ($p -cmatch '^(?:[IVXLCDM]{2,5}|[A-Z]+\d+)$') { $p }
        elseif ($p -cmatch '[a-z].*[A-Z]') { $p.Substring(0,1).ToUpperInvariant()+$p.Substring(1) }
        else { $p.Substring(0,1).ToUpperInvariant()+$p.Substring(1).ToLowerInvariant() }
    }
    return ($out -join '')
}
function Find-Title([string]$title,[string]$year) {
    $k = Key $title
    if (-not $k) { return }
    $hits = @($script:titles | Where-Object { $r=$_; @($r.aliases | Where-Object { (Key $_) -eq $k }).Count -gt 0 })
    if ($year) { $hits = @($hits | Where-Object {$_.year -eq $year}) }
    if ($hits.Count -eq 1) { return $hits[0] }
}
# These tokens mark a descriptor, not a film title. Never search inside the title after it has been separated.
$script:marker = '(?i)(?<![\p{L}\p{Nd}])(?:IMAX|(?:(?:For[\s-]+Your[\s-]+Consideration|ForYourConsideration|FYC|F\.Y\.C\.?)|Awards?|Festival|Domestic|Main|Full|Promotional|Concept|Launch)\s+(?:Trailer|TLR)(?![\w-])|(?:Complete\s+)?Official(?:\s+Countdown|\s+Teaser)?\s+Trailer|(?:Official\s+Final|Final\s+Official|Final|International|Red\s+Band|Green\s+Band|Theatrical|Extended|First\s+Look|Announcement)\s+(?:Trailer|TLR)(?![\w-])|Special\s+Look(?:\s+Trailer)?|Sneak\s+Peek|Teaser(?:\s+Trailer)?|Exclusive\s+Trailer|Tr[aá]iler|TLR(?=[\s\-\d]|$)|T\d+[A-Za-z]?\b|Preshow|Prologue|AP)(?![\p{L}])'
$script:resWord = '(?:\d{3,5}\s*[xX×]\s*\d{3,5}|(?:8|6|5|4|3|2)K(?:\s+Ultra\s+HD)?|2160P|4320P|1440P|1080P|720P|480P|UHD|FHD|HD)'
function Get-Tier([int]$w,[int]$h) {
    # Width-based library classes (cinema crops), not a claim about acquisition resolution.
    switch ($w) {
        {$_ -in 3840,4096} {return '4K'}
        {$_ -in 7680,8192} {return '8K'}
        {$_ -in 1920} {return '1080P'}
        {$_ -in 2048} {return '2K'}
        {$_ -in 2976,3240} {return '3K'}
        2560 {return '1440P'}
        1280 {return '720P'}
        5120 {return '5K'}
        6144 {return '6K'}
        default {if ($w -gt 0 -and $h -gt 0) {return ('{0}x{1}' -f $w,$h)} }
    }
}
function Name-Tier([string]$s) {
    $m=[regex]::Match($s,'(?i)(?<!\w)(\d{3,5})\s*[x×]\s*(\d{3,5})(?!\w)')
    if ($m.Success) {return (Get-Tier ([int]$m.Groups[1].Value) ([int]$m.Groups[2].Value))}
    $m=[regex]::Match($s,'(?i)(?<!\w)(8K|6K|5K|4K|3K|2K|4320P|2160P|1440P|1080P|720P|480P|UHD|FHD|HD)(?!\w)')
    if($m.Success){switch($m.Value.ToUpperInvariant()){'4320P'{return '8K'} '2160P'{return '4K'} 'UHD'{return '4K'} 'FHD'{return '1080P'} default{return $m.Value.ToUpperInvariant()}}}
    return ''
}
function Get-Probe([string]$path) {
    $cmd=Get-Command ffprobe.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if(-not $cmd){$cmd=Get-Command ffprobe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1}
    if(-not $cmd){return [pscustomobject]@{ok=$false;error='找不到 FFprobe；仅依据文件名建议。';video=$null;audio=@();format=$null}}
    $p=New-Object Diagnostics.Process
    try {
        $p.StartInfo.FileName=$cmd.Source
        # Windows file paths cannot contain a double quote. Full path cannot end in a directory slash.
        $p.StartInfo.Arguments='-v error -show_streams -show_format -of json "'+$path+'"'
        $p.StartInfo.UseShellExecute=$false; $p.StartInfo.CreateNoWindow=$true
        $p.StartInfo.RedirectStandardOutput=$true; $p.StartInfo.RedirectStandardError=$true
        $p.StartInfo.StandardOutputEncoding=[Text.Encoding]::UTF8; $p.StartInfo.StandardErrorEncoding=[Text.Encoding]::UTF8
        [void]$p.Start(); $o=$p.StandardOutput.ReadToEndAsync(); $e=$p.StandardError.ReadToEndAsync()
        if(-not $p.WaitForExit(12000)){try{$p.Kill()}catch{};return [pscustomobject]@{ok=$false;error='FFprobe 超时（12 秒）；仅依据文件名建议。';video=$null;audio=@();format=$null}}
        if(-not $o.Wait(1000) -or -not $e.Wait(1000)){throw 'FFprobe output timeout'}
        if($p.ExitCode -ne 0){throw $e.Result}
        $j=$o.Result | ConvertFrom-Json
        $v=@($j.streams | Where-Object {$_.codec_type -eq 'video' -and $_.disposition.attached_pic -ne 1})
        if($v.Count -ne 1){throw ('需要恰好一条有效视频流，实际为 '+$v.Count)}
        if([int]$v[0].width -le 0 -or [int]$v[0].height -le 0){throw 'Invalid dimensions'}
        return [pscustomobject]@{ok=$true;error='';video=$v[0];audio=@($j.streams|Where-Object {$_.codec_type -eq 'audio'});format=$j.format}
    } catch {return [pscustomobject]@{ok=$false;error=('FFprobe: '+$_.Exception.Message);video=$null;audio=@();format=$null}}
    finally {$p.Dispose()}
}
function Get-Dar($v) {
    if(-not $v){return 0.0}
    $r=[double]$v.width/[double]$v.height
    if([string]$v.sample_aspect_ratio -match '^(\d+):(\d+)$' -and [double]$Matches[1] -gt 0 -and [double]$Matches[2] -gt 0){$r=$r*[double]$Matches[1]/[double]$Matches[2]}
    elseif([string]$v.display_aspect_ratio -match '^(\d+):(\d+)$' -and [double]$Matches[1] -gt 0 -and [double]$Matches[2] -gt 0){$r=[double]$Matches[1]/[double]$Matches[2]}
    return $r
}
function Format-Descriptor([string]$tail) {
    # Preserve arbitrary version/language/production qualifiers. Strip only recognisable technical metadata.
    $tail=$tail.Trim([char[]]' -')
    $tail=$tail -replace ('(?i)\[(?:Original\s+)?'+$script:resWord+'\]'), ' '
    # Shield user-authored bracket/parenthesis qualifiers from automatic cleanup.
    $held=New-Object 'System.Collections.Generic.List[string]'
    foreach($q in [regex]::Matches($tail,'\[[^\]]+\]|\([^()]+\)')){if($tail.Contains($q.Value)){$n=$held.Count;$held.Add($q.Value);$tail=$tail.Replace($q.Value,('@@Q'+$n+'@@'))}}
    # A technical run must start at a dimension or codec with multiple recognised tokens, and end at the end of the descriptor.
    $tok='(?:HEVC|H\.?26[45]|AVC|x26[45]|AV1|VP9|DTS(?:[- ]H[DA])?(?:[- ]MA)?|AC[- ]?3|EAC3|AAC|FLAC|PCM|PDA|Stereo|Mono|[2457]\.[01]|20|51|71|420|422|444|\d{1,2}\s*bit|\d+(?:\.\d+)?\s*(?:fps|Mbps|kbps)|pass\d+|'+$script:resWord+')'
    $tail=$tail -replace '(?i)\s+(?:1080|2160)\s+PDA\s+(?:51|20)\s*$',' '
    $tail=$tail -replace ('(?i)(?:^|\s)'+$script:resWord+'(?:\s+'+$tok+')*\s*$'),' '
    $tail=$tail -replace ('(?i)(?:^|\s)(?:HEVC|H\.?26[45]|AVC|x26[45]|AV1|VP9|DTS(?:[- ]H[DA])?(?:[- ]MA)?|PCM|PDA|AAC|FLAC)(?:\s+'+$tok+')+\s*$'),' '
    $tail=$tail -replace ('(?i)(?<![\w\[\-])'+$script:resWord+'(?![\w\]\-])'),' '
    # Remaining historic source labels.
    $tail=$tail -replace '(?i)\s+PDA\s+(?:51|20)(?:\s+pass\d+)?\s*$',' '
    $tail=$tail -replace '(?i)\bTráiler\b','Trailer'
    # Retain existing TLR-type tokens; type phrases, numbered codes and bare Trailer.
    $rules=@(
      @('(?i)(?<![\w-])(?:(?:For[\s-]+Your[\s-]+Consideration|ForYourConsideration|FYC|F\.Y\.C\.?)\s+(?:Trailer|TLR)(?![\w-])|(?:Trailer|TLR)\s+(?:-\s*)?(?:For[\s-]+Your[\s-]+Consideration|ForYourConsideration|FYC|F\.Y\.C\.?)(?![\w-])|TLR-(?:For[\s-]+Your[\s-]+Consideration|ForYourConsideration|FYC|F\.Y\.C\.?)(?![\w-]))','TLR-ForYourConsideration'),
      @('(?i)(?<![\w-])(?:Awards?\s+(?:Trailer|TLR)(?![\w-])|(?:Trailer|TLR)\s+(?:-\s*)?Awards?(?![\w-])|TLR-Awards?(?![\w-]))','TLR-Awards'),
      @('(?i)(?<![\w-])(?:Festival\s+(?:Trailer|TLR)(?![\w-])|(?:Trailer|TLR)\s+(?:-\s*)?Festival(?![\w-])|TLR-Festival(?![\w-]))','TLR-Festival'),
      @('(?i)(?<![\w-])(?:Domestic\s+(?:Trailer|TLR)(?![\w-])|(?:Trailer|TLR)\s+(?:-\s*)?Domestic(?![\w-])|TLR-Domestic(?![\w-]))','TLR-Domestic'),
      @('(?i)(?<![\w-])(?:Main\s+(?:Trailer|TLR)(?![\w-])|(?:Trailer|TLR)\s+(?:-\s*)?Main(?![\w-])|TLR-Main(?![\w-]))','TLR-Main'),
      @('(?i)(?<![\w-])(?:Full\s+(?:Trailer|TLR)(?![\w-])|(?:Trailer|TLR)\s+(?:-\s*)?Full(?![\w-])|TLR-Full(?![\w-]))','TLR-Full'),
      @('(?i)(?<![\w-])(?:Promotional\s+(?:Trailer|TLR)(?![\w-])|(?:Trailer|TLR)\s+(?:-\s*)?Promotional(?![\w-])|TLR-Promotional(?![\w-]))','TLR-Promotional'),
      @('(?i)(?<![\w-])(?:Concept\s+(?:Trailer|TLR)(?![\w-])|(?:Trailer|TLR)\s+(?:-\s*)?Concept(?![\w-])|TLR-Concept(?![\w-]))','TLR-Concept'),
      @('(?i)(?<![\w-])(?:Launch\s+(?:Trailer|TLR)(?![\w-])|(?:Trailer|TLR)\s+(?:-\s*)?Launch(?![\w-])|TLR-Launch(?![\w-]))','TLR-Launch'),
      @('(?i)\b(?:Official\s+Final|Final\s+Official)\s+(?:Trailer|TLR)(?![\w-])','TLR-OfficialFinal'),
      @('(?i)\b(?:Final\s+(?:Trailer|TLR)(?![\w-])|(?:Trailer|TLR)\s+Final\b)','TLR-Final'),
      @('(?i)\bInternational\s+(?:Trailer|TLR)(?![\w-])','TLR-International'),
      @('(?i)\bRed\s+Band\s+(?:Trailer|TLR)(?![\w-])','TLR-RedBand'),
      @('(?i)\bGreen\s+Band\s+(?:Trailer|TLR)(?![\w-])','TLR-GreenBand'),
      @('(?i)\bTheatrical\s+(?:Trailer|TLR)(?![\w-])','TLR-Theatrical'),
      @('(?i)\bExtended\s+(?:Trailer|TLR)(?![\w-])','TLR-Extended'),
      @('(?i)\bFirst\s+Look\s+(?:Trailer|TLR)(?![\w-])','TLR-FirstLook'),
      @('(?i)\bAnnouncement\s+(?:Trailer|TLR)(?![\w-])','TLR-Announcement'),
      @('(?i)\bComplete\s+Official\s+Trailer\b','TLR-CompleteOfficial'),
      @('(?i)\bOfficial\s+Countdown\s+Trailer\b','TLR-OfficialCountdown'),
      @('(?i)\bOfficial\s+Teaser(?:\s+Trailer)?\b','TLR-OfficialTeaser'),
      @('(?i)\bSpecial\s+Look(?:\s+Trailer)?\b','TLR-SpecialLook'),
      @('(?i)\b(?:Trailer\s+Sneak\s+Peek|Sneak\s+Peek(?:\s+Trailer)?)\b','TLR-SneakPeek'),
      @('(?i)\bExclusive\s+Trailer\b','TLR-Exclusive'),
      @('(?i)\bOfficial\s+Trailer\b','TLR-Official'),
      @('(?i)\bTeaser(?:\s+Trailer)?\b','TLR-Teaser')
    )
    # Existing TLR type words are protected by the prefix repair below.
    foreach($r in $rules){$tail=$tail -replace $r[0],$r[1]}
    # repair only redundant prefix caused by a type word in an existing token
    $tail=$tail -replace '(?i)\bTLR-TLR-','TLR-'
    $tail=$tail -replace '(?i)\b(?:Trailer|TLR)\s*[-#]?\s*(?<code>[A-Z]{1,3}\d+[a-z]?|\d+[a-z]?|[A-Z])(?=\s|$|[-(\[])','TLR-${code}'
    $tail=$tail -replace '(?i)\bT(?<code>\d+[a-z]?)(?=\s|$)','TLR-${code}'
    $tail=$tail -replace '(?i)\bTrailer\b','TLR'
    $tail=$tail -replace '(?i)\bTLR-(\d+[a-z]?)-Extended\b','TLR-$1 Extended'
    $tail=$tail -replace '(?i)\b(TLR-(?:Teaser|Official|SpecialLook|Exclusive|SneakPeek|Final|OfficialFinal|International|RedBand|GreenBand|Theatrical|Extended|FirstLook|Announcement|ForYourConsideration|Awards|Festival|Domestic|Main|Full|Promotional|Concept|Launch))\s+#?(\d+)\b','$1$2'
    for($i=0;$i -lt $held.Count;$i++){$tail=$tail.Replace(('@@Q'+$i+'@@'),$held[$i])}
    return (Clean $tail).Trim([char[]]' -')
}
function Make-Proposal([string]$name,[long]$size,$probe,$arEvidence=$null) {
    $ext=[IO.Path]::GetExtension($name); $raw=[IO.Path]::GetFileNameWithoutExtension($name)
    $s=Clean $raw; $notes=New-Object 'System.Collections.Generic.List[string]'
    if($s -notmatch '\s' -and $s -match '\.[A-Za-z]' -and $s -match '\.(?:19|20)\d{2}\.'){ $s=$s -replace '\.(?=[A-Za-z]|(?:19|20)\d{2}(?:\.|$))',' '; $s=$s -replace '(?<=\d{4})\.(?=\d{3,4}[pP]\b)',' ' }
    $title='';$year='';$tail='';$hasBoundary=$false
    $m=[regex]::Match($s,'^(?<title>.+?)\s*(?:\((?<year>(?:19|20)\d{2})\)|\[(?<year>(?:19|20)\d{2})\])\s*(?<tail>.*)$')
    if(-not $m.Success){$m=[regex]::Match($s,'^(?<title>.+?)\s+(?<year>(?:19|20)\d{2})(?=\s|$)\s*(?<tail>.*)$')}
    if($m.Success){$title=$m.Groups['title'].Value.Trim([char[]]' -');$year=$m.Groups['year'].Value;$tail=$m.Groups['tail'].Value;$hasBoundary=$true}
    else {
        $m=[regex]::Match($s,$script:marker)
        if($m.Success -and $m.Index -gt 0){$title=$s.Substring(0,$m.Index).Trim([char[]]' -');$tail=$s.Substring($m.Index);$hasBoundary=$true}
        else {$title=$s; $notes.Add('未可靠分离片名与素材类型；请核对原名。')}
    }
    $master=$tail -match '(?i)(?:^|\s)MASTER(?:\s|$)'
    if(-not $hasBoundary -and $title -cmatch '\sMASTER$'){$master=$true;$title=$title -creplace '\sMASTER$',''}
    if($master){$tail=$tail -replace '(?i)(?:^|\s)MASTER(?=\s|$)',' '}
    $known=Find-Title $title $year
    if($known){
        $prefix=$known.title+'('+$known.year+')'
        if(-not $year){$notes.Add('年份来自旧 IMDb 片名记录，请确认是否同一部电影。')}
        $notes.Add('片名匹配历史 IMDb 记录（不是本次实时查询）。')
    }else{
        $prefix=Pascal $title
        if($year){$prefix+='('+$year+')'}else{$notes.Add('未确认年份：没有编造年份，请在建议名中补齐。')}
        $notes.Add('未匹配历史片名库；请通过 IMDb 核对显示主标题及年份。')
    }
    if(-not $hasBoundary -and -not $known){
        $notes.Add('无法确认文件名结构，建议保留原名并由你编辑；不自动猜测素材身份。')
        if(-not $probe.ok){$notes.Add($probe.error)}
        $fallback=Clean $raw
        return [pscustomobject]@{stem=$fallback;title=$title;year=$year;known=$null;notes=@($notes.ToArray());master=$master;resolution=$(if($probe.ok){Get-Tier ([int]$probe.video.width) ([int]$probe.video.height)}else{''});dar=$(if($probe.ok){Get-Dar $probe.video}else{0.0});extension=$ext;boundary=$false}
    }
    $oldTier=Name-Tier $tail
    $tier=$oldTier
    $dar=0.0
    if($probe.ok){$tier=Get-Tier ([int]$probe.video.width) ([int]$probe.video.height);$dar=Get-Dar $probe.video;if($oldTier -and $oldTier -ne $tier){$notes.Add('分辨率以视频流为准：原标签 '+$oldTier+' → '+$tier)}}
    else{$notes.Add($probe.error);if(-not $oldTier){$notes.Add('分辨率未知；未自动认定为 4K。')}}
    $hasImax=$tail -match '(?i)(?<!\w)IMAX(?!\w)'
    $specialAR=$hasImax -and $tail -match '(?i)\bIMAX\s+1\.43\b'
    $arDecision=@($script:arRecords|Where-Object {$_.name -ceq $name -and [long]$_.sizeBytes -eq $size}|Select-Object -First 1)
    if($arDecision.Count -gt 0){$hasImax=[bool]$arDecision[0].imax;$notes.Add('IMAX：复用此前已核查的同名同大小素材记录。')}
    if($dar -ge 2.35 -and -not $specialAR){if($hasImax){$notes.Add('Scope 显示容器：按约定移除 IMAX。')};$hasImax=$false}
    elseif($specialAR){$notes.Add('1.43 标识保留；特殊 SAR / 画幅需你亲自核实。')}
    elseif($arDecision.Count -eq 0){
        if($probe.ok -and $dar -ge 1.73 -and $dar -le 2.07 -and $arEvidence -and $arEvidence.state -eq 'MIXED'){
            $hasImax=$true
            $notes.Add('IMAX：宽银幕和上下扩展画面均有多处取帧证据，请核对建议。')
        }elseif($hasImax){$notes.Add('IMAX 沿用原名标记。')}
    }
    if($arEvidence -and $arDecision.Count -eq 0 -and -not $specialAR -and $dar -lt 2.35){
        $notes.Add($arEvidence.message)
        foreach($sample in @($arEvidence.samples)){
            $ratioText=if($sample.ratio -gt 0){$sample.ratio.ToString('F3',[Globalization.CultureInfo]::InvariantCulture)}else{'-'}
            if ($null -eq $sample.time) {
                $notes.Add(('{0:F2}s | 取帧失败 | {1}' -f $sample.requested,$sample.reason))
            } else {
                $notes.Add(('{0:F2}s | {1} | AR {2} | {3}' -f $sample.time,$sample.kind,$ratioText,$sample.reason))
            }
        }
    }
    $tail=$tail -replace '(?i)\bIMAX\s+190(?=\s|$)','IMAX'
    $tail=$tail -replace '(?i)\[IMAX(?:\s+1\.43)?\]',' '
    $tail=$tail -replace '(?i)(?<!\w)IMAX(?:\s+1\.43)?(?!\w)\s*[-]?',' '
    $desc=Format-Descriptor $tail
    if(-not $desc){$desc='TLR';$notes.Add('没有明确预告片代码；暂用 TLR，不猜测编号。')}
    elseif($desc -notmatch '(?i)(?:^|\s)(?:TLR(?:-|\s|$)|Preshow\b|AP\b|Prologue\b)'){$notes.Add('素材类型未明确识别，原有描述已保留。')}
    if($desc -match '(?i)^.+?\s+TLR(?:-|\s|$)'){$notes.Add('TLR 前仍有未归类的描述；保留原义，请按需编辑。')}
    $body=Clean ($prefix+' '+$(if($hasImax){if($specialAR){'IMAX 1.43'}else{'IMAX'}})+' '+$desc)
    if($tier -and ($tier -ne '4K' -or -not $probe.ok)){$body+=' ['+$tier+']'}
    if($master){$body+=' MASTER'}
    return [pscustomobject]@{stem=$body;title=$title;year=$year;known=$known;notes=@($notes.ToArray());master=$master;resolution=$tier;dar=$dar;extension=$ext;boundary=$hasBoundary}
}
function Add-Qualifier([string]$stem,[string]$qualifier) {
    # Insert before resolution and MASTER, keeping both in their established positions.
    $m=[regex]::Match($stem,'(?i)(\s+\[(?:\d{3,5}x\d{3,5}|\d+P|\d+K)\])?(\s+MASTER)?$')
    return ($stem.Substring(0,$m.Index)+' '+$qualifier+$m.Value)
}
function Available-Name([string]$source,[string]$stem,[string]$ext) {
    $candidate=Join-Path ([IO.Path]::GetDirectoryName($source)) ($stem+$ext)
    if([string]::Equals($source,$candidate,[StringComparison]::OrdinalIgnoreCase)){
        if([string]::Equals($source,$candidate,[StringComparison]::Ordinal)){return $true}
        $names=@([IO.Directory]::EnumerateFileSystemEntries([IO.Path]::GetDirectoryName($source)) | Where-Object {[string]::Equals($_,$candidate,[StringComparison]::Ordinal)})
        return ($names.Count -eq 0)
    }
    return (-not (Test-Path -LiteralPath $candidate))
}
function Get-UniqueProposal([string]$source,$proposal,$probe) {
    $stem=$proposal.stem;$ext=$proposal.extension
    if(Available-Name $source $stem $ext){return $stem}
    $qualifiers=New-Object 'System.Collections.Generic.List[string]'
    if($probe.ok){
        $v=$probe.video
        if([string]$v.pix_fmt -match '444.*(?:10|12|16)'){ $depth=$Matches[0] -replace '^.*?(10|12|16).*$','$1';$qualifiers.Add('[444 '+$depth+'bit]') }
        if(@($probe.audio|Where-Object {$_.codec_name -like 'pcm*' -and $_.channels -ge 8}).Count -gt 0){$a=$probe.audio|Where-Object {$_.codec_name -like 'pcm*'}|Sort-Object channels -Descending|Select-Object -First 1;$qualifiers.Add('['+$a.channels+'ch PCM]')}
        if([int]$v.width -eq 4096 -and @($probe.audio|Where-Object {$_.codec_name -like 'pcm*'}).Count -gt 0){$qualifiers.Add('[4096 PCM]')}
        if(@($probe.audio|Where-Object {$_.codec_name -eq 'dts' -and $_.profile -eq 'DTS-HD MA' -and $_.channels -eq 6}).Count -gt 0){$qualifiers.Add('[DTS-HD MA 5.1]')}
        $codec=switch($v.codec_name){'h264'{'AVC'} 'hevc'{'HEVC'} 'av1'{'AV1'} default{''}}
        if($codec){$qualifiers.Add('['+$codec+']')}
    }
    for($i=2;$i -le 100;$i++){$qualifiers.Add('[Variant '+$i+']')}
    foreach($q in $qualifiers){$candidate=Add-Qualifier $stem $q;if(Available-Name $source $candidate $ext){return $candidate}}
    return $stem
}
function Check-Name([string]$stem,[string]$ext,[bool]$protectMaster) {
    if([string]::IsNullOrWhiteSpace($stem)){return '名称不能为空。'}
    if($stem.Contains('_') -or $stem -match '\s{2,}'){return '请将下划线替换为空格，并清除连续空格。'}
    if($stem -ne $stem.Trim() -or $stem.EndsWith('.')){return '不能以空格或句点开头/结尾。'}
    if($stem.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0 -or $stem -match '[\p{Cc}\p{Cf}]'){return '含有 Windows 不允许的字符或隐藏字符。'}
    if($stem -match '(?i)^(CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|$)'){return 'Windows 保留名称。'}
    if(($stem+$ext).Length -gt 255){return '文件名超过 255 个字符。'}
    if($stem -match '(?i)(?:^|\s)MASTER(?:\s|$)' -and ($stem -cnotmatch ' MASTER$' -or [regex]::Matches($stem,'(?i)(?<!\w)MASTER(?!\w)').Count -gt 1)){return 'MASTER 必须大写，并处于扩展名前的绝对末尾。'}
    if($protectMaster -and $stem -cnotmatch ' MASTER$'){return '原文件带 MASTER，必须保留在末尾。'}
    if($stem -match '(?i)\.(mkv|mp4|mov|m4v|avi|webm|ts|m2ts|mpg|mpeg|wmv|mxf)$'){return '编辑框只填文件名主体，扩展名会自动保留。'}
    return ''
}
function Move-Safe([string]$source,[string]$target) {
    if([string]::Equals($source,$target,[StringComparison]::Ordinal)){return}
    if([string]::Equals($source,$target,[StringComparison]::OrdinalIgnoreCase)){
        $tmp=Join-Path ([IO.Path]::GetDirectoryName($source)) ('.TrailerNamer-'+[guid]::NewGuid().ToString('N')+[IO.Path]::GetExtension($source))
        [IO.File]::Move($source,$tmp)
        try{[IO.File]::Move($tmp,$target)}catch{
            $originalError=$_.Exception.Message
            try{[IO.File]::Move($tmp,$source)}catch{throw ('改名失败，恢复也失败。原数据仍可能位于：'+$tmp+'；'+$originalError)}
            throw ('改名失败，已恢复原名：'+$originalError)
        }
    }else{[IO.File]::Move($source,$target)} # .NET Framework File.Move does not overwrite.
}
function Save-History([string]$source,[string]$target,[long]$size,[string]$state) {
    $entry=[ordered]@{time=[DateTime]::Now.ToString('o');state=$state;old=$source;new=$target;size=$size}
    $historyDirectory=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'TrailerNamer'
    [void][IO.Directory]::CreateDirectory($historyDirectory)
    [IO.File]::AppendAllText((Join-Path $historyDirectory 'Rename_History.jsonl'),(($entry|ConvertTo-Json -Compress)+[Environment]::NewLine),(New-Object Text.UTF8Encoding($false)))
}
function Add-SurveyImax([string]$stem, $evidence) {
    if ($evidence.state -ne 'MIXED') { return $stem }
    $parts = [regex]::Match($stem, '^(?<title>.+?\((?:19|20)\d{2}\))(?<gap>[ \t]+)(?<tail>\S.*)$')
    if (-not $parts.Success) {
        $parts = [regex]::Match($stem, '(?i)^(?<title>.+?)(?<gap>[ \t]+)(?<tail>TLR(?:-|[ \t]|$).*)$')
        if (-not $parts.Success -or $parts.Groups['title'].Value -match '(?i)(?:^|\s)IMAX(?:\s+1\.43)?$') { return $stem }
    }
    $tail = $parts.Groups['tail'].Value -replace '\[[^\]]*\]|\([^)]*\)', ''
    if ($tail -match '(?i)(?<!\w)IMAX(?!\w)') { return $stem }
    return ($parts.Groups['title'].Value + $parts.Groups['gap'].Value + 'IMAX ' + $parts.Groups['tail'].Value)
}

function Get-ARUnavailableReason($item, $probe, $proposal) {
    if ($SkipAR) { return '本次已通过 -SkipAR 禁用画幅调查。' }
    if (-not $probe.ok) { return '未读取到视频元数据，暂无法调查 IMAX。' }
    if (@($script:arRecords | Where-Object { $_.name -ceq $item.Name -and [long]$_.sizeBytes -eq $item.Length }).Count) {
        return '此文件已有历史画幅记录。'
    }
    if ($proposal.stem -match '(?i)\bIMAX\s+1\.43\b') { return 'IMAX 1.43 版本请人工核对画幅。' }
    if (-not $proposal.boundary -or $proposal.stem -notmatch '(?i)(?:^|\s)TLR(?:-|\s|$)') {
        return '当前文件未识别为可调查的预告片。'
    }
    if ($proposal.dar -lt 1.73 -or $proposal.dar -gt 2.07) { return '当前容器比例超出画幅调查范围。' }
    return ''
}

function Test-ProposalSource([string]$path, [long]$size, [long]$modified) {
    $current = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    return ($null -ne $current -and -not $current.PSIsContainer -and $current.Length -eq $size -and $current.LastWriteTimeUtc.Ticks -eq $modified)
}

function Start-ProposalAR([string]$path, $probe) {
    $engine = [PowerShell]::Create()
    $cancellation = New-Object Threading.CancellationTokenSource
    try {
        $work = {
            param($tool, $path, $probe, [string]$darFunction, $token)
            $ErrorActionPreference = 'Stop'
            $ProgressPreference = 'SilentlyContinue'
            . (Join-Path $tool 'ActiveAR.ps1')
            Set-Item -LiteralPath Function:Get-Dar -Value ([scriptblock]::Create($darFunction))
            Get-ARSurvey $path $probe $token
        }
        [void]$engine.AddScript($work.ToString()).AddArgument($tool).AddArgument($path).AddArgument($probe).AddArgument(${function:Get-Dar}.ToString()).AddArgument($cancellation.Token)
        return [pscustomobject]@{ engine=$engine; cancellation=$cancellation; ticket=$engine.BeginInvoke() }
    } catch {
        $engine.Dispose()
        $cancellation.Dispose()
        throw
    }
}

function Complete-ProposalAR($task, [switch]$Cancel) {
    try {
        if ($Cancel) { $task.cancellation.Cancel() }
        $result = $task.engine.EndInvoke($task.ticket)
        if (-not $Cancel) { return $result }
    } finally {
        $task.engine.Dispose()
        $task.cancellation.Dispose()
    }
}

function Run-SelfTest {
    $cases=@(
        @('PROJECT HAIL MARY (2026) - For Your Consideration Trailer [4K Ultra HD].mkv',3840,2160,'ProjectHailMary(2026) TLR-ForYourConsideration'),
        @('PROJECT HAIL MARY (2026) - For Your Consideration TLR.mkv',3840,2160,'ProjectHailMary(2026) TLR-ForYourConsideration'),
        @('Project Hail Mary (2026) Trailer For Your Consideration.mkv',3840,2160,'ProjectHailMary(2026) TLR-ForYourConsideration'),
        @('Project Hail Mary For Your Consideration Trailer.mkv',3840,2160,'ProjectHailMary(2026) TLR-ForYourConsideration'),
        @('Project Hail Mary (2026) FYC Trailer.mkv',3840,2160,'ProjectHailMary(2026) TLR-ForYourConsideration'),
        @('Project Hail Mary (2026) Trailer F.Y.C..mkv',3840,2160,'ProjectHailMary(2026) TLR-ForYourConsideration'),
        @('ProjectHailMary(2026) TLR-FYC.mkv',3840,2160,'ProjectHailMary(2026) TLR-ForYourConsideration'),
        @('ProjectHailMary(2026) TLR-ForYourConsideration.mkv',3840,2160,'ProjectHailMary(2026) TLR-ForYourConsideration'),
        @('ProjectHailMary(2026) IMAX For Your Consideration Trailer [Original 5.1 Audio] MASTER.mov',1920,1080,'ProjectHailMary(2026) IMAX TLR-ForYourConsideration [Original 5.1 Audio] [1080P] MASTER'),
        @('ProjectHailMary(2026) Trailer F4 [For Your Consideration Audio].mkv',3840,2160,'ProjectHailMary(2026) TLR-F4 [For Your Consideration Audio]'),
        @('ProjectHailMary(2026) For Your Consideration Trailer 2.mkv',3840,2160,'ProjectHailMary(2026) TLR-ForYourConsideration2'),
        @('Project Hail Mary (2026) Awards Trailer.mkv',3840,2160,'ProjectHailMary(2026) TLR-Awards'),
        @('ProjectHailMary(2026) TLR-Awards.mkv',3840,2160,'ProjectHailMary(2026) TLR-Awards'),
        @('Project Hail Mary (2026) Festival Trailer.mkv',3840,2160,'ProjectHailMary(2026) TLR-Festival'),
        @('ProjectHailMary(2026) TLR-Festival.mkv',3840,2160,'ProjectHailMary(2026) TLR-Festival'),
        @('Project Hail Mary (2026) Domestic Trailer.mkv',3840,2160,'ProjectHailMary(2026) TLR-Domestic'),
        @('ProjectHailMary(2026) TLR-Domestic.mkv',3840,2160,'ProjectHailMary(2026) TLR-Domestic'),
        @('Project Hail Mary (2026) Main Trailer.mkv',3840,2160,'ProjectHailMary(2026) TLR-Main'),
        @('ProjectHailMary(2026) TLR-Main.mkv',3840,2160,'ProjectHailMary(2026) TLR-Main'),
        @('Project Hail Mary (2026) Full Trailer.mkv',3840,2160,'ProjectHailMary(2026) TLR-Full'),
        @('ProjectHailMary(2026) TLR-Full.mkv',3840,2160,'ProjectHailMary(2026) TLR-Full'),
        @('Project Hail Mary (2026) Promotional Trailer.mkv',3840,2160,'ProjectHailMary(2026) TLR-Promotional'),
        @('ProjectHailMary(2026) TLR-Promotional.mkv',3840,2160,'ProjectHailMary(2026) TLR-Promotional'),
        @('Project Hail Mary (2026) Concept Trailer.mkv',3840,2160,'ProjectHailMary(2026) TLR-Concept'),
        @('ProjectHailMary(2026) TLR-Concept.mkv',3840,2160,'ProjectHailMary(2026) TLR-Concept'),
        @('Project Hail Mary (2026) Launch Trailer.mkv',3840,2160,'ProjectHailMary(2026) TLR-Launch'),
        @('ProjectHailMary(2026) TLR-Launch.mkv',3840,2160,'ProjectHailMary(2026) TLR-Launch'),
        @('DUNE - PART THREE (2026) - IMAX Final Trailer [Original 5.1 Audio].mkv',3840,2160,'DunePartThree(2026) IMAX TLR-Final [Original 5.1 Audio]'),
        @('DunePartThree(2026) IMAX Final TLR [Original 5.1 Audio].mkv',3840,2160,'DunePartThree(2026) IMAX TLR-Final [Original 5.1 Audio]'),
        @('DunePartThree(2026) IMAX TLR-Final [Original 5.1 Audio].mkv',3840,2160,'DunePartThree(2026) IMAX TLR-Final [Original 5.1 Audio]'),
        @('Dune Part Three (2026) IMAX Trailer Final.mkv',3840,2160,'DunePartThree(2026) IMAX TLR-Final'),
        @('Dune Part Three (2026) Official Final Trailer.mkv',3840,2160,'DunePartThree(2026) TLR-OfficialFinal'),
        @('Dune Part Three (2026) Final Official Trailer.mkv',3840,2160,'DunePartThree(2026) TLR-OfficialFinal'),
        @('Dune Part Three Final Trailer.mkv',3840,2160,'DunePartThree(2026) TLR-Final'),
        @('Dune Part Three (2026) IMAX Final Trailer 2 MASTER.mov',2048,1080,'DunePartThree(2026) IMAX TLR-Final2 [2K] MASTER'),
        @('Dune Part Three (2026) IMAX Final Trailer [Original 5.1 Audio] MASTER.mov',1920,1080,'DunePartThree(2026) IMAX TLR-Final [Original 5.1 Audio] [1080P] MASTER'),
        @('Dune Part Three (2026) IMAX Final Trailer.mkv',3840,1608,'DunePartThree(2026) TLR-Final'),
        @('Dune Part Three (2026) International Trailer.mkv',3840,2160,'DunePartThree(2026) TLR-International'),
        @('DunePartThree(2026) TLR-International.mkv',3840,2160,'DunePartThree(2026) TLR-International'),
        @('Dune Part Three (2026) Red Band Trailer.mkv',3840,2160,'DunePartThree(2026) TLR-RedBand'),
        @('DunePartThree(2026) TLR-RedBand.mkv',3840,2160,'DunePartThree(2026) TLR-RedBand'),
        @('Dune Part Three (2026) Green Band Trailer.mkv',3840,2160,'DunePartThree(2026) TLR-GreenBand'),
        @('DunePartThree(2026) TLR-GreenBand.mkv',3840,2160,'DunePartThree(2026) TLR-GreenBand'),
        @('Dune Part Three (2026) Theatrical Trailer.mkv',3840,2160,'DunePartThree(2026) TLR-Theatrical'),
        @('DunePartThree(2026) TLR-Theatrical.mkv',3840,2160,'DunePartThree(2026) TLR-Theatrical'),
        @('Dune Part Three (2026) Extended Trailer.mkv',3840,2160,'DunePartThree(2026) TLR-Extended'),
        @('DunePartThree(2026) TLR-Extended.mkv',3840,2160,'DunePartThree(2026) TLR-Extended'),
        @('Dune Part Three (2026) First Look Trailer.mkv',3840,2160,'DunePartThree(2026) TLR-FirstLook'),
        @('DunePartThree(2026) TLR-FirstLook.mkv',3840,2160,'DunePartThree(2026) TLR-FirstLook'),
        @('Dune Part Three (2026) Announcement Trailer.mkv',3840,2160,'DunePartThree(2026) TLR-Announcement'),
        @('DunePartThree(2026) TLR-Announcement.mkv',3840,2160,'DunePartThree(2026) TLR-Announcement'),
        @('DunePartThree(2026) TLR-4 Extended.mkv',3840,2160,'DunePartThree(2026) TLR-4 Extended'),
        @('DunePartThree(2026) TLR-1 [Final Trailer Audio].mkv',3840,2160,'DunePartThree(2026) TLR-1 [Final Trailer Audio]'),
        @('AvengersDoomsday(2026) Special Look Trailer [4K Ultra HD].mkv',3840,1608,'AvengersDoomsday(2026) TLR-SpecialLook'),
        @('Dune Part Two (2024) IMAX Trailer F4 4K MASTER.mov',4096,2160,'DunePartTwo(2024) IMAX TLR-F4 MASTER'),
        @('DunePartThree(2026) IMAX TLR-1 [444 16ch].mkv',4096,2160,'DunePartThree(2026) IMAX TLR-1 [444 16ch]'),
        @('DunePartThree(2026) IMAX TLR-1 [DTS-HD MA 5.1].mkv',3840,2160,'DunePartThree(2026) IMAX TLR-1 [DTS-HD MA 5.1]'),
        @('unidentified_123.mkv',3840,2160,'unidentified 123'),
        @('ResidentEvil(2026) Official Teaser Trailer (EN Audio - ES Text) MASTER.mov',2048,1080,'ResidentEvil(2026) TLR-OfficialTeaser (EN Audio - ES Text) [2K] MASTER'),
        @('Michael(2026) TLR-2 IMAX 3840x1608 HEVC 420 10bit DTS-HD MA 51 AC3 51.mkv',3840,1608,'Michael(2026) TLR-2'),
        @('ProjectHailMary(2026) TLR-4-Extended 1920x1080 HEVC 420 10bit AAC Stereo.mp4',1920,1080,'ProjectHailMary(2026) TLR-4 Extended [1080P]'),
        @('TheOdyssey(2026) IMAX 1.43 Trailer A MASTER.mov',4096,2160,'TheOdyssey(2026) IMAX 1.43 TLR-A MASTER'),
        @('ResidentEvil(2026) Tráiler #1 Subtitulado Español [1080P].mp4',1920,800,'ResidentEvil(2026) TLR-1 Subtitulado Español [1080P]'),
        @('MarvelUniverse(2017) Preshow MASTER.mov',4096,1716,'MarvelUniverse(2017) Preshow MASTER'),
        @('Clayface(2026) TLR-Teaser [Variant A].mkv',3840,1392,'Clayface(2026) TLR-Teaser [Variant A]'),
        @('ProjectHailMary(2026) TLR-1 AVC [1080P].mkv',1920,876,'ProjectHailMary(2026) TLR-1 AVC [1080P]'),
        @('New Film (2028) Trailer 2.mkv',2560,1080,'NewFilm(2028) TLR-2 [1440P]'),
        @('DunePartThree(2026) IMAX Trailer F4 [8K Ultra HD].mkv',7680,4096,'DunePartThree(2026) IMAX TLR-F4 [8K]')
    )
    $bad=0
    # Explicitly construct quote characters so PowerShell's lexer never sees a raw smart quote.
    foreach($cp in @(0x0027,0x2018,0x2019)){
        $quotedName='Someone'+[char]$cp+'s Film (2028) Trailer 2.mkv'
        $cases+= ,@($quotedName,1920,1080,'SomeonesFilm(2028) TLR-2 [1080P]')
    }
    if($script:titles.Count -ne 36 -or $script:arRecords.Count -ne 21){
        throw ('Unexpected library count: titles='+$script:titles.Count+'; AR='+$script:arRecords.Count)
    }
    Write-Host ('Library loaded: '+$script:titles.Count+' titles; '+$script:arRecords.Count+' AR records.')
    foreach($c in $cases){$p=[pscustomobject]@{ok=$true;video=[pscustomobject]@{width=$c[1];height=$c[2];sample_aspect_ratio='1:1'};audio=@()};$r=Make-Proposal $c[0] 0 $p;if($r.stem -cne $c[3]){Write-Host ('FAIL: '+$c[0]+' -> '+$r.stem+' expected '+$c[3]);$bad++}else{Write-Host ('PASS: '+$r.stem)}}
    $fixturePath=Join-Path $tool 'Regression.json'
    if(Test-Path -LiteralPath $fixturePath){
        $fixtureData=Get-Content -LiteralPath $fixturePath -Raw -Encoding UTF8 | ConvertFrom-Json
        $fixtures=@($fixtureData)
        if($fixtures.Count -ne 292){throw ('Unexpected regression fixture count: '+$fixtures.Count)}
        foreach($c in $fixtures){$p=[pscustomobject]@{ok=$true;video=[pscustomobject]@{width=$c.width;height=$c.height;sample_aspect_ratio=$c.sar};audio=@()};$r=Make-Proposal $c.name ([long]$c.size) $p;if($r.stem+$r.extension -cne $c.expected){Write-Host ('FAIL: '+$c.name+' -> '+$r.stem+$r.extension+' expected '+$c.expected);$bad++}}
        Write-Host ('Historical filename fixtures tested: '+$fixtures.Count)
    }else{throw 'Regression.json is missing'}
    Test-ARAnalyzer
    Test-ARVideo
    $mixed=New-ARResult 'MIXED' 'synthetic mixed evidence'
    $inconclusive=New-ARResult 'INCONCLUSIVE' 'synthetic incomplete evidence'
    $tallProbe=[pscustomobject]@{ok=$true;video=[pscustomobject]@{width=3840;height=2160;sample_aspect_ratio='1:1'};audio=@()}
    $scopeProbe=[pscustomobject]@{ok=$true;video=[pscustomobject]@{width=3840;height=1608;sample_aspect_ratio='1:1'};audio=@()}
    $newCases=@(
        @('PROJECT HAIL MARY (2026) - For Your Consideration Trailer [4K Ultra HD].mkv',0,$tallProbe,$mixed,'ProjectHailMary(2026) IMAX TLR-ForYourConsideration'),
        @('PROJECT HAIL MARY (2026) - For Your Consideration Trailer [4K Ultra HD].mkv',0,$tallProbe,$inconclusive,'ProjectHailMary(2026) TLR-ForYourConsideration'),
        @('PROJECT HAIL MARY (2026) - For Your Consideration Trailer [4K Ultra HD].mkv',0,$scopeProbe,$mixed,'ProjectHailMary(2026) TLR-ForYourConsideration'),
        @('Digger(2026) TLR-F4.mkv',5058038598,$tallProbe,$mixed,'Digger(2026) TLR-F4'),
        @('DunePartThree(2026) IMAX TLR-1.mkv',0,$tallProbe,$inconclusive,'DunePartThree(2026) IMAX TLR-1'),
        @('TheOdyssey(2026) IMAX 1.43 Trailer A MASTER.mov',0,$tallProbe,$mixed,'TheOdyssey(2026) IMAX 1.43 TLR-A MASTER')
    )
    foreach($c in $newCases){$r=Make-Proposal $c[0] ([long]$c[1]) $c[2] $c[3];if($r.stem -cne $c[4]){Write-Host ('FAIL AR proposal: '+$r.stem+' expected '+$c[4]);$bad++}else{Write-Host ('PASS AR proposal: '+$r.stem)}}
    $transitionCases = @(
        @('My Edit (2026) TLR-FYC [IMAX Audio] MASTER', $mixed, 'My Edit (2026) IMAX TLR-FYC [IMAX Audio] MASTER'),
        @('My Edit (2026) IMAX TLR-FYC MASTER', $mixed, 'My Edit (2026) IMAX TLR-FYC MASTER'),
        @('My Edit (2026) IMAX TLR-FYC MASTER', $inconclusive, 'My Edit (2026) IMAX TLR-FYC MASTER'),
        @('UnknownMovie TLR-FYC [Variant 2]', $mixed, 'UnknownMovie IMAX TLR-FYC [Variant 2]'),
        @('Custom name without title structure', $mixed, 'Custom name without title structure')
    )
    foreach ($c in $transitionCases) {
        if ((Add-SurveyImax $c[0] $c[1]) -cne $c[2]) { throw ('Unexpected on-demand proposal for ' + $c[0]) }
    }
    Write-Host 'PASS AR proposal: only the IMAX marker changes after an on-demand result'
    if($bad){throw "$bad self-tests failed"};Write-Host 'All proposal examples passed.'
}
if($SelfTest){Run-SelfTest;exit 0}
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
function Select-Video([string]$initial) {
    $dlg=New-Object Windows.Forms.OpenFileDialog
    try{$dlg.Title='选择一个预告片';$dlg.Filter='视频文件|*.mkv;*.mp4;*.mov;*.m4v;*.avi;*.webm;*.ts;*.m2ts;*.mpg;*.mpeg;*.wmv;*.mxf|所有文件|*.*';$dlg.Multiselect=$false;$dlg.CheckFileExists=$true
        if($initial -and [IO.Directory]::Exists($initial)){$dlg.InitialDirectory=$initial}
        if($dlg.ShowDialog() -eq [Windows.Forms.DialogResult]::OK){return $dlg.FileName}
    }finally{$dlg.Dispose()}
}
function Show-Message([string]$message,[string]$caption='TrailerNamer') {[void][Windows.Forms.MessageBox]::Show($message,$caption,[Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Information)}
function Show-Proposal([string]$path) {
    $item=Get-Item -LiteralPath $path -Force
    if($item.PSIsContainer -or $script:exts -notcontains $item.Extension){throw '请选择一个支持的视频文件。'}
    $path=$item.FullName;$size=$item.Length;$modified=$item.LastWriteTimeUtc.Ticks
    Write-Host ('正在读取：'+$item.Name)
    Write-Progress -Activity 'TrailerNamer' -Status 'FFprobe: 正在读取元数据（最多 12 秒）' -PercentComplete 15
    $p=Get-Probe $path
    $proposal=Make-Proposal $item.Name $size $p
    $arUnavailable=Get-ARUnavailableReason $item $p $proposal
    Write-Progress -Activity 'TrailerNamer' -Status '生成命名建议' -PercentComplete 85
    $suggested=Get-UniqueProposal $path $proposal $p
    $collision=$suggested -cne $proposal.stem
    Write-Progress -Activity 'TrailerNamer' -Completed
    $form=New-Object Windows.Forms.Form
    $form.Text='TrailerNamer v1.1.2 — 单文件命名';$form.StartPosition='CenterScreen';$form.Size=New-Object Drawing.Size(950,680);$form.MinimumSize=New-Object Drawing.Size(760,570);$form.AutoScaleMode=[Windows.Forms.AutoScaleMode]::Font;$form.Font=New-Object Drawing.Font('Microsoft YaHei UI',10)
    $layout=New-Object Windows.Forms.TableLayoutPanel;$layout.Dock='Fill';$layout.ColumnCount=1;$layout.RowCount=10;$layout.Padding=New-Object Windows.Forms.Padding(16)
    foreach($height in @(28,49,28,45,32,42,95,0,30,54)){
        $style=New-Object Windows.Forms.RowStyle
        if($height -eq 0){$style.SizeType='Percent';$style.Height=100}else{$style.SizeType='Absolute';$style.Height=$height}
        [void]$layout.RowStyles.Add($style)
    }
    function Label([string]$txt){$l=New-Object Windows.Forms.Label;$l.Text=$txt;$l.Dock='Fill';$l.TextAlign='MiddleLeft';return $l}
    function Field([string]$txt,[bool]$ro){$t=New-Object Windows.Forms.TextBox;$t.Text=$txt;$t.ReadOnly=$ro;$t.Dock='Fill';$t.Multiline=$true;$t.ScrollBars='Vertical';return $t}
    function Btn([string]$txt,[int]$width=115){$b=New-Object Windows.Forms.Button;$b.Text=$txt;$b.Width=$width;$b.Height=34;$b.Margin=New-Object Windows.Forms.Padding(3);return $b}
    $layout.Controls.Add((Label '原文件名（仅供核对）'),0,0)
    $original=Field $item.Name $true;$layout.Controls.Add($original,0,1)
    $layout.Controls.Add((Label '建议名称（可直接编辑；扩展名固定）'),0,2)
    $edit=Field $suggested $false;$edit.Font=New-Object Drawing.Font('Microsoft YaHei UI',11);$edit.AcceptsReturn=$false;$layout.Controls.Add($edit,0,3)
    $finalLabel=Label '';$layout.Controls.Add($finalLabel,0,4)
    $actions=New-Object Windows.Forms.FlowLayoutPanel;$actions.Dock='Fill';$actions.WrapContents=$false
    $reset=Btn '恢复建议' 100;$imdb=Btn 'IMDb 核对' 110;$play=Btn '打开视频' 110;$survey=Btn '调查 IMAX' 130;$imax=Btn '切换 IMAX' 115
    $survey.Enabled=-not $arUnavailable
    $actions.Controls.AddRange(@($reset,$imdb,$play,$survey,$imax));$layout.Controls.Add($actions,0,5)
    $metadata=New-Object Windows.Forms.TextBox;$metadata.Multiline=$true;$metadata.ReadOnly=$true;$metadata.Dock='Fill';$metadata.ScrollBars='Vertical'
    $info=New-Object 'System.Collections.Generic.List[string]';$info.Add(('大小：{0:N2} MiB  |  扩展名：{1}' -f ($size/1MB),$item.Extension))
    if($p.ok){$v=$p.video;$info.Add(('视频：{0}×{1}  |  {2} 档  |  DAR {3:F3}  |  {4}  {5}  |  {6} fps（分数）' -f $v.width,$v.height,$proposal.resolution,$proposal.dar,$v.codec_name,$v.pix_fmt,$v.avg_frame_rate));$info.Add(('音轨：'+((@($p.audio|ForEach-Object {('{0} {1}ch {2}' -f $_.codec_name,$_.channels,$_.profile).Trim()}) -join ' / '))));if($p.format.tags.title){$info.Add(('内嵌标题：'+$p.format.tags.title))}}
    else{$info.Add('未读取到实际媒体参数。')}
    $metadata.Lines=$info.ToArray();$layout.Controls.Add($metadata,0,6)
    $noteLines=@($proposal.notes);if($collision){$noteLines+= '目标已占用：已建议一个可用的区别标签，不代表重复或更高质量。'}
    $arIntro=if($arUnavailable){$arUnavailable}else{'可点击「调查 IMAX」检查有效画幅。'}
    $notes=Field ((@($arIntro)+$noteLines) -join [Environment]::NewLine) $true;$layout.Controls.Add($notes,0,7)
    $status=Label '';$layout.Controls.Add($status,0,8)
    $bottom=New-Object Windows.Forms.FlowLayoutPanel;$bottom.Dock='Fill';$bottom.FlowDirection='RightToLeft';$bottom.WrapContents=$false
    $confirm=Btn '确认重命名' 140;$cancel=Btn '取消 / 退出' 120;$next=Btn '换一个文件' 130;$bottom.Controls.AddRange(@($confirm,$cancel,$next));$layout.Controls.Add($bottom,0,9)
    $form.Controls.Add($layout);$form.CancelButton=$cancel;$cancel.DialogResult=[Windows.Forms.DialogResult]::Cancel
    $result=[pscustomobject]@{action='cancel';path=$path}
    $arState=[pscustomobject]@{task=$null;resetStem=$suggested}
    $arTimer=New-Object Windows.Forms.Timer
    $arTimer.Interval=100
    # Modal handlers execute while the enclosing Show-Proposal invocation is active.
    $refresh={
        $s=$edit.Text;$err=Check-Name $s $item.Extension $proposal.master
        if(-not $err){try{if(-not (Available-Name $path $s $item.Extension)){$err='目标名称已被占用；请编辑。'}elseif((Join-Path $item.DirectoryName ($s+$item.Extension)).Length -ge 260){$err='目标路径达到传统 Windows 长度上限；请缩短。'}}catch{$err=$_.Exception.Message}}
        $finalLabel.Text='最终：'+$s+$item.Extension
        if($arState.task){$status.Text='正在调查 IMAX，建议名称仍可编辑。';$status.ForeColor=[Drawing.Color]::DimGray;$confirm.Enabled=$false}
        elseif($err){$status.Text=$err;$status.ForeColor=[Drawing.Color]::Firebrick;$confirm.Enabled=$false}
        elseif($s+$item.Extension -ceq $item.Name){$status.Text='名称不变，无需重命名。';$status.ForeColor=[Drawing.Color]::DimGray;$confirm.Enabled=$false}
        else{$status.Text='确认后只修改当前文件名，不改变文件内容。';$status.ForeColor=[Drawing.Color]::DarkGreen;$confirm.Enabled=$true}
    }
    $edit.Add_TextChanged($refresh)
    $reset.Add_Click({$edit.Text=$arState.resetStem})
    $imdb.Add_Click({try{if($proposal.known -and $proposal.known.imdbId -match '^tt\d+$'){$url='https://www.imdb.com/title/'+$proposal.known.imdbId+'/'}else{$url='https://www.imdb.com/find/?s=tt&q='+[Uri]::EscapeDataString(($proposal.title+' '+$proposal.year).Trim())};Start-Process $url}catch{Show-Message $_.Exception.Message}})
    $play.Add_Click({try{Start-Process -FilePath $path}catch{Show-Message $_.Exception.Message}})
    $imax.Add_Click({
        $s=$edit.Text
        if($s -match '(?i)(?<!\w)IMAX(?:\s+1\.43)?(?!\w)'){$edit.Text=Clean ($s -replace '(?i)(?<!\w)IMAX(?:\s+1\.43)?(?!\w)',' ')}
        elseif($s -match '^(.+?\((?:19|20)\d{2}\))\s+(.+)$'){$edit.Text=$Matches[1]+' IMAX '+$Matches[2]}
        else{Show-Message '请先确认片名(年份)，或直接编辑 IMAX 标记。'}
    })
    $survey.Add_Click({
        if ($arState.task -or $arUnavailable) { return }
        try {
            if (-not (Test-ProposalSource $path $size $modified)) { throw '原文件已变化或移走，请重新选择。' }
            $arState.task=Start-ProposalAR $path $p
            $survey.Enabled=$false
            $imax.Enabled=$false
            $notes.Text=(@('正在调查 IMAX…')+$noteLines) -join [Environment]::NewLine
            & $refresh
            $arTimer.Start()
        } catch {
            if ($arState.task) {
                $arTimer.Stop()
                try { Complete-ProposalAR $arState.task -Cancel } catch {}
                $arState.task=$null
            }
            $survey.Enabled=$true
            $imax.Enabled=$true
            $notes.Text=(@('无法开始调查：'+$_.Exception.Message)+$noteLines) -join [Environment]::NewLine
            & $refresh
        }
    })
    $arTimer.Add_Tick({
        if (-not $arState.task -or -not $arState.task.ticket.IsCompleted) { return }
        $arTimer.Stop()
        $task=$arState.task
        $arState.task=$null
        try {
            $evidence=Complete-ProposalAR $task
            if (-not $evidence) { throw '调查没有返回结果。' }
            if (-not (Test-ProposalSource $path $size $modified)) { throw '调查期间文件已变化或移走，请重新选择。' }
            $summary=$evidence.message
            if ($evidence.state -eq 'MIXED') {
                $arState.resetStem=Add-SurveyImax $arState.resetStem $evidence
                $before=$edit.Text
                $updated=Add-SurveyImax $before $evidence
                if ($updated -cne $before) { $edit.Text=$updated }
                elseif ($before -notmatch '(?i)(?<!\w)IMAX(?!\w)') { $summary+=' 请在当前名称中手动加入 IMAX。' }
            }
            $surveyed=Make-Proposal $item.Name $size $p $evidence
            $notes.Text=(@($summary)+@($surveyed.notes | Where-Object { $_ -cne $evidence.message })) -join [Environment]::NewLine
        } catch {
            $notes.Text=(@('调查未完成：'+$_.Exception.Message)+$noteLines) -join [Environment]::NewLine
        } finally {
            $survey.Enabled=$true
            $imax.Enabled=$true
            & $refresh
        }
    })
    $next.Add_Click({$result.action='next';$form.Close()})
    $confirm.Add_Click({
        try{
            $s=$edit.Text;$err=Check-Name $s $item.Extension $proposal.master;if($err){throw $err}
            if (-not (Test-ProposalSource $path $size $modified)) { throw '原文件已变化或移走，请重新选择。' }
            if(-not (Available-Name $path $s $item.Extension)){throw '目标已存在；没有改名。'}
            $target=Join-Path $item.DirectoryName ($s+$item.Extension)
            if($target.Length -ge 260){throw '目标路径过长。'}
            if($target -ceq $path){return}
            # Unverified title/year or no actual media probe: the editable proposal remains usable, with explicit acknowledgement.
            if($s -notmatch '^\S+\((?:19|20)\d{2}\)(?:\s|$)' -or -not $p.ok){
                $answer=[Windows.Forms.MessageBox]::Show('片名/年份格式或实际媒体参数尚未确认。仍按当前编辑名称执行？','确认例外',[Windows.Forms.MessageBoxButtons]::YesNo,[Windows.Forms.MessageBoxIcon]::Warning)
                if($answer -ne [Windows.Forms.DialogResult]::Yes){return}
            }
            Save-History $path $target $size 'intent'
            Move-Safe $path $target
            $result.path=$target;$result.action='renamed'
            try{Save-History $path $target $size 'success'}catch{Show-Message ('已成功改名，但完成日志写入失败。原始 intent 记录仍在。'+[Environment]::NewLine+$target)}
            $form.Close()
        }catch{Show-Message $_.Exception.Message '未完成改名'; & $refresh}
    })
    & $refresh
    $form.Add_Shown({$edit.Focus();$edit.SelectAll()})
    try {
        [void]$form.ShowDialog()
    } finally {
        $arTimer.Stop()
        $arTimer.Dispose()
        if ($arState.task) { try { Complete-ProposalAR $arState.task -Cancel } catch {} }
        $form.Dispose()
    }
    return $result
}
$initial=Split-Path -Parent $tool
try{
    if($VideoPath){$selected=$VideoPath}else{$selected=Select-Video $initial}
    while($selected){
        $r=Show-Proposal $selected
        if($r.action -eq 'renamed'){Write-Host ('SUCCESS: '+$r.path) -ForegroundColor Green
            break
        }elseif($r.action -ne 'next'){break}
        $selected=Select-Video ([IO.Path]::GetDirectoryName($r.path))
    }
}catch{Write-Host $_.Exception.Message -ForegroundColor Red;Show-Message $_.Exception.Message 'TrailerNamer 错误';exit 1}
