# QRtım — şirket e-postası kod gönderici kurulumu (M365 + Supabase)
#
# Kimlik bilgisi SERTİFİKA: kiracı ilkesi istemci gizli dizisini engelliyor;
# sertifika zaten daha güvenli. Özel anahtar bu bilgisayarda üretilir, yalnız
# Supabase sırrına yazılır ve diskten silinir; depoya ve sohbete hiç girmez.
#
# ÖN KOŞUL (portalda, bir kez):
#   1) Paylaşılan posta kutusu (gönderen adres), oturum açma kapalı.
#   2) Entra > Uygulama kayıtları > QRtım Kod Gönderici (API izni EKLEMEYİN).
#      Not edin: Uygulama (istemci) kimliği, Dizin (kiracı) kimliği ve
#      Kurumsal uygulamalar > QRtım Kod Gönderici > Nesne kimliği
#      (uygulama kaydındaki "Nesne kimliği" DEĞİL; kurumsal uygulamanınki).
#   3) Git for Windows kurulu olmalı (sertifikayı içindeki openssl üretir).
#
# BU BETİK (networqr klasöründe), sırayla:
#   1) Exchange'de uygulamaya YALNIZ gönderen posta kutusu için
#      "Application Mail.Send" rolü verir ve doğrular. Olmazsa burada durur;
#      sertifika üretilmez, Entra'ya bir şey yüklenmez.
#   2) Sertifika + özel anahtar üretir; sertifikayı (yalnız açık kısım)
#      Masaüstüne koyar → siz Entra'ya yüklersiniz, betik bekler.
#   3) Supabase sırlarını yazar, özel anahtarı siler.
#   4) kurum-eposta-kodu fonksiyonunu yayınlar.
#
# Çalıştırma:
#   powershell -ExecutionPolicy Bypass -File docs\yayin\m365-kod-gonderici-kurulum.ps1
# Sertifika 2 yıl geçerli; yenilemek için betiği tekrar çalıştırın.

$ErrorActionPreference = 'Stop'

$gonderen = (Read-Host 'Gönderen posta kutusu (ör. noreply@...)').Trim()
$kiraci   = (Read-Host 'Dizin (kiracı) kimliği').Trim()
$appId    = (Read-Host 'Uygulama (istemci) kimliği').Trim()
$nesneId  = (Read-Host 'KURUMSAL uygulama nesne kimliği (Object ID)').Trim()
if ($nesneId -eq $appId) { throw 'Nesne kimliği istemci kimliğiyle aynı olamaz; Kurumsal uygulamalar sayfasındaki Nesne kimliğini girin.' }

# ---------------------------------------------------------------- 1) Exchange
if (-not (Get-Module -ListAvailable ExchangeOnlineManagement)) {
  Install-Module ExchangeOnlineManagement -Scope CurrentUser -Force -AllowClobber
}
Import-Module ExchangeOnlineManagement
Connect-ExchangeOnline -ShowBanner:$false
try {
  # Hatalar yutulmaz: gerçek mesaj ekrana gelir.
  if (-not (Get-ServicePrincipal -Identity $appId -ErrorAction SilentlyContinue)) {
    Write-Host 'Hizmet sorumlusu ekleniyor...'
    New-ServicePrincipal -AppId $appId -ObjectId $nesneId -DisplayName 'QRtım Kod Gönderici' | Out-Null
  } else { Write-Host 'Hizmet sorumlusu var.' }

  $kapsam = 'QRtim-KodGonderici'
  $filtre = "PrimarySmtpAddress -eq '$gonderen'"
  if (Get-ManagementScope -Identity $kapsam -ErrorAction SilentlyContinue) {
    Set-ManagementScope -Identity $kapsam -RecipientRestrictionFilter $filtre
    Write-Host 'Kapsam güncellendi.'
  } else {
    New-ManagementScope -Name $kapsam -RecipientRestrictionFilter $filtre | Out-Null
    Write-Host 'Kapsam eklendi.'
  }

  $atama = Get-ManagementRoleAssignment -Role 'Application Mail.Send' -ErrorAction SilentlyContinue |
    Where-Object { $_.CustomResourceScope -eq $kapsam }
  if (-not $atama) {
    New-ManagementRoleAssignment -App $appId -Role 'Application Mail.Send' -CustomResourceScope $kapsam | Out-Null
    Write-Host 'Rol atandı.'
  } else { Write-Host 'Rol ataması var.' }

  $test = Test-ServicePrincipalAuthorization -Identity $appId -Resource $gonderen
  $test | Format-Table RoleName, InScope -AutoSize
  if (-not ($test | Where-Object { $_.RoleName -eq 'Application Mail.Send' -and $_.InScope })) {
    throw 'İzin doğrulanamadı (InScope = True değil). Sertifika üretilmedi; Entra''ya bir şey yüklemeyin.'
  }
  Write-Host 'İzin tamam: uygulama yalnız bu posta kutusundan gönderebilir.'
} finally {
  Disconnect-ExchangeOnline -Confirm:$false
}

# ---------------------------------------------------------------- 2) sertifika
$openssl = (Get-Command openssl -ErrorAction SilentlyContinue).Source
foreach ($aday in @("$env:ProgramFiles\Git\usr\bin\openssl.exe", "${env:ProgramFiles(x86)}\Git\usr\bin\openssl.exe", "$env:LOCALAPPDATA\Programs\Git\usr\bin\openssl.exe")) {
  if (-not $openssl -and (Test-Path $aday)) { $openssl = $aday }
}
if (-not $openssl) { throw 'openssl bulunamadı. Git for Windows kurulu olmalı.' }

$klasor = Join-Path $env:TEMP ('qrtim-sert-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $klasor | Out-Null
$sertDosya = Join-Path ([Environment]::GetFolderPath('Desktop')) 'qrtim-kod-gonderici.crt'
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

  Write-Host "`nSertifika hazır (yalnız açık kısım; gizli değil):"
  Write-Host "  $sertDosya"
  Write-Host 'Entra > Uygulama kayıtları > QRtım Kod Gönderici > Sertifikalar ve gizli diziler > Sertifikalar:'
  Write-Host '  önce daha önce yüklenmiş QRtım sertifikalarını silin, sonra Sertifikayı karşıya yükle > bu dosya > Ekle.'
  Start-Process explorer.exe "/select,`"$sertDosya`""
  Read-Host 'Yükleme bitince Enter'

  # ------------------------------------------------------------ 3) Supabase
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
  if ($LASTEXITCODE -ne 0) { throw 'Supabase sırları yazılamadı (supabase login / link?).' }
  $anahtarB64 = $null
} finally {
  # Özel anahtar ve sır dosyası diskten silinir (sertifika Masaüstünde kalır; gizli değil).
  Remove-Item $klasor -Recurse -Force -ErrorAction SilentlyContinue
}

# ---------------------------------------------------------------- 4) yayın
npx supabase functions deploy kurum-eposta-kodu
Write-Host "`nBitti. Masaüstündeki .crt dosyasını silebilirsiniz. Sertifika 2 yıl geçerli; bitiş tarihini takviminize ekleyin."
