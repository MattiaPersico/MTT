@echo off
rem Setup of the mtt_ArtificialVoiceTool remote engine (see avt_remote_setup.ps1).
rem Asks for administrator rights. Keep the remote and backend folders together.
rem Optional: AVT_Remote_Setup.bat -SeedVC (also requires Git on the PC).
rem Optional: AVT_Remote_Setup.bat -OpenVoice (CUDA 12.8; 4 GB of free VRAM).
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0avt_remote_setup.ps1" %*
