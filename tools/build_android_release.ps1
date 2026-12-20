$ErrorActionPreference = 'Stop'
Push-Location (Join-Path $PSScriptRoot '..')
try {
    flutter pub get
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    # Flutter can leave the debug-only integration-test plugin in the generated
    # registrant after an Android integration run. Release has no such plugin.
    $registry = Join-Path (Get-Location) 'android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java'
    if (Test-Path -LiteralPath $registry) {
        $source = [System.IO.File]::ReadAllText($registry)
        $pattern = '(?ms)\s*try\s*\{\s*flutterEngine\.getPlugins\(\)\.add\(new dev\.flutter\.plugins\.integration_test\.IntegrationTestPlugin\(\)\);\s*\}\s*catch\s*\(Exception e\)\s*\{\s*Log\.e\(TAG, "Error registering plugin integration_test, dev\.flutter\.plugins\.integration_test\.IntegrationTestPlugin", e\);\s*\}'
        $source = [regex]::Replace($source, $pattern, '')
        if ($source.Contains('IntegrationTestPlugin')) {
            throw 'Не удалось убрать тестовый плагин из сгенерированного Android-регистратора.'
        }
        [System.IO.File]::WriteAllText($registry, $source, [System.Text.UTF8Encoding]::new($false))
    }
    flutter build apk --release --target-platform android-arm64 --no-pub
    exit $LASTEXITCODE
} finally {
    Pop-Location
}
