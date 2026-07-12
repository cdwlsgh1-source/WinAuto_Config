# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

Windows 설정 자동화 GUI 도구. 단일 PowerShell 스크립트(`Set-WindowsConfig-GUI.ps1`)로 구현된 Windows Forms 기반 관리자용 유틸리티로, 신규 PC/서버 셋업 시 반복되는 Windows 설정(전원, 지역, UAC, 네트워크, PC 이름/도메인)을 GUI에서 일괄 적용한다. 빌드 시스템, 패키지 매니저, 테스트 프레임워크가 없는 순수 스크립트 프로젝트다.

## Running the tool

- 더블클릭 실행: `Run-WindowsSetup.bat` — UAC 상승 요청 후 PowerShell 창을 숨긴 채 GUI를 백그라운드로 띄운다.
- 직접 실행(관리자 PowerShell에서): `powershell -ExecutionPolicy Bypass -File .\Set-WindowsConfig-GUI.ps1`
- 스크립트는 시작 시 관리자 권한을 확인하며, 관리자가 아니면 오류 메시지를 띄우고 즉시 종료한다(`$principal.IsInRole(...Administrator)` 체크, 파일 최상단).
- 별도 빌드/lint/test 명령은 없다. 문법 검증이 필요하면 PowerShell 파서로 점검한다: `powershell -NoProfile -Command "[System.Management.Automation.PSParser]::Tokenize((Get-Content -Raw .\Set-WindowsConfig-GUI.ps1), [ref]$null) | Out-Null"`

## Architecture

`Set-WindowsConfig-GUI.ps1`는 번호가 매겨진 섹션 주석(`# === N. ... ===`)으로 나뉜 단일 파일이며, 위에서 아래로 다음 순서로 구성된다:

1. **어셈블리 로드 / 관리자 권한 확인** — `System.Windows.Forms`, `System.Drawing` 로드 후 즉시 관리자 권한 게이트.
2. **공통 헬퍼** — 색상 상수(`$CLR_CURRENT/SUCCESS/FAIL/NEUTRAL`)와 `New-StatusLabel`, `New-ApplyButton`, `New-LogBox`, `Write-Log` 등 UI 위젯 팩토리 함수. 모든 탭이 이 헬퍼를 재사용한다.
3. **탭별 상수/헬퍼 함수 블록** (Power → Region → UAC → Network 순으로 파일에 등장) — 각 탭이 사용할 GUID, 레지스트리 경로, 옵션 목록(`$TimeoutOptions`, `$TzOptions` 등)과 상태 조회 함수(`Get-PowerRegValue`, `Get-CurrentTz`, `Get-UacInfo`, `Get-NicList` 등)를 정의.
4. **메인 폼/탭 컨트롤 생성** (`# 7. 메인 폼 / 탭 컨트롤`) — `$form`, `$tab`(TabControl)을 만들고 `New-Tab`으로 5개 탭(`tPower`, `tRegion`, `tUac`, `tNet`, `tPc`)을 생성.
5. **탭 5개, 각각 동일한 패턴을 따름**:
   - 현재 값 조회 함수(`Update-*Status`) — 레지스트리/CIM/cmdlet에서 현재 값을 읽어 파란색(`$CLR_CURRENT`)으로 라벨에 표시.
   - `[설정 적용]` 버튼 클릭 핸들러 — 값을 적용 → 재조회 → 기대값과 비교해 라벨을 초록(성공)/빨강(실패)으로 갱신 → 전용 로그 박스(`Write-*Log`)에 타임스탬프 로그 기록.
   - `[현재 상태 새로고침]`, `[설정 보기]`(관련 제어판/cpl 실행) 보조 버튼.
   - 탭별 전용 로그 함수: `Write-PwrLog`, `Write-RegLog`, `Write-UacLog`, `Write-NetLog`, `Write-PcLog`.
6. **폼 로드 초기화** (`$form.Add_Shown`) — 모든 탭의 `Update-*Status`를 한 번씩 호출해 초기 상태를 표시하고, 재부팅 후 자동 재시작용으로 등록했던 예약 작업(`WindowsSetupToolAutoStart`)이 남아있으면 정리한다.

