<#
.SYNOPSIS
    Windows Setting 자동화 GUI v1.0

.DESCRIPTION
    Windows Forms 기반 설정 자동화 프로그램 (탭 구조)

    [Tab 1] Power Option
        - Sleep after    : Balanced / High performance 계획에 동시 적용
        - Turn off display after : 동일 적용

    [Tab 2] Region
        - Time Zone      : 드롭다운 선택 적용
        - Region(Location): 드롭다운 선택 적용
        - Format(Culture): 드롭다운 선택 적용

    [Tab 3] UAC
        - User Account Control = Never notify 적용

    [Tab 4] Network
        - NIC 모니터링 (이름/IP/Speed/MAC 등)
        - 어댑터 이름 변경 / 고정IP·DHCP / Speed & Duplex 설정

    [Tab 5] PC Name / Domain
        - PC 이름 변경 (재부팅 후 적용)
        - 도메인 가입 (재부팅 후 적용, 재부팅 시 자동 재시작)

.NOTES
    - 호환 대상 : Windows 10 / Windows Server 2016 이상
    - 필요 권한 : 관리자(Run as Administrator)
    - 실행 방법 : powershell -ExecutionPolicy Bypass -File .\Set-WindowsConfig-GUI.ps1
                 또는 Run-WindowsSetup.bat 더블클릭
#>

# ============================================================
# 0. 어셈블리 로드
# ============================================================
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# ============================================================
# 1. 관리자 권한 확인
# ============================================================
$principal = New-Object Security.Principal.WindowsPrincipal(
    [Security.Principal.WindowsIdentity]::GetCurrent()
)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    [System.Windows.Forms.MessageBox]::Show(
        "관리자 권한이 필요합니다.`nPowerShell을 '관리자 권한으로 실행'한 뒤 다시 실행해 주세요.",
        "권한 오류",
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Error
    ) | Out-Null
    exit 1
}

# ============================================================
# 2. 공통 색상 / 헬퍼 함수
# ============================================================
$CLR_CURRENT = [System.Drawing.Color]::FromArgb(0, 90, 180)  # 현재 값: 파란색
$CLR_SUCCESS = [System.Drawing.Color]::Green                   # 적용 성공: 초록색
$CLR_FAIL    = [System.Drawing.Color]::Red                     # 적용 실패: 빨간색
$CLR_NEUTRAL = [System.Drawing.Color]::DimGray                 # 기본/중립: 회색

function New-StatusLabel($x, $y, $w, $text, $bold = $false) {
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Location  = New-Object System.Drawing.Point($x, $y)
    $lbl.Size      = New-Object System.Drawing.Size($w, 22)
    $lbl.Text      = $text
    if ($bold) { $lbl.Font = New-Object System.Drawing.Font("맑은 고딕", 9, [System.Drawing.FontStyle]::Bold) }
    return $lbl
}

function New-ApplyButton($x, $y, $w, $text) {
    $btn = New-Object System.Windows.Forms.Button
    $btn.Location  = New-Object System.Drawing.Point($x, $y)
    $btn.Size      = New-Object System.Drawing.Size($w, 38)
    $btn.Text      = $text
    $btn.BackColor = [System.Drawing.Color]::FromArgb(0, 120, 215)
    $btn.ForeColor = [System.Drawing.Color]::White
    $btn.FlatStyle = "Flat"
    return $btn
}

function New-LogBox($x, $y, $w, $h) {
    $txt = New-Object System.Windows.Forms.TextBox
    $txt.Location   = New-Object System.Drawing.Point($x, $y)
    $txt.Size       = New-Object System.Drawing.Size($w, $h)
    $txt.Multiline  = $true
    $txt.ScrollBars = "Vertical"
    $txt.ReadOnly   = $true
    $txt.Font       = New-Object System.Drawing.Font("Consolas", 9)
    return $txt
}

function Write-Log($LogBox, $Message, $Level = "INFO") {
    $ts = Get-Date -Format "HH:mm:ss"
    $LogBox.AppendText("[$ts][$Level] $Message`r`n")
}

# ============================================================
# 3. Power Option 상수 / 함수
# ============================================================
$SUB_SLEEP   = "238C9FA8-0AAD-41ED-83F4-97BE242C8F20"  # Sleep 하위 그룹
$STANDBYIDLE = "29F6C1DB-86DA-48C5-9FDB-F2B67B1F44DA"  # Sleep after
$SUB_VIDEO   = "7516B95F-F776-4464-8C53-06167F40CC99"  # Display 하위 그룹
$VIDEOIDLE   = "3C0BC021-C8A8-4E07-A973-6B14CBCB2B7E"  # Turn off display after

$TimeoutOptions = @(
    [PSCustomObject]@{ Label = "Never";   Minutes = 0  }
    [PSCustomObject]@{ Label = "1 분";    Minutes = 1  }
    [PSCustomObject]@{ Label = "5 분";    Minutes = 5  }
    [PSCustomObject]@{ Label = "10 분";   Minutes = 10 }
    [PSCustomObject]@{ Label = "15 분";   Minutes = 15 }
    [PSCustomObject]@{ Label = "30 분";   Minutes = 30 }
    [PSCustomObject]@{ Label = "1 시간";  Minutes = 60 }
)

$FallbackPowerPlans = @(
    [PSCustomObject]@{ Name = "Balanced";         Guid = "381B4222-F694-41F0-9685-FF5BB260DF2E"; IsActive = $false }
    [PSCustomObject]@{ Name = "High performance";  Guid = "8C5E7FDA-E8BF-4A96-9A85-A6E23A8C635C"; IsActive = $false }
)

function Invoke-PowerCfg([string[]]$CfgArgs) {
    $out = & powercfg.exe @CfgArgs 2>&1
    return [PSCustomObject]@{ Output = ($out -join "`n"); ExitCode = $LASTEXITCODE }
}

function Get-PowerPlanList {
    # powercfg /list 출력 예: "Power Scheme GUID: 381b4222-f694-41f0-9685-ff5bb260df2e  (Balanced) *"
    try {
        $r = Invoke-PowerCfg @("/list")
        if ($r.ExitCode -ne 0 -or -not $r.Output) { return @() }
        $plans = @()
        foreach ($line in ($r.Output -split "`n")) {
            if ($line -match "GUID:\s*([0-9a-fA-F-]{36})\s*\(([^)]+)\)\s*(\*)?") {
                $plans += [PSCustomObject]@{ Name = $Matches[2].Trim(); Guid = $Matches[1].ToUpper(); IsActive = [bool]$Matches[3] }
            }
        }
        return $plans
    }
    catch { return @() }
}

$script:PowerPlanFallbackUsed = $false
$PowerPlans = Get-PowerPlanList
if (-not $PowerPlans -or $PowerPlans.Count -eq 0) {
    $PowerPlans = $FallbackPowerPlans
    $script:PowerPlanFallbackUsed = $true
}

function Format-SecondsLabel($Seconds) {
    if ($null -eq $Seconds) { return "확인 불가" }
    if ($Seconds -eq 0)     { return "Never" }
    if ($Seconds % 60 -eq 0) { return "$($Seconds / 60) 분" }
    return "$Seconds 초"
}

function Get-PowerRegValue([string]$PlanGuid, [string]$SubGroup, [string]$Setting) {
    # 레지스트리에서 직접 읽어서 powercfg /query 환경 의존성 제거
    $base = "HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes"
    $path = "$base\$PlanGuid\$SubGroup\$Setting"
    try {
        $ac = (Get-ItemProperty $path -Name "ACSettingIndex" -ErrorAction Stop).ACSettingIndex
        return $ac
    }
    catch {
        # 폴백: powercfg /query
        $r = Invoke-PowerCfg @("/query", $PlanGuid, $SubGroup, $Setting)
        if ($r.Output -match "Current AC Power Setting Index:\s*0x0*([0-9a-fA-F]+)") {
            return [Convert]::ToInt32($Matches[1], 16)
        }
        return $null
    }
}

# ============================================================
# 4. Region 옵션 목록 / 함수
# ============================================================
$TzOptions = @(
    [PSCustomObject]@{ Label = "(UTC+09:00) Seoul";         Id = "Korea Standard Time" }
    [PSCustomObject]@{ Label = "(UTC+09:00) Osaka, Tokyo";  Id = "Tokyo Standard Time" }
    [PSCustomObject]@{ Label = "(UTC+08:00) Beijing";        Id = "China Standard Time" }
    [PSCustomObject]@{ Label = "(UTC+00:00) UTC";            Id = "UTC" }
    [PSCustomObject]@{ Label = "(UTC-08:00) Pacific Time";   Id = "Pacific Standard Time" }
)

$LocOptions = @(
    [PSCustomObject]@{ Label = "Korea";          GeoId = 134 }
    [PSCustomObject]@{ Label = "Japan";           GeoId = 122 }
    [PSCustomObject]@{ Label = "China";           GeoId = 45  }
    [PSCustomObject]@{ Label = "United States";   GeoId = 244 }
)

$FmtOptions = @(
    [PSCustomObject]@{ Label = "Korean (Korea)";           Locale = "ko-KR" }
    [PSCustomObject]@{ Label = "Japanese (Japan)";         Locale = "ja-JP" }
    [PSCustomObject]@{ Label = "Chinese (China)";          Locale = "zh-CN" }
    [PSCustomObject]@{ Label = "English (United States)";  Locale = "en-US" }
)

function Get-CurrentTz  { try { $t = Get-TimeZone; return [PSCustomObject]@{ Id=$t.Id; Display=$t.DisplayName } } catch { return $null } }
function Get-CurrentLoc { try { $g = (Get-WinHomeLocation).GeoId; $n = ($LocOptions | Where-Object GeoId -eq $g | Select-Object -First 1).Label; if(-not $n){$n="GeoId $g"}; return [PSCustomObject]@{ GeoId=$g; Name=$n } } catch { return $null } }
function Get-CurrentFmt { try { $c = Get-Culture; return [PSCustomObject]@{ Name=$c.Name; Display=$c.DisplayName } } catch { return $null } }

# ============================================================
# 5. UAC 상수 / 함수
# ============================================================
$UAC_PATH = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System"

$UacLevelMap = @(
    [PSCustomObject]@{ Label="Always notify";             Consent=2; Secure=1 }
    [PSCustomObject]@{ Label="Notify only apps (기본값)"; Consent=5; Secure=1 }
    [PSCustomObject]@{ Label="Notify only apps (dim 없음)";Consent=5; Secure=0 }
    [PSCustomObject]@{ Label="Never notify";              Consent=0; Secure=0 }
)

function Get-UacInfo {
    try {
        $c = (Get-ItemProperty $UAC_PATH "ConsentPromptBehaviorAdmin" -ErrorAction Stop).ConsentPromptBehaviorAdmin
        $s = (Get-ItemProperty $UAC_PATH "PromptOnSecureDesktop"      -ErrorAction Stop).PromptOnSecureDesktop
        $m = $UacLevelMap | Where-Object { $_.Consent -eq $c -and $_.Secure -eq $s } | Select-Object -First 1
        $l = if ($m) { $m.Label } else { "알 수 없음" }
        return [PSCustomObject]@{ Consent=$c; Secure=$s; Label=$l }
    }
    catch { return $null }
}

