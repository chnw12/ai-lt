# AI LT 앱 처음 준비 (Windows PowerShell). app 폴더에서 실행:  powershell -ExecutionPolicy Bypass -File .\setup_app.ps1
# 하는 일: flutter create 로 android/ios 폴더 만들기 → 저장소의 lib/test/pubspec 은 그대로 둠 → 안드로이드 설정 고치기 → pub get → test
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { throw "flutter 명령을 찾을 수 없어요. Flutter SDK 설치 후 다시 실행해 주세요." }

if (-not (Test-Path "android")) {
    $tmp = Join-Path $env:TEMP "ai_lt_create"
    if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
    flutter create --org kr.ac.daelim --project-name ai_lt --platforms android,ios $tmp
    foreach ($d in @("android", "ios")) { Copy-Item (Join-Path $tmp $d) . -Recurse }
    foreach ($f in @("analysis_options.yaml", ".metadata")) {
        if (-not (Test-Path $f)) { Copy-Item (Join-Path $tmp $f) . }
    }
    Remove-Item $tmp -Recurse -Force
    Write-Host "android/ios 폴더를 만들었어요."
}

# AndroidManifest: 인터넷 권한, 백업 끄기 (암호화 열쇠·DB가 백업으로 복사되지 않게)
$manifest = "android/app/src/main/AndroidManifest.xml"
$m = [IO.File]::ReadAllText((Resolve-Path $manifest))
if ($m -notmatch "android.permission.INTERNET") {
    $m = $m -replace "(<manifest[^>]*>)", "`$1`n    <uses-permission android:name=`"android.permission.INTERNET`"/>"
}
if ($m -notmatch "allowBackup") {
    $m = $m -replace "<application", "<application`n        android:allowBackup=`"false`"`n        android:fullBackupContent=`"false`""
}
[IO.File]::WriteAllText((Resolve-Path $manifest), $m, (New-Object Text.UTF8Encoding $false))

# minSdk 23 이상 (SQLCipher, 보안 저장소)
foreach ($g in @("android/app/build.gradle.kts", "android/app/build.gradle")) {
    if (Test-Path $g) {
        $t = [IO.File]::ReadAllText((Resolve-Path $g))
        $t = $t -replace "minSdk = flutter.minSdkVersion", "minSdk = 23"
        $t = $t -replace "minSdkVersion flutter.minSdkVersion", "minSdkVersion 23"
        [IO.File]::WriteAllText((Resolve-Path $g), $t, (New-Object Text.UTF8Encoding $false))
    }
}

# 한글 글자 읽기(ML Kit) 안드로이드 부품. 없으면 "가리고 완료"에서 앱이 꺼진다
$mlkit = "com.google.mlkit:text-recognition-korean:16.0.1"
foreach ($g in @("android/app/build.gradle.kts", "android/app/build.gradle")) {
    if (Test-Path $g) {
        $t = [IO.File]::ReadAllText((Resolve-Path $g))
        if ($t -notmatch "text-recognition-korean") {
            if ($g.EndsWith(".kts")) { $t += "`ndependencies {`n    implementation(`"$mlkit`")`n}`n" }
            else { $t += "`ndependencies {`n    implementation `"$mlkit`"`n}`n" }
            [IO.File]::WriteAllText((Resolve-Path $g), $t, (New-Object Text.UTF8Encoding $false))
        }
    }
}

flutter pub get
flutter test
Write-Host ""
Write-Host "준비 끝. 실행: flutter run   (기본 서버: https://168-107-3-79.sslip.io)"
Write-Host "내 PC 서버로 시험: flutter run --dart-define=API_BASE=http://10.0.2.2:8000"
