# Dot-source before Flutter, ADB or Gradle commands. Changes this process only.
$dayoraJdk = [Environment]::GetEnvironmentVariable('JAVA_HOME', 'User')
$dayoraSdk = [Environment]::GetEnvironmentVariable('ANDROID_HOME', 'User')
$dayoraUserPath = [Environment]::GetEnvironmentVariable('Path', 'User') -split ';'
$dayoraFlutterBin = $dayoraUserPath | Where-Object {
    $_ -and (Test-Path -LiteralPath (Join-Path $_ 'flutter.bat'))
} | Select-Object -First 1

if (!$dayoraJdk -or !$dayoraSdk -or !$dayoraFlutterBin) {
    throw 'Dayora needs user JAVA_HOME, ANDROID_HOME and Flutter bin on user PATH.'
}
$dayoraBins = @(
    (Join-Path $dayoraJdk 'bin'),
    $dayoraFlutterBin,
    (Join-Path $dayoraSdk 'platform-tools'),
    (Join-Path $dayoraSdk 'cmdline-tools/latest/bin')
)
foreach ($dayoraBin in $dayoraBins) {
    if (!(Test-Path -LiteralPath $dayoraBin -PathType Container)) {
        throw "Required tool directory is unavailable: $dayoraBin"
    }
}
$env:JAVA_HOME = $dayoraJdk
$env:ANDROID_HOME = $dayoraSdk
$env:Path = (@($dayoraBins) + @($env:Path -split ';' | Where-Object {
    $_.TrimEnd('\') -notin $dayoraBins
})) -join ';'
