# WinAuto_Config

Windows 설정 자동화 GUI 도구. 신규 PC/서버를 셋업할 때마다 반복되는 Windows 설정(전원, 지역, UAC, 네트워크, PC 이름/도메인)을 하나의 GUI에서 조회하고 일괄 적용할 수 있도록 만든 관리자용 유틸리티입니다.

단일 PowerShell 스크립트(`Set-WindowsConfig-GUI.ps1`)만으로 구현되어 있으며, 별도의 빌드 시스템이나 패키지 매니저, 외부 의존성이 없습니다.

## 주요 기능

Windows Forms 기반 탭 UI로 구성되어 있으며, 각 탭은 "현재 상태 조회 → 값 변경 → 적용 → 재조회로 검증" 흐름을 동일하게 따릅니다.

- **Power Option**
  - Sleep after / Turn off display after 시간을 Balanced·High performance 전원 계획에 동시 적용
- **Region**
  - Time Zone / Region(Location) / Format(Culture) 변경 (Format은 반영을 위해 로그오프/재로그인 필요)
- **UAC**
  - 사용자 계정 컨트롤을 Never notify로 고정 적용
- **Network**
  - NIC 목록 조회(이름, IP, Speed, MAC 등) 및 정렬
  - 어댑터 이름 변경, 고정 IP / DHCP 전환, Speed & Duplex 설정
- **PC Name / Domain**
  - PC 이름 변경(NetBIOS 형식 검증 후 적용, 재부팅 필요)
  - 도메인 가입/탈퇴는 Windows 기본 대화상자(`SystemPropertiesComputerName.exe`)를 호출해 위임

적용된 값은 재조회를 거쳐 기대값과 일치하는지 검증하며, 상태 라벨 색상으로 결과를 표시합니다.

| 색상 | 의미 |
|---|---|
| 파랑 | 현재 조회된 값 |
| 초록 | 적용 성공(검증 완료) |
| 빨강 | 적용 실패 |
| 회색 | 대기 상태 |

## 요구 사항

- Windows 10 또는 Windows Server 2016 이상
- 관리자 권한(Administrator) 필수 — 관리자가 아니면 실행 시 오류 메시지 후 즉시 종료됩니다.

## 실행 방법

### 더블클릭 실행 (권장)

`Run-WindowsSetup.bat`을 더블클릭하면 UAC 상승 요청 후 PowerShell 창을 숨긴 채 GUI가 백그라운드에서 실행됩니다.

### 직접 실행

관리자 권한으로 연 PowerShell에서:

```powershell
powershell -ExecutionPolicy Bypass -File .\Set-WindowsConfig-GUI.ps1
```

## 재부팅이 필요한 변경

PC 이름 변경 등 재부팅이 필요한 설정을 적용하면, 재부팅 후에도 이 도구가 관리자 권한으로 자동 재실행되도록 작업 스케줄러에 `WindowsSetupToolAutoStart` 태스크를 등록한 뒤 60초 후 재부팅을 예약합니다. 도구가 정상적으로 다시 시작되면 해당 예약 작업은 자동으로 정리됩니다.

## 파일 구성

| 파일 | 설명 |
|---|---|
| `Set-WindowsConfig-GUI.ps1` | GUI 및 전체 로직이 담긴 메인 스크립트 |
| `Run-WindowsSetup.bat` | 관리자 권한 상승 후 GUI를 백그라운드로 실행하는 런처 |
| `CLAUDE.md` | 코드 구조 및 개발 가이드 문서 |

## 문법 검증

별도의 빌드/lint/test 명령은 없으며, 문법 검증이 필요할 경우 PowerShell 파서로 점검합니다.

```powershell
powershell -NoProfile -Command "[System.Management.Automation.PSParser]::Tokenize((Get-Content -Raw .\Set-WindowsConfig-GUI.ps1), [ref]$null) | Out-Null"
```
