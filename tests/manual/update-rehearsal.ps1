# 자동 업데이트 리허설 — 직전 배포본에서 GUI 의 [지금 업데이트]를 눌러 이번 배포본으로 바뀌는지 끝까지 본다 (배포 절차의 한 단계,
# publish.ps1 다음에). 진짜 작업 폴더는 GUI 가 다시 쓰는 gui.json 만 건드리므로 그대로 되돌린다. (update-rehearsal.cmd 를 더블클릭)
#   -From  업데이트 전 버전 (기본: GitHub 의 최신 릴리스). dist\ActPluginRepack-<From> 이 없으면 그 릴리스 zip 을 받아 푼다
#   -To    새 버전 (기본: Directory.Build.props). dist\ 에 publish.ps1 이 만든 zip·.sha256·.sig 가 있어야 한다
# 확인하는 것: 새 버전 창이 뜨고 창 제목·GUI·CLI 버전이 -To 인지, 업데이트 중간 파일(.old/.new/일지)이 남지 않았는지.
param([string]$From, [string]$To)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$base = Join-Path $env:TEMP 'ActPluginRepack-rehearsal'
$dist = Join-Path $Repo 'dist'
$guiJson = Join-Path $env:LOCALAPPDATA 'ActPluginRepack\gui.json'
$updDir = Join-Path $env:LOCALAPPDATA 'ActPluginRepack\update'
function Say($text, $color = 'Gray') { Write-Host $text -ForegroundColor $color }
function Fail($text) { throw $text }

if (-not $To) { $To = ([xml](Get-Content (Join-Path $Repo 'Directory.Build.props'))).Project.PropertyGroup.Version }
if (-not $From) {
    $From = (Invoke-WebRequest 'https://github.com/pnsdh/ActPluginRepack/releases/latest' -UseBasicParsing).BaseResponse.ResponseUri.AbsolutePath.Split('/')[-1].TrimStart('v')
}
if ($From -eq $To) { Fail "업데이트 전 버전과 새 버전이 같습니다 ($To). 새 버전을 publish.ps1 로 만든 뒤, 릴리스하기 전에 실행하세요." }
$zipName = "ActPluginRepack-$To-win-x64.zip"
foreach ($f in $zipName, "$zipName.sha256", "$zipName.sig") {
    if (-not (Test-Path (Join-Path $dist $f))) { Fail "dist\$f 가 없습니다. 먼저 .\publish.ps1 을 실행하세요." }
}
if (Get-Process 'ActPluginRepack.Gui' -ErrorAction SilentlyContinue) { Fail 'GUI 가 이미 켜져 있습니다. 닫고 다시 실행하세요.' }

