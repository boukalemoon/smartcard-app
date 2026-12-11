# QRtım — şirket e-postası kod gönderici kurulumu (M365 + Supabase)
#
# Kimlik bilgisi SERTİFİKA: kiracı ilkesi istemci gizli dizisini engelliyor;
# sertifika zaten daha güvenli (sızan bir parola yerine imzalı kısa ömürlü
# onaylama). Özel anahtar bu bilgisayarda üretilir, yalnız Supabase sırrına
# yazılır ve diskten silinir; depoya ve sohbete hiç girmez.
#
# ÖN KOŞUL (portalda, bir kez):
#   1) Paylaşılan posta kutusu (gönderen adres), oturum açma kapalı.
#   2) Entra > Uygulama kayıtları > QRtım Kod Gönderici (API izni EKLEMEYİN).
#      Not edin: Uygulama (istemci) kimliği, Dizin (kiracı) kimliği,
#      Kurumsal uygulamalar > QRtım Kod Gönderici > Nesne kimliği.
#   3) Git for Windows kurulu olmalı (sertifikayı içindeki openssl üretir).
#
# BU BETİK (networqr klasöründe):
#   a) Sertifika + özel anahtar üretir; sertifikayı (yalnız açık kısım)
#      Masaüstüne koyar → siz Entra'ya yüklersiniz, betik bekler.
#   b) Exchange'de uygulamaya YALNIZ gönderen posta kutusu için
#      "Application Mail.Send" rolü verir ve doğrular.
#   c) Supabase sırlarını yazar, özel anahtarı siler.
#   d) kurum-eposta-kodu fonksiyonunu yayınlar.
#
# Çalıştırma:
#   powershell -ExecutionPolicy Bypass -File docs\yayin\m365-kod-gonderici-kurulum.ps1
# Sertifika 2 yıl geçerli; yenilemek için betiği tekrar çalıştırın.

$ErrorActionPreference = 'Stop'

$gonderen = (Read-Host 'Gönderen posta kutusu (ör. noreply@...)').Trim()
$kiraci   = (Read-Host 'Dizin (kiracı) kimliği').Trim()
$appId    = (Read-Host 'Uygulama (istemci) kimliği').Trim()
$nesneId  = (Read-Host 'Kurumsal uygulama nesne kimliği (Object ID)').Trim()

# ---------------------------------------------------------------- a) sertifika
$openssl = (Get-Command openssl -ErrorAction SilentlyContinue).Source
foreach ($aday in @("$env:ProgramFiles\Git\usr\bin\openssl.exe", "${env:ProgramFiles(x86)}\Git\usr\bin\openssl.exe", "$env:LOCALAPPDATA\Programs\Git\usr\bin\openssl.exe")) {
  if (-not $openssl -and (Test-Path $aday)) { $openssl = $aday }
}
if (-not $openssl) { throw 'openssl bulunamadı. Git for Windows kurulu olmalı.' }

$klasor = Join-Path $env:TEMP ('qrtim-sert-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $klasor | Out-Null
$masaustu = [Environment]::GetFolderPath('Desktop')
$sertDosya = Join-Path $masaustu 'qrtim-kod-gonderici.crt'
try {
  # openssl ilerlemeyi stderr'e yazar; Windows PowerShell 5.1 bunu "hata" sayıp
  # durmasın diye bu adımda Stop kapalı, sonuç dosyalarla denetlenir.
  $ErrorActionPreference = 'Continue'
  & $openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 730 -subj '/CN=QRtim Kod Gonderici' `
      -keyout "$klasor\anahtar.pem" -out "$klasor\sertifika.pem"
  & $openssl pkcs8 -topk8 -nocrypt -in "$klasor\anahtar.pem" -outform DER -out "$klasor\anahtar.der"
  & $openssl x509 -in "$klasor\sertifika.pem" -outform DER -out "$klasor\sertifika.der"
  $ErrorActionPreference = 'Stop'
  if (-not (Test-Path "$klasor\anahtar.der") -or -not (Test-Path "$klasor\sertifika.der")) { throw 'Sertifika üretilemedi.' }
  Copy-Item "$klasor\sertifika.pem" $sertDosya -Force

  Write-Host "`nSertifika Masaüstünde: qrtim-kod-gonderici.crt (yalnız açık kısım; gizli değil)."
  Write-Host 'Entra > Uygulama kayıtları > QRtım Kod Gönderici > Sertifikalar ve gizli diziler >'
  Write-Host 'Sertifikalar sekmesi > Sertifikayı karşıya yükle > bu dosyayı seçin > Ekle.'
  Read-Host 'Yükleme bitince Enter'

  # ------------------------------------------------------------ b) Exchange
  if (-not (Get-Module -ListAvailable ExchangeOnlineManagement)) {
    Install-Module ExchangeOnlineManagement -Scope CurrentUser -Force
  }
  Import-Module ExchangeOnlineManagement
  Connect-ExchangeOnline -ShowBanner:$false

  try { New-ServicePrincipal -AppId $appId -ObjectId $nesneId -DisplayName 'QRtım Kod Gönderici' | Out-Null; Write-Host 'Hizmet sorumlusu eklendi.' }
  catch { Write-Host 'Hizmet sorumlusu zaten var (devam).' }

  $kapsam = 'QRtim-KodGonderici'
  try { New-ManagementScope -Name $kapsam -RecipientRestrictionFilter "PrimarySmtpAddress -eq '$gonderen'" | Out-Null; Write-Host 'Kapsam eklendi.' }
  catch { Write-Host 'Kapsam zaten var (devam).' }

  try { New-ManagementRoleAssignment -App $appId -Role 'Application Mail.Send' -CustomResourceScope $kapsam | Out-Null; Write-Host 'Rol atandı.' }
  catch { Write-Host 'Rol ataması zaten var (devam).' }

  Write-Host "`nDoğrulama — gönderen posta kutusu (InScope = True olmalı):"
  Test-ServicePrincipalAuthorization -Identity $appId -Resource $gonderen | Format-Table RoleName, InScope -AutoSize
  Disconnect-ExchangeOnline -Confirm:$false

  # ------------------------------------------------------------ c) Supabase
  $anahtarB64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes("$klasor\anahtar.der"))
  $sha1 = [Security.Cryptography.SHA1]::Create().ComputeHash([IO.File]::ReadAllBytes("$klasor\sertifika.der"))
  $x5t = [Convert]::ToBase64String($sha1).TrimEnd('=').Replace('+', '-').Replace('/', '_')
  Set-Content -Path "$klasor\sirlar.env" -Encoding ascii -Value @(
    "M365_TENANT_ID=$kiraci",
    "M365_CLIENT_ID=$appId",
    "M365_SERTIFIKA_ANAHTARI=$anahtarB64",
    "M365_SERTIFIKA_X5T=$x5t",
    "M365_GONDEREN=$gonderen"
  )
  npx supabase secrets set --env-file "$klasor\sirlar.env"
  $anahtarB64 = $null
} finally {
  # Özel anahtar ve sır dosyası diskten silinir (sertifika Masaüstünde kalır; gizli değil).
  Remove-Item $klasor -Recurse -Force -ErrorAction SilentlyContinue
}

# ---------------------------------------------------------------- d) yayın
npx supabase functions deploy kurum-eposta-kodu
Write-Host "`nBitti. Masaüstündeki .crt dosyasını silebilirsiniz. Sertifika 2 yıl geçerli; bitiş tarihini takviminize ekleyin."
