@echo off
cd /d "%~dp0"
set "GODOT=C:\Users\user\Downloads\新しいフォルダー (3)\Godot4\Godot_v4.8-stable_win64.exe"
if not exist "%GODOT%" set "GODOT=C:\Users\user\Downloads\新しいフォルダー (3)\Godot4\Godot_v4.8-stable_win64_console.exe"
start "" "%GODOT%" --path .
start "" "%GODOT%" --path .