$hadUpd = Test-Path $updDir
$hadGui = Test-Path $guiJson
if (Test-Path $base) { Remove-Item $base -Recurse -Force }
$app = Join-Path $base 'app'
$feed = Join-Path $base 'feed'
New-Item -ItemType Directory -Force $feed | Out-Null
$failed = $false
try {
    # 업데이트 전 버전: dist 에 있으면 그것, 없으면 릴리스에서 받는다
    $old = Join-Path $dist "ActPluginRepack-$From"
    if (Test-Path $old) { Copy-Item $old $app -Recurse }
    else {
        Say "dist 에 $From 이 없어 릴리스에서 받습니다." DarkGray
        $zip = Join-Path $base "from.zip"
        Invoke-WebRequest "https://github.com/pnsdh/ActPluginRepack/releases/download/v$From/ActPluginRepack-$From-win-x64.zip" -OutFile $zip -UseBasicParsing
        Expand-Archive $zip (Join-Path $base 'from') -Force
        Move-Item (Join-Path $base "from\ActPluginRepack-$From") $app
    }
    Copy-Item (Join-Path $dist "$zipName*") $feed
    if ($hadGui) { Copy-Item $guiJson (Join-Path $base 'gui.json.bak') }
    Say "$From -> $To 업데이트 리허설" Cyan

    $env:ACTREPACK_UPDATE_FEED = $feed
    $p = Start-Process (Join-Path $app 'ActPluginRepack.Gui.exe') -PassThru
    $h = [IntPtr]::Zero
    for ($i = 0; $i -lt 60 -and $h -eq [IntPtr]::Zero; $i++) { Start-Sleep -Milliseconds 500; $p.Refresh(); $h = $p.MainWindowHandle }
    if ($h -eq [IntPtr]::Zero) { Fail "$From 창이 뜨지 않았습니다." }
    Say "  업데이트 전 창: $($p.MainWindowTitle)"
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($h)
    $cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, '지금 업데이트')
    $button = $null
    for ($i = 0; $i -lt 40 -and $null -eq $button; $i++) { Start-Sleep -Milliseconds 500; $button = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $cond) }
    if ($null -eq $button) { Fail "[지금 업데이트] 버튼이 나타나지 않았습니다 (새 버전을 찾지 못함)." }
    $button.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()

    $new = $null
    for ($i = 0; $i -lt 120 -and $null -eq $new; $i++) {
        Start-Sleep -Milliseconds 500
        $new = Get-Process 'ActPluginRepack.Gui' -ErrorAction SilentlyContinue |
            Where-Object { $_.Id -ne $p.Id -and $_.Path -like "$app\*" -and $_.MainWindowHandle -ne 0 } | Select-Object -First 1
    }
    if ($null -eq $new) { Fail '새 버전 창이 뜨지 않았습니다.' }
    Start-Sleep -Seconds 4; $new.Refresh()
    $guiVersion = (Get-Item (Join-Path $app 'ActPluginRepack.Gui.exe')).VersionInfo.ProductVersion
    $cliVersion = (Get-Item (Join-Path $app 'cli\ActPluginRepack.exe')).VersionInfo.ProductVersion
    Say "  업데이트 뒤 창: $($new.MainWindowTitle)"
    Say "  이전 창 끝남: $($p.HasExited), GUI $guiVersion, CLI $cliVersion"
    $new.CloseMainWindow() | Out-Null; Start-Sleep -Seconds 2; if (-not $new.HasExited) { $new.Kill() }
    Start-Sleep -Seconds 1
    $left = Get-ChildItem $app -Recurse -Force | Where-Object { $_.Name -like '*.old' -or $_.Name -like '*.new' -or $_.Name -eq '.actrepack-update.json' }

    $problems = @()
    if (-not $p.HasExited) { $problems += '이전 버전이 끝나지 않았습니다' }
    if ($new.MainWindowTitle -notlike "*$To") { $problems += "창 제목이 $To 가 아닙니다" }
    if ($guiVersion -ne $To) { $problems += "GUI 버전이 $guiVersion 입니다" }
    if ($cliVersion -ne $To) { $problems += "CLI 버전이 $cliVersion 입니다" }
    if ($left) { $problems += "남은 파일: $(($left | ForEach-Object Name) -join ', ')" }
    if ($problems) { Fail ($problems -join '; ') }
    Say "통과: $From 에서 $To 로 업데이트했습니다." Green
}
catch {
    $failed = $true
    Say "실패: $($_.Exception.Message)" Red
}
finally {
    Get-Process 'ActPluginRepack.Gui' -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$base\*" } | Stop-Process -Force
    Start-Sleep -Seconds 1
    # GUI 가 다시 쓴 gui.json 을 그대로 되돌린다 (원래 없었으면 지움). 받아 둔 업데이트 묶음도 원래 없었으면 지운다
    if ($hadGui) { Copy-Item (Join-Path $base 'gui.json.bak') $guiJson -Force }
    elseif (Test-Path $guiJson) { Remove-Item $guiJson -Force }
    if (-not $hadUpd -and (Test-Path $updDir)) { Remove-Item $updDir -Recurse -Force }
    Remove-Item $base -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failed) { exit 1 }