# ============================================================
# 6. Network 함수
# ============================================================
function Get-NicList {
    try {
        return Get-NetAdapter -ErrorAction Stop | Sort-Object ifIndex | ForEach-Object {
            $a = $_
            $ip = try { Get-NetIPConfiguration -InterfaceIndex $a.ifIndex -EA SilentlyContinue } catch { $null }
            $dhcp = try { (Get-NetIPInterface -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -EA SilentlyContinue).Dhcp } catch { "-" }
            $subnetMask = "-"
            try {
                $ipInfo = Get-NetIPAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -EA SilentlyContinue | Select-Object -First 1
                if ($ipInfo -and $ipInfo.PrefixLength) { $subnetMask = ConvertTo-SubnetMask $ipInfo.PrefixLength }
            } catch {}
            [PSCustomObject]@{
                IfIndex    = $a.ifIndex
                Name       = $a.Name
                Model      = $a.InterfaceDescription
                Status     = $a.Status
                MacAddress = $a.MacAddress
                LinkSpeed  = $a.LinkSpeed
                Dhcp       = if ($dhcp) { $dhcp } else { "-" }
                IPv4       = if ($ip -and $ip.IPv4Address)         { $ip.IPv4Address.IPAddress -join ", " }         else { "-" }
                Gateway    = if ($ip -and $ip.IPv4DefaultGateway)  { $ip.IPv4DefaultGateway.NextHop -join ", " }    else { "-" }
                SubnetMask = $subnetMask
            }
        }
    }
    catch { return @() }
}

function ConvertTo-Prefix([string]$Mask) {
    try {
        $b = ([System.Net.IPAddress]::Parse($Mask)).GetAddressBytes()
        return (($b | ForEach-Object { [Convert]::ToString($_, 2) }) -join "").ToCharArray() | Where-Object { $_ -eq '1' } | Measure-Object | Select-Object -ExpandProperty Count
    }
    catch { return 24 }
}

function ConvertTo-SubnetMask([int]$PrefixLength) {
    if ($PrefixLength -lt 0 -or $PrefixLength -gt 32) { return "-" }
    $bits = ("1" * $PrefixLength).PadRight(32,"0")
    return (0..3 | ForEach-Object { [Convert]::ToInt32($bits.Substring($_*8,8),2) }) -join "."
}

# Placeholder 헬퍼 (PlaceholderText는 .NET 6+ 전용 → GotFocus/LostFocus 방식)
function Set-Placeholder([System.Windows.Forms.TextBox]$tb, [string]$ph) {
    $tb.Tag = $ph; $tb.Text = $ph; $tb.ForeColor = [System.Drawing.Color]::Gray
    $tb.Add_GotFocus({  if ($this.Text -eq $this.Tag) { $this.Text = ""; $this.ForeColor = [System.Drawing.Color]::Black } })
    $tb.Add_LostFocus({ if ([string]::IsNullOrEmpty($this.Text)) { $this.Text = $this.Tag; $this.ForeColor = [System.Drawing.Color]::Gray } })
}
function Get-PH([System.Windows.Forms.TextBox]$tb) {
    if ($tb.Text -eq $tb.Tag -or [string]::IsNullOrEmpty($tb.Text)) { return "" }
    return $tb.Text.Trim()
}

# ============================================================
# 7. 메인 폼 / 탭 컨트롤
# ============================================================
$form = New-Object System.Windows.Forms.Form
$form.Text            = "Windows Setting 자동화"
$form.Size            = New-Object System.Drawing.Size(680, 830)
$form.MinimumSize     = New-Object System.Drawing.Size(680, 600)
$form.StartPosition   = "CenterScreen"
$form.FormBorderStyle = "Sizable"
$form.MaximizeBox     = $true
$form.Font            = New-Object System.Drawing.Font("맑은 고딕", 9)

$tab = New-Object System.Windows.Forms.TabControl
$tab.Location = New-Object System.Drawing.Point(10, 10)
$tab.Size     = New-Object System.Drawing.Size(645, 770)
$tab.Anchor   = "Top,Bottom,Left,Right"
$form.Controls.Add($tab)

function New-Tab($text) {
    $t = New-Object System.Windows.Forms.TabPage
    $t.Text       = $text
    $t.AutoScroll = $true
    $tab.Controls.Add($t)
    return $t
}

$tPower  = New-Tab "Power Option"
$tRegion = New-Tab "Region"
$tUac    = New-Tab "UAC"
$tNet    = New-Tab "Network"
$tPc     = New-Tab "PC Name / Domain"
$tScr    = New-Tab "Screen Saver"

# ============================================================
# ==================== Tab 1: Power Option ====================
# ============================================================

# -- 설명 --
$tPower.Controls.Add((New-StatusLabel 15 15 600 "Sleep / Turn off display 값을 선택하고 적용할 전원 계획을 체크한 뒤 [설정 적용]을 누르세요." $true))

# -- 설정 값 선택 그룹 --
$grpSel = New-Object System.Windows.Forms.GroupBox
$grpSel.Text     = "설정 값 선택"
$grpSel.Location = New-Object System.Drawing.Point(15, 45)
$grpSel.Size     = New-Object System.Drawing.Size(600, 185)
$tPower.Controls.Add($grpSel)

$grpSel.Controls.Add((New-StatusLabel 15 28 155 "Sleep after (절전 모드)"))
$cmbSleep = New-Object System.Windows.Forms.ComboBox
$cmbSleep.Location      = New-Object System.Drawing.Point(175, 25)
$cmbSleep.Size          = New-Object System.Drawing.Size(150, 24)
$cmbSleep.DropDownStyle = "DropDownList"
$TimeoutOptions | ForEach-Object { [void]$cmbSleep.Items.Add($_.Label) }
$cmbSleep.SelectedIndex = 0
$grpSel.Controls.Add($cmbSleep)

$grpSel.Controls.Add((New-StatusLabel 15 62 155 "Turn off display after"))
$cmbDisp = New-Object System.Windows.Forms.ComboBox
$cmbDisp.Location      = New-Object System.Drawing.Point(175, 59)
$cmbDisp.Size          = New-Object System.Drawing.Size(150, 24)
$cmbDisp.DropDownStyle = "DropDownList"
$TimeoutOptions | ForEach-Object { [void]$cmbDisp.Items.Add($_.Label) }
$cmbDisp.SelectedIndex = 0
$grpSel.Controls.Add($cmbDisp)

$grpSel.Controls.Add((New-StatusLabel 15 100 155 "적용할 전원 계획" $true))
$clbPlans = New-Object System.Windows.Forms.CheckedListBox
$clbPlans.Location     = New-Object System.Drawing.Point(175, 97)
$clbPlans.Size         = New-Object System.Drawing.Size(410, 70)
$clbPlans.CheckOnClick = $true
foreach ($plan in $PowerPlans) {
    $label = if ($plan.IsActive) { "$($plan.Name) (현재 활성)" } else { $plan.Name }
    [void]$clbPlans.Items.Add($label, $true)
}
$grpSel.Controls.Add($clbPlans)

# -- 전원 계획별 현재 값 표시 --
$powerLabels = @{}
$yPos = 245
foreach ($plan in $PowerPlans) {
    $grp = New-Object System.Windows.Forms.GroupBox
    $grp.Text     = $plan.Name
    $grp.Location = New-Object System.Drawing.Point(15, $yPos)
    $grp.Size     = New-Object System.Drawing.Size(600, 70)
    $tPower.Controls.Add($grp)

    $grp.Controls.Add((New-StatusLabel 15 20 155 "Sleep (절전 모드)"))
    $lS = New-StatusLabel 175 20 405 "-"
    $grp.Controls.Add($lS)

    $grp.Controls.Add((New-StatusLabel 15 45 155 "Turn off display"))
    $lD = New-StatusLabel 175 45 405 "-"
    $grp.Controls.Add($lD)

    $powerLabels[$plan.Guid] = [PSCustomObject]@{ Sleep = $lS; Display = $lD }
    $yPos += 80
}

# -- 결과 라벨 --
$lblPwrResult = New-Object System.Windows.Forms.Label
$lblPwrResult.Location  = New-Object System.Drawing.Point(15, $yPos)
$lblPwrResult.Size      = New-Object System.Drawing.Size(600, 28)
$lblPwrResult.Font      = New-Object System.Drawing.Font("맑은 고딕", 10, [System.Drawing.FontStyle]::Bold)
$lblPwrResult.Text      = "값을 선택한 뒤 [설정 적용]을 누르세요."
$lblPwrResult.ForeColor = $CLR_NEUTRAL
$tPower.Controls.Add($lblPwrResult)
$yPos += 35

# -- 버튼 --
$btnPwrApply   = New-ApplyButton 15  $yPos 190 "설정 적용"
$btnPwrRefresh = New-Object System.Windows.Forms.Button; $btnPwrRefresh.Text="현재 상태 새로고침"; $btnPwrRefresh.Location=New-Object System.Drawing.Point(210,$yPos); $btnPwrRefresh.Size=New-Object System.Drawing.Size(190,38)
$btnPwrCpl     = New-Object System.Windows.Forms.Button; $btnPwrCpl.Text="설정 보기"; $btnPwrCpl.Location=New-Object System.Drawing.Point(405,$yPos); $btnPwrCpl.Size=New-Object System.Drawing.Size(190,38)
$tPower.Controls.Add($btnPwrApply)
$tPower.Controls.Add($btnPwrRefresh)
$tPower.Controls.Add($btnPwrCpl)
$yPos += 50

# -- 로그 --
$grpPwrLog = New-Object System.Windows.Forms.GroupBox
$grpPwrLog.Text     = "실행 로그"
$grpPwrLog.Location = New-Object System.Drawing.Point(15, $yPos)
$grpPwrLog.Size     = New-Object System.Drawing.Size(600, 145)
$tPower.Controls.Add($grpPwrLog)
$txtPwrLog = New-LogBox 10 20 580 115
$grpPwrLog.Controls.Add($txtPwrLog)

# -- Power 함수 --
function Write-PwrLog($msg, $lvl = "INFO") { Write-Log $txtPwrLog $msg $lvl }

function Update-PowerStatus {
    foreach ($plan in $PowerPlans) {
        $sVal = Get-PowerRegValue $plan.Guid $SUB_SLEEP $STANDBYIDLE
        $dVal = Get-PowerRegValue $plan.Guid $SUB_VIDEO $VIDEOIDLE

        $lbls = $powerLabels[$plan.Guid]
        $lbls.Sleep.Text      = Format-SecondsLabel $sVal
        $lbls.Sleep.ForeColor = $CLR_CURRENT
        $lbls.Display.Text    = Format-SecondsLabel $dVal
        $lbls.Display.ForeColor = $CLR_CURRENT

        Write-PwrLog "[$($plan.Name)] Sleep: $($lbls.Sleep.Text) / Display: $($lbls.Display.Text)"
    }
}

# -- Power 이벤트 --
$btnPwrRefresh.Add_Click({
    Write-PwrLog "현재 상태를 새로고침합니다..."
    Update-PowerStatus
})

$btnPwrCpl.Add_Click({
    try { Start-Process "control.exe" "/name Microsoft.PowerOptions" }
    catch { Write-PwrLog "제어판 실행 실패: $_" "ERROR" }
})

