# Собирает переносимую (portable) версию для Windows без установки:
# dist\WaveRadio-<версия>-windows-portable.zip
# Распакуйте архив куда угодно и запустите wave_radio.exe.
#
# Нужны Flutter и Visual Studio с компонентом «Разработка классических
# приложений на C++». Один-единственный .exe Flutter не создаёт — рядом с
# exe лежат flutter_windows.dll, libmpv и папка data, поэтому это zip-архив.
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    throw 'Flutter не найден в PATH'
}
# Внешние команды не прерывают скрипт сами: без проверки в архив попала бы
# прошлая сборка.
function Assert-Ok([string]$What) {
    if ($LASTEXITCODE -ne 0) { throw "$What — ошибка (код $LASTEXITCODE)" }
}
$python = 'python', 'python3', 'py' |
    Where-Object { Get-Command $_ -ErrorAction SilentlyContinue } | Select-Object -First 1
if (-not $python) { throw 'Нужен Python 3 (для scripts/patch_platforms.py)' }

if (-not (Test-Path 'windows')) {
    flutter create --project-name wave_radio --org com.example --platforms=windows .
    Assert-Ok 'flutter create'
    Remove-Item 'test\widget_test.dart' -ErrorAction SilentlyContinue
}

$version = (Select-String -Path pubspec.yaml -Pattern '^version:\s*([0-9.]+)').Matches[0].Groups[1].Value

flutter pub get
Assert-Ok 'flutter pub get'
& $python scripts\patch_platforms.py
Assert-Ok 'patch_platforms.py'
flutter build windows --release
Assert-Ok 'flutter build'

$release = Get-ChildItem -Path 'build\windows' -Recurse -Directory -Filter 'Release' |
    Where-Object { Test-Path (Join-Path $_.FullName 'wave_radio.exe') } |
    Select-Object -First 1 -ExpandProperty FullName
if (-not $release) { throw 'Не найдена папка Release со сборкой' }

# Библиотеки среды выполнения C++ кладём рядом: так программа запустится
# и на чистой Windows без установки Visual C++ Redistributable.
foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
    $src = Join-Path $env:WINDIR "System32\$dll"
    if (Test-Path $src) { Copy-Item $src $release -Force }
}

New-Item -ItemType Directory -Force -Path 'dist' | Out-Null
$zip = "dist\WaveRadio-$version-windows-portable.zip"
if (Test-Path $zip) { Remove-Item $zip }
Compress-Archive -Path (Join-Path $release '*') -DestinationPath $zip

Write-Host ''
Write-Host "Готово: $zip"
