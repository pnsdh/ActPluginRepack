# GUI 화면 캡처 — 창을 띄워 이름으로 버튼을 누르고(-Invoke) 체크박스를 바꾸고(-Toggle) 스크롤한(-Scroll 0~100) 뒤 창을 PNG 로 저장하고,
# 체크박스 상태(이름 | 상태 | 켤 수 있는지)를 출력한다. 화면 확인·회귀 점검용 (Claude 가 화면을 볼 때도 이것으로).
# 진짜 작업 폴더는 GUI 가 다시 쓰는 gui.json 만 건드리므로 그대로 되돌린다. 가짜 ACT 는 ACTREPACK_ACT_CONFIG 로.
#   -Exe      띄울 GUI (기본: Release 로 빌드한 것. -NoBuild 면 빌드하지 않음)
#   -Wait     창이 뜬 뒤 조작 전에 기다릴 초 (기본 4 — 첫 화면의 상태 확인이 끝나게)
# 예: .\gui-capture.ps1 -Out home.png
#     .\gui-capture.ps1 -Out adv.png -Invoke '고급 모드' -Toggle '가능한 모든 수단으로 교차 확인 (배포 전 점검)' -Scroll 100
param([Parameter(Mandatory)][string]$Out, [string]$Exe, [string[]]$Invoke = @(), [string[]]$Toggle = @(), [int]$Scroll = -1,
      [int]$Wait = 4, [switch]$NoBuild)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class CaptureWin {
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint f);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  public struct RECT { public int L, T, R, B; }
}
"@
$A = [System.Windows.Automation.AutomationElement]
$guiJson = Join-Path $env:LOCALAPPDATA 'ActPluginRepack\gui.json'
$Out = [System.IO.Path]::GetFullPath($Out)

if (-not $Exe) {
    if (-not $NoBuild) { Build-Release @($GuiProject) }
    $Exe = $Gui
}
if (Get-Process 'ActPluginRepack.Gui' -ErrorAction SilentlyContinue) { throw 'GUI 가 이미 켜져 있습니다. 닫고 다시 실행하세요.' }
$backup = if (Test-Path $guiJson) { [System.IO.File]::ReadAllBytes($guiJson) } else { $null }
$p = $null
try {
    $p = Start-Process $Exe -PassThru
    $h = [IntPtr]::Zero
    for ($i = 0; $i -lt 60 -and $h -eq [IntPtr]::Zero; $i++) { Start-Sleep -Milliseconds 500; $p.Refresh(); $h = $p.MainWindowHandle }
    if ($h -eq [IntPtr]::Zero) { throw '창이 뜨지 않았습니다.' }
    Start-Sleep -Seconds $Wait
    $root = $A::FromHandle($h)
    # 그 이름이면서 그 조작을 지원하는 첫 요소 (같은 이름의 글자 칸 등은 건너뜀). 없으면 알리고 $null
    function Find($name, $pattern) {
        $all = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, (New-Object System.Windows.Automation.PropertyCondition($A::NameProperty, $name)))
        foreach ($e in $all) { $found = $null; if ($e.TryGetCurrentPattern($pattern, [ref]$found)) { return $found } }
        Write-Host "찾지 못함: $name"
        return $null
    }
    foreach ($name in $Invoke) {
        if ($pat = Find $name ([System.Windows.Automation.InvokePattern]::Pattern)) { $pat.Invoke(); Start-Sleep -Seconds 1 }
    }
    foreach ($name in $Toggle) {
        if ($pat = Find $name ([System.Windows.Automation.TogglePattern]::Pattern)) { $pat.Toggle(); Start-Sleep -Milliseconds 500 }
    }
    if ($Scroll -ge 0) {
        $panes = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants,
            (New-Object System.Windows.Automation.PropertyCondition($A::ControlTypeProperty, [System.Windows.Automation.ControlType]::Pane)))
        foreach ($e in $panes) {
            try { $sp = $e.GetCurrentPattern([System.Windows.Automation.ScrollPattern]::Pattern); if ($sp.Current.VerticallyScrollable) { $sp.SetScrollPercent(-1, $Scroll); break } } catch {}
        }
        Start-Sleep -Milliseconds 500
    }
    $boxes = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants,
        (New-Object System.Windows.Automation.PropertyCondition($A::ControlTypeProperty, [System.Windows.Automation.ControlType]::CheckBox)))
    foreach ($e in $boxes) {
        $state = $e.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Current.ToggleState
        Write-Output ("{0} | {1} | enabled={2}" -f $e.Current.Name, $state, $e.Current.IsEnabled)
    }
    $r = New-Object CaptureWin+RECT; [CaptureWin]::GetWindowRect($h, [ref]$r) | Out-Null
    $bmp = New-Object System.Drawing.Bitmap ($r.R - $r.L), ($r.B - $r.T)
    $g = [System.Drawing.Graphics]::FromImage($bmp); $dc = $g.GetHdc()
    [CaptureWin]::PrintWindow($h, $dc, 2) | Out-Null
    $g.ReleaseHdc($dc); $bmp.Save($Out); $g.Dispose(); $bmp.Dispose()
    Write-Output "저장: $Out"
}
finally {
    if ($p -and -not $p.HasExited) { $p.CloseMainWindow() | Out-Null; Start-Sleep -Seconds 2; if (-not $p.HasExited) { $p.Kill() } }
    if ($p) { $p.WaitForExit(5000) | Out-Null } # 끝나기 전에 쓰면 GUI 가 그 뒤 gui.json 을 다시 쓸 수 있다
    # GUI 가 다시 쓴 gui.json 을 바이트 그대로 되돌린다 (원래 없었으면 지움 — 빈 파일이었으면 빈 파일로)
    if ($null -ne $backup) { [System.IO.File]::WriteAllBytes($guiJson, $backup) } elseif (Test-Path $guiJson) { Remove-Item $guiJson -Force }
}