$btnPwrApply.Add_Click({
    $btnPwrApply.Enabled   = $false
    $lblPwrResult.Text     = "설정 적용 중..."
    $lblPwrResult.ForeColor = [System.Drawing.Color]::DarkOrange
    $form.Refresh()

    $sleepMin = $TimeoutOptions[$cmbSleep.SelectedIndex].Minutes
    $dispMin  = $TimeoutOptions[$cmbDisp.SelectedIndex].Minutes
    $sleepSec = $sleepMin * 60
    $dispSec  = $dispMin  * 60

    $targets = @()
    for ($i = 0; $i -lt $PowerPlans.Count; $i++) {
        if ($clbPlans.GetItemChecked($i)) { $targets += $PowerPlans[$i] }
    }
    if (-not $targets -or $targets.Count -eq 0) {
        $lblPwrResult.Text     = "실패: 적용할 전원 계획을 선택하세요."
        $lblPwrResult.ForeColor = $CLR_FAIL
        $btnPwrApply.Enabled   = $true
        return
    }

    Write-PwrLog "===== 설정 적용 시작 (Sleep=$sleepMin 분, Display=$dispMin 분) ====="

    # 현재 활성 계획 백업
    $activeRaw = (Invoke-PowerCfg @("/getactivescheme")).Output
    $origGuid = if ($activeRaw -match "GUID:\s*([0-9a-fA-F-]{36})") { $Matches[1] } else { $null }

    foreach ($plan in $targets) {
        # 1) Sleep: GUID 방식 (초 단위)
        $r = Invoke-PowerCfg @("/setacvalueindex", $plan.Guid, $SUB_SLEEP, $STANDBYIDLE, "$sleepSec")
        Write-PwrLog "[$($plan.Name)] Sleep AC=$sleepMin 분 설정 (ExitCode=$($r.ExitCode))" $(if($r.ExitCode -eq 0){"INFO"}else{"ERROR"})
        Invoke-PowerCfg @("/setdcvalueindex", $plan.Guid, $SUB_SLEEP, $STANDBYIDLE, "$sleepSec") | Out-Null
        Invoke-PowerCfg @("/setactive", $plan.Guid) | Out-Null

        # 2) Display: /change 방식 (활성 계획에 직접 적용, 분 단위)
        Invoke-PowerCfg @("/setactive", $plan.Guid) | Out-Null
        $r = Invoke-PowerCfg @("/change", "monitor-timeout-ac", "$dispMin")
        Write-PwrLog "[$($plan.Name)] Display AC=$dispMin 분 설정 (ExitCode=$($r.ExitCode))" $(if($r.ExitCode -eq 0){"INFO"}else{"ERROR"})
        Invoke-PowerCfg @("/change", "monitor-timeout-dc", "$dispMin") | Out-Null
    }

    # 원래 활성 계획 복원
    if ($origGuid) { Invoke-PowerCfg @("/setactive", $origGuid) | Out-Null }

    # 검증 (레지스트리 재조회)
    Update-PowerStatus
    $allOk = $true
    foreach ($plan in $targets) {
        $sNow = Get-PowerRegValue $plan.Guid $SUB_SLEEP $STANDBYIDLE
        $dNow = Get-PowerRegValue $plan.Guid $SUB_VIDEO $VIDEOIDLE
        # Sleep: 초 단위 비교 / Display: /change가 초 단위로 저장하므로 초 단위 비교
        $sOk  = ($sNow -eq $sleepSec)
        $dOk  = ($dNow -eq $dispSec)
        $ok   = $sOk -and $dOk
        if (-not $ok) { $allOk = $false }
        $lbls = $powerLabels[$plan.Guid]
        $lbls.Sleep.ForeColor   = if ($sOk) { $CLR_SUCCESS } else { $CLR_FAIL }
        $lbls.Display.ForeColor = if ($dOk) { $CLR_SUCCESS } else { $CLR_FAIL }
        Write-PwrLog "[$($plan.Name)] 검증: Sleep=$(if($sOk){'성공'}else{'실패'}) / Display=$(if($dOk){'성공'}else{'실패'})" $(if($ok){"SUCCESS"}else{"ERROR"})
    }

    $lblPwrResult.Text     = if ($allOk) { "성공: Sleep / Display 설정이 모두 적용되었습니다." } else { "일부 실패: 로그를 확인하세요." }
    $lblPwrResult.ForeColor = if ($allOk) { $CLR_SUCCESS } else { $CLR_FAIL }
    Write-PwrLog "===== 설정 적용 종료 ====="
    $btnPwrApply.Enabled = $true
})

# ============================================================
# ==================== Tab 2: Region ==========================
# ============================================================

function New-RegionGroup($parent, $title, $y, $h = 90) {
    $g = New-Object System.Windows.Forms.GroupBox
    $g.Text = $title; $g.Location = New-Object System.Drawing.Point(15, $y); $g.Size = New-Object System.Drawing.Size(580, $h)
    $parent.Controls.Add($g)
    return $g
}

# Time Zone
$grpTz = New-RegionGroup $tRegion "Time Zone (표준 시간대)" 15
$grpTz.Controls.Add((New-StatusLabel 15 25 80 "선택 값" $true))
$cmbTz = New-Object System.Windows.Forms.ComboBox
$cmbTz.Location = New-Object System.Drawing.Point(100, 22); $cmbTz.Size = New-Object System.Drawing.Size(250, 24); $cmbTz.DropDownStyle = "DropDownList"
$TzOptions | ForEach-Object { [void]$cmbTz.Items.Add($_.Label) }; $cmbTz.SelectedIndex = 0
$grpTz.Controls.Add($cmbTz)
$grpTz.Controls.Add((New-StatusLabel 15 57 80 "현재 값"))
$lblTzCur = New-StatusLabel 100 57 465 "-"; $grpTz.Controls.Add($lblTzCur)

# Region(Location)
$grpLoc = New-RegionGroup $tRegion "Region (국가/지역 - Location)" 115
$grpLoc.Controls.Add((New-StatusLabel 15 25 80 "선택 값" $true))
$cmbLoc = New-Object System.Windows.Forms.ComboBox
$cmbLoc.Location = New-Object System.Drawing.Point(100, 22); $cmbLoc.Size = New-Object System.Drawing.Size(250, 24); $cmbLoc.DropDownStyle = "DropDownList"
$LocOptions | ForEach-Object { [void]$cmbLoc.Items.Add($_.Label) }; $cmbLoc.SelectedIndex = 0
$grpLoc.Controls.Add($cmbLoc)
$grpLoc.Controls.Add((New-StatusLabel 15 57 80 "현재 값"))
$lblLocCur = New-StatusLabel 100 57 465 "-"; $grpLoc.Controls.Add($lblLocCur)

# Format(Culture)
$grpFmt = New-RegionGroup $tRegion "Format (날짜/시간/통화 형식 - Region > Formats)" 215 115
$grpFmt.Controls.Add((New-StatusLabel 15 25 80 "선택 값" $true))
$cmbFmt = New-Object System.Windows.Forms.ComboBox
$cmbFmt.Location = New-Object System.Drawing.Point(100, 22); $cmbFmt.Size = New-Object System.Drawing.Size(250, 24); $cmbFmt.DropDownStyle = "DropDownList"
$FmtOptions | ForEach-Object { [void]$cmbFmt.Items.Add($_.Label) }
$cmbFmt.SelectedIndex = [array]::IndexOf($FmtOptions.Label, "English (United States)")
$grpFmt.Controls.Add($cmbFmt)
$grpFmt.Controls.Add((New-StatusLabel 15 57 80 "현재 값"))
$lblFmtCur = New-StatusLabel 100 57 465 "-"; $grpFmt.Controls.Add($lblFmtCur)
$lblFmtNote = New-StatusLabel 15 85 555 "※ Format 적용 후 화면에 안 보이면 [탐색기 재시작] 버튼을 눌러 즉시 확인하세요."
$lblFmtNote.ForeColor = [System.Drawing.Color]::DarkSlateGray
$grpFmt.Controls.Add($lblFmtNote)

# System Date/Time (Set-Date)
$grpTime = New-RegionGroup $tRegion "System Date/Time (Set-Date)" 340
$grpTime.Controls.Add((New-StatusLabel 15 25 80 "선택 값" $true))
$dtpTime = New-Object System.Windows.Forms.DateTimePicker
$dtpTime.Location     = New-Object System.Drawing.Point(100, 22)
$dtpTime.Size         = New-Object System.Drawing.Size(220, 24)
$dtpTime.Format       = "Custom"
$dtpTime.CustomFormat = "yyyy-MM-dd HH:mm:ss"
$dtpTime.ShowUpDown   = $true
$dtpTime.Value        = Get-Date
$grpTime.Controls.Add($dtpTime)
$grpTime.Controls.Add((New-StatusLabel 15 57 80 "현재 값"))
$lblTimeCur = New-StatusLabel 100 57 465 "-"; $grpTime.Controls.Add($lblTimeCur)

# 결과/버튼/로그
$lblRegResult = New-Object System.Windows.Forms.Label
$lblRegResult.Location = New-Object System.Drawing.Point(15, 440); $lblRegResult.Size = New-Object System.Drawing.Size(580, 28)
$lblRegResult.Font = New-Object System.Drawing.Font("맑은 고딕", 10, [System.Drawing.FontStyle]::Bold)
$lblRegResult.Text = "값을 선택한 뒤 [설정 적용]을 누르세요."; $lblRegResult.ForeColor = $CLR_NEUTRAL
$tRegion.Controls.Add($lblRegResult)

$btnRegApply   = New-ApplyButton 15  475 190 "설정 적용"
$btnRegRefresh  = New-Object System.Windows.Forms.Button; $btnRegRefresh.Text="현재 상태 새로고침"; $btnRegRefresh.Location=New-Object System.Drawing.Point(210,475); $btnRegRefresh.Size=New-Object System.Drawing.Size(140,38)
$btnRegCpl      = New-Object System.Windows.Forms.Button; $btnRegCpl.Text="설정 보기"; $btnRegCpl.Location=New-Object System.Drawing.Point(355,475); $btnRegCpl.Size=New-Object System.Drawing.Size(140,38)
$btnRegExplorer = New-Object System.Windows.Forms.Button; $btnRegExplorer.Text="탐색기 재시작"; $btnRegExplorer.Location=New-Object System.Drawing.Point(500,475); $btnRegExplorer.Size=New-Object System.Drawing.Size(95,38)
$btnRegExplorer.Font = New-Object System.Drawing.Font("맑은 고딕", 8)
$tRegion.Controls.Add($btnRegApply); $tRegion.Controls.Add($btnRegRefresh)
$tRegion.Controls.Add($btnRegCpl);  $tRegion.Controls.Add($btnRegExplorer)

$grpRegLog = New-Object System.Windows.Forms.GroupBox
$grpRegLog.Text = "실행 로그"; $grpRegLog.Location = New-Object System.Drawing.Point(15, 525); $grpRegLog.Size = New-Object System.Drawing.Size(580, 145)
$tRegion.Controls.Add($grpRegLog)
$txtRegLog = New-LogBox 10 20 560 115
$grpRegLog.Controls.Add($txtRegLog)

function Write-RegLog($msg, $lvl = "INFO") { Write-Log $txtRegLog $msg $lvl }

function Update-RegionStatus {
    $tz = Get-CurrentTz; $loc = Get-CurrentLoc; $fmt = Get-CurrentFmt; $now = Get-Date
    $lblTzCur.Text  = if ($tz)  { $tz.Display }                       else { "확인 불가" }
    $lblLocCur.Text = if ($loc) { $loc.Name }                          else { "확인 불가" }
    $lblFmtCur.Text = if ($fmt) { "$($fmt.Display) ($($fmt.Name))" }   else { "확인 불가" }
    $lblTimeCur.Text = $now.ToString("yyyy-MM-dd HH:mm:ss")
    $lblTzCur.ForeColor = $lblLocCur.ForeColor = $lblFmtCur.ForeColor = $lblTimeCur.ForeColor = $CLR_CURRENT
    Write-RegLog "조회: TZ=$($lblTzCur.Text) / Loc=$($lblLocCur.Text) / Fmt=$($lblFmtCur.Text) / Time=$($lblTimeCur.Text)"
    return [PSCustomObject]@{ Tz = $tz; Loc = $loc; Fmt = $fmt; Time = $now }
}

$btnRegRefresh.Add_Click({
    Write-RegLog "현재 상태를 새로고침합니다..."
    $dtpTime.Value = Get-Date
    Update-RegionStatus | Out-Null
})

$btnRegCpl.Add_Click({
    try { Start-Process "control.exe" "/name Microsoft.RegionAndLanguage" }
    catch { try { Start-Process "intl.cpl" } catch { Write-RegLog "제어판 실행 실패: $_" "ERROR" } }
})

