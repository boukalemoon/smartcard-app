// Giriş sonrası geri dönüş: kurum başvuru sayfasından girişe giden kişi,
// giriş yapınca o sayfaya döner. Yalnız izinli yol biçimi kabul edilir
// (açık yönlendirme olmasın); değer sekmeye özel (sessionStorage).
const ANAHTAR = 'qrtim-donus'
const IZINLI = /^\/org\/[A-Za-z0-9_-]{1,80}\/apply$/

export function donusKaydet(yol) {
  try { if (IZINLI.test(yol)) sessionStorage.setItem(ANAHTAR, yol) } catch { /* depolama kapalı */ }
}
export function donusOku() {
  try { const y = sessionStorage.getItem(ANAHTAR); return y && IZINLI.test(y) ? y : null } catch { return null }
}
export function donusTemizle() {
  try { sessionStorage.removeItem(ANAHTAR) } catch { /* depolama kapalı */ }
}