### 탭별 핵심 로직 참고

- **Power Option**: `powercfg.exe`를 GUID 기반 서브커맨드(`/setacvalueindex`, `/setdcvalueindex`)와 `/change monitor-timeout-*`를 혼용해 적용하며, 적용 전 활성 전원 계획을 백업했다가 마지막에 복원한다(`/setactive`). 현재 값은 `powercfg /query` 대신 레지스트리(`HKLM:\...\PowerSchemes\<planGuid>\<subGroup>\<setting>`)를 직접 읽어 조회하고, 실패 시에만 `powercfg /query`로 폴백한다.
- **Region**: `Set-TimeZone`/`Set-WinHomeLocation`/`Set-Culture`를 각각 독립적으로 시도하고 부분 성공을 허용한다. Format(Culture) 변경은 명령은 성공해도 실제 반영에는 로그오프/재로그인이 필요함을 로그에 명시하며, `[탐색기 재시작]` 버튼으로 즉시 확인 가능하게 한다.
- **UAC**: 레지스트리(`HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System`)의 `ConsentPromptBehaviorAdmin`/`PromptOnSecureDesktop` 값을 직접 조작. `Never notify`(0/0) 고정 적용이며, GPO가 강제 적용 중이면 실패 원인으로 안내 로그를 남긴다.
- **Network**: `Get-NetAdapter`/`Get-NetIPConfiguration` 등으로 NIC 목록을 ListView에 표시(커스텀 `ListViewColumnSorter` C# 타입으로 컬럼 정렬 지원). 어댑터 선택 시 `$script:SavedIpSettings`에 원본 IP/마스크/게이트웨이/DNS를 저장해 DHCP↔고정IP 라디오 전환 시 값을 복원한다. `[전체 설정 적용]`은 이름 변경 → IP/DNS 설정 → Speed/Duplex 설정을 순서대로 처리하고 각 단계 실패를 개별 수집해 보고한다.
- **PC Name / Domain**: PC 이름 변경(`Rename-Computer`)은 정규식(`^[a-zA-Z0-9][a-zA-Z0-9\-]{0,13}[a-zA-Z0-9]$`)으로 NetBIOS 이름 형식을 검증한 뒤 적용하며 재부팅이 필요하다. 도메인 가입/탈퇴는 자체 구현하지 않고 Windows 네이티브 `SystemPropertiesComputerName.exe`(실패 시 `sysdm.cpl,,1`)를 띄워 사용자가 직접 처리하도록 위임한다. 재부팅이 필요한 변경 후에는 `Request-Reboot` 함수가 작업 스케줄러에 `WindowsSetupToolAutoStart` 태스크(로그온 시 이 스크립트를 관리자 권한으로 재실행)를 등록한 뒤 `shutdown.exe /r /t 60`으로 재부팅을 예약한다.

### 코드를 수정할 때 지켜야 할 패턴

- 새 설정 항목을 추가할 때는 기존 탭의 3-파트 패턴(조회 함수 `Get-*`/`Update-*Status` → 적용 버튼 핸들러 → 전용 로그 함수)을 그대로 따른다.
- 상태 라벨 색상 규약을 유지한다: 파랑(`$CLR_CURRENT`)=조회된 현재 값, 초록(`$CLR_SUCCESS`)=적용 검증 성공, 빨강(`$CLR_FAIL`)=적용 검증 실패, 회색(`$CLR_NEUTRAL`)=대기 상태.
- 값을 "적용"만 하고 끝내지 않는다 — 적용 후 반드시 재조회하여 기대값과 비교하는 검증 단계를 거쳐 라벨/로그에 성공·실패를 명시적으로 반영한다(모든 탭의 `Add_Click` 핸들러 공통 패턴).
- 좌표는 절대 픽셀 위치(`New-Object System.Drawing.Point/Size`)로 하드코딩되어 있으므로, 컨트롤을 추가/삭제할 때 같은 탭 내 다른 컨트롤의 y좌표가 겹치지 않는지 확인한다.
- 재부팅이 필요한 변경(PC 이름 변경 등)은 `Request-Reboot`를 재사용해 일관된 사용자 확인/예약 흐름을 유지한다.