$btnRegExplorer.Add_Click({
    $ans = [System.Windows.Forms.MessageBox]::Show(
        "탐색기(Explorer)를 재시작합니다.`n작업 표시줄이 잠시 사라졌다가 다시 나타납니다.`n계속하시겠습니까?",
        "탐색기 재시작", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    try {
        Stop-Process -Name explorer -Force -ErrorAction Stop
        Start-Sleep -Seconds 1; Start-Process explorer.exe
        Write-RegLog "탐색기 재시작 완료." "SUCCESS"
    }
    catch { Write-RegLog "탐색기 재시작 실패: $_" "ERROR" }
})

$btnRegApply.Add_Click({
    $btnRegApply.Enabled    = $false
    $lblRegResult.Text      = "설정 적용 중..."
    $lblRegResult.ForeColor = [System.Drawing.Color]::DarkOrange
    $form.Refresh()

    $selTz   = $TzOptions[$cmbTz.SelectedIndex]
    $selLoc  = $LocOptions[$cmbLoc.SelectedIndex]
    $selFmt  = $FmtOptions[$cmbFmt.SelectedIndex]
    $selTime = $dtpTime.Value
    Write-RegLog "===== 적용 시작 (TZ=$($selTz.Label), Loc=$($selLoc.Label), Fmt=$($selFmt.Label), Time=$($selTime.ToString('yyyy-MM-dd HH:mm:ss'))) ====="

    $tzOk=$false; $locOk=$false; $fmtOk=$false; $timeOk=$false
    try { Set-TimeZone -Id $selTz.Id -ErrorAction Stop; Write-RegLog "Time Zone 적용 완료" }
    catch { Write-RegLog "Time Zone 실패: $_" "ERROR" }

    try { Set-WinHomeLocation -GeoId $selLoc.GeoId -ErrorAction Stop; Write-RegLog "Region 적용 완료" }
    catch { Write-RegLog "Region 실패: $_" "ERROR" }

    $fmtApplied = $false
    try { Set-Culture -CultureInfo $selFmt.Locale -ErrorAction Stop; $fmtApplied=$true; Write-RegLog "Format 적용 완료 (완전 적용은 로그아웃 후 재로그인 필요)" }
    catch { Write-RegLog "Format 실패: $_" "ERROR" }

    $timeApplied = $false
    try { Set-Date -Date $selTime -ErrorAction Stop; $timeApplied = $true; Write-RegLog "날짜/시간 적용 완료" }
    catch { Write-RegLog "날짜/시간 실패: $_" "ERROR" }

    $after = Update-RegionStatus
    $tzOk   = $after.Tz  -and ($after.Tz.Id    -eq $selTz.Id)
    $locOk  = $after.Loc -and ($after.Loc.GeoId -eq $selLoc.GeoId)
    $fmtOk  = $fmtApplied -and $after.Fmt -and ($after.Fmt.Name -eq $selFmt.Locale)
    $timeOk = $timeApplied -and $after.Time -and ([Math]::Abs(($after.Time - $selTime).TotalSeconds) -le 5)
    if (-not $fmtOk -and $fmtApplied) { Write-RegLog "Format은 명령 성공 / 세션 재시작 후 반영됩니다." "WARN" }

    $lblTzCur.ForeColor   = if ($tzOk)   { $CLR_SUCCESS } else { $CLR_FAIL }
    $lblLocCur.ForeColor  = if ($locOk)  { $CLR_SUCCESS } else { $CLR_FAIL }
    $lblFmtCur.ForeColor  = if ($fmtOk)  { $CLR_SUCCESS } else { $CLR_FAIL }
    $lblTimeCur.ForeColor = if ($timeOk) { $CLR_SUCCESS } else { $CLR_FAIL }

    if ($tzOk -and $locOk -and $fmtOk -and $timeOk) {
        $lblRegResult.Text = "성공: TimeZone / Region / Format / 날짜·시간 모두 적용되었습니다."
        $lblRegResult.ForeColor = $CLR_SUCCESS
        Write-RegLog "전체 적용 성공" "SUCCESS"
    }
    elseif ($tzOk -or $locOk -or $fmtOk -or $timeOk) {
        $lblRegResult.Text = "부분 성공: 일부 항목만 적용되었습니다. 로그를 확인하세요."
        $lblRegResult.ForeColor = [System.Drawing.Color]::DarkOrange
        Write-RegLog "부분 성공 (TZ=$tzOk, Loc=$locOk, Fmt=$fmtOk, Time=$timeOk)" "WARN"
    }
    else {
        $lblRegResult.Text = "실패: 적용되지 않았습니다. 로그를 확인하세요."
        $lblRegResult.ForeColor = $CLR_FAIL
        Write-RegLog "적용 실패" "ERROR"
    }
    Write-RegLog "===== 적용 종료 ====="
    $btnRegApply.Enabled = $true
})

# ============================================================
# ==================== Tab 3: UAC ============================
# ============================================================
$tUac.Controls.Add((New-StatusLabel 15 15 600 "Change User Account Control settings → 'Never notify'로 변경합니다." $true))

$grpUac = New-Object System.Windows.Forms.GroupBox
$grpUac.Text = "User Account Control (UAC)"; $grpUac.Location = New-Object System.Drawing.Point(15, 45); $grpUac.Size = New-Object System.Drawing.Size(600, 90)
$tUac.Controls.Add($grpUac)
$grpUac.Controls.Add((New-StatusLabel 15 25 80 "목표 값" $true))
$grpUac.Controls.Add((New-StatusLabel 100 25 480 "Never notify  (ConsentPromptBehaviorAdmin=0, PromptOnSecureDesktop=0)"))
$grpUac.Controls.Add((New-StatusLabel 15 57 80 "현재 값"))
$lblUacCur = New-StatusLabel 100 57 480 "-"; $grpUac.Controls.Add($lblUacCur)

$lblUacResult = New-Object System.Windows.Forms.Label
$lblUacResult.Location = New-Object System.Drawing.Point(15, 145); $lblUacResult.Size = New-Object System.Drawing.Size(600, 28)
$lblUacResult.Font = New-Object System.Drawing.Font("맑은 고딕", 10, [System.Drawing.FontStyle]::Bold)
$lblUacResult.Text = "버튼을 눌러 설정을 적용하세요."; $lblUacResult.ForeColor = $CLR_NEUTRAL
$tUac.Controls.Add($lblUacResult)

$btnUacApply   = New-ApplyButton 15  180 190 "설정 적용 (Never notify)"
$btnUacRefresh = New-Object System.Windows.Forms.Button; $btnUacRefresh.Text="현재 상태 새로고침"; $btnUacRefresh.Location=New-Object System.Drawing.Point(210,180); $btnUacRefresh.Size=New-Object System.Drawing.Size(190,38)
$btnUacCpl     = New-Object System.Windows.Forms.Button; $btnUacCpl.Text="설정 보기"; $btnUacCpl.Location=New-Object System.Drawing.Point(405,180); $btnUacCpl.Size=New-Object System.Drawing.Size(190,38)
$tUac.Controls.Add($btnUacApply); $tUac.Controls.Add($btnUacRefresh); $tUac.Controls.Add($btnUacCpl)

$grpUacLog = New-Object System.Windows.Forms.GroupBox
$grpUacLog.Text = "실행 로그"; $grpUacLog.Location = New-Object System.Drawing.Point(15, 230); $grpUacLog.Size = New-Object System.Drawing.Size(600, 200)
$tUac.Controls.Add($grpUacLog)
$txtUacLog = New-LogBox 10 20 580 170
$grpUacLog.Controls.Add($txtUacLog)

function Write-UacLog($msg, $lvl = "INFO") { Write-Log $txtUacLog $msg $lvl }

function Update-UacStatus {
    $info = Get-UacInfo
    $lblUacCur.Text      = if ($info) { "$($info.Label)  (Consent=$($info.Consent), SecureDesktop=$($info.Secure))" } else { "확인 불가" }
    $lblUacCur.ForeColor = $CLR_CURRENT
    Write-UacLog "현재 값 -> $($lblUacCur.Text)"
    return $info
}

$btnUacRefresh.Add_Click({
    Write-UacLog "현재 상태를 새로고침합니다..."
    Update-UacStatus | Out-Null
})

$btnUacCpl.Add_Click({
    try { Start-Process "useraccountcontrolsettings.exe" }
    catch { try { Start-Process "control.exe" "/name Microsoft.UserAccounts" } catch { Write-UacLog "제어판 실행 실패" "ERROR" } }
})

$btnUacApply.Add_Click({
    $btnUacApply.Enabled    = $false
    $lblUacResult.Text      = "설정 적용 중..."
    $lblUacResult.ForeColor = [System.Drawing.Color]::DarkOrange
    $form.Refresh()
    Write-UacLog "===== 설정 적용 시작 (UAC = Never notify) ====="
    try {
        if (-not (Test-Path $UAC_PATH)) { New-Item $UAC_PATH -Force | Out-Null }
        Set-ItemProperty $UAC_PATH "ConsentPromptBehaviorAdmin" 0 -Type DWord -ErrorAction Stop
        Set-ItemProperty $UAC_PATH "PromptOnSecureDesktop"      0 -Type DWord -ErrorAction Stop
        Write-UacLog "레지스트리 설정 완료"
    }
    catch { Write-UacLog "레지스트리 설정 실패: $_" "ERROR" }

    $after = Update-UacStatus
    $ok = $after -and ($after.Consent -eq 0) -and ($after.Secure -eq 0)
    $lblUacResult.Text     = if ($ok) { "성공: UAC가 'Never notify'로 설정되었습니다." } else { "실패: 설정이 적용되지 않았습니다. 로그를 확인하세요." }
    $lblUacResult.ForeColor = if ($ok) { $CLR_SUCCESS } else { $CLR_FAIL }
    $lblUacCur.ForeColor    = if ($ok) { $CLR_SUCCESS } else { $CLR_FAIL }
    if ($ok) { Write-UacLog "적용 성공" "SUCCESS" }
    else {
        Write-UacLog "적용 실패" "ERROR"
        if (Test-Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\System") { Write-UacLog "그룹 정책(GPO)이 강제 적용 중일 수 있습니다." "WARN" }
    }
    Write-UacLog "===== 설정 적용 종료 ====="
    $btnUacApply.Enabled = $true
})

# ============================================================
# ==================== Tab 4: Network ========================
# ============================================================
$tNet.Controls.Add((New-StatusLabel 15 15 600 "NIC 목록에서 어댑터를 선택한 뒤 이름/IP/속도 설정을 적용하세요." $true))

# NIC 목록
$lvNic = New-Object System.Windows.Forms.ListView
$lvNic.Location = New-Object System.Drawing.Point(15, 45); $lvNic.Size = New-Object System.Drawing.Size(600, 150)
$lvNic.View = "Details"; $lvNic.FullRowSelect = $true; $lvNic.MultiSelect = $false
$lvNic.GridLines = $true; $lvNic.HideSelection = $false
$lvNic.Font = New-Object System.Drawing.Font("맑은 고딕", 8.5)
@("어댑터 이름",100),("NIC 모델",165),("IPv4",95),("SN",95),("Gateway",95),("Speed",90),("DHCP",50),("MAC",105),("상태",50) | ForEach-Object { [void]$lvNic.Columns.Add($_[0],[int]$_[1]) }
$tNet.Controls.Add($lvNic)

# ── ListView 컬럼 클릭 정렬 ──────────────────────────────────────────
Add-Type -TypeDefinition @"
using System;
using System.Collections;
using System.Windows.Forms;
public class ListViewColumnSorter : IComparer {
    public int    SortColumn  = 0;
    public SortOrder Order    = SortOrder.Ascending;
    private CaseInsensitiveComparer cic = new CaseInsensitiveComparer();
    public int Compare(object x, object y) {
        int r = cic.Compare(((ListViewItem)x).SubItems[SortColumn].Text,
                            ((ListViewItem)y).SubItems[SortColumn].Text);
        return Order == SortOrder.Ascending ? r : -r;
    }
}
"@ -ReferencedAssemblies "System.Windows.Forms"

$lvSorter = New-Object ListViewColumnSorter
$lvNic.ListViewItemSorter = $lvSorter

$lvNic.Add_ColumnClick({
    param($s, $e)
    if ($lvSorter.SortColumn -eq $e.Column) {
        $lvSorter.Order = if ($lvSorter.Order -eq [System.Windows.Forms.SortOrder]::Ascending) {
            [System.Windows.Forms.SortOrder]::Descending
        } else {
            [System.Windows.Forms.SortOrder]::Ascending
        }
    } else {
        $lvSorter.SortColumn = $e.Column
        $lvSorter.Order = [System.Windows.Forms.SortOrder]::Ascending
    }
    $lvNic.Sort()
})

$lblSelAdapter = New-StatusLabel 15 200 600 "선택된 어댑터: 없음 (위 목록에서 NIC를 클릭하세요)" $true
$lblSelAdapter.ForeColor = [System.Drawing.Color]::FromArgb(0,90,158)
$tNet.Controls.Add($lblSelAdapter)

# 어댑터 이름 변경
$grpRename = New-Object System.Windows.Forms.GroupBox
$grpRename.Text = "어댑터 이름 변경"; $grpRename.Location = New-Object System.Drawing.Point(15, 225); $grpRename.Size = New-Object System.Drawing.Size(600, 50)
$tNet.Controls.Add($grpRename)
$grpRename.Controls.Add((New-StatusLabel 15 22 75 "새 이름"))
$txtNicName = New-Object System.Windows.Forms.TextBox; $txtNicName.Location = New-Object System.Drawing.Point(90,19); $txtNicName.Size = New-Object System.Drawing.Size(495,24)
$grpRename.Controls.Add($txtNicName)

# IP 설정
$grpIp = New-Object System.Windows.Forms.GroupBox
$grpIp.Text = "IP 주소 설정"; $grpIp.Location = New-Object System.Drawing.Point(15, 280); $grpIp.Size = New-Object System.Drawing.Size(600, 145)
$tNet.Controls.Add($grpIp)

$rbDhcp   = New-Object System.Windows.Forms.RadioButton; $rbDhcp.Text="자동(DHCP)으로 IP 받기"; $rbDhcp.Location=New-Object System.Drawing.Point(15,22); $rbDhcp.Size=New-Object System.Drawing.Size(220,22); $rbDhcp.Checked=$true
$rbStatic = New-Object System.Windows.Forms.RadioButton; $rbStatic.Text="다음 IP 주소 사용(고정 IP)"; $rbStatic.Location=New-Object System.Drawing.Point(245,22); $rbStatic.Size=New-Object System.Drawing.Size(220,22)
$grpIp.Controls.Add($rbDhcp); $grpIp.Controls.Add($rbStatic)

$grpIp.Controls.Add((New-StatusLabel 15 56 90 "IP Address"))
$txtIp = New-Object System.Windows.Forms.TextBox; $txtIp.Location=New-Object System.Drawing.Point(140,53); $txtIp.Size=New-Object System.Drawing.Size(160,24); $grpIp.Controls.Add($txtIp)
$grpIp.Controls.Add((New-StatusLabel 310 56 60 "Subnet"))
$txtMask = New-Object System.Windows.Forms.TextBox; $txtMask.Location=New-Object System.Drawing.Point(380,53); $txtMask.Size=New-Object System.Drawing.Size(160,24); $grpIp.Controls.Add($txtMask)
$grpIp.Controls.Add((New-StatusLabel 15 88 90 "Gateway (선택)"))
$txtGw = New-Object System.Windows.Forms.TextBox; $txtGw.Location=New-Object System.Drawing.Point(140,85); $txtGw.Size=New-Object System.Drawing.Size(160,24); $grpIp.Controls.Add($txtGw)
$grpIp.Controls.Add((New-StatusLabel 15 120 90 "DNS 1차"))
$txtDns1 = New-Object System.Windows.Forms.TextBox; $txtDns1.Location=New-Object System.Drawing.Point(140,117); $txtDns1.Size=New-Object System.Drawing.Size(160,24); $grpIp.Controls.Add($txtDns1)
$grpIp.Controls.Add((New-StatusLabel 310 120 60 "DNS 2차"))
$txtDns2 = New-Object System.Windows.Forms.TextBox; $txtDns2.Location=New-Object System.Drawing.Point(380,117); $txtDns2.Size=New-Object System.Drawing.Size(160,24); $grpIp.Controls.Add($txtDns2)

# IP Placeholder 예시
$ipPh = @{ Ip="예: 192.168.0.10"; Mask="예: 255.255.255.0"; Gw="예: 192.168.0.1"; D1="예: 8.8.8.8"; D2="예: 8.8.4.4" }

function Update-IpMode {
    if ($rbDhcp.Checked) {
        # DHCP 선택: 모든 필드를 회색 예시 문구로 표시하고 비활성화
        $txtIp.Text=$ipPh.Ip; $txtMask.Text=$ipPh.Mask; $txtGw.Text=$ipPh.Gw; $txtDns1.Text=$ipPh.D1; $txtDns2.Text=$ipPh.D2
        foreach ($t in @($txtIp,$txtMask,$txtGw,$txtDns1,$txtDns2)) { $t.ForeColor=[System.Drawing.Color]::Gray; $t.Enabled=$false }
    }
    else {
        # 고정 IP 선택: 필드 활성화
        foreach ($t in @($txtIp,$txtMask,$txtGw,$txtDns1,$txtDns2)) { $t.ForeColor=[System.Drawing.Color]::Black; $t.Enabled=$true }
        # 저장된 원본 어댑터 설정이 있으면 복원 (DHCP→고정IP 전환 시 이전 설정값 유지)
        if ($script:SavedIpSettings -and ($txtIp.Text -eq $ipPh.Ip -or [string]::IsNullOrEmpty($txtIp.Text))) {
            $txtIp.Text   = $script:SavedIpSettings.Ip
            $txtMask.Text = $script:SavedIpSettings.Mask
            $txtGw.Text   = $script:SavedIpSettings.Gw
            $txtDns1.Text = $script:SavedIpSettings.Dns1
            $txtDns2.Text = $script:SavedIpSettings.Dns2
        }
        else {
            # 저장값 없음: 예시 문구면 기본값 대입
            if ($txtIp.Text   -eq $ipPh.Ip)   { $txtIp.Text   = "" }
            if ($txtMask.Text -eq $ipPh.Mask)  { $txtMask.Text = "255.255.255.0" }
            if ($txtGw.Text   -eq $ipPh.Gw)    { $txtGw.Text   = "" }
            if ($txtDns1.Text -eq $ipPh.D1)    { $txtDns1.Text = "" }
            if ($txtDns2.Text -eq $ipPh.D2)    { $txtDns2.Text = "" }
        }
    }
}
$rbDhcp.Add_CheckedChanged({ if ($rbDhcp.Checked) { Update-IpMode } })
$rbStatic.Add_CheckedChanged({ if ($rbStatic.Checked) { Update-IpMode } })
Update-IpMode

# Speed 설정
$grpSpd = New-Object System.Windows.Forms.GroupBox
$grpSpd.Text = "Network Speed (속도/이중 모드)"; $grpSpd.Location = New-Object System.Drawing.Point(15, 435); $grpSpd.Size = New-Object System.Drawing.Size(600, 55)
$tNet.Controls.Add($grpSpd)
$grpSpd.Controls.Add((New-StatusLabel 15 25 80 "속도 값"))
$cmbSpd = New-Object System.Windows.Forms.ComboBox; $cmbSpd.Location=New-Object System.Drawing.Point(100,22); $cmbSpd.Size=New-Object System.Drawing.Size(485,24); $cmbSpd.DropDownStyle="DropDownList"
$grpSpd.Controls.Add($cmbSpd)

# 결과/버튼/로그
$lblNetResult = New-StatusLabel 15 500 600 "값을 입력/선택한 뒤 [전체 설정 적용]을 누르세요." $true
$lblNetResult.ForeColor = $CLR_NEUTRAL
$tNet.Controls.Add($lblNetResult)

$btnNetApply   = New-ApplyButton 15  530 190 "전체 설정 적용"
$btnNetApply.Font = New-Object System.Drawing.Font("맑은 고딕", 9, [System.Drawing.FontStyle]::Bold)
$btnNetRefresh = New-Object System.Windows.Forms.Button; $btnNetRefresh.Text="NIC 목록 새로고침"; $btnNetRefresh.Location=New-Object System.Drawing.Point(210,530); $btnNetRefresh.Size=New-Object System.Drawing.Size(190,38)
$btnNetCpl     = New-Object System.Windows.Forms.Button; $btnNetCpl.Text="설정 보기"; $btnNetCpl.Location=New-Object System.Drawing.Point(405,530); $btnNetCpl.Size=New-Object System.Drawing.Size(190,38)
$tNet.Controls.Add($btnNetApply); $tNet.Controls.Add($btnNetRefresh); $tNet.Controls.Add($btnNetCpl)

$grpNetLog = New-Object System.Windows.Forms.GroupBox
$grpNetLog.Text = "실행 로그"; $grpNetLog.Location = New-Object System.Drawing.Point(15, 578); $grpNetLog.Size = New-Object System.Drawing.Size(600, 130)
$tNet.Controls.Add($grpNetLog)
$txtNetLog = New-LogBox 10 20 580 100
$grpNetLog.Controls.Add($txtNetLog)

function Write-NetLog($msg, $lvl = "INFO") { Write-Log $txtNetLog $msg $lvl }

$script:SelAdapter      = $null
$script:SavedIpSettings = $null   # 어댑터 선택 시 원본 IP 정보 보관 (DHCP↔고정IP 전환 시 복원용)

function Update-NicList {
    $lvNic.Items.Clear()
    $rows = Get-NicList
    if (-not $rows -or $rows.Count -eq 0) { Write-NetLog "NIC 없음" "WARN"; return }
    foreach ($r in $rows) {
        $item = New-Object System.Windows.Forms.ListViewItem($r.Name)
        @($r.Model,$r.IPv4,$r.SubnetMask,$r.Gateway,[string]$r.LinkSpeed,[string]$r.Dhcp,$r.MacAddress,[string]$r.Status) | ForEach-Object { [void]$item.SubItems.Add($_) }
        if ($r.Status -eq "Up") { $item.ForeColor = [System.Drawing.Color]::DarkGreen }
        $item.Tag = $r; [void]$lvNic.Items.Add($item)
        Write-NetLog "[$($r.Name)] $($r.Status) / $($r.IPv4) / $($r.LinkSpeed)"
    }
    Write-NetLog "총 $($rows.Count)개 NIC 조회 완료" "SUCCESS"
}

function Update-SpeedDropdown($name) {
    $cmbSpd.Items.Clear()
    if (-not $name) { return }
    try {
        $p = Get-NetAdapterAdvancedProperty -Name $name -ErrorAction Stop | Where-Object { $_.DisplayName -match "Speed" -and $_.DisplayName -match "Duplex" } | Select-Object -First 1
        if ($p -and $p.ValidDisplayValues) {
            $p.ValidDisplayValues | ForEach-Object { [void]$cmbSpd.Items.Add($_) }
            $i = $cmbSpd.Items.IndexOf($p.DisplayValue)
            $cmbSpd.SelectedIndex = if ($i -ge 0) { $i } else { 0 }
            Write-NetLog "[$name] Speed 옵션 $($cmbSpd.Items.Count)개 (현재: $($p.DisplayValue))"
        }
        else { Write-NetLog "[$name] Speed/Duplex 설정 미지원" "WARN" }
    }
    catch { Write-NetLog "[$name] Speed 조회 실패: $_" "WARN" }
}

function Select-NicByIfIndex($idx) {
    foreach ($item in $lvNic.Items) {
        if ($item.Tag -and $item.Tag.IfIndex -eq $idx) { $item.Selected=$true; $item.EnsureVisible(); $lvNic.Focus() | Out-Null; return }
    }
}

$lvNic.Add_SelectedIndexChanged({
    if ($lvNic.SelectedItems.Count -eq 0) { return }
    $r = $lvNic.SelectedItems[0].Tag
    $script:SelAdapter = $r
    $lblSelAdapter.Text = "선택된 어댑터: $($r.Name)  ($($r.Model))"
    $txtNicName.Text = $r.Name

    # 어댑터의 현재 IP 정보를 원본으로 저장 (DHCP↔고정IP 전환해도 언제든 복원 가능)
    $savedIp   = if ($r.IPv4    -ne "-") { ($r.IPv4    -split ",")[0].Trim() } else { "" }
    $savedMask = "255.255.255.0"  # 서브넷은 Get-NetIPAddress에서 직접 조회
    $savedGw   = if ($r.Gateway -ne "-") { ($r.Gateway -split ",")[0].Trim() } else { "" }
    $savedD1   = ""; $savedD2 = ""
    try {
        # 서브넷 마스크 조회 (PrefixLength → 마스크 변환)
        $ipInfo = Get-NetIPAddress -InterfaceIndex $r.IfIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($ipInfo -and $ipInfo.PrefixLength) { $savedMask = ConvertTo-SubnetMask $ipInfo.PrefixLength }
        # DNS 조회
        $dns = Get-DnsClientServerAddress -InterfaceIndex $r.IfIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
        if ($dns -and $dns.ServerAddresses.Count -gt 0) {
            $savedD1 = $dns.ServerAddresses[0]
            $savedD2 = if ($dns.ServerAddresses.Count -gt 1) { $dns.ServerAddresses[1] } else { "" }
        }
    } catch {}
    $script:SavedIpSettings = @{ Ip=$savedIp; Mask=$savedMask; Gw=$savedGw; Dns1=$savedD1; Dns2=$savedD2 }

    if ($r.Dhcp -eq "Enabled") {
        $rbDhcp.Checked = $true
        Update-IpMode   # DHCP면 예시 문구 표시
    }
    else {
        # 고정 IP: SavedIpSettings에 값이 있으므로 Update-IpMode가 자동으로 복원함
        $rbStatic.Checked = $true
        Update-IpMode
    }
    Write-NetLog "어댑터 선택: $($r.Name) (IfIndex=$($r.IfIndex), DHCP=$($r.Dhcp), IP=$savedIp, Mask=$savedMask, GW=$savedGw)"
    Update-SpeedDropdown $r.Name
})

$btnNetRefresh.Add_Click({
    Write-NetLog "NIC 목록을 새로고침합니다..."
    $script:SelAdapter      = $null
    $script:SavedIpSettings = $null
    $lblSelAdapter.Text = "선택된 어댑터: 없음 (위 목록에서 NIC를 클릭하세요)"
    Update-IpMode   # 예시 문구로 초기화
    Update-NicList
})

$btnNetCpl.Add_Click({
    try { Start-Process "control.exe" "ncpa.cpl" }
    catch { Write-NetLog "제어판 실행 실패" "ERROR" }
})

$btnNetApply.Add_Click({
    if (-not $script:SelAdapter) {
        $lblNetResult.Text = "실패: 어댑터를 선택하세요."; $lblNetResult.ForeColor = $CLR_FAIL; return
    }
    $btnNetApply.Enabled    = $false
    $lblNetResult.Text      = "적용 중..."; $lblNetResult.ForeColor = [System.Drawing.Color]::DarkOrange
    $form.Refresh()

    $idx  = $script:SelAdapter.IfIndex
    $name = $script:SelAdapter.Name
    $errs = @()
    Write-NetLog "===== [$name] 전체 설정 적용 시작 ====="

    # 1) 이름 변경
    $newName = $txtNicName.Text.Trim()
    if ($newName -and $newName -ne $name) {
        try { Rename-NetAdapter -Name $name -NewName $newName -ErrorAction Stop; Write-NetLog "이름 변경: '$name' → '$newName'" "SUCCESS"; $name = $newName }
        catch { Write-NetLog "이름 변경 실패: $_" "ERROR"; $errs += "이름 변경 실패" }
    }

    # 2) IP/DNS
    try {
        if ($rbDhcp.Checked) {
            Remove-NetIPAddress -InterfaceIndex $idx -AddressFamily IPv4 -Confirm:$false -ErrorAction SilentlyContinue
            Remove-NetRoute     -InterfaceIndex $idx -AddressFamily IPv4 -Confirm:$false -ErrorAction SilentlyContinue
            Set-NetIPInterface  -InterfaceIndex $idx -Dhcp Enabled -ErrorAction Stop
            Set-DnsClientServerAddress -InterfaceIndex $idx -ResetServerAddresses -ErrorAction Stop
            Write-NetLog "[$name] DHCP로 변경"
        }
        else {
            if (-not $txtIp.Text) { throw "IP Address는 필수입니다." }
            $pfx = ConvertTo-Prefix $txtMask.Text
            Remove-NetIPAddress -InterfaceIndex $idx -AddressFamily IPv4 -Confirm:$false -ErrorAction SilentlyContinue
            Remove-NetRoute     -InterfaceIndex $idx -AddressFamily IPv4 -Confirm:$false -ErrorAction SilentlyContinue
            Set-NetIPInterface  -InterfaceIndex $idx -Dhcp Disabled -ErrorAction SilentlyContinue
            $p = @{ InterfaceIndex=$idx; IPAddress=$txtIp.Text; PrefixLength=$pfx; ErrorAction="Stop" }
            if ($txtGw.Text.Trim()) { $p["DefaultGateway"] = $txtGw.Text }
            New-NetIPAddress @p | Out-Null
            Write-NetLog "[$name] 고정 IP: $($txtIp.Text)/$pfx$(if($p.ContainsKey('DefaultGateway')){", GW=$($txtGw.Text)"}else{" (GW 미입력)"})"
            $dnsList = @($txtDns1.Text,$txtDns2.Text) | Where-Object { $_ -and $_.Trim() }
            if ($dnsList.Count -gt 0) { Set-DnsClientServerAddress -InterfaceIndex $idx -ServerAddresses $dnsList -ErrorAction Stop; Write-NetLog "[$name] DNS: $($dnsList -join ', ')" }
        }
    }
    catch { Write-NetLog "IP 설정 실패: $_" "ERROR"; $errs += "IP 설정 실패" }

    # 3) Speed
    if ($cmbSpd.Items.Count -gt 0 -and $cmbSpd.SelectedIndex -ge 0) {
        try {
            $spd = $cmbSpd.SelectedItem.ToString()
            $p   = Get-NetAdapterAdvancedProperty -Name $name -ErrorAction Stop | Where-Object { $_.DisplayName -match "Speed" -and $_.DisplayName -match "Duplex" } | Select-Object -First 1
            if ($p) { Set-NetAdapterAdvancedProperty -Name $name -DisplayName $p.DisplayName -DisplayValue $spd -ErrorAction Stop; Write-NetLog "[$name] Speed: '$spd'" }
            else    { Write-NetLog "[$name] Speed 설정 미지원, 건너뜀" "WARN" }
        }
        catch { Write-NetLog "Speed 설정 실패: $_" "ERROR"; $errs += "Speed 실패" }
    }

    $lblNetResult.Text     = if ($errs.Count -eq 0) { "성공: 모든 설정이 적용되었습니다." } else { "일부 실패: $($errs -join ', '). 로그를 확인하세요." }
    $lblNetResult.ForeColor = if ($errs.Count -eq 0) { $CLR_SUCCESS } else { $CLR_FAIL }
    Write-NetLog "===== 전체 설정 적용 종료 ====="
    Update-NicList; Select-NicByIfIndex $idx
    $btnNetApply.Enabled = $true
})

# ============================================================
# ==================== Tab 5: PC Name / Domain ================
# ============================================================

# 현재 PC 정보
$grpPcInfo = New-Object System.Windows.Forms.GroupBox
$grpPcInfo.Text = "현재 PC 정보"; $grpPcInfo.Location = New-Object System.Drawing.Point(15,15); $grpPcInfo.Size = New-Object System.Drawing.Size(600,90)
$tPc.Controls.Add($grpPcInfo)
$grpPcInfo.Controls.Add((New-StatusLabel 15 22 110 "현재 PC 이름"))
$lblPcName = New-StatusLabel 130 22 460 "-"; $lblPcName.Font = New-Object System.Drawing.Font("맑은 고딕",9,[System.Drawing.FontStyle]::Bold); $lblPcName.ForeColor = $CLR_CURRENT
$grpPcInfo.Controls.Add($lblPcName)
$grpPcInfo.Controls.Add((New-StatusLabel 15 50 110 "도메인/워크그룹"))
$lblDomain = New-StatusLabel 130 50 200 "-"; $lblDomain.Font = New-Object System.Drawing.Font("맑은 고딕",9,[System.Drawing.FontStyle]::Bold); $lblDomain.ForeColor = $CLR_CURRENT
$grpPcInfo.Controls.Add($lblDomain)
$grpPcInfo.Controls.Add((New-StatusLabel 340 50 80 "가입 상태"))
$lblJoin = New-StatusLabel 425 50 165 "-"; $lblJoin.ForeColor = $CLR_CURRENT
$grpPcInfo.Controls.Add($lblJoin)

# PC 이름 변경
$grpPcRename = New-Object System.Windows.Forms.GroupBox
$grpPcRename.Text = "PC 이름 변경"; $grpPcRename.Location = New-Object System.Drawing.Point(15,115); $grpPcRename.Size = New-Object System.Drawing.Size(600,55)
$tPc.Controls.Add($grpPcRename)
$grpPcRename.Controls.Add((New-StatusLabel 15 22 80 "새 PC 이름"))
$txtPcName = New-Object System.Windows.Forms.TextBox; $txtPcName.Location=New-Object System.Drawing.Point(100,19); $txtPcName.Size=New-Object System.Drawing.Size(485,24)
$grpPcRename.Controls.Add($txtPcName)

# 도메인/워크그룹 설정
# ── 도메인 / 워크그룹 설정 : Windows 네이티브 창 열기 ──
$grpDomain = New-Object System.Windows.Forms.GroupBox
$grpDomain.Text     = "도메인 / 워크그룹 설정"
$grpDomain.Location = New-Object System.Drawing.Point(15, 180)
$grpDomain.Size     = New-Object System.Drawing.Size(600, 130)
$tPc.Controls.Add($grpDomain)

$lblDomInfo1 = New-StatusLabel 15 20 570 "도메인 가입 / 탈퇴(워크그룹 복귀)는 Windows 기본 기능을 직접 사용합니다."
$grpDomain.Controls.Add($lblDomInfo1)

$lblDomInfo2 = New-Object System.Windows.Forms.Label
$lblDomInfo2.Location = New-Object System.Drawing.Point(15, 40)
$lblDomInfo2.Size     = New-Object System.Drawing.Size(570, 32)
$lblDomInfo2.Text     = "아래 버튼을 누르면 Windows Computer Name/Domain Changes 창이 열립니다.`n도메인 가입·탈퇴 완료 후 Windows 팝업에서 [Restart Now]를 눌러 재시작하세요."
$lblDomInfo2.ForeColor = [System.Drawing.Color]::DarkSlateGray
$grpDomain.Controls.Add($lblDomInfo2)

$btnOpenDomainDlg = New-ApplyButton 15 77 570 "Computer Name/Domain Changes 열기  (도메인 가입 / 탈퇴)"
$grpDomain.Controls.Add($btnOpenDomainDlg)

# Placeholder (PC 이름 입력란)
Set-Placeholder $txtPcName "예: SERVER-01"

# 안내 / 결과 / 버튼 / 로그
$lblDomNote = New-StatusLabel 15 320 600 "※ PC 이름 변경은 [설정 적용] 버튼을 사용하세요. 도메인 가입/탈퇴는 위 버튼을 사용하세요."
$lblDomNote.ForeColor = [System.Drawing.Color]::DarkSlateGray
$tPc.Controls.Add($lblDomNote)

$lblPcResult = New-StatusLabel 15 352 600 "PC 이름을 입력한 뒤 [설정 적용]을 누르세요."
$lblPcResult.Font      = New-Object System.Drawing.Font("맑은 고딕",10,[System.Drawing.FontStyle]::Bold)
$lblPcResult.ForeColor = $CLR_NEUTRAL
$tPc.Controls.Add($lblPcResult)

$btnPcApply   = New-ApplyButton 15  390 190 "설정 적용 (PC 이름)"
$btnPcApply.Font = New-Object System.Drawing.Font("맑은 고딕",9,[System.Drawing.FontStyle]::Bold)
$btnPcRefresh = New-Object System.Windows.Forms.Button; $btnPcRefresh.Text="현재 상태 새로고침"; $btnPcRefresh.Location=New-Object System.Drawing.Point(210,390); $btnPcRefresh.Size=New-Object System.Drawing.Size(195,38)
$btnPcCpl     = New-Object System.Windows.Forms.Button; $btnPcCpl.Text="설정 보기"; $btnPcCpl.Location=New-Object System.Drawing.Point(410,390); $btnPcCpl.Size=New-Object System.Drawing.Size(195,38)
$tPc.Controls.Add($btnPcApply); $tPc.Controls.Add($btnPcRefresh); $tPc.Controls.Add($btnPcCpl)

$grpPcLog = New-Object System.Windows.Forms.GroupBox
$grpPcLog.Text = "실행 로그"; $grpPcLog.Location = New-Object System.Drawing.Point(15,438); $grpPcLog.Size = New-Object System.Drawing.Size(600,150)
$tPc.Controls.Add($grpPcLog)
$txtPcLog = New-LogBox 10 20 580 120
$grpPcLog.Controls.Add($txtPcLog)
$grpPcLog.Controls.Add($txtPcLog)

function Write-PcLog($msg, $lvl = "INFO") { Write-Log $txtPcLog $msg $lvl }

function Update-PcStatus {
    try {
        $cs = Get-WmiObject Win32_ComputerSystem -ErrorAction Stop
        $lblPcName.Text      = $cs.Name;   $lblPcName.ForeColor  = $CLR_CURRENT
        $lblDomain.Text      = $cs.Domain; $lblDomain.ForeColor  = $CLR_CURRENT
        $lblJoin.Text        = if ($cs.PartOfDomain) { "도메인 가입 중" } else { "미가입 (워크그룹)" }
        $lblJoin.ForeColor   = if ($cs.PartOfDomain) { $CLR_SUCCESS } else { $CLR_CURRENT }
        # 현재 도메인 가입 상태에 따라 라디오 기본값 안내
        Write-PcLog "PC이름=$($cs.Name) / 도메인=$($cs.Domain) / 가입=$($cs.PartOfDomain)"
    }
    catch { Write-PcLog "PC 정보 조회 실패: $_" "ERROR" }
}

function Request-Reboot {
    param([string]$Reason = "설정 변경")
    $scriptPath = if ($PSCommandPath) { $PSCommandPath } else { $MyInvocation.ScriptName }
    $task = "WindowsSetupToolAutoStart"

    # 재부팅 후 자동 재시작을 작업 스케줄러에 등록
    try {
        Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
        $a = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-ExecutionPolicy Bypass -WindowStyle Normal -File `"$scriptPath`""
        $t = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
        $p = New-ScheduledTaskPrincipal -UserId $env:USERNAME -RunLevel Highest -LogonType Interactive
        $s = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 0)
        Register-ScheduledTask -TaskName $task -Action $a -Trigger $t -Principal $p -Settings $s -Force -ErrorAction Stop | Out-Null
        Write-PcLog "재부팅 후 자동 재시작 등록 완료 (작업 스케줄러, 관리자 권한)"
    }
    catch { Write-PcLog "자동 재시작 등록 실패 (재부팅은 계속 진행됩니다): $_" "WARN" }

    # Windows 네이티브 재시작 확인 다이얼로그
    $ans = [System.Windows.Forms.MessageBox]::Show(
        "$Reason 완료.`n변경 사항 적용을 위해 재부팅이 필요합니다.`n`n지금 재부팅하시겠습니까?",
        "재부팅 필요",
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Question
    )
    if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
        Write-PcLog "60초 후 재부팅됩니다. 작업을 저장해 주세요."
        # Windows 네이티브 shutdown 명령 (작업 표시줄에 Windows 표준 재시작 알림 표시)
        & "$env:SystemRoot\System32\shutdown.exe" /r /t 60 /c "$Reason 완료. 60초 후 재부팅합니다."
        [System.Windows.Forms.MessageBox]::Show(
            "60초 후 재부팅됩니다.`n저장하지 않은 작업을 마무리해 주세요.`n`n(취소하려면 명령 프롬프트에서 'shutdown /a' 입력)",
            "재부팅 예약됨",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Information
        ) | Out-Null
    }
    else {
        Write-PcLog "재부팅 취소. 변경 사항은 다음 재부팅 시 적용됩니다." "WARN"
        Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
    }
}

