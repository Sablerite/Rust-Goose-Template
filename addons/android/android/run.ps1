# Builds the Android app, installs it on the connected phone or emulator, and opens it.
$ErrorActionPreference = 'Stop'
if (-not $env:JAVA_HOME) { $env:JAVA_HOME = "$env:ProgramFiles\Android\Android Studio\jbr" }
if (-not $env:ANDROID_HOME) { $env:ANDROID_HOME = "$env:LOCALAPPDATA\Android\Sdk" }
& "$PSScriptRoot\gradlew.bat" -p $PSScriptRoot installDebug
if ($LASTEXITCODE) { exit $LASTEXITCODE }
$id = [regex]::Match((Get-Content "$PSScriptRoot\app\build.gradle.kts" -Raw), 'applicationId = "(.+?)"').Groups[1].Value
& "$env:ANDROID_HOME\platform-tools\adb.exe" shell am start -n "$id/com.example.app.MainActivity"
