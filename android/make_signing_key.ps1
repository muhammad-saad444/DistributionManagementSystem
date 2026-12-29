# Makes the depotOS app's permanent signing key. Run once, by the owner:
#   powershell -ExecutionPolicy Bypass -File D:\an_agency\android\make_signing_key.ps1
# Every later APK must be signed with the same key, or phones refuse it as an update. So keep a copy
# of the key file and its password somewhere other than this PC.
$ErrorActionPreference = 'Stop'
$folder = 'D:\depotOS-signing'
$store = Join-Path $folder 'depotos-release.jks'
$props = Join-Path $PSScriptRoot 'key.properties'
if ((Test-Path $store) -or (Test-Path $props)) { throw "A key is already set up ($store, $props). Nothing was changed." }

$keytool = Get-ChildItem 'C:\Program Files\Microsoft\jdk-17*\bin\keytool.exe', 'C:\Program Files\Java\*\bin\keytool.exe' -ErrorAction SilentlyContinue |
  Select-Object -First 1
if (-not $keytool) { throw 'keytool (part of Java) was not found.' }

function Read-Password($prompt) {
  $s = Read-Host $prompt -AsSecureString
  [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))
}
do {
  $p = Read-Password 'Choose a password (8 or more letters and numbers)'
  $ok = $p -cmatch '^[A-Za-z0-9]{8,}$'
  if (-not $ok) { Write-Host 'Use only letters and numbers, at least 8.'; continue }
  if ((Read-Password 'Type it again') -cne $p) { Write-Host 'They are different.'; $ok = $false }
} until ($ok)

New-Item -ItemType Directory -Force $folder | Out-Null
$env:DEPOTOS_KEY_PASS = $p
try {
  & $keytool.FullName -genkeypair -keystore $store -storetype PKCS12 -alias depotos -keyalg RSA -keysize 2048 -validity 10000 `
    -dname 'CN=depotOS' -storepass:env DEPOTOS_KEY_PASS
  if ($LASTEXITCODE -ne 0) { throw 'The key was not made.' }
} finally { Remove-Item Env:\DEPOTOS_KEY_PASS }

$text = "storeFile=$($store.Replace('\', '/'))`nstorePassword=$p`nkeyAlias=depotos`n"
[IO.File]::WriteAllText($props, $text)
Write-Host "`nDone. Now copy $store to a USB stick or your Google Drive, and write the password down."