$btnOpenDomainDlg.Add_Click({
    Write-PcLog "Windows Computer Name/Domain Changes 창을 엽니다..."
    Write-PcLog "도메인 가입 또는 워크그룹 복귀 후 Windows 팝업에서 [Restart Now]를 눌러 재시작하세요." "INFO"
    try {
        Start-Process "SystemPropertiesComputerName.exe"
    }
    catch {
        Write-PcLog "기본 실행 실패. sysdm.cpl로 대체 실행..." "WARN"
        try { Start-Process "control.exe" "sysdm.cpl,,1" }
        catch { Write-PcLog "실행 실패: $_" "ERROR" }
    }
})

$btnPcRefresh.Add_Click({ Write-PcLog "현재 상태를 새로고침합니다..."; Update-PcStatus })

$btnPcCpl.Add_Click({
    Write-PcLog "시스템 속성 화면을 엽니다..."
    try { Start-Process "control.exe" "sysdm.cpl,,1" }
    catch { Write-PcLog "실행 실패: $_" "ERROR" }
})

$btnOpenDomainDlg.Add_Click({
    Write-PcLog "Windows Computer Name/Domain Changes 창을 엽니다..."
    Write-PcLog "도메인 가입 또는 워크그룹 복귀 후 Windows 팝업에서 [Restart Now]를 눌러 재시작하세요." "INFO"
    try {
        Start-Process "SystemPropertiesComputerName.exe"
    }
    catch {
        Write-PcLog "기본 실행 실패. sysdm.cpl로 대체 실행..." "WARN"
        try { Start-Process "control.exe" "sysdm.cpl,,1" }
        catch { Write-PcLog "실행 실패: $_" "ERROR" }
    }
})

