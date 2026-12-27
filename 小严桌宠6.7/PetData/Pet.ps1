# 小严 桌宠 6.7 — Windows PowerShell 5.1 + WPF
# Local-only. No network, administrator privileges, registry changes or auto-start.
param([switch]$SelfTest)

$ErrorActionPreference = 'Stop'
$script:logDir=Join-Path $PSScriptRoot 'Logs'
$script:logPath=Join-Path $script:logDir 'Pet-Run.log'
$script:closeReason='window_closed'
$script:stage='startup'
function Write-PetLog([string]$level,[string]$message,[object]$err=$null) {
    if ($SelfTest) {return}
    try {
        if (-not (Test-Path -LiteralPath $script:logDir)) {[void][System.IO.Directory]::CreateDirectory($script:logDir)}
        if ((Test-Path -LiteralPath $script:logPath) -and (Get-Item -LiteralPath $script:logPath).Length -gt 200000) {
            $previous=Join-Path $script:logDir 'Pet-Run.previous.log'
            if (Test-Path -LiteralPath $previous) {Remove-Item -LiteralPath $previous -Force}
            Move-Item -LiteralPath $script:logPath -Destination $previous
        }
        $entry=('{0:yyyy-MM-dd HH:mm:ss} [{1}] v6.7 {2} state={3} outfit={4} stage={5}' -f (Get-Date),$level,$message,$script:state,$script:outfit,$script:stage)
        if ($null -ne $err) {
            $detail=if ($err -is [System.Management.Automation.ErrorRecord]) {$err.Exception.GetType().Name+': '+$err.Exception.Message+' (line '+$err.InvocationInfo.ScriptLineNumber+')'} elseif ($err -is [System.Exception]) {$err.GetType().Name+': '+$err.Message} else {[string]$err}
            $detail=$detail -replace '[\r\n]+',' '
            $entry+=' | '+$detail
        }
        [System.IO.File]::AppendAllText($script:logPath,$entry+[Environment]::NewLine,[System.Text.UTF8Encoding]::new($false))
    } catch { }
}
try {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing, System.IO.Compression, System.IO.Compression.FileSystem
    $createdNew = $false
    # Same mutex as v1 prevents duplicate windows. The old pet must be closed first.
    $instance = [System.Threading.Mutex]::new($true,'Local\ChibiBearHatDesktopPet',[ref]$createdNew)
    $wakeName='Local\ChibiBearHatDesktopPetWake'
    if (-not $createdNew -and -not $SelfTest) {
        # Signal the running instance to come home; safe fallback for older copies.
        try {
            $existingWake=[System.Threading.EventWaitHandle]::OpenExisting($wakeName)
            try {[void]$existingWake.Set()} finally {$existingWake.Dispose()}
        } catch {
            [void][System.Windows.MessageBox]::Show('小严已经在桌面上啦！如果这是旧版，请先右键退出旧桌宠，再启动新版。','小严')
        }
        $instance.Dispose()
        exit 0
    }
    $script:wakeEvent=$null
    if (-not $SelfTest) {
        $script:wakeEvent=[System.Threading.EventWaitHandle]::new($false,[System.Threading.EventResetMode]::AutoReset,$wakeName)
        Write-PetLog 'START' ('pid='+$PID+' 64bit='+[Environment]::Is64BitProcess)
    }

    $configPath = Join-Path $PSScriptRoot 'interactions.json'
    if (-not (Test-Path -LiteralPath $configPath)) { throw '缺少 interactions.json，请完整解压 ZIP。' }
    $script:config = Get-Content -LiteralPath $configPath -Encoding UTF8 -Raw | ConvertFrom-Json

    # Naming preferences are private to this local desktop-pet folder.
    # Do not bundle an actual pet-names.json in an update: existing names survive.
    $script:namingPath=Join-Path $PSScriptRoot 'pet-names.json'
    $script:editingNames=$false
    function Test-Name([string]$name) {
        if ($null -eq $name) {return $false}
        $trimmed=$name.Trim()
        return ($trimmed.Length -ge 1 -and $trimmed.Length -le 20 -and $trimmed -notmatch '[\p{Cc}\p{Zl}\p{Zp}]')
    }
    function Read-NamingSettings([string]$path) {
        $petName='小严';$ownerName='盐汽水';$hasSaved=$false
        try {
            if (Test-Path -LiteralPath $path -PathType Leaf) {
                $data=Get-Content -LiteralPath $path -Encoding UTF8 -Raw | ConvertFrom-Json
                if ((Test-Name ([string]$data.petName)) -and (Test-Name ([string]$data.ownerName))) {
                    $petName=([string]$data.petName).Trim()
                    $ownerName=([string]$data.ownerName).Trim()
                    $hasSaved=$true
                }
            }
        } catch { }
        return [PSCustomObject]@{PetName=$petName;OwnerName=$ownerName;HasSaved=$hasSaved}
    }
    function Save-NamingSettings([string]$path,[string]$petName,[string]$ownerName) {
        if (-not (Test-Name $petName) -or -not (Test-Name $ownerName)) {throw '名字需要1–20个字符，不能包含换行。'}
        $temp=$path+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
        $backup=$temp+'.bak'
        $replaced=$false
        try {
            $json=@{petName=$petName.Trim();ownerName=$ownerName.Trim()} | ConvertTo-Json -Compress
            [System.IO.File]::WriteAllText($temp,$json,[System.Text.UTF8Encoding]::new($true))
            if (Test-Path -LiteralPath $path -PathType Leaf) {
                [System.IO.File]::Replace($temp,$path,$backup)
                $replaced=$true
            } else {
                [System.IO.File]::Move($temp,$path)
            }
        } finally {
            if (Test-Path -LiteralPath $temp) {Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue}
            if ($replaced -and (Test-Path -LiteralPath $backup)) {Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue}
        }
    }
    $names=Read-NamingSettings $script:namingPath
    $script:petName=$names.PetName;$script:ownerName=$names.OwnerName;$script:namesSaved=$names.HasSaved
    function Format-PetLine([string]$line) {
        # Source quotes remain exactly as supplied; only fictional dialogue uses
        # the editable names. Split into tokens to avoid substituting user text twice.
        if ($line.StartsWith('「')) {return $line}
        $parts=[regex]::Split($line,'(小严|盐汽水)',[System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        $result=[System.Text.StringBuilder]::new()
        foreach ($part in $parts) {
            if ($part -ceq '小严') {[void]$result.Append([string]$script:petName)}
            elseif ($part -ieq '盐汽水') {[void]$result.Append([string]$script:ownerName)}
            else {[void]$result.Append($part)}
        }
        return $result.ToString()
    }

    # The final animation frames and outline data are bundled for tidy distribution.
    # Read the resource pack directly; never extract or write the original pictures.
    $script:resourcePath=Join-Path $PSScriptRoot 'PetAssets.pak'
    if (-not (Test-Path -LiteralPath $script:resourcePath -PathType Leaf)) {throw '缺少桌宠资源包，请完整解压。'}
    $script:resourceNames=@{}
    $pack=[System.IO.Compression.ZipFile]::OpenRead($script:resourcePath)
    try {
        foreach ($entry in $pack.Entries) {$script:resourceNames[$entry.FullName]=$true}
        if ($script:resourceNames.Count -ne 64) {throw '桌宠资源包不完整。'}
    } finally {$pack.Dispose()}
    function Read-AssetStream([string]$name) {
        $archive=[System.IO.Compression.ZipFile]::OpenRead($script:resourcePath)
        $memory=$null
        try {
            $entry=$archive.GetEntry($name)
            if ($null -eq $entry -or $entry.Length -le 0 -or $entry.Length -gt 52428800) {throw ('动画资源异常：'+$name)}
            $memory=[System.IO.MemoryStream]::new([int]$entry.Length)
            $inputStream=$entry.Open()
            try {$inputStream.CopyTo($memory)} finally {$inputStream.Dispose()}
            $memory.Position=0
            return $memory
        } catch {
            if ($null -ne $memory) {$memory.Dispose()}
            throw
        } finally {$archive.Dispose()}
    }
    function Read-Bitmap([string]$file,[int]$w,[int]$h) {
        if (-not $script:resourceNames.ContainsKey($file)) { throw ("缺少动画文件："+$file+"，请完整解压 ZIP。") }
        $b=[System.Windows.Media.Imaging.BitmapImage]::new()
        $stream=Read-AssetStream $file
        try {
            $b.BeginInit()
            $b.CacheOption=[System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
            $b.StreamSource=$stream
            $b.EndInit()
            $b.Freeze()
        } finally {$stream.Dispose()}
        if ($b.PixelWidth -ne $w -or $b.PixelHeight -ne $h) { throw ("动画图尺寸错误："+$file) }
        return $b
    }

    # The lightweight outline update is non-destructive: original 6.6 PNGs
    # stay untouched. The per-frame mask removes only the outer sticker matte
    # and its fringe, preserving the existing hand-drawn color and shading.
    $script:outlineFailure=$false
    function Read-OutlineMask([string]$outfitKey) {
        $assetName=$outfitKey+'-outline.mask'
        $reader=$null
        try {
            $reader=[System.IO.BinaryReader]::new((Read-AssetStream $assetName))
            if ([System.Text.Encoding]::ASCII.GetString($reader.ReadBytes(4)) -ne 'XYM1') {throw '轮廓补丁格式不正确。'}
            $recordCount=$reader.ReadInt32()
            if ($recordCount -ne 152) {throw '轮廓补丁帧数不正确。'}
            $masks=@{}
            for ($n=0; $n -lt $recordCount; $n++) {
                $atlas=$reader.ReadInt32();$frame=$reader.ReadInt32();$runCount=$reader.ReadInt32()
                if ($atlas -lt 0 -or $atlas -gt 6 -or $frame -lt 0 -or $frame -gt 87 -or $runCount -lt 1 -or $runCount -gt 159744) {throw '轮廓补丁记录不正确。'}
                $code=[int]($atlas*100+$frame)
                if ($masks.ContainsKey($code)) {throw '轮廓补丁重复帧。'}
                $bytes=$reader.ReadBytes($runCount*8)
                if ($bytes.Length -ne $runCount*8) {throw '轮廓补丁文件不完整。'}
                $runs=[int[]]::new($runCount*2)
                [System.Buffer]::BlockCopy($bytes,0,$runs,0,$bytes.Length)
                $end=0
                for ($i=0; $i -lt $runs.Length; $i+=2) {
                    $start=$runs[$i];$length=$runs[$i+1]
                    if ($start -lt $end -or $length -le 0 -or $start -gt 159744 -or $length -gt 159744-$start) {throw '轮廓补丁像素范围不正确。'}
                    $end=$start+$length
                }
                $masks[$code]=$runs
            }
            if ($reader.BaseStream.Position -ne $reader.BaseStream.Length) {throw '轮廓补丁数据长度不正确。'}
            return $masks
        } catch {
            if ($SelfTest) {throw}
            Write-PetLog 'WARN' ('Outline mask unavailable; original artwork used: '+$outfitKey) $_
            return @{}
        } finally {
            if ($null -ne $reader) {$reader.Dispose()}
        }
    }
    function Get-Sprite($sheet,[int]$row,[int]$column,[int]$atlas,[hashtable]$masks) {
        $sprite=[System.Windows.Media.Imaging.CroppedBitmap]::new($sheet,[System.Windows.Int32Rect]::new($column*384,$row*416,384,416))
        $sprite.Freeze()
        if ($script:outlineFailure -or $masks.Count -eq 0) {return $sprite}
        try {
            $code=[int]($atlas*100+$row*8+$column)
            if (-not $masks.ContainsKey($code)) {throw '当前动作缺少轮廓数据。'}
            $runs=$masks[$code]
            $format=[System.Windows.Media.PixelFormats]::Bgra32
            $converted=[System.Windows.Media.Imaging.FormatConvertedBitmap]::new($sprite,$format,$null,0.0)
            $stride=384*4
            $pixels=[byte[]]::new($stride*416)
            $converted.CopyPixels($pixels,$stride,0)
            for ($j=0; $j -lt $runs.Length; $j+=2) {
                [System.Array]::Clear($pixels,($runs[$j]*4),($runs[$j+1]*4))
            }
            $result=[System.Windows.Media.Imaging.BitmapSource]::Create(384,416,96.0,96.0,$format,$null,$pixels,$stride)
            $result.Freeze()
            return $result
        } catch {
            if ($SelfTest) {throw}
            $script:outlineFailure=$true
            Write-PetLog 'WARN' 'Natural outline display failed; original artwork retained' $_
            return $sprite
        }
    }

    function Read-Outfit([string]$mainFile,[string]$lifeFile,[string]$sportFile,[string]$movementFile,[string]$grabZonesFile,[string]$wallFile,[string]$peekFile,[string]$outfitKey) {
        $masks=Read-OutlineMask $outfitKey
        $bitmap=Read-Bitmap $mainFile 3072 4576
        $activityBitmap=Read-Bitmap $lifeFile 2304 1248
        $sportBitmap=Read-Bitmap $sportFile 2304 832
        $movementBitmap=Read-Bitmap $movementFile 1536 1248
        $grabZonesBitmap=Read-Bitmap $grabZonesFile 1536 2496
        $wallBitmap=Read-Bitmap $wallFile 1536 832
        $peekBitmap=Read-Bitmap $peekFile 1536 832
        $clips=@{}
        foreach ($prop in $script:config.states.PSObject.Properties) {
            $data=$prop.Value; $frames=@()
            $sheet=if ($data.atlas -eq 'activities') {$activityBitmap} elseif ($data.atlas -eq 'sports') {$sportBitmap} elseif ($data.atlas -eq 'movement') {$movementBitmap} elseif ($data.atlas -eq 'grabzones') {$grabZonesBitmap} elseif ($data.atlas -eq 'wall') {$wallBitmap} elseif ($data.atlas -eq 'peek') {$peekBitmap} else {$bitmap}
            $atlas=if ($data.atlas -eq 'activities') {1} elseif ($data.atlas -eq 'sports') {2} elseif ($data.atlas -eq 'movement') {3} elseif ($data.atlas -eq 'grabzones') {4} elseif ($data.atlas -eq 'wall') {5} elseif ($data.atlas -eq 'peek') {6} else {0}
            for ($i=0; $i -lt [int]$data.count; $i++) { $frames += (Get-Sprite $sheet ([int]$data.row) $i $atlas $masks) }
            $clips[$prop.Name]=[PSCustomObject]@{Frames=$frames;Ms=[int]$data.ms;Cycles=[int]$data.cycles}
        }
        $looks=@()
        for ($i=0; $i -lt 16; $i++) { $looks += (Get-Sprite $bitmap (9+[int][Math]::Floor($i/8)) ($i%8) 0 $masks) }
        return [PSCustomObject]@{Clips=$clips;Looks=$looks;Neutral=(Get-Sprite $bitmap 0 6 0 $masks)}
    }

    # Lazy-load the high-resolution outfit. Keeps only one decoded wardrobe active.
    $script:wardrobe=@{
        red=@('spritesheet.png','activities.png','red-sports.png','red-movement.png','red-grabzones.png','red-wall.png','red-peek.png')
        blue=@('blue-spritesheet.png','blue-activities.png','blue-sports.png','blue-movement.png','blue-grabzones.png','blue-wall.png','blue-peek.png')
        purple=@('purple-spritesheet.png','purple-activities.png','purple-sports.png','purple-movement.png','purple-grabzones.png','purple-wall.png','purple-peek.png')
        white=@('white-spritesheet.png','white-activities.png','white-sports.png','white-movement.png','white-grabzones.png','white-wall.png','white-peek.png')
        denim=@('denim-spritesheet.png','denim-activities.png','denim-sports.png','denim-movement.png','denim-grabzones.png','denim-wall.png','denim-peek.png')
        blackgold=@('blackgold-spritesheet.png','blackgold-activities.png','blackgold-sports.png','blackgold-movement.png','blackgold-grabzones.png','blackgold-wall.png','blackgold-peek.png')
        stagewhite=@('stagewhite-spritesheet.png','stagewhite-activities.png','stagewhite-sports.png','stagewhite-movement.png','stagewhite-grabzones.png','stagewhite-wall.png','stagewhite-peek.png')
        bear=@('bear-spritesheet.png','bear-activities.png','bear-sports.png','bear-movement.png','bear-grabzones.png','bear-wall.png','bear-peek.png')
    }
    $script:wardrobeKeys=@('red','blue','purple','white','denim','blackgold','stagewhite','bear')
    foreach ($files in $script:wardrobe.Values) {
        foreach ($file in $files) { if (-not $script:resourceNames.ContainsKey($file)) { throw ("缺少高清动画："+$file+"，请完整解压。") } }
    }
    $script:outfit='red'
    $script:outfitHistory=@('red')
    $redFiles=$script:wardrobe['red']; $initial=Read-Outfit ($redFiles[0]) ($redFiles[1]) ($redFiles[2]) ($redFiles[3]) ($redFiles[4]) ($redFiles[5]) ($redFiles[6]) 'red'
    $script:clips=$initial.Clips
    $script:looks=$initial.Looks
    $script:neutral=$initial.Neutral
    $initial=$null

    $window = [System.Windows.Window]::new()
    $window.Title = $script:petName+' 6.7 高清版'
    $window.WindowStyle = [System.Windows.WindowStyle]::None
    $window.ResizeMode = [System.Windows.ResizeMode]::NoResize
    $window.AllowsTransparency = $true
    $window.Background = [System.Windows.Media.Brushes]::Transparent
    $window.ShowInTaskbar = $false
    $window.Topmost = $true
    $window.WindowStartupLocation = [System.Windows.WindowStartupLocation]::Manual
    $window.UseLayoutRounding = $true
    $window.SnapsToDevicePixels = $true
    $canvas = [System.Windows.Controls.Canvas]::new()
    $window.Content = $canvas

    $pet = [System.Windows.Controls.Image]::new()
    $pet.Source = $script:neutral
    $pet.Stretch = [System.Windows.Media.Stretch]::Fill
    $pet.UseLayoutRounding = $true
    $pet.SnapsToDevicePixels = $true
    $pet.Cursor = [System.Windows.Input.Cursors]::Hand
    [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($pet,[System.Windows.Media.BitmapScalingMode]::HighQuality)
    [void]$canvas.Children.Add($pet)

    $bubble = [System.Windows.Controls.Border]::new()
    $bubble.CornerRadius = [System.Windows.CornerRadius]::new(13)
    $bubble.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#FFF8F2')
    $bubble.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#DE9A94')
    $bubble.BorderThickness = [System.Windows.Thickness]::new(1)
    $bubble.Padding = [System.Windows.Thickness]::new(8,5,8,5)
    $bubble.IsHitTestVisible = $false
    $bubbleText = [System.Windows.Controls.TextBlock]::new()
    $bubbleText.FontFamily = [System.Windows.Media.FontFamily]::new('Microsoft YaHei UI')
    $bubbleText.FontSize = 12
    $bubbleText.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#724A4F')
    $bubbleText.TextAlignment = [System.Windows.TextAlignment]::Center
    $bubbleText.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $bubble.Child = $bubbleText
    $bubble.Visibility = [System.Windows.Visibility]::Collapsed
    [void]$canvas.Children.Add($bubble)

    $script:clock = [System.Diagnostics.Stopwatch]::StartNew()
    $script:state = 'idle'
    $script:stateStart = 0.0
    $script:stateDuration = 0.0
    $script:lastFrame = ''
    $script:bubbleUntil = 0.0
    $script:animate = $true
    $script:followMouse = $true
    $script:autoCute = $false
    $script:autoAt = 60000.0
    $script:freeMode = $true # stationary daily actions only
    $script:autoWalk=$true
    $script:autoTour=$true
    $script:walkAt=25000.0
    $script:lifeAt = 12000.0
    $script:wandering = $false
    $script:wanderX = 0.0
    $script:wanderY = 0.0
    $script:wanderSpeed = 50.0
    $script:tourActive=$false
    $script:tourQueue=@()
    $script:tourAt=180000.0
    $script:firstWalk=$false
    $script:stationarySinceMove=0
    $script:activityBag=@()
    $script:pendingWall=''
    $script:wallCooldown=90000.0
    $script:peekEnabled=$true
    $script:peekSide=''
    $script:peekUntil=0.0
    $script:peekCooldown=75000.0
    $script:heartAt=20000.0
    $script:autoHeart=$true
    $script:heartMin=40000
    $script:heartMax=60000
    $script:pressWasPeek=$false
    $script:previousTick = 0.0
    $script:lastLife = ''
    $script:autoWardrobe = $true
    $script:wardrobeAt = 45000.0

    $script:down = $false
    $script:dragging = $false
    $script:dragDirection = ''
    $script:grabState='grab'
    $script:grabAnchorX=0.5
    $script:grabAnchorY=0.67
    $script:pressScreen = $null
    $script:pressPoint = $null
    $script:pressLeft = 0.0
    $script:pressTop = 0.0
    $script:lastMessage = @{}
    $script:quoteBag=@()
    $script:lastQuote=''
    $script:petWidth = [double]$script:config.defaultSize

    function Get-CharacterBounds($area,[double]$pWidth,[double]$pHeight,[double]$wWidth) {
        # All four costumes: union of ordinary visible sprite pixels (alpha > 16).
        # Atlas envelope x=28..356, y=8..404 out of 384x416, plus 2-DIP clearance.
        $originX=($wWidth-$pWidth)/2.0
        $originY=58.0
        return [PSCustomObject]@{
            MinX=($area.Left+2.0-$originX-$pWidth*28.0/384.0)
            MaxX=($area.Right-2.0-$originX-$pWidth*356.0/384.0)
            MinY=($area.Top+2.0-$originY-$pHeight*8.0/416.0)
            MaxY=($area.Bottom-2.0-$originY-$pHeight*404.0/416.0)
        }
    }
    function Get-VisibleBounds {
        return (Get-CharacterBounds ([System.Windows.SystemParameters]::WorkArea) $pet.Width $pet.Height $window.Width)
    }
    function Place-Pet {
        $bounds=Get-VisibleBounds
        $window.Left=$bounds.MaxX
        $window.Top=$bounds.MaxY
    }
    function Update-BubblePlacement {
        $a=[System.Windows.SystemParameters]::WorkArea
        $cx=$window.Left+$window.Width/2.0
        $cy=$window.Top+58.0+$pet.Height/2.0
        if ($cx -lt $a.Left -or $cx -gt $a.Right -or $cy -lt $a.Top -or $cy -gt $a.Bottom) {return}
        # Shift the bubble onto the visible side rather than moving the pet away
        # from the edge. At the top, place the bubble beneath the visible sprite.
        $leftIn=[Math]::Max(4.0,$a.Left-$window.Left+4.0)
        $rightIn=[Math]::Min($window.Width-4.0,$a.Right-$window.Left-4.0)
        $bubble.Width=[Math]::Max(80.0,[Math]::Min(196.0,$rightIn-$leftIn))
        $middle=($window.Width-$bubble.Width)/2.0
        [System.Windows.Controls.Canvas]::SetLeft($bubble,[Math]::Max($leftIn,[Math]::Min($rightIn-$bubble.Width,$middle)))
        $bubbleY=if ($window.Top+4.0 -lt $a.Top) {58.0+$pet.Height+2.0} else {4.0}
        [System.Windows.Controls.Canvas]::SetTop($bubble,$bubbleY)
    }
    function Set-PetSize([double]$w,[bool]$keepPosition) {
        $oldWidth=$window.Width; $oldHeight=$window.Height; $oldLeft=$window.Left; $oldTop=$window.Top
        $script:petWidth=$w
        $pet.Width=$w
        $pet.Height=$w*208.0/192.0
        $window.Width=[Math]::Max(204.0,$w+16.0)
        $window.Height=$pet.Height+170.0
        [System.Windows.Controls.Canvas]::SetLeft($pet,($window.Width-$pet.Width)/2)
        [System.Windows.Controls.Canvas]::SetTop($pet,58)
        $bubble.Width=[Math]::Min(196.0,$window.Width-10.0)
        [System.Windows.Controls.Canvas]::SetLeft($bubble,($window.Width-$bubble.Width)/2)
        [System.Windows.Controls.Canvas]::SetTop($bubble,4)
        if ($keepPosition -and -not [double]::IsNaN($oldLeft) -and -not [double]::IsNaN($oldTop)) {
            $window.Left = $oldLeft+($oldWidth-$window.Width)/2
            $window.Top = $oldTop+$oldHeight-$window.Height
        } else { Place-Pet }
        if ($script:peekSide) {Place-Peek $script:peekSide}
    }
    function Set-Frame($source,[string]$key) {
        if ($script:lastFrame -ne $key) { $pet.Source=$source; $script:lastFrame=$key }
    }
    function Set-State([string]$name) {
        if (-not $script:clips.ContainsKey($name)) { return }
        if ($script:tourActive -and $name -notin @('running-left','running-right','walking-left','walking-right')) {
            $script:tourActive=$false;$script:tourQueue=@()
            $script:tourAt=[Math]::Min($script:tourAt,$script:clock.Elapsed.TotalMilliseconds+20000.0)
        }
        if ($name -notin @('walking-left','walking-right','wall-left','wall-right')) { $script:pendingWall='' }
        if ($script:peekSide -and $name -notlike 'peek-*') {$script:peekSide=''}
        if ($script:state -like 'peek-*' -and $name -notlike 'peek-*') {
            $bubble.Width=[Math]::Min(196.0,$window.Width-10.0)
            [System.Windows.Controls.Canvas]::SetLeft($bubble,($window.Width-$bubble.Width)/2)
        }
        if ($script:state -in @('wall-left','wall-right') -and $name -notin @('wall-left','wall-right')) {
            $bubble.Width=[Math]::Min(196.0,$window.Width-10.0)
            [System.Windows.Controls.Canvas]::SetLeft($bubble,($window.Width-$bubble.Width)/2)
        }
        $script:wandering=$false
        $script:state=$name
        $script:stateStart=$script:clock.Elapsed.TotalMilliseconds
        $clip=$script:clips[$name]
        $script:stateDuration=[double]($clip.Frames.Count*$clip.Ms*$clip.Cycles)
        if ($script:animate -or $name -ne 'idle') { Set-Frame $clip.Frames[0] ($name+'-0') }
        else { Set-Frame $script:neutral 'neutral' }
    }
    function Pick-Line([string]$category,$lines) {
        $all=@($lines)
        if ($all.Count -eq 0) {return ''}
        $idx=Get-Random -Minimum 0 -Maximum $all.Count
        if ($all.Count -gt 1 -and $script:lastMessage.ContainsKey($category) -and $idx -eq $script:lastMessage[$category]) { $idx=($idx+1)%$all.Count }
        $script:lastMessage[$category]=$idx
        return [string]$all[$idx]
    }
    function Speak([string]$line) {
        $bubbleText.Text=Format-PetLine $line
        Update-BubblePlacement
        $bubble.Opacity=1
        $bubble.Visibility=[System.Windows.Visibility]::Visible
        $script:bubbleUntil=$script:clock.Elapsed.TotalMilliseconds+3600.0
    }
    function Pick-HeartQuote {
        $all=@($script:config.heartTalk.quotes)
        if ($all.Count -eq 0) {return ''}
        if ($script:quoteBag.Count -eq 0) {
            $script:quoteBag=@(Get-Random -InputObject $all -Count $all.Count)
            if ($script:quoteBag.Count -gt 1 -and $script:quoteBag[0] -eq $script:lastQuote) {
                $first=$script:quoteBag[0];$script:quoteBag[0]=$script:quoteBag[1];$script:quoteBag[1]=$first
            }
        }
        $line=[string]$script:quoteBag[0]
        $script:quoteBag=@($script:quoteBag | Select-Object -Skip 1)
        $script:lastQuote=$line
        return $line
    }
    function Speak-Heart([bool]$manual=$false) {
        if ($manual) {
            if ($script:peekSide) {Exit-Peek $false}
            Set-State 'review'
            Schedule-Life
        }
        if ((Get-Random -Minimum 0 -Maximum 100) -lt 70) {
            $line=Pick-HeartQuote
        } else {
            $line=Pick-Line 'heart-original' $script:config.heartTalk.lines
        }
        Speak $line
        $script:bubbleUntil=$script:clock.Elapsed.TotalMilliseconds+[Math]::Min(12000.0,[Math]::Max(6200.0,$bubbleText.Text.Length*240.0))
        $script:heartAt=$script:clock.Elapsed.TotalMilliseconds+(Get-Random -Minimum $script:heartMin -Maximum $script:heartMax)
    }
    function Set-HeartMode([string]$mode) {
        $script:autoHeart=($mode -ne 'off')
        if ($mode -eq 'normal') {$script:heartMin=90000;$script:heartMax=150000}
        else {$script:heartMin=40000;$script:heartMax=60000}
        $heartHigh.IsChecked=($mode -eq 'high')
        $heartNormal.IsChecked=($mode -eq 'normal')
        $heartOff.IsChecked=($mode -eq 'off')
        $script:heartAt=$script:clock.Elapsed.TotalMilliseconds+(Get-Random -Minimum $script:heartMin -Maximum $script:heartMax)
    }

    function Schedule-Life {
        $script:lifeAt = $script:clock.Elapsed.TotalMilliseconds + (Get-Random -Minimum 12000 -Maximum 22000)
    }

    function Schedule-Walk {
        $script:walkAt=$script:clock.Elapsed.TotalMilliseconds+(Get-Random -Minimum 35000 -Maximum 55000)
    }

    function Schedule-Wardrobe {
        $script:wardrobeAt=$script:clock.Elapsed.TotalMilliseconds+(Get-Random -Minimum 65000 -Maximum 120000)
    }
    function Update-WardrobeChecks {
        foreach ($key in $script:wardrobeKeys) {
            if ($script:wardrobeItems.ContainsKey($key)) {$script:wardrobeItems[$key].IsChecked=($key -eq $script:outfit)}
        }
    }
    function Set-Outfit([string]$name,[bool]$announce=$true) {
        if (-not $script:wardrobe.ContainsKey($name)) {return}
        if ($name -eq $script:outfit) {
            Update-WardrobeChecks
            return
        }
        if ($script:peekSide) {Exit-Peek $false}
        # All animations and gaze images switch as a single outfit, never mix wardrobes.
        $files=$script:wardrobe[$name]
        $script:stage='outfit:'+ $name
        try {
            $selected=Read-Outfit ($files[0]) ($files[1]) ($files[2]) ($files[3]) ($files[4]) ($files[5]) ($files[6]) $name
        } catch {
            if ($SelfTest) {throw}
            Write-PetLog 'WARN' 'Wardrobe load failed; keep current outfit' $_
            Update-WardrobeChecks
            $script:wardrobeAt=$script:clock.Elapsed.TotalMilliseconds+180000.0
            Set-State 'idle';Schedule-Life
            Speak '衣服有点卡住啦，先穿这套吧。'
            return
        }
        $script:outfit=$name
        $script:clips=$selected.Clips
        $script:looks=$selected.Looks
        $script:neutral=$selected.Neutral
        $script:lastFrame=''
        Update-WardrobeChecks
        if ($name -notin $script:outfitHistory) { $script:outfitHistory += $name }
        Set-State 'idle'
        if ($announce) {
            Set-State 'review'
            $lines=$script:config.wardrobe.PSObject.Properties[$name].Value.lines
            Speak (Pick-Line ('outfit-'+$name) $lines)
        } else { $bubble.Visibility=[System.Windows.Visibility]::Collapsed }
        $selected=$null
        # Old atlas references are now unreachable. Invite a nonblocking cleanup
        # instead of letting repeated high-resolution swaps grow memory indefinitely.
        [GC]::Collect(2,[System.GCCollectionMode]::Optimized,$false)
        $script:stage='idle'
        Write-PetLog 'INFO' 'Wardrobe changed'
        Schedule-Wardrobe
        Schedule-Life
    }
    function Swap-Outfit {
        $options=$script:wardrobeKeys | Where-Object { $_ -notin $script:outfitHistory }
        if (@($options).Count -eq 0) {
            $script:outfitHistory=@($script:outfit)
            $options=$script:wardrobeKeys | Where-Object { $_ -ne $script:outfit }
        }
        $next=[string](Get-Random -InputObject @($options))
        Set-Outfit $next
    }

    function Start-LifeAction([string]$name,[bool]$manual=$false) {
        if ($script:peekSide) {Exit-Peek $false}
        if ($name -eq 'wander') { Start-Wander $false $manual; return }
        if ($name -eq 'jog') { Start-Wander $true $manual; return }
        if (-not $script:clips.ContainsKey($name)) { return }
        $activity=$script:config.activities.PSObject.Properties[$name]
        if ($null -eq $activity) { return }
        $script:lastLife=$name
        Set-State $name
        if ($script:autoHeart -and $name -eq 'song' -and $script:clock.Elapsed.TotalMilliseconds -ge $script:heartAt -and (Get-Random -Minimum 0 -Maximum 100) -lt 65) {Speak-Heart $false}
        else {Speak (Pick-Line ('activity-'+$name) $activity.Value.lines)}
        Schedule-Life
    }

    function Get-SafeWalkBounds([bool]$manual=$false) {
        $a=[System.Windows.SystemParameters]::WorkArea
        # WPF coordinates use DIPs; screen detection uses physical pixels.
        $bounds=Get-VisibleBounds
        $minX=$bounds.MinX;$maxX=$bounds.MaxX
        $minY=$bounds.MinY;$maxY=$bounds.MaxY
        if ($maxX -le $minX -or $maxY -le $minY) {
            if ($manual) {Speak '桌面空间太小啦，先把小严调小一点嘛！'}
            return $null
        }
        # A pet dragged to a main-screen edge can extend a few pixels outside the
        # work area because the window includes an invisible speech-bubble margin.
        # Do not interpret that as a different monitor. Clamp it ONCE into a safe
        # position so future movement starts regardless of rounding or taskbar.
        if ($window.IsLoaded -and ([System.Windows.Forms.Screen]::AllScreens.Count -gt 1)) {
            # With one display no physical monitor query is necessary. For multiple
            # displays prefer the actual pet center, with a conservative overlap fallback.
            $onPrimary=$false
            try {
                $center=$pet.PointToScreen([System.Windows.Point]::new($pet.Width/2,$pet.Height/2))
                $physical=[System.Drawing.Point]::new([int]$center.X,[int]$center.Y)
                $onPrimary=([System.Windows.Forms.Screen]::FromPoint($physical)).Primary
            } catch {
                $centerX=$window.Left+$window.Width/2
                $centerY=$window.Top+58+$pet.Height/2
                $onPrimary=($centerX -ge $a.Left -and $centerX -le $a.Right -and $centerY -ge $a.Top -and $centerY -le $a.Bottom)
            }
            if (-not $onPrimary) {
                if ($manual) {Speak '我现在在另一块屏幕啦，右键回到右下角再出发哦！'}
                return $null
            }
        }
        $window.Left=[Math]::Max($minX,[Math]::Min($maxX,$window.Left))
        $window.Top=[Math]::Max($minY,[Math]::Min($maxY,$window.Top))
        return [PSCustomObject]@{MinX=$minX;MaxX=$maxX;MinY=$minY;MaxY=$maxY}
    }

    function Get-OuterLane($bounds) {
        $w=$bounds.MaxX-$bounds.MinX;$h=$bounds.MaxY-$bounds.MinY
        # Only a subpixel-tolerant edge lane. Bounds account for the actual art,
        # not the transparent margins around it.
        return [PSCustomObject]@{X=([Math]::Min(2.0,$w*0.05));Y=([Math]::Min(2.0,$h*0.05))}
    }
    function Get-OuterSide($bounds,[double]$x,[double]$y) {
        $lane=Get-OuterLane $bounds
        $d=@(($y-$bounds.MinY),($bounds.MaxX-$x),($bounds.MaxY-$y),($x-$bounds.MinX))
        $eligible=@()
        if ($d[0] -le $lane.Y) {$eligible+=0}
        if ($d[1] -le $lane.X) {$eligible+=1}
        if ($d[2] -le $lane.Y) {$eligible+=2}
        if ($d[3] -le $lane.X) {$eligible+=3}
        $nearest=0;for ($i=1;$i -lt 4;$i++) {if ($d[$i] -lt $d[$nearest]) {$nearest=$i}}
        return [PSCustomObject]@{Eligible=$eligible;Nearest=$nearest;LaneX=$lane.X;LaneY=$lane.Y}
    }
    function Get-EdgeProjection($bounds,[double]$x,[double]$y) {
        $x=[Math]::Max($bounds.MinX,[Math]::Min($bounds.MaxX,$x))
        $y=[Math]::Max($bounds.MinY,[Math]::Min($bounds.MaxY,$y))
        $side=Get-OuterSide $bounds $x $y
        if ($side.Nearest -eq 0) {$y=$bounds.MinY}
        elseif ($side.Nearest -eq 1) {$x=$bounds.MaxX}
        elseif ($side.Nearest -eq 2) {$y=$bounds.MaxY}
        else {$x=$bounds.MinX}
        return [System.Windows.Point]::new($x,$y)
    }
    function Align-PetToEdge($bounds) {
        $projection=Get-EdgeProjection $bounds $window.Left $window.Top
        $window.Left=$projection.X;$window.Top=$projection.Y
    }
    function Test-EdgeSegment($bounds,[double]$x,[double]$y,[double]$tx,[double]$ty) {
        $epsilon=2.0
        if ([Math]::Abs($x-$tx) -le $epsilon) {
            if ([Math]::Abs($x-$bounds.MinX) -le $epsilon -and [Math]::Abs($tx-$bounds.MinX) -le $epsilon) {return $true}
            if ([Math]::Abs($x-$bounds.MaxX) -le $epsilon -and [Math]::Abs($tx-$bounds.MaxX) -le $epsilon) {return $true}
        }
        if ([Math]::Abs($y-$ty) -le $epsilon) {
            if ([Math]::Abs($y-$bounds.MinY) -le $epsilon -and [Math]::Abs($ty-$bounds.MinY) -le $epsilon) {return $true}
            if ([Math]::Abs($y-$bounds.MaxY) -le $epsilon -and [Math]::Abs($ty-$bounds.MaxY) -le $epsilon) {return $true}
        }
        return $false
    }
    function Rand-Range([double]$lo,[double]$hi) {
        if ($hi -le $lo) {return $lo}
        return $lo+($hi-$lo)*(Get-Random -Minimum 0 -Maximum 10001)/10000.0
    }

    function Get-EdgeWalkTarget($bounds,[double]$x,[double]$y,[bool]$exercise) {
        $minX=$bounds.MinX;$maxX=$bounds.MaxX;$minY=$bounds.MinY;$maxY=$bounds.MaxY
        $side=Get-OuterSide $bounds $x $y
        $leavingCenter=(@($side.Eligible).Count -eq 0)
        $edge=$side.Nearest
        if (-not $leavingCenter) {$edge=[int](Get-Random -InputObject @($side.Eligible))}
        $targetX=$x;$targetY=$y
        if ($leavingCenter) {
            # Only when manually placed away from the border: go straight to
            # the nearest side, never diagonally to another interior point.
            if ($edge -eq 0) {$targetY=$minY} elseif ($edge -eq 1) {$targetX=$maxX}
            elseif ($edge -eq 2) {$targetY=$maxY} else {$targetX=$minX}
        } elseif ($edge -eq 0 -or $edge -eq 2) {
            # Horizontal edge: preserve Y exactly. Never wander inward.
            $targetX=Rand-Range $minX $maxX
            if ([Math]::Abs($targetX-$x) -lt 90) {$targetX=if (($x-$minX)-gt($maxX-$x)) {$minX} else {$maxX}}
        } else {
            # Vertical edge: preserve X exactly. Never wander inward.
            $targetY=Rand-Range $minY $maxY
            if ([Math]::Abs($targetY-$y) -lt 90) {$targetY=if (($y-$minY)-gt($maxY-$y)) {$minY} else {$maxY}}
        }
        $dx=$targetX-$x;$dy=$targetY-$y
        $dist=[Math]::Sqrt($dx*$dx+$dy*$dy)
        $maxLeg=if ($exercise) {1250.0} else {700.0}
        if (-not $leavingCenter -and $dist -gt $maxLeg) {$dx=$dx*$maxLeg/$dist;$dy=$dy*$maxLeg/$dist}
        return [PSCustomObject]@{X=([Math]::Max($minX,[Math]::Min($maxX,$x+$dx)));Y=([Math]::Max($minY,[Math]::Min($maxY,$y+$dy)))}
    }

    function Start-Wander([bool]$exercise=$false,[bool]$manual=$false) {
        if (-not $manual -and -not $script:autoWalk) {return}
        Schedule-Walk
        $script:firstWalk=$false
        if ($script:tourActive -or $script:pendingWall) { Set-State 'idle' }
        $bounds=Get-SafeWalkBounds $manual
        if ($null -eq $bounds) {Schedule-Life;return}
        Align-PetToEdge $bounds
        $target=Get-EdgeWalkTarget $bounds $window.Left $window.Top $exercise
        if ([Math]::Abs($target.X-$window.Left)+[Math]::Abs($target.Y-$window.Top) -lt 2) {Schedule-Life;return}
        $script:wanderX=$target.X
        $script:wanderY=$target.Y
        $direction=if ($exercise) { if ($script:wanderX -lt $window.Left) {'running-left'} else {'running-right'} } else { if ($script:wanderX -lt $window.Left) {'walking-left'} else {'walking-right'} }
        Set-State $direction
        $script:wandering=$true
        $script:stationarySinceMove=0
        if ($exercise) {$script:wanderSpeed=135.0;$script:lastLife='jog'}
        else {$script:wanderSpeed=50.0;$script:lastLife='wander'}
        $activity=$script:config.activities.PSObject.Properties[$script:lastLife].Value
        Speak (Pick-Line ('activity-'+$script:lastLife) $activity.lines)
        Schedule-Life
    }

    function Get-TourPoints([double]$minX,[double]$minY,[double]$maxX,[double]$maxY,[double]$x,[double]$y) {
        $corners=@(
            [System.Windows.Point]::new($minX,$minY),
            [System.Windows.Point]::new($maxX,$minY),
            [System.Windows.Point]::new($maxX,$maxY),
            [System.Windows.Point]::new($minX,$maxY)
        )
        $distances=@(($y-$minY),($maxX-$x),($maxY-$y),($x-$minX))
        $edge=0
        for ($i=1;$i -lt 4;$i++) {if ($distances[$i] -lt $distances[$edge]) {$edge=$i}}
        $px=$x;$py=$y
        if ($edge -eq 0) {$py=$minY} elseif ($edge -eq 1) {$px=$maxX}
        elseif ($edge -eq 2) {$py=$maxY} else {$px=$minX}
        # Approach the nearest edge first, then follow the four corners clockwise.
        [System.Windows.Point]::new($px,$py)
        # Choose only a corner belonging to the projected side.
        $nearest=$edge;$other=($edge+1)%4
        $dx=$corners[$nearest].X-$px;$dy=$corners[$nearest].Y-$py
        $d1=$dx*$dx+$dy*$dy
        $dx=$corners[$other].X-$px;$dy=$corners[$other].Y-$py
        if (($dx*$dx+$dy*$dy) -lt $d1) {$nearest=$other}
        for ($i=0;$i -le 4;$i++) { $corners[($nearest+$i)%4] }
    }

    function Next-TourLeg {
        if (-not $script:tourActive) {return}
        while ($script:tourQueue.Count -gt 0) {
            $target=$script:tourQueue[0]
            $script:tourQueue=@($script:tourQueue | Select-Object -Skip 1)
            $dx=$target.X-$window.Left;$dy=$target.Y-$window.Top
            if ($dx*$dx+$dy*$dy -le 0.000001) {continue}
            $script:wanderX=$target.X;$script:wanderY=$target.Y
            $direction=if ($dx -lt 0) {'walking-left'} else {'walking-right'}
            Set-State $direction
            $script:wanderSpeed=72.0;$script:wandering=$true
            return
        }
        $script:tourActive=$false
        Set-State 'idle';Schedule-Life
        Speak '回来啦，坐一会儿。'
    }

    function Start-DesktopTour([bool]$manual=$false) {
        if (-not $manual -and -not $script:autoTour) {return}
        if ($script:tourActive) {return}
        if ($script:pendingWall) {Set-State 'idle'}
        $bounds=Get-SafeWalkBounds $manual
        if ($null -eq $bounds) {
            $script:tourAt=$script:clock.Elapsed.TotalMilliseconds+15000.0
            return
        }
        $minX=$bounds.MinX;$maxX=$bounds.MaxX;$minY=$bounds.MinY;$maxY=$bounds.MaxY
        Align-PetToEdge $bounds
        $script:tourQueue=@(Get-TourPoints $minX $minY $maxX $maxY $window.Left $window.Top)
        $script:tourActive=$true;$script:firstWalk=$false;$script:lastLife='wander';$script:stationarySinceMove=0
        # Trigger at 8-minute intervals, leaving almost two minutes of slack for finite activities.
        $script:tourAt=$script:clock.Elapsed.TotalMilliseconds+480000.0
        Speak '我沿着边走一圈，你忙你的。'
        Next-TourLeg
    }

    function Choose-Edge([double[]]$distances,[double]$threshold) {
        # Peek is explicitly horizontal only: top/bottom are never eligible.
        if ($distances.Count -lt 2) {return ''}
        $closest=if ($distances[0] -le $distances[1]) {0} else {1}
        if ($distances[$closest] -gt $threshold) {return ''}
        return @('left','right')[$closest]
    }
    function Get-DragPeekEdge([double]$pointerX,[double]$pointerY) {
        $a=[System.Windows.SystemParameters]::WorkArea
        if ([System.Windows.Forms.Screen]::AllScreens.Count -gt 1 -and
            -not ([System.Windows.Forms.Screen]::FromPoint([System.Windows.Forms.Cursor]::Position)).Primary) {return ''}
        $px0=$window.Left+[System.Windows.Controls.Canvas]::GetLeft($pet)
        $py0=$window.Top+[System.Windows.Controls.Canvas]::GetTop($pet)
        # Check the both cursor and visible character bounds, not the transparent bubble margin.
        $l=$px0+$pet.Width*0.12;$r=$px0+$pet.Width*0.88
        $t=$py0+$pet.Height*0.035;$b=$py0+$pet.Height*0.96
        $d=@(
            [Math]::Max(0.0,[Math]::Min($pointerX-$a.Left,$l-$a.Left)),
            [Math]::Max(0.0,[Math]::Min($a.Right-$pointerX,$a.Right-$r))
        )
        return (Choose-Edge $d 24.0)
    }
    function Place-Peek([string]$side) {
        if ($side -notin @('left','right')) {return}
        $a=[System.Windows.SystemParameters]::WorkArea
        $xInset=($window.Width-$pet.Width)/2.0+$pet.Width*(18.0/384.0)
        $window.Left=if ($side -eq 'left') {$a.Left-$xInset} else {$a.Right-$window.Width+$xInset}
        $bounds=Get-VisibleBounds
        $window.Top=[Math]::Max($bounds.MinY,[Math]::Min($bounds.MaxY,$window.Top))
        # Place the speech bubble on the visible side of the screen, not behind the hidden body.
        $leftIn=[Math]::Max(4.0,$a.Left-$window.Left+4.0)
        $rightIn=[Math]::Min($window.Width-4.0,$a.Right-$window.Left-4.0)
        $bubble.Width=[Math]::Max(85.0,[Math]::Min(196.0,$rightIn-$leftIn))
        [System.Windows.Controls.Canvas]::SetLeft($bubble,$leftIn)
    }
    function Start-Peek([string]$side) {
        if ($side -notin @('left','right')) {return}
        $script:peekSide=$side
        Set-State ('peek-'+$side)
        Place-Peek $side
        $script:peekUntil=$script:clock.Elapsed.TotalMilliseconds+18000.0
        $script:peekCooldown=$script:clock.Elapsed.TotalMilliseconds+75000.0
        $script:lastLife='peek';$script:stationarySinceMove++
        Speak (Pick-Line 'peek-enter' $script:config.peekEnterLines)
        Schedule-Life
    }
    function Exit-Peek([bool]$say=$false) {
        if (-not $script:peekSide) {return}
        $script:peekSide=''
        Set-State 'idle'
        $bubble.Width=[Math]::Min(196.0,$window.Width-10.0)
        [System.Windows.Controls.Canvas]::SetLeft($bubble,($window.Width-$bubble.Width)/2)
        # Restore the full body to a safe primary-screen position.
        $a=[System.Windows.SystemParameters]::WorkArea
        $bounds=Get-VisibleBounds
        $window.Left=[Math]::Max($bounds.MinX,[Math]::Min($bounds.MaxX,$window.Left))
        $window.Top=[Math]::Max($bounds.MinY,[Math]::Min($bounds.MaxY,$window.Top))
        if ($say) {Speak (Pick-Line 'peek' $script:config.peekLines)}
        Schedule-Life
    }
    function Manual-Peek {
        $bounds=Get-SafeWalkBounds $true
        if ($null -eq $bounds) {return}
        $d=@(($window.Left-$bounds.MinX),($bounds.MaxX-$window.Left))
        Start-Peek (Choose-Edge $d ([double]::PositiveInfinity))
    }
    function Try-AutoPeek {
        if (-not $script:peekEnabled -or -not $script:autoWalk -or $script:lastLife -ne 'wander' -or
            $script:clock.Elapsed.TotalMilliseconds -lt $script:peekCooldown -or
            (Get-Random -Minimum 0 -Maximum 100) -ge 35) {return $false}
        $a=[System.Windows.SystemParameters]::WorkArea
        $bounds=Get-VisibleBounds
        $d=@(($window.Left-$bounds.MinX),($bounds.MaxX-$window.Left))
        $side=Choose-Edge $d 9.0
        if (-not $side) {return $false}
        Start-Peek $side
        return $true
    }

    function Start-Wall([bool]$manual=$false) {
        if (-not $manual -and -not $script:autoWalk) {return}
        if ($script:peekSide) {Exit-Peek $false}
        if ($script:tourActive) {Set-State 'idle'}
        $bounds=Get-SafeWalkBounds $manual
        if ($null -eq $bounds) {Schedule-Life;return}
        $a=[System.Windows.SystemParameters]::WorkArea
        $left=($window.Left-$bounds.MinX) -le ($bounds.MaxX-$window.Left)
        # A manually requested wall rest starts at the side, never crosses the workspace.
        $window.Left=if ($left) {$bounds.MinX} else {$bounds.MaxX}
        $offset=($window.Width-$pet.Width)/2.0+$pet.Width*(18.0/384.0)
        $wallX=if ($left) {$a.Left-$offset+2.0} else {$a.Right-$window.Width+$offset-2.0}
        $direction=if ($left) {'walking-left'} else {'walking-right'}
        Set-State $direction
        $script:pendingWall=if ($left) {'wall-left'} else {'wall-right'}
        $script:wanderX=$wallX;$script:wanderY=$window.Top
        $script:wanderSpeed=50.0;$script:wandering=$true
        $script:lastLife='wall';$script:stationarySinceMove++
        $script:wallCooldown=$script:clock.Elapsed.TotalMilliseconds+90000.0
        Schedule-Life
    }

    function Begin-Wall {
        $side=$script:pendingWall
        $script:pendingWall=''
        if ($side -notin @('wall-left','wall-right')) {Set-State 'idle';Schedule-Life;return}
        Set-State $side
        # Speech bubble is centered over the pet; wall docking may partially clip it,
        # so keep it within the actual screen for the duration of the wall rest.
        $a=[System.Windows.SystemParameters]::WorkArea
        $leftIn=[Math]::Max(4.0,$a.Left-$window.Left+4.0)
        $rightIn=[Math]::Min($window.Width-4.0,$a.Right-$window.Left-4.0)
        $bubble.Width=[Math]::Max(85.0,[Math]::Min(196.0,$rightIn-$leftIn))
        [System.Windows.Controls.Canvas]::SetLeft($bubble,$leftIn)
        Speak (Pick-Line 'wall' $script:config.activities.wall.lines)
        Schedule-Life
    }

    function Leave-Wall {
        $a=[System.Windows.SystemParameters]::WorkArea
        $bounds=Get-VisibleBounds
        $minX=$bounds.MinX;$maxX=$bounds.MaxX
        $target=[Math]::Max($minX,[Math]::Min($maxX,$window.Left))
        $direction=if ($target -lt $window.Left) {'walking-left'} else {'walking-right'}
        Set-State $direction
        $script:wanderX=$target;$script:wanderY=$window.Top
        $script:wanderSpeed=50.0;$script:wandering=$true
        [System.Windows.Controls.Canvas]::SetLeft($bubble,($window.Width-$bubble.Width)/2)
    }

    function Move-Wander([double]$dt) {
        if (-not $script:wandering) { return }
        if ($script:tourActive -or $script:lastLife -in @('wander','jog')) {
            $bounds=Get-VisibleBounds
            if (-not (Test-EdgeSegment $bounds $window.Left $window.Top $script:wanderX $script:wanderY)) {
                Set-State 'idle';Align-PetToEdge $bounds;Schedule-Life;return
            }
        }
        $dx=$script:wanderX-$window.Left; $dy=$script:wanderY-$window.Top
        $dist=[Math]::Sqrt($dx*$dx+$dy*$dy)
        $advance=[Math]::Min($dist,$script:wanderSpeed*$dt)
        if ($dist -le 2 -or $advance -ge $dist) {
            $window.Left=$script:wanderX; $window.Top=$script:wanderY
            if ($script:tourActive) { Next-TourLeg }
            elseif ($script:pendingWall) { Begin-Wall }
            else { if (-not (Try-AutoPeek)) {Set-State 'idle'; Schedule-Life} }
            return
        }
        if ($dist -gt 0) {
            $window.Left=$window.Left+$dx/$dist*$advance
            $window.Top=$window.Top+$dy/$dist*$advance
        }
    }

    function Start-RandomLife {
        if ($script:autoWalk) {
            $bounds=Get-SafeWalkBounds $false
            if ($null -ne $bounds) {
                $side=Get-OuterSide $bounds $window.Left $window.Top
                if ($script:stationarySinceMove -lt 2 -and $script:lastLife -ne 'wall' -and
                    $script:clock.Elapsed.TotalMilliseconds -ge $script:wallCooldown -and
                    (1 -in $side.Eligible -or 3 -in $side.Eligible) -and
                    (Get-Random -Minimum 0 -Maximum 100) -lt 25) {Start-Wall $false;return}
            }
        }
        # When auto walking is off, never adjust position just to play a daily action.
        # Shuffle the five stationary activities without replacement, so every
        # activity (writing, nap, cake, stretch, rope) is seen within a rotation.
        if ($script:activityBag.Count -eq 0) {
            $script:activityBag=@(Get-Random -InputObject @('song','sleep','cake','stretch','rope') -Count 5)
        }
        $index=0
        if ($script:activityBag.Count -gt 1 -and $script:activityBag[0] -eq $script:lastLife) {$index=1}
        $choice=[string]$script:activityBag[$index]
        $remain=@()
        for ($i=0;$i -lt $script:activityBag.Count;$i++) {if ($i -ne $index) {$remain+=$script:activityBag[$i]}}
        $script:activityBag=$remain
        Start-LifeAction $choice
        $script:stationarySinceMove++
    }

    function Get-HitZone([double]$x,[double]$y) {
        # Coordinates are in actual 192x208 sprite-cell space, not window or monitor pixels.
        if ($y -lt 94) { return 'hat' }
        if ($y -lt 145) {
            if ($x -lt 96) { return 'leftCheek' }
            return 'rightCheek'
        }
        if ($y -ge 182) { return 'feet' }
        if ($x -le 77 -or $x -ge 115) { return 'hands' }
        return 'body'
    }
    function Get-GrabState([double]$x,[double]$y) {
        $zone=Get-HitZone $x $y
        switch ($zone) {
            'hat' { return 'grab-hat' }
            'leftCheek' { return 'grab-cheek-left' }
            'rightCheek' { return 'grab-cheek-right' }
            'hands' { if ($x -lt 96) {return 'grab-hand-left'} else {return 'grab-hand-right'} }
            'feet' { return 'grab-feet' }
            default { return 'grab' }
        }
    }
    function Set-GrabPose {
        $x=$script:pressPoint.X*192.0/$pet.Width
        $y=$script:pressPoint.Y*208.0/$pet.Height
        $script:grabState=if ($script:pressWasPeek) {'grab-hat'} else {Get-GrabState $x $y}
        $info=$script:config.grabZones.PSObject.Properties[$script:grabState].Value
        $script:grabAnchorX=[double]$info.anchorX
        $script:grabAnchorY=[double]$info.anchorY
        Set-State $script:grabState
    }

    function Invoke-Interaction([string]$zone) {
        if ($script:peekSide) {Exit-Peek $false}
        $prop=$script:config.interactions.PSObject.Properties[$zone]
        if ($null -eq $prop) { return }
        $action=$prop.Value
        $lines=@($action.lines)
        $idx=Get-Random -Minimum 0 -Maximum $lines.Count
        if ($script:lastMessage.ContainsKey($zone) -and $idx -eq $script:lastMessage[$zone]) { $idx=($idx+1)%$lines.Count }
        $script:lastMessage[$zone]=$idx
        Set-State ([string]$action.state)
        if ($script:autoHeart -and $zone -in @('hat','hands','body') -and $script:clock.Elapsed.TotalMilliseconds -ge $script:heartAt -and (Get-Random -Minimum 0 -Maximum 100) -lt 45) {Speak-Heart $false}
        else {Speak ([string]$lines[$idx])}
        $script:autoAt=$script:clock.Elapsed.TotalMilliseconds+(Get-Random -Minimum 45000 -Maximum 80000)
        Schedule-Life
    }

    function Get-LookIndex([double]$dx,[double]$dy) {
        $angle=[Math]::Atan2($dx,-$dy)*180.0/[Math]::PI
        if ($angle -lt 0) { $angle+=360.0 }
        return ([int][Math]::Floor(($angle+11.25)/22.5))%16
    }
    function Get-MouseLook {
        # Local cursor position only; no recording, monitoring logs or transmission.
        if (-not $script:followMouse -or -not $script:animate -or -not $window.IsLoaded -or $script:down) { return -1 }
        $screenCenter=$pet.PointToScreen([System.Windows.Point]::new($pet.Width/2,$pet.Height*0.43))
        $cursor=[System.Windows.Forms.Cursor]::Position
        $dx=[double]($cursor.X-$screenCenter.X); $dy=[double]($cursor.Y-$screenCenter.Y)
        $distance=[Math]::Sqrt($dx*$dx+$dy*$dy)
        if ($distance -lt 48 -or $distance -gt 300) { return -1 }
        return (Get-LookIndex $dx $dy)
    }

    # Hold and drag; only a real short stationary click triggers the touched region.
    $pet.Add_MouseLeftButtonDown({
        param($sender,$e)
        $script:pressWasPeek=[bool]$script:peekSide
        if ($script:wandering -or $script:state -in @('song','sleep','cake','stretch','rope','wall-left','wall-right')) { Set-State 'idle' }
        Schedule-Life
        $script:down=$true; $script:dragging=$false; $script:dragDirection=''
        $script:pressPoint=$e.GetPosition($pet)
        $script:pressScreen=$pet.PointToScreen($script:pressPoint)
        $script:pressLeft=$window.Left; $script:pressTop=$window.Top
        [void]$pet.CaptureMouse()
        $e.Handled=$true
    })
    $pet.Add_MouseMove({
        param($sender,$e)
        if (-not $script:down -or $e.LeftButton -ne [System.Windows.Input.MouseButtonState]::Pressed) { return }
        $pt=$pet.PointToScreen($e.GetPosition($pet))
        $delta=[System.Windows.Point]::new($pt.X-$script:pressScreen.X,$pt.Y-$script:pressScreen.Y)
        $source=[System.Windows.PresentationSource]::FromVisual($window)
        if ($null -ne $source -and $null -ne $source.CompositionTarget) {
            $delta=$source.CompositionTarget.TransformFromDevice.Transform($delta)
        }
        if (-not $script:dragging -and ([Math]::Abs($delta.X)+[Math]::Abs($delta.Y)) -ge 5.0) {
            $script:dragging=$true; Set-GrabPose
        }
        if ($script:dragging) {
            # Cursor follows the currently held part. Each held pose has its own anchor.
            # Offset is only applied after the real-drag threshold, so click hit testing is unchanged.
            $targetLeft=$script:pressLeft+$delta.X+$script:pressPoint.X-($pet.Width*$script:grabAnchorX)
            $targetTop=$script:pressTop+$delta.Y+$script:pressPoint.Y-($pet.Height*$script:grabAnchorY)
            $window.Left=$targetLeft; $window.Top=$targetTop
            $bubble.Visibility=[System.Windows.Visibility]::Collapsed
            $e.Handled=$true
        }
    })
    $pet.Add_MouseLeftButtonUp({
        param($sender,$e)
        if (-not $script:down) { return }
        $wasDragging=$script:dragging
        $pt=$script:pressPoint
        $script:down=$false; $script:dragging=$false
        $pet.ReleaseMouseCapture()
        if ($wasDragging) {
            $drop=$e.GetPosition($pet)
            $px=$window.Left+[System.Windows.Controls.Canvas]::GetLeft($pet)+$drop.X
            $py=$window.Top+[System.Windows.Controls.Canvas]::GetTop($pet)+$drop.Y
            $edge=if ($script:peekEnabled) {Get-DragPeekEdge $px $py} else {''}
            if ($edge) {Start-Peek $edge}
            else {
                $info=$script:config.grabZones.PSObject.Properties[$script:grabState].Value
                Set-State 'idle'; Speak (Pick-Line $script:grabState $info.lines); Schedule-Life
            }
        }
        elseif ($script:pressWasPeek) {Exit-Peek $true}
        elseif ($null -ne $pt) {
            $x=$pt.X*192.0/$pet.Width; $y=$pt.Y*208.0/$pet.Height
            Invoke-Interaction (Get-HitZone $x $y)
        }
        $e.Handled=$true
    })
    $pet.Add_LostMouseCapture({
        if ($script:down) { $script:down=$false; $script:dragging=$false; Set-State 'idle' }
    })

    $menu=[System.Windows.Controls.ContextMenu]::new()
    $menu.FontFamily=[System.Windows.Media.FontFamily]::new('Microsoft YaHei UI')
    $menu.FontSize=13
    function New-MenuItem([string]$label,[scriptblock]$handler) {
        $mi=[System.Windows.Controls.MenuItem]::new(); $mi.Header=$label; $mi.Add_Click($handler); return $mi
    }
    $cute=New-MenuItem '卖个萌 ♡' { Invoke-Interaction 'hands' }
    $heartItem=New-MenuItem '听句心里话 ♡' { Speak-Heart $true }
    $heartMenu=[System.Windows.Controls.MenuItem]::new();$heartMenu.Header='心里话频率'
    $heartHigh=New-MenuItem '多一点（约40–60秒）' { Set-HeartMode 'high' }
    $heartNormal=New-MenuItem '偶尔说（约90–150秒）' { Set-HeartMode 'normal' }
    $heartOff=New-MenuItem '关闭主动心里话' { Set-HeartMode 'off' }
    foreach ($item in @($heartHigh,$heartNormal,$heartOff)) {$item.IsCheckable=$true;[void]$heartMenu.Items.Add($item)}
    $heartHigh.IsChecked=$true
    $pout=New-MenuItem '气鼓鼓！' { Invoke-Interaction 'rightCheek' }
    $jump=New-MenuItem '蹦一下' { Invoke-Interaction 'feet' }
    $sizeMenu=[System.Windows.Controls.MenuItem]::new(); $sizeMenu.Header='桌宠大小'
    foreach ($mi in @(
        (New-MenuItem '迷你 (100)' { Set-PetSize 100 $true }),
        (New-MenuItem '小号 (124，默认)' { Set-PetSize 124 $true }),
        (New-MenuItem '中号 (160)' { Set-PetSize 160 $true }),
        (New-MenuItem '大号 (200)' { Set-PetSize 200 $true })
    )) { [void]$sizeMenu.Items.Add($mi) }
    $motion=New-MenuItem '动画开启' { $script:animate=$motion.IsChecked; if ($script:peekSide) {Exit-Peek $false} else {Set-State 'idle'} }
    $motion.IsCheckable=$true; $motion.IsChecked=$true
    $lookItem=New-MenuItem '视线跟随鼠标（附近）' { $script:followMouse=$lookItem.IsChecked; if ($script:peekSide) {Exit-Peek $false} else {Set-State 'idle'} }
    $lookItem.IsCheckable=$true; $lookItem.IsChecked=$true
    $autoItem=New-MenuItem '偶尔自动卖萌' { $script:autoCute=$autoItem.IsChecked; $script:autoAt=$script:clock.Elapsed.TotalMilliseconds+45000.0 }
    $autoItem.IsCheckable=$true; $autoItem.IsChecked=$false
    $topItem=New-MenuItem '始终置顶' { $window.Topmost=$topItem.IsChecked }
    $topItem.IsCheckable=$true; $topItem.IsChecked=$true
    $lifeMenu=[System.Windows.Controls.MenuItem]::new();$lifeMenu.Header=$script:petName+'的日常'
    foreach ($mi in @(
        (New-MenuItem '去散散步' { Start-LifeAction 'wander' $true }),
        (New-MenuItem '全桌面巡游一圈' { Start-DesktopTour $true }),
        (New-MenuItem '写写歌 ♪' { Start-LifeAction 'song' }),
        (New-MenuItem '睡觉觉' { Start-LifeAction 'sleep' }),
        (New-MenuItem '吃小蛋糕' { Start-LifeAction 'cake' }),
        (New-MenuItem '去趴墙歇会儿' { Start-Wall $true }),
        (New-MenuItem '藏到左/右边缘探个头' { Manual-Peek }),
        (New-MenuItem '伸伸懒腰' { Start-LifeAction 'stretch' }),
        (New-MenuItem '跳绳健身' { Start-LifeAction 'rope' }),
        (New-MenuItem '跑步锻炼' { Start-LifeAction 'jog' $true }),
        (New-MenuItem '叫醒/回到待机' { if ($script:peekSide) {Exit-Peek $false} else {Set-State 'idle';Schedule-Life} })
    )) {[void]$lifeMenu.Items.Add($mi)}
    $freeItem=New-MenuItem '自动日常（原地写歌、睡觉、吃蛋糕等）' {
        $script:freeMode=$freeItem.IsChecked
        if (-not $script:freeMode) {
            if ($script:state -in @('song','sleep','cake','stretch','rope')) {Set-State 'idle';$bubble.Visibility=[System.Windows.Visibility]::Collapsed}
        } else {$script:lifeAt=$script:clock.Elapsed.TotalMilliseconds+12000;$script:stationarySinceMove=0}
    }
    $freeItem.IsCheckable=$true;$freeItem.IsChecked=$true
    $walkItem=New-MenuItem '自动散步/跑步（小范围）' {
        $script:autoWalk=$walkItem.IsChecked
        if (-not $script:autoWalk) {
            if ($script:wandering -and -not $script:tourActive) {Set-State 'idle';$bubble.Visibility=[System.Windows.Visibility]::Collapsed}
        } else {$script:walkAt=$script:clock.Elapsed.TotalMilliseconds+12000}
    }
    $walkItem.IsCheckable=$true;$walkItem.IsChecked=$true
    $tourItem=New-MenuItem '自由游走（定时全桌面巡游）' {
        $script:autoTour=$tourItem.IsChecked
        if (-not $script:autoTour) {
            if ($script:tourActive) {Set-State 'idle';$bubble.Visibility=[System.Windows.Visibility]::Collapsed}
        } else {$script:tourAt=$script:clock.Elapsed.TotalMilliseconds+30000.0}
    }
    $tourItem.IsCheckable=$true;$tourItem.IsChecked=$true
    $peekItem=New-MenuItem '拖到左右边缘自动探头' {
        $script:peekEnabled=$peekItem.IsChecked
        if (-not $script:peekEnabled -and $script:peekSide) {Exit-Peek $false}
    }
    $peekItem.IsCheckable=$true;$peekItem.IsChecked=$true
    $wardrobeMenu=[System.Windows.Controls.MenuItem]::new();$wardrobeMenu.Header=$script:petName+'的衣柜 ♡'
    $redItem=New-MenuItem '红帽针织衫' { Set-Outfit 'red' }
    $redItem.IsCheckable=$true;$redItem.IsChecked=$true
    $blueItem=New-MenuItem '蓝帽小西装' { Set-Outfit 'blue' }
    $blueItem.IsCheckable=$true;$blueItem.IsChecked=$false
    $purpleItem=New-MenuItem '紫头巾舞台装' { Set-Outfit 'purple' }
    $purpleItem.IsCheckable=$true;$purpleItem.IsChecked=$false
    $whiteItem=New-MenuItem '奶白卫衣护目镜' { Set-Outfit 'white' }
    $whiteItem.IsCheckable=$true;$whiteItem.IsChecked=$false
    $denimItem=New-MenuItem '棕发牛仔套装' { Set-Outfit 'denim' }
    $denimItem.IsCheckable=$true
    $blackgoldItem=New-MenuItem '银发黑金礼服' { Set-Outfit 'blackgold' }
    $blackgoldItem.IsCheckable=$true
    $stagewhiteItem=New-MenuItem '浅灰发白色舞台装' { Set-Outfit 'stagewhite' }
    $stagewhiteItem.IsCheckable=$true
    $bearItem=New-MenuItem '小熊墨镜休闲装' { Set-Outfit 'bear' }
    $bearItem.IsCheckable=$true
    $script:wardrobeItems=@{red=$redItem;blue=$blueItem;purple=$purpleItem;white=$whiteItem;denim=$denimItem;blackgold=$blackgoldItem;stagewhite=$stagewhiteItem;bear=$bearItem}
    Update-WardrobeChecks
    $swapItem=New-MenuItem '换一套！' { Swap-Outfit }
    $wardrobeAutoItem=New-MenuItem '自动换装' {
        $script:autoWardrobe=$wardrobeAutoItem.IsChecked
        if ($script:autoWardrobe) {$script:wardrobeAt=$script:clock.Elapsed.TotalMilliseconds+15000}
    }
    $wardrobeAutoItem.IsCheckable=$true;$wardrobeAutoItem.IsChecked=$true
    foreach ($mi in @($redItem,$blueItem,$purpleItem,$whiteItem,$denimItem,$blackgoldItem,$stagewhiteItem,$bearItem,$swapItem,$wardrobeAutoItem)) {[void]$wardrobeMenu.Items.Add($mi)}
    function Update-NameLabels {
        $window.Title=$script:petName+' 6.7 高清版'
        $lifeMenu.Header=$script:petName+'的日常'
        $wardrobeMenu.Header=$script:petName+'的衣柜 ♡'
    }
    function Show-NamingDialog([bool]$first=$false) {
        if ($script:editingNames) {return}
        $script:editingNames=$true
        if ($script:wandering) {Set-State 'idle'}
        $draftPet=$script:petName;$draftOwner=$script:ownerName
        try {
            while ($true) {
                $dialog=[System.Windows.Window]::new()
                $dialog.Title='给我们取个名字吧 ♡'
                $dialog.Width=380
                $dialog.SizeToContent=[System.Windows.SizeToContent]::Height
                $dialog.ResizeMode=[System.Windows.ResizeMode]::NoResize
                $dialog.WindowStartupLocation=[System.Windows.WindowStartupLocation]::CenterScreen
                $dialog.ShowInTaskbar=$false;$dialog.Topmost=$true
                $dialog.Owner=$window
                $panel=[System.Windows.Controls.StackPanel]::new()
                $panel.Margin=[System.Windows.Thickness]::new(20)
                $panel.Background=[System.Windows.Media.Brushes]::White
                $panel.SetValue([System.Windows.Documents.TextElement]::FontFamilyProperty,[System.Windows.Media.FontFamily]::new('Microsoft YaHei UI'))
                $dialog.Content=$panel
                $hint=[System.Windows.Controls.TextBlock]::new()
                $hint.Text='专属称呼设置 · 以后还可以在右键菜单修改'
                $hint.TextWrapping=[System.Windows.TextWrapping]::Wrap
                $hint.Margin=[System.Windows.Thickness]::new(0,0,0,14)
                [void]$panel.Children.Add($hint)
                $petLabel=[System.Windows.Controls.TextBlock]::new();$petLabel.Text='桌宠叫什么？'
                [void]$panel.Children.Add($petLabel)
                $petBox=[System.Windows.Controls.TextBox]::new();$petBox.Text=$draftPet
                $petBox.MaxLength=20;$petBox.MinHeight=30
                $petBox.Margin=[System.Windows.Thickness]::new(0,5,0,14)
                $petBox.FontFamily=[System.Windows.Media.FontFamily]::new('Microsoft YaHei UI')
                [void]$panel.Children.Add($petBox)
                $ownerLabel=[System.Windows.Controls.TextBlock]::new();$ownerLabel.Text='他怎么称呼你？'
                [void]$panel.Children.Add($ownerLabel)
                $ownerBox=[System.Windows.Controls.TextBox]::new();$ownerBox.Text=$draftOwner
                $ownerBox.MaxLength=20;$ownerBox.MinHeight=30
                $ownerBox.Margin=[System.Windows.Thickness]::new(0,5,0,16)
                $ownerBox.FontFamily=[System.Windows.Media.FontFamily]::new('Microsoft YaHei UI')
                [void]$panel.Children.Add($ownerBox)
                $buttons=[System.Windows.Controls.StackPanel]::new()
                $buttons.Orientation=[System.Windows.Controls.Orientation]::Horizontal
                $buttons.HorizontalAlignment=[System.Windows.HorizontalAlignment]::Right
                $cancel=[System.Windows.Controls.Button]::new()
                $cancel.Content=if ($first) {'先用默认'} else {'取消'}
                $cancel.IsCancel=$true;$cancel.MinWidth=90;$cancel.MinHeight=30
                $cancel.Margin=[System.Windows.Thickness]::new(0,0,8,0)
                $ok=[System.Windows.Controls.Button]::new()
                $ok.Content='保存 ♡';$ok.IsDefault=$true;$ok.MinWidth=90;$ok.MinHeight=30
                $ok.Add_Click({$dialog.DialogResult=$true}.GetNewClosure())
                [void]$buttons.Children.Add($cancel);[void]$buttons.Children.Add($ok)
                [void]$panel.Children.Add($buttons)
                $dialog.Add_Loaded({[void]$petBox.Focus();$petBox.SelectAll()}.GetNewClosure())
                $result=$dialog.ShowDialog()
                if ($result -ne $true) {
                    if ($first -and -not $script:namesSaved) {
                        try {
                            Save-NamingSettings $script:namingPath $script:petName $script:ownerName
                            $script:namesSaved=$true
                        } catch {
                            [void][System.Windows.MessageBox]::Show('本次使用默认称呼，设置文件未能保存；可在可写入的桌宠文件夹中重试。','称呼设置')
                        }
                    }
                    break
                }
                $draftPet=$petBox.Text.Trim();$draftOwner=$ownerBox.Text.Trim()
                if ($first) {
                    if ($draftPet.Length -eq 0) {$draftPet='小严'}
                    if ($draftOwner.Length -eq 0) {$draftOwner='盐汽水'}
                }
                if (-not (Test-Name $draftPet) -or -not (Test-Name $draftOwner)) {
                    [void][System.Windows.MessageBox]::Show('两个称呼都需要1–20个字符哦。','称呼设置')
                    continue
                }
                try {
                    Save-NamingSettings $script:namingPath $draftPet $draftOwner
                } catch {
                    [void][System.Windows.MessageBox]::Show('设置暂时保存不了，请确认桌宠文件夹可以写入。','称呼设置')
                    break
                }
                $script:petName=$draftPet;$script:ownerName=$draftOwner;$script:namesSaved=$true
                Update-NameLabels
                if (-not $first) {Speak '盐汽水，以后就这样叫你啦！小严记住了。'}
                break
            }
        } finally {
            $script:editingNames=$false
            Schedule-Life;Schedule-Walk
        }
    }
    $namesItem=New-MenuItem '自定义名字和称呼 ♡' { Show-NamingDialog $false }
    $homeItem=New-MenuItem '回到右下角' { Set-State 'idle'; Place-Pet; Schedule-Life }
    $helpItem=New-MenuItem '怎么玩？（6.7）' {
        [void][System.Windows.MessageBox]::Show("帽子：摸摸头、开心笑
左脸：挥手打招呼
右脸：气鼓鼓、委屈巴巴
小手：牵手撒娇
身体：专注思考
小脚：开心蹦跳
按住拖动：提帽子、脸蛋、小手、衣领或小脚有各自慢速悬空姿势；松手站稳
鼠标靠近：转头看你
拖到左右边缘松手：只露脑袋，点击脑袋恢复全身
右键：日常活动、衣柜、自动换装、自定义名字和称呼、设置大小、退出",($script:petName+'的互动说明'))
    }
    $exitItem=New-MenuItem '退出桌宠' { $script:closeReason='menu_exit';$window.Close() }
    foreach ($mi in @($cute,$heartItem,$heartMenu,$pout,$jump,$lifeMenu,$freeItem,$walkItem,$tourItem,$peekItem,$wardrobeMenu,$sizeMenu,$motion,$lookItem,$autoItem,$topItem,$namesItem,$homeItem,$helpItem,$exitItem)) { [void]$menu.Items.Add($mi) }
    $menu.Add_Opened({if ($script:wandering) {Set-State 'idle'};Schedule-Life})
    $pet.ContextMenu=$menu

    $script:recentFaults=@()
    function Recover-PetRuntime([object]$fault,[string]$origin) {
        Write-PetLog 'ERROR' ('Recoverable '+$origin) $fault
        try {
            $now=$script:clock.Elapsed.TotalMilliseconds
            $script:recentFaults=@($script:recentFaults | Where-Object {$_ -gt ($now-30000.0)})
            $script:recentFaults+= $now
            $script:wandering=$false;$script:tourActive=$false;$script:tourQueue=@()
            $script:pendingWall='';$script:peekSide='';$script:down=$false;$script:dragging=$false
            $script:editingNames=$false
            if ($pet.IsMouseCaptured) {$pet.ReleaseMouseCapture()}
            Set-State 'idle'
            $bubble.Visibility=[System.Windows.Visibility]::Collapsed
            $script:lifeAt=$now+30000.0;$script:walkAt=$now+45000.0
            $script:wardrobeAt=$now+120000.0;$script:tourAt=$now+480000.0
            $script:heartAt=$now+60000.0
            if ($script:recentFaults.Count -ge 3) {
                # Keep the pet available, but prevent a failing autonomous action
                # from getting stuck in a rapid retry loop. User may re-enable it.
                $script:freeMode=$false;$script:autoWalk=$false;$script:autoTour=$false
                $script:autoWardrobe=$false;$script:autoHeart=$false;$script:autoCute=$false
                $freeItem.IsChecked=$false;$walkItem.IsChecked=$false;$tourItem.IsChecked=$false
                $wardrobeAutoItem.IsChecked=$false;$heartHigh.IsChecked=$false;$heartNormal.IsChecked=$false
                $heartOff.IsChecked=$true;$autoItem.IsChecked=$false
                $script:followMouse=$false;$lookItem.IsChecked=$false
                $script:animate=$false;$motion.IsChecked=$false
                $pet.Source=$script:neutral
                Write-PetLog 'WARN' 'Repeated faults: temporary quiet mode; manual controls remain available'
            }
        } catch {
            Write-PetLog 'ERROR' 'Recovery failure; pause autonomous actions' $_
            $script:wandering=$false;$script:tourActive=$false;$script:pendingWall=''
            $script:freeMode=$false;$script:autoWalk=$false;$script:autoTour=$false
            $script:autoWardrobe=$false;$script:autoHeart=$false;$script:autoCute=$false;$script:followMouse=$false
            $script:animate=$false;$script:state='idle'
            try {$pet.Source=$script:neutral} catch {}
        }
    }
    $window.Dispatcher.Add_UnhandledException({
        param($sender,$e)
        if ($SelfTest) {return}
        $e.Handled=$true
        Recover-PetRuntime $e.Exception 'UI event'
    })
    $timer=[System.Windows.Threading.DispatcherTimer]::new()
    $timer.Interval=[TimeSpan]::FromMilliseconds(45)
    $timer.Add_Tick({
      try {
        $now=$script:clock.Elapsed.TotalMilliseconds
        $dt=[Math]::Min(0.12,[Math]::Max(0.0,($now-$script:previousTick)/1000.0))
        $script:previousTick=$now
        if ($script:editingNames) {return}
        if ($null -ne $script:wakeEvent -and $script:wakeEvent.WaitOne(0)) {
            $script:stage='wake'
            if ($script:peekSide) {Exit-Peek $false}
            Set-State 'idle'
            $window.WindowState=[System.Windows.WindowState]::Normal
            if (-not $window.IsVisible) {$window.Show()}
            Place-Pet;Schedule-Life;Schedule-Walk
            [void]$window.Activate()
            Write-PetLog 'INFO' 'Existing instance recalled by launch icon'
            Speak '盐汽水，我回来啦！'
            return
        }
        $script:stage='motion'
        if ($script:peekSide -and ($script:freeMode -or $script:autoWalk -or $script:autoTour) -and -not $script:down -and -not $menu.IsOpen -and -not $pet.IsMouseOver -and $now -ge $script:peekUntil) {
            Exit-Peek $false;return
        }
        if ($script:wandering -and -not $script:down -and -not $menu.IsOpen) { Move-Wander $dt }
        $elapsed=$now-$script:stateStart
        if ($script:stateDuration -gt 0 -and $elapsed -ge $script:stateDuration) {
            if ($script:state -in @('wall-left','wall-right')) {Leave-Wall;return}
            Set-State 'idle'; Schedule-Life; $elapsed=0
        }
        $clip=$script:clips[$script:state]
        # Due tours take priority over normal autonomous actions, never over user interaction.
        if ($script:autoTour -and $script:state -eq 'idle' -and -not $script:down -and
            -not $menu.IsOpen -and -not $pet.IsMouseOver -and $now -ge $script:tourAt) {
            $script:stage='auto-tour';Start-DesktopTour
            if ($script:tourActive) {return}
        }
        # Auto wardrobe waits until idle, without interrupting touches, menu or an activity.
        if ($script:autoWardrobe -and $script:state -eq 'idle' -and
            -not $script:down -and -not $menu.IsOpen -and -not $pet.IsMouseOver -and
            $bubble.Visibility -ne [System.Windows.Visibility]::Visible -and $now -ge $script:wardrobeAt) {
            $script:stage='auto-wardrobe';Swap-Outfit
            return
        }
        # Heart talk is independently due; wait for a clear idle gap and don't replace a current activity.
        if ($script:autoHeart -and $script:state -eq 'idle' -and
            -not $script:down -and -not $menu.IsOpen -and -not $pet.IsMouseOver -and
            $bubble.Visibility -ne [System.Windows.Visibility]::Visible -and $now -ge $script:heartAt) {
            $script:stage='auto-heart';Speak-Heart $false
            $script:lifeAt=[Math]::Max($script:lifeAt,$script:bubbleUntil+500.0);$script:walkAt=[Math]::Max($script:walkAt,$script:bubbleUntil+500.0)
            return
        }
        # Ordinary wandering has its own gate and due time. With daily activities
        # enabled, preserve the previous two-other-activities-before-walking balance.
        if ($script:autoWalk -and $script:state -eq 'idle' -and -not $script:down -and
            -not $menu.IsOpen -and -not $pet.IsMouseOver -and $now -ge $script:walkAt -and
            (-not $script:freeMode -or $script:stationarySinceMove -ge 2) -and
            $bubble.Visibility -ne [System.Windows.Visibility]::Visible) {
            $choice=[string](Get-Random -InputObject @('wander','wander','jog'))
            $script:stage='auto-walk';Start-LifeAction $choice
            return
        }
        if ($script:freeMode -and $script:state -eq 'idle' -and -not $script:down -and -not $menu.IsOpen -and
            -not $pet.IsMouseOver -and $now -ge $script:lifeAt) {
            $script:stage='auto-life';Start-RandomLife
            return
        }
        $script:stage='frame'
        if (-not $script:animate) {
            if ($script:state -eq 'idle') { Set-Frame $script:neutral 'neutral' }
            else {
                $mid=[int][Math]::Floor($clip.Frames.Count/2)
                Set-Frame $clip.Frames[$mid] ($script:state+'-still')
            }
        } elseif ($script:state -eq 'idle' -and -not $script:down) {
            $lookIndex=Get-MouseLook
            if ($lookIndex -ge 0) { Set-Frame $script:looks[$lookIndex] ('look-'+$lookIndex) }
            else {
                $index=([int][Math]::Floor($elapsed/$clip.Ms))%$clip.Frames.Count
                Set-Frame $clip.Frames[$index] ('idle-'+$index)
            }
            if ($script:autoCute -and $now -ge $script:autoAt -and $lookIndex -lt 0 -and -not $menu.IsOpen) {
                $zone=Get-Random -InputObject @($script:config.auto)
                Invoke-Interaction ([string]$zone)
            }
        } else {
            $index=([int][Math]::Floor($elapsed/$clip.Ms))%$clip.Frames.Count
            if ($script:state -eq 'sleep') {
                # Drowsy intro, sustained closed-eye slow breathing, one final wake frame.
                if ($elapsed -ge ($script:stateDuration - 700)) { $index=5 }
                elseif ($elapsed -gt 1050) { $index=2+(([int][Math]::Floor(($elapsed-1050)/650.0))%3) }
            }
            Set-Frame $clip.Frames[$index] ($script:state+'-'+$index)
        }
        if ($bubble.Visibility -eq [System.Windows.Visibility]::Visible) {
            Update-BubblePlacement
            $remaining=$script:bubbleUntil-$now
            if ($remaining -le 0) { $bubble.Visibility=[System.Windows.Visibility]::Collapsed }
            elseif ($remaining -lt 350) { $bubble.Opacity=$remaining/350.0 }
        }
      } catch {
        if ($SelfTest) {throw}
        Recover-PetRuntime $_ 'animation timer'
      }
    })
    $window.Add_Closed({
        $timer.Stop();$script:clock.Stop()
        Write-PetLog 'CLOSE' $script:closeReason
        if ($null -ne $script:wakeEvent) {$script:wakeEvent.Dispose();$script:wakeEvent=$null}
    })
    Set-PetSize $script:petWidth $false
    if ($SelfTest) {
        $checks=@(
            ((Get-HitZone 96 40) -eq 'hat'), ((Get-HitZone 75 125) -eq 'leftCheek'),
            ((Get-HitZone 120 125) -eq 'rightCheek'), ((Get-HitZone 70 165) -eq 'hands'),
            ((Get-HitZone 96 160) -eq 'body'), ((Get-HitZone 96 192) -eq 'feet'),
            ((Get-LookIndex 0 -1) -eq 0), ((Get-LookIndex 1 0) -eq 4),
            ((Get-LookIndex 0 1) -eq 8), ((Get-LookIndex -1 0) -eq 12),
            ($script:clips.Count -eq 27), ($script:looks.Count -eq 16), ($menu.Items.Count -eq 20), ($lifeMenu.Items.Count -eq 11), ($heartMenu.Items.Count -eq 3), ($wardrobeMenu.Items.Count -eq 10), ($script:wardrobe.Count -eq 8)
        )
        if ($checks -contains $false) { throw '互动区域、方向或帧构造自检失败。' }
        # Test persistence without changing the person's real local preferences.
        $testPath=Join-Path ([System.IO.Path]::GetTempPath()) ('pet-names-'+[Guid]::NewGuid().ToString('N')+'.json')
        $savedPet=$script:petName;$savedOwner=$script:ownerName
        try {
            $fallback=Read-NamingSettings $testPath
            if ($fallback.PetName -ne '小严' -or $fallback.OwnerName -ne '盐汽水' -or $fallback.HasSaved) {throw '默认称呼自检失败。'}
            Save-NamingSettings $testPath '元宝' '星星'
            Save-NamingSettings $testPath '小熊' '盐汽水'
            $restored=Read-NamingSettings $testPath
            if ($restored.PetName -ne '小熊' -or $restored.OwnerName -ne '盐汽水' -or -not $restored.HasSaved) {throw '称呼保存自检失败。'}
            $script:petName='小熊';$script:ownerName='盐汽水'
            if ((Format-PetLine '盐汽水，小严来啦。') -ne '盐汽水，小熊来啦。') {throw '称呼替换自检失败。'}
            if ((Format-PetLine '「小严和盐汽水」') -ne '「小严和盐汽水」') {throw '引用原句被改动。'}
        } finally {
            $script:petName=$savedPet;$script:ownerName=$savedOwner
            if (Test-Path -LiteralPath $testPath) {Remove-Item -LiteralPath $testPath -Force}
        }
        if (@($script:config.heartTalk.quotes).Count -ne 36) {throw '心里话语录数量不符，请覆盖 interactions.json。'}
        $seen=@()
        for ($i=0;$i -lt 36;$i++) {$seen+= (Pick-HeartQuote)}
        if (@($seen | Select-Object -Unique).Count -ne 36) {throw '语录轮换自检失败。'}
        if ((Pick-HeartQuote) -eq $seen[35]) {throw '语录跨轮次重复。'}
        $script:quoteBag=@();$script:lastQuote=''
        foreach ($prop in $script:config.interactions.PSObject.Properties) {
            if (-not $script:clips.ContainsKey([string]$prop.Value.state)) { throw ('未知的动作：'+$prop.Name) }
        }
        foreach ($key in $script:wardrobeKeys) {
            Set-Outfit $key $false
            if ($script:outfit -ne $key -or $script:clips.Count -ne 27 -or $script:looks.Count -ne 16) { throw '衣柜切换自检失败。' }
            if (@($script:wardrobeItems.Values | Where-Object {$_.IsChecked}).Count -ne 1 -or -not $script:wardrobeItems[$key].IsChecked) {throw '衣柜勾选自检失败。'}
            foreach ($prop in $script:config.states.PSObject.Properties) {
                if ($script:clips[$prop.Name].Frames.Count -ne [int]$prop.Value.count) { throw '衣柜动作帧自检失败。' }
            }
        }
        Set-Outfit 'red' $false
        if ($script:neutral.PixelWidth -ne 384 -or $script:neutral.PixelHeight -ne 416) {throw '高清帧自检失败。'}
        foreach ($stateName in @('walking-left','walking-right','grab','grab-hat','grab-cheek-left','grab-cheek-right','grab-hand-left','grab-hand-right','grab-feet')) {
            $motionClip=$script:clips[$stateName]
            if ($motionClip.Frames.Count -ne 4 -or $motionClip.Cycles -ne 0 -or $motionClip.Frames[0].PixelWidth -ne 384) {throw '新增移动动作自检失败。'}
        }
        foreach ($wallClip in @('wall-left','wall-right')) {if ($script:clips[$wallClip].Frames.Count -ne 4 -or $script:clips[$wallClip].Frames[0].PixelWidth -ne 384) {throw '趴墙帧自检失败。'}}
        $testBounds=[PSCustomObject]@{MinX=8.0;MaxX=1008.0;MinY=8.0;MaxY=508.0}
        $testSide=Get-OuterSide $testBounds 9.0 258.0
        if (3 -notin $testSide.Eligible -or @( (Get-OuterSide $testBounds 508.0 258.0).Eligible ).Count -ne 0) {throw '外围活动范围自检失败。'}
        # Verify all four sides and corners repeatedly, plus escape from center.
        foreach ($p in @([System.Windows.Point]::new(9,258),[System.Windows.Point]::new(1007,258),[System.Windows.Point]::new(508,9),[System.Windows.Point]::new(508,507),[System.Windows.Point]::new(10,10),[System.Windows.Point]::new(1006,506))) {
            for ($i=0;$i -lt 20;$i++) {
                $target=Get-EdgeWalkTarget $testBounds $p.X $p.Y ($i%2 -eq 0)
                if ($target.X -ne $p.X -and $target.Y -ne $p.Y) {throw '贴边散步出现斜向路线。'}
                if (@((Get-OuterSide $testBounds $target.X $target.Y).Eligible).Count -eq 0) {throw '贴边散步离开屏幕边缘。'}
                if ($target.X -lt $testBounds.MinX -or $target.X -gt $testBounds.MaxX -or $target.Y -lt $testBounds.MinY -or $target.Y -gt $testBounds.MaxY) {throw '贴边散步越界。'}
            }
        }
        $mockArea=[System.Windows.Rect]::new(0,0,1920,1040)
        $actualBounds=Get-CharacterBounds $mockArea 124.0 (124.0*416.0/384.0) 204.0
        if ($actualBounds.MinY -ge 0 -or $actualBounds.MinX -ge 0) {throw '透明边距未移出工作区。'}
        $projection=Get-EdgeProjection $testBounds 508.0 258.0
        if ($projection.X -ne 508.0 -or $projection.Y -ne 8.0) {throw '贴边起点自检失败。'}
        if (Test-EdgeSegment $testBounds 508 258 508 8) {throw '中央走动未被拦截。'}
        if (-not (Test-EdgeSegment $testBounds 8 258 8 508)) {throw '合法边缘路线被拦截。'}
        $escape=Get-EdgeWalkTarget $testBounds 508.0 258.0 $false
        if ($escape.X -ne 508.0 -or $escape.Y -ne 8.0) {throw '中央位置退出路线自检失败。'}
        foreach ($peekClip in @('peek-left','peek-right')) {
            if ($script:clips[$peekClip].Frames.Count -ne 4 -or $script:clips[$peekClip].Cycles -ne 0) {throw '探头动画自检失败。'}
        }
        if ((Choose-Edge @(2.0,500.0,400.0,300.0) 24.0) -ne 'left' -or
            (Choose-Edge @(300.0,400.0,500.0,2.0) 24.0) -ne '' -or
            (Choose-Edge @(100.0,2.0,0.0,0.0) 24.0) -ne 'right') {throw '边缘识别自检失败。'}
        $grabTests=@(
            ((Get-GrabState 96 45) -eq 'grab-hat'),((Get-GrabState 60 125) -eq 'grab-cheek-left'),
            ((Get-GrabState 132 125) -eq 'grab-cheek-right'),((Get-GrabState 65 160) -eq 'grab-hand-left'),
            ((Get-GrabState 130 160) -eq 'grab-hand-right'),((Get-GrabState 96 158) -eq 'grab'),
            ((Get-GrabState 96 195) -eq 'grab-feet')
        )
        if ($grabTests -contains $false) {throw '抓取部位自检失败。'}
        $points=@(Get-TourPoints 5 5 800 500 790 490)
        if ($points.Count -ne 6 -or $points[0].X -ne 800 -or $points[0].Y -ne 490 -or $points[1].X -ne 800 -or $points[1].Y -ne 500 -or $points[5].X -ne 800 -or $points[5].Y -ne 500) {throw '巡游路径自检失败。'}
        for ($i=1;$i -lt $points.Count;$i++) {
            if ($points[$i].X -ne $points[$i-1].X -and $points[$i].Y -ne $points[$i-1].Y) {throw '巡游出现斜向路线。'}
        }
        Write-Output 'PASS: 八套高清衣服、每套27组动作及16向视线、菜单、切换自检通过。'

        $timer.Stop();$script:clock.Stop()
        if ($createdNew) { $instance.ReleaseMutex() }
        $instance.Dispose()
        exit 0
    }
    $script:startupDone=$false
    $window.Add_ContentRendered({
        if ($script:startupDone) {return}
        $script:startupDone=$true
        if (-not $script:namesSaved) {Show-NamingDialog $true}
        Speak ([string]$script:config.greeting);Set-State 'idle'
        $script:previousTick=$script:clock.Elapsed.TotalMilliseconds
        $script:heartAt=$script:previousTick+20000.0
        $timer.Start()
        $script:stage='ready'
        Write-PetLog 'READY' 'Desktop pet shown'
    })
    [void]$window.ShowDialog()
    if ($createdNew) { $instance.ReleaseMutex() }
    $instance.Dispose()
} catch {
    Write-PetLog 'FATAL' 'Unexpected exit' $_
    try {
        [void][System.Windows.MessageBox]::Show("桌宠运行遇到错误：`n$($_.Exception.Message)`n请尝试重新启动；若再次退出，可以向分享者提供 Logs 文件夹里的 Pet-Run.log。",'小严')
    } catch { Write-Error $_ }
    exit 1
}
