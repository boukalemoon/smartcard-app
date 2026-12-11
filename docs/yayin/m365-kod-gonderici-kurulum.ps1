# QRtım — şirket e-postası kod gönderici kurulumu (M365 + Supabase)
#
# ÖN KOŞUL (portalda, bir kez):
#   1) Exchange yönetim merkezi > Alıcılar > Posta kutuları > Paylaşılan posta
#      kutusu ekle: gönderen adresi (ör. noreply@<alan-adınız>). Lisans gerekmez.
#   2) Entra yönetim merkezi > Uygulama kayıtları > Yeni kayıt:
#        Ad: QRtım Kod Gönderici · Hesap türü: yalnız bu kuruluş dizini
#      "API izinleri"ne Mail.Send EKLEMEYİN: Entra'da verilen Mail.Send
#      kiracıdaki TÜM posta kutularından gönderim izni demektir. İzin bu betikte
#      Exchange'de, yalnız gönderen posta kutusuyla sınırlı verilir.
#      Sertifikalar ve gizli diziler > Yeni istemci gizli dizisi (12 ay önerilir)
#      → "Değer"i kopyalayın (sayfadan çıkınca bir daha görünmez).
#      Genel bakış: Uygulama (istemci) kimliği + Dizin (kiracı) kimliği.
#      Kurumsal uygulamalar > QRtım Kod Gönderici > Nesne kimliği (Object ID).
#
# BU BETİK (networqr klasöründe çalıştırın):
#   3) Exchange'de uygulamaya YALNIZ gönderen posta kutusu için
#      "Application Mail.Send" rolü verir (Exchange RBAC for Applications) ve
#      doğrular.
#   4) Supabase sırlarını yazar — değerler ekrana, komut geçmişine ya da depoya
#      düşmez (geçici dosya kullanılıp silinir).
#   5) kurum-eposta-kodu fonksiyonunu yayınlar.
#
# Çalıştırma:
#   powershell -ExecutionPolicy Bypass -File docs\yayin\m365-kod-gonderici-kurulum.ps1

$ErrorActionPreference = 'Stop'

$gonderen = (Read-Host 'Gönderen posta kutusu (ör. noreply@...)').Trim()
$kiraci   = (Read-Host 'Dizin (kiracı) kimliği').Trim()
$appId    = (Read-Host 'Uygulama (istemci) kimliği').Trim()
$nesneId  = (Read-Host 'Kurumsal uygulama nesne kimliği (Object ID)').Trim()
$sirGuv   = Read-Host 'İstemci gizli dizisi (değer)' -AsSecureString

# ---------------------------------------------------------------- Exchange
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

# ---------------------------------------------------------------- Supabase
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sirGuv)
$gecici = New-TemporaryFile
try {
  $sir = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
  Set-Content -Path $gecici -Encoding ascii -Value @(
    "M365_TENANT_ID=$kiraci",
    "M365_CLIENT_ID=$appId",
    "M365_CLIENT_SECRET=$sir",
    "M365_GONDEREN=$gonderen"
  )
  npx supabase secrets set --env-file $gecici
} finally {
  Remove-Item $gecici -Force -ErrorAction SilentlyContinue
  [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
  $sir = $null
}

npx supabase functions deploy kurum-eposta-kodu
Write-Host "`nBitti. Gizli dizinin bitiş tarihini takviminize ekleyin; yenileyince yalnız bu betiği tekrar çalıştırın."