$btnPcApply.Add_Click({
    $btnPcApply.Enabled = $false; $lblPcResult.Text = "적용 중..."; $lblPcResult.ForeColor = [System.Drawing.Color]::DarkOrange; $form.Refresh()
    $errs = @(); $needReboot = $false; $reason = "PC 이름 변경"
    $newName = Get-PH $txtPcName
    Write-PcLog "===== PC 이름 변경 시작 ====="

    if ($newName) {
        if ($newName -notmatch '^[a-zA-Z0-9][a-zA-Z0-9\-]{0,13}[a-zA-Z0-9]$' -and $newName.Length -gt 1) {
            $errs += "PC 이름 형식 오류 (영문/숫자/하이픈, 최대 15자)"; Write-PcLog "PC 이름 형식 오류: '$newName'" "ERROR"
        }
        elseif ($newName -eq $env:COMPUTERNAME) { Write-PcLog "현재 이름과 동일합니다. 변경을 건너뜁니다." "WARN" }
        else {
            try {
                Rename-Computer -NewName $newName -Force -ErrorAction Stop
                Write-PcLog "PC 이름 변경 예약: '$($env:COMPUTERNAME)' → '$newName' (재부팅 후 적용)" "SUCCESS"
                $needReboot = $true
            }
            catch { Write-PcLog "PC 이름 변경 실패: $_" "ERROR"; $errs += "PC 이름 변경 실패" }
        }
    }
    else { Write-PcLog "새 PC 이름이 입력되지 않았습니다." "WARN" }

    $lblPcResult.Text     = if ($errs.Count -eq 0) { if ($needReboot) { "성공: PC 이름 변경 완료. 재부팅 후 반영됩니다." } else { "완료: 변경 사항 없음." } } else { "실패: $($errs -join ', ')" }
    $lblPcResult.ForeColor = if ($errs.Count -eq 0) { $CLR_SUCCESS } else { $CLR_FAIL }
    Write-PcLog "===== 적용 종료 ====="
    $btnPcApply.Enabled = $true
    Update-PcStatus
    if ($needReboot) { Request-Reboot -Reason $reason }
})

