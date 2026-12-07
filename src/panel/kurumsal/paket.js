// Kurum paketleri (sunucu: org_paketi). Kurumun TÜRÜ hangi paneli
// göreceğini, yöneticisinin aboneliği paketin açık olup olmadığını belirler.
//   'stk'      → STK Özel paketi açık (dernek, vakıf, topluluk, sendika)
//   'kurumsal' → Kurumsal paket açık (şirket ve diğer türler)
//   'temel'    → paket yok: profil, üye listesi, davet, toplam ölçüm
// Kural sunucuda uygulanır; burası yalnız menüyü ve kilit kartını çizer.
export const PAKET_AD = { stk: 'STK Özel', kurumsal: 'Kurumsal', temel: 'Temel' }

export const paketi = (kurum) => kurum?.paket || 'temel'

// Kurumun türüne göre açılacak paket (kilitli bölümde gösterilecek ad).
export const hedefPaket = (kurum) => (kurum?.is_stk ? 'stk' : 'kurumsal')

// Bölüm bu kurumda paket istiyor ve paket yoksa: kilitli.
export function bolumKilitli(kurum, bolum) {
  const p = paketi(kurum)
  // Başvuru: STK'da STK Özel (açık form), şirkette Kurumsal (şirket e-postasıyla).
  if (bolum === 'basvurular') return p !== hedefPaket(kurum)
  return false
}

// Kişi ya da çalışan: STK'da "Üyeler", şirkette "Çalışanlar".
export const uyeEtiketi = (kurum) => (kurum?.is_stk ? 'Üyeler' : 'Çalışanlar')
