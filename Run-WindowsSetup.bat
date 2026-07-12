@echo off
:: Run-WindowsSetup.bat
:: 더블클릭 → UAC 요청 → PowerShell 창 숨김(백그라운드) 상태로 GUI 실행
powershell -WindowStyle Hidden -Command ^
    "Start-Process powershell -ArgumentList '-ExecutionPolicy Bypass -WindowStyle Hidden -File \"%~dp0Set-WindowsConfig-GUI.ps1\"' -Verb RunAs -WindowStyle Hidden"