# ============================================================
# ==================== Tab 6: Screen Saver ====================
# ============================================================
$SCR_PATH = "HKCU:\Control Panel\Desktop"
$ScrTimeoutOptions = $TimeoutOptions | Where-Object { $_.Minutes -gt 0 }

$ScrTypeMap = @{
    'scrnsave.scr'         = 'Blank (빈 화면)'
    'Bubbles.scr'          = 'Bubbles (거품)'
    'Mystify.scr'          = 'Mystify'
    'Ribbons.scr'          = 'Ribbons'
    'PhotoScreensaver.scr' = 'Photos (사진 슬라이드쇼)'
    'ssText3d.scr'         = '3D Text'
    'ssmarque.scr'         = 'Marquee (텍스트 이동)'
    'ssmypics.scr'         = 'My Pictures Slideshow'
}

function Get-ScreenSaverList {
    # System32의 .scr을 실시간 스캔 - 실제 PC에 존재하는 화면 보호기만 노출 (하드코딩 시 존재하지 않는 파일을 선택하게 되어 동작 안 함 버그 재현)
    $sysDir = Join-Path $env:SystemRoot "System32"
    try { $files = Get-ChildItem -Path $sysDir -Filter "*.scr" -File -ErrorAction Stop }
    catch { return @() }
    if (-not $files -or $files.Count -eq 0) { return @() }
    $list = foreach ($f in $files) {
        $label = $ScrTypeMap[$f.Name]
        if (-not $label) { $label = [System.IO.Path]::GetFileNameWithoutExtension($f.Name) }
        [PSCustomObject]@{ Label = $label; FileName = $f.Name; FullPath = $f.FullName }
    }
    return @($list | Sort-Object Label)
}
$ScrTypeOptions = Get-ScreenSaverList

function Get-ScreenSaverInfo {
    try {
        $active  = (Get-ItemProperty $SCR_PATH "ScreenSaveActive"    -ErrorAction SilentlyContinue).ScreenSaveActive
        $timeout = (Get-ItemProperty $SCR_PATH "ScreenSaveTimeOut"   -ErrorAction SilentlyContinue).ScreenSaveTimeOut
        $secure  = (Get-ItemProperty $SCR_PATH "ScreenSaverIsSecure" -ErrorAction SilentlyContinue).ScreenSaverIsSecure
        $scrPath = (Get-ItemProperty $SCR_PATH "SCRNSAVE.EXE"        -ErrorAction SilentlyContinue).'SCRNSAVE.EXE'
        return [PSCustomObject]@{
            Active  = if ($active)  { $active }       else { "0" }
            Timeout = if ($timeout) { [int]$timeout } else { 0 }
            Secure  = if ($secure)  { $secure }       else { "0" }
            ScrPath = if ($scrPath) { $scrPath }      else { "" }
        }
    }
    catch { return $null }
}

function Get-ScrTypeLabel($Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    $match = $ScrTypeOptions | Where-Object { $_.FullPath -eq $Path } | Select-Object -First 1
    if ($match) { return $match.Label }
    return [System.IO.Path]::GetFileName($Path)
}

$tScr.Controls.Add((New-StatusLabel 15 15 600 "화면 보호기 종류 / 사용 여부 / 대기 시간 / 재개 시 암호 요구를 설정합니다." $true))

$grpScrSel = New-Object System.Windows.Forms.GroupBox
$grpScrSel.Text = "설정 값 선택"; $grpScrSel.Location = New-Object System.Drawing.Point(15,45); $grpScrSel.Size = New-Object System.Drawing.Size(600,170)
$tScr.Controls.Add($grpScrSel)

