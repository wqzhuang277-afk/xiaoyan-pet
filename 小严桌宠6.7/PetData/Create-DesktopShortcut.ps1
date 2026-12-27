# Create only one user-requested launch shortcut. No admin, auto-start, or network.
$ErrorActionPreference='Stop'
try {
    Add-Type -AssemblyName PresentationFramework
    $pet=Join-Path $PSScriptRoot 'Pet.ps1'
    $icon=Join-Path $PSScriptRoot 'PetLaunch.ico'
    $config=Join-Path $PSScriptRoot 'interactions.json'
    foreach ($f in @($pet,$icon,$config)) {
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) {
            throw '请先将本补丁解压到原来的桌宠文件夹，与 Start-Pet.cmd 放在一起，再双击创建图标。'
        }
    }
    $desktop=[System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::DesktopDirectory)
    if ([string]::IsNullOrWhiteSpace($desktop) -or -not (Test-Path -LiteralPath $desktop -PathType Container)) {
        throw '找不到当前 Windows 用户的桌面文件夹。'
    }
    $exe=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) {throw '找不到 Windows PowerShell。'}
    $arguments='-NoLogo -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}"' -f $pet
    $shell=New-Object -ComObject WScript.Shell
    # Reuse a matching existing shortcut; never overwrite an unrelated one.
    $candidate=$null
    for ($i=1;$i -le 99;$i++) {
        $name=if ($i -eq 1) {'小严桌宠（启动）.lnk'} else {'小严桌宠（启动） ('+$i+').lnk'}
        $candidate=Join-Path $desktop $name
        if (-not (Test-Path -LiteralPath $candidate)) {break}
        $existing=$shell.CreateShortcut($candidate)
        if ($existing.TargetPath -ieq $exe -and $existing.Arguments -ceq $arguments) {break}
        $candidate=$null
    }
    if ($null -eq $candidate) {throw '找不到可用的快捷方式名称。'}
    $shortcut=$shell.CreateShortcut($candidate)
    $shortcut.TargetPath=$exe
    $shortcut.Arguments=$arguments
    $shortcut.WorkingDirectory=$PSScriptRoot
    $shortcut.IconLocation=$icon+',0'
    $shortcut.Description='双击启动小严桌宠'
    $shortcut.WindowStyle=7
    $shortcut.Save()
    $check=$shell.CreateShortcut($candidate)
    if (-not (Test-Path -LiteralPath $candidate -PathType Leaf) -or
        $check.TargetPath -ine $exe -or $check.Arguments -cne $arguments) {
        throw '桌面快捷方式保存后验证失败。'
    }
    [void][System.Windows.MessageBox]::Show(('已经在桌面创建：'+[System.IO.Path]::GetFileNameWithoutExtension($candidate)+"。`n以后直接双击红帽小严图标即可启动，不用再进入原文件夹。"),'桌宠启动图标已创建')
    exit 0
} catch {
    try {
        [void][System.Windows.MessageBox]::Show(("创建桌面启动图标失败：`n"+$_.Exception.Message),'桌宠启动图标')
    } catch {Write-Error $_}
    exit 1
}
