@echo off
rem Пересобрать лаунчер после правок в Core.cs Ui.cs
chcp 65001 >nul
setlocal enabledelayedexpansion
set RES=
for %%f in (loadscreens\*.jpg) do set RES=!RES! /resource:%%f,ls_%%~nxf
rem шрифт и пакет FPS вшиваются в exe (Home.cs)
for %%f in (..\fonts\*) do set RES=!RES! /resource:%%f,home/fonts/%%~nxf
for %%f in (..\fps\*) do set RES=!RES! /resource:%%f,home/fps/%%~nxf
set CSC=%WINDIR%\Microsoft.NET\Framework\v4.0.30319\csc.exe
"%CSC%" /nologo /codepage:65001 /target:winexe /platform:x86 /optimize+ /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll /r:System.Web.Extensions.dll /win32icon:bastion.ico /resource:logo-banner.png,logo-banner.png /resource:logo-shield.png,logo-shield.png !RES! /out:..\BastionLauncher.exe Core.cs Ui.cs Installer.cs Updater.cs ClientPack.cs WorldTextures.cs UiPack.cs LoadScreens.cs Home.cs Secrets.cs
if errorlevel 1 (echo ОШИБКА сборки) else (echo Готово: BastionLauncher.exe пересобран)
pause