$grpScrSel.Controls.Add((New-StatusLabel 15 25 150 "사용 여부"))
$chkScrActive = New-Object System.Windows.Forms.CheckBox
$chkScrActive.Text = "화면 보호기 사용"; $chkScrActive.Location = New-Object System.Drawing.Point(175,23); $chkScrActive.Size = New-Object System.Drawing.Size(200,24); $chkScrActive.Checked = $true
$grpScrSel.Controls.Add($chkScrActive)

$grpScrSel.Controls.Add((New-StatusLabel 15 60 150 "화면 보호기 종류"))
$cmbScrType = New-Object System.Windows.Forms.ComboBox
$cmbScrType.Location = New-Object System.Drawing.Point(175,57); $cmbScrType.Size = New-Object System.Drawing.Size(300,24); $cmbScrType.DropDownStyle = "DropDownList"
if ($ScrTypeOptions.Count -gt 0) {
    $ScrTypeOptions | ForEach-Object { [void]$cmbScrType.Items.Add($_.Label) }
    $defaultIdx = [array]::IndexOf($ScrTypeOptions.FileName, 'Bubbles.scr')
    if ($defaultIdx -lt 0) { $defaultIdx = 0 }
    $cmbScrType.SelectedIndex = $defaultIdx
}
else {
    [void]$cmbScrType.Items.Add("사용 가능한 화면 보호기 없음")
    $cmbScrType.SelectedIndex = 0
}
$grpScrSel.Controls.Add($cmbScrType)

$grpScrSel.Controls.Add((New-StatusLabel 15 95 150 "대기 시간"))
$cmbScrTimeout = New-Object System.Windows.Forms.ComboBox
$cmbScrTimeout.Location = New-Object System.Drawing.Point(175,92); $cmbScrTimeout.Size = New-Object System.Drawing.Size(150,24); $cmbScrTimeout.DropDownStyle = "DropDownList"
$ScrTimeoutOptions | ForEach-Object { [void]$cmbScrTimeout.Items.Add($_.Label) }
$cmbScrTimeout.SelectedIndex = [array]::IndexOf($ScrTimeoutOptions.Label, "10 분")
$grpScrSel.Controls.Add($cmbScrTimeout)

$grpScrSel.Controls.Add((New-StatusLabel 15 130 155 "재개 시 암호 요구"))
$chkScrSecure = New-Object System.Windows.Forms.CheckBox
$chkScrSecure.Text = "다시 시작할 때 로그온 화면 표시"; $chkScrSecure.Location = New-Object System.Drawing.Point(175,128); $chkScrSecure.Size = New-Object System.Drawing.Size(350,24); $chkScrSecure.Checked = $false
$grpScrSel.Controls.Add($chkScrSecure)

function Update-ScrControlsEnabled {
    $cmbScrTimeout.Enabled = $chkScrActive.Checked
    $cmbScrType.Enabled    = $chkScrActive.Checked
}
$chkScrActive.Add_CheckedChanged({ Update-ScrControlsEnabled })
Update-ScrControlsEnabled

$grpScrCur = New-Object System.Windows.Forms.GroupBox
$grpScrCur.Text = "현재 값"; $grpScrCur.Location = New-Object System.Drawing.Point(15,225); $grpScrCur.Size = New-Object System.Drawing.Size(600,125)
$tScr.Controls.Add($grpScrCur)
$grpScrCur.Controls.Add((New-StatusLabel 15 20 150 "사용 여부"))
$lblScrActiveCur  = New-StatusLabel 175 20 405 "-"; $grpScrCur.Controls.Add($lblScrActiveCur)
$grpScrCur.Controls.Add((New-StatusLabel 15 45 150 "화면 보호기 종류"))
$lblScrTypeCur    = New-StatusLabel 175 45 405 "-"; $grpScrCur.Controls.Add($lblScrTypeCur)
$grpScrCur.Controls.Add((New-StatusLabel 15 70 150 "대기 시간"))
$lblScrTimeoutCur = New-StatusLabel 175 70 405 "-"; $grpScrCur.Controls.Add($lblScrTimeoutCur)
$grpScrCur.Controls.Add((New-StatusLabel 15 95 150 "재개 시 암호 요구"))
$lblScrSecureCur  = New-StatusLabel 175 95 405 "-"; $grpScrCur.Controls.Add($lblScrSecureCur)

$lblScrResult = New-StatusLabel 15 360 600 "값을 선택한 뒤 [설정 적용]을 누르세요." $true
$lblScrResult.ForeColor = $CLR_NEUTRAL
$tScr.Controls.Add($lblScrResult)

$btnScrApply   = New-ApplyButton 15  395 190 "설정 적용"
$btnScrRefresh = New-Object System.Windows.Forms.Button; $btnScrRefresh.Text="현재 상태 새로고침"; $btnScrRefresh.Location=New-Object System.Drawing.Point(210,395); $btnScrRefresh.Size=New-Object System.Drawing.Size(190,38)
$btnScrCpl     = New-Object System.Windows.Forms.Button; $btnScrCpl.Text="설정 보기"; $btnScrCpl.Location=New-Object System.Drawing.Point(405,395); $btnScrCpl.Size=New-Object System.Drawing.Size(190,38)
$tScr.Controls.Add($btnScrApply); $tScr.Controls.Add($btnScrRefresh); $tScr.Controls.Add($btnScrCpl)

$grpScrLog = New-Object System.Windows.Forms.GroupBox
$grpScrLog.Text = "실행 로그"; $grpScrLog.Location = New-Object System.Drawing.Point(15,445); $grpScrLog.Size = New-Object System.Drawing.Size(600,150)
$tScr.Controls.Add($grpScrLog)
$txtScrLog = New-LogBox 10 20 580 120
$grpScrLog.Controls.Add($txtScrLog)

function Write-ScrLog($msg, $lvl = "INFO") { Write-Log $txtScrLog $msg $lvl }

if ($ScrTypeOptions.Count -eq 0) {
    Write-ScrLog "System32 폴더에서 사용 가능한 .scr 화면 보호기 파일을 찾지 못했습니다. 화면 보호기를 활성화할 수 없습니다." "WARN"
    $chkScrActive.Checked = $false
    $chkScrActive.Enabled = $false
    $cmbScrType.Enabled   = $false
    $btnScrApply.Enabled  = $false
}

function Update-ScrStatus {
    $info = Get-ScreenSaverInfo
    if ($info) {
        $lblScrActiveCur.Text  = if ($info.Active -eq "1") { "사용" } else { "사용 안 함" }
        $typeLabel = Get-ScrTypeLabel $info.ScrPath
        $lblScrTypeCur.Text    = if ($typeLabel) { $typeLabel } else { "확인 불가" }
        $lblScrTimeoutCur.Text = Format-SecondsLabel $info.Timeout
        $lblScrSecureCur.Text  = if ($info.Secure -eq "1") { "암호 요구" } else { "암호 요구 안 함" }
    }
    else {
        $lblScrActiveCur.Text = $lblScrTypeCur.Text = $lblScrTimeoutCur.Text = $lblScrSecureCur.Text = "확인 불가"
    }
    $lblScrActiveCur.ForeColor = $lblScrTypeCur.ForeColor = $lblScrTimeoutCur.ForeColor = $lblScrSecureCur.ForeColor = $CLR_CURRENT
    Write-ScrLog "조회: 사용=$($lblScrActiveCur.Text) / 종류=$($lblScrTypeCur.Text) / 대기시간=$($lblScrTimeoutCur.Text) / 암호=$($lblScrSecureCur.Text)"
    return $info
}

$btnScrRefresh.Add_Click({ Write-ScrLog "현재 상태를 새로고침합니다..."; Update-ScrStatus | Out-Null })

$btnScrCpl.Add_Click({
    try { Start-Process "control.exe" "desk.cpl,,1" }
    catch { Write-ScrLog "제어판 실행 실패: $_" "ERROR" }
})

$btnScrApply.Add_Click({
    $btnScrApply.Enabled = $false; $lblScrResult.Text = "설정 적용 중..."; $lblScrResult.ForeColor = [System.Drawing.Color]::DarkOrange; $form.Refresh()

    $activeVal  = if ($chkScrActive.Checked) { "1" } else { "0" }
    $selType    = $ScrTypeOptions[$cmbScrType.SelectedIndex]
    $timeoutMin = $ScrTimeoutOptions[$cmbScrTimeout.SelectedIndex].Minutes
    $timeoutSec = $timeoutMin * 60
    $secureVal  = if ($chkScrSecure.Checked) { "1" } else { "0" }

    Write-ScrLog "===== 설정 적용 시작 (사용=$activeVal, 종류=$($selType.Label), 대기=$timeoutMin 분, 암호=$secureVal) ====="
    try {
        if (-not (Test-Path $SCR_PATH)) { New-Item $SCR_PATH -Force | Out-Null }
        Set-ItemProperty $SCR_PATH "ScreenSaveActive"    $activeVal    -Type String -ErrorAction Stop
        Set-ItemProperty $SCR_PATH "ScreenSaveTimeOut"   "$timeoutSec" -Type String -ErrorAction Stop
        Set-ItemProperty $SCR_PATH "ScreenSaverIsSecure" $secureVal    -Type String -ErrorAction Stop
        if ($chkScrActive.Checked -and $selType) {
            Set-ItemProperty $SCR_PATH "SCRNSAVE.EXE" $selType.FullPath -Type String -ErrorAction Stop
            Write-ScrLog "SCRNSAVE.EXE = $($selType.FullPath) 설정"
        }
        else {
            Write-ScrLog "화면 보호기 사용 안 함 - SCRNSAVE.EXE 값은 변경하지 않음"
        }
        Write-ScrLog "레지스트리 설정 완료"
    }
    catch { Write-ScrLog "레지스트리 설정 실패: $_" "ERROR" }

    $after  = Update-ScrStatus
    $typeOk = if ($chkScrActive.Checked -and $selType) { $after -and ($after.ScrPath -eq $selType.FullPath) } else { $true }
    $ok = $after -and ($after.Active -eq $activeVal) -and $typeOk -and ($after.Timeout -eq $timeoutSec) -and ($after.Secure -eq $secureVal)
    $lblScrActiveCur.ForeColor = $lblScrTypeCur.ForeColor = $lblScrTimeoutCur.ForeColor = $lblScrSecureCur.ForeColor = if ($ok) { $CLR_SUCCESS } else { $CLR_FAIL }
    $lblScrResult.Text = if ($ok) { "성공: 화면 보호기 설정이 적용되었습니다." } else { "실패: 설정이 적용되지 않았습니다. 로그를 확인하세요." }
    $lblScrResult.ForeColor = if ($ok) { $CLR_SUCCESS } else { $CLR_FAIL }
    Write-ScrLog "===== 설정 적용 종료 ====="
    $btnScrApply.Enabled = $true
})

# ============================================================
# 8. 폼 로드 초기화
# ============================================================
$form.Add_Shown({
    # 재부팅 후 자동 실행된 경우 스케줄 태스크 제거
    $task = "WindowsSetupToolAutoStart"
    if (Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
        Write-PcLog "재부팅 후 자동 재시작 태스크를 제거했습니다."
    }
    Write-PwrLog "프로그램 시작. 전원 설정을 조회합니다..."
    if ($script:PowerPlanFallbackUsed) { Write-PwrLog "전원 계획 자동 조회 실패 - 기본값(Balanced/High performance) 사용" "WARN" }
    Update-PowerStatus
    Write-RegLog "프로그램 시작. Region 설정을 조회합니다..."
    Update-RegionStatus | Out-Null
    Write-UacLog "프로그램 시작. UAC 설정을 조회합니다..."
    Update-UacStatus | Out-Null
    Write-NetLog "프로그램 시작. NIC 목록을 조회합니다..."
    Update-NicList
    Write-PcLog "프로그램 시작. PC 정보를 조회합니다..."
    Update-PcStatus
    Write-ScrLog "프로그램 시작. 화면 보호기 설정을 조회합니다..."
    Update-ScrStatus | Out-Null
})

[void]$form.ShowDialog()
