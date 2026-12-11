// Kart teması (11.12.2026) — panel ve herkese açık kart ortak kullanır.
//
// Bant rengi profilin theme_color'ıdır. Geri kalanı personas.tema (jsonb):
//   vurgu    '#RRGGBB'            düğme, bağlantı, simge rengi (yoksa QRtım mavisi)
//   ikon     marka | tema | tek | ozel   sosyal/iletişim simgeleri
//   simge    '#RRGGBB'            ikon = ozel iken simge rengi
//   zemin    acik | koyu | '#RRGGBB'   yoksa ziyaretçinin kendi seçimi;
//            özel renkte bloklar, çizgi ve yazı renkleri zeminden türetilir
//   karartma 0..60                kapak görselinin üstündeki koyu örtü (%)
//   hazir    seçilen hazır tema   yalnız panelde işaretlemek için
// Sunucu aynı kuralları public.tema_gecerli ile denetler.

export const KARARTMA_VARSAYILAN = 45
export const VARSAYILAN_VURGU = '#0A52B0'

export const IKON_MODLARI = [
  { deger: 'marka', ad: 'Platform renkleri', aciklama: 'LinkedIn mavi, YouTube kırmızı…' },
  { deger: 'tema', ad: 'Tema rengi', aciklama: 'Tüm simgeler vurgu renginde' },
  { deger: 'tek', ad: 'Tek renk', aciklama: 'Sade, koyu/açık tek ton' },
  { deger: 'ozel', ad: 'Özel renk', aciklama: 'İstediğiniz renk' },
]

export const ZEMINLER = [
  { deger: '', ad: 'Ziyaretçiye göre' },
  { deger: 'acik', ad: 'Açık' },
  { deger: 'koyu', ad: 'Koyu' },
  { deger: 'ozel', ad: 'Özel renk' },
]

// Zemin için hazır tonlar (açıklar ve koyular).
export const ZEMIN_RENKLERI = ['#F4F6FA', '#FAF7F2', '#F1F5F4', '#F6F1FB', '#0D1324', '#111111', '#1A1625', '#0F1F1C']
// Simge için hazır tonlar.
export const SIMGE_RENKLERI = ['#0A52B0', '#162349', '#0E6B61', '#C27A2C', '#B23A48', '#6B4FA3', '#1A1C1E', '#FFFFFF']

// Hazır temalar: bant + vurgu + seçenekler tek tıkla.
export const HAZIR_TEMALAR = [
  { id: 'qrtim', ad: 'QRtım', bant: '#0A52B0', tema: null },
  { id: 'mor', ad: 'Mor', bant: '#2A1458', tema: { vurgu: '#6D28D9', ikon: 'tema', zemin: 'acik', karartma: 25 } },
  { id: 'lacivert', ad: 'Lacivert', bant: '#0C2D5A', tema: { vurgu: '#1D4ED8', ikon: 'marka', zemin: 'acik', karartma: 35 } },
  { id: 'zumrut', ad: 'Zümrüt', bant: '#0F3D3A', tema: { vurgu: '#0F766E', ikon: 'tema', zemin: 'acik', karartma: 30 } },
  { id: 'bakir', ad: 'Bakır', bant: '#3A1D10', tema: { vurgu: '#C2410C', ikon: 'tema', zemin: 'acik', karartma: 30 } },
  { id: 'gece', ad: 'Gece', bant: '#111827', tema: { vurgu: '#14B8A6', ikon: 'tek', zemin: 'koyu', karartma: 45 } },
]

const HEX = /^#([0-9a-f]{6})$/i
const rgb = (hex) => {
  const n = parseInt(HEX.exec(hex)[1], 16)
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255]
}
const hexle = ([r, g, b]) => '#' + [r, g, b].map((c) => Math.round(c).toString(16).padStart(2, '0')).join('')
const karistir = (a, b, t) => { const x = rgb(a), y = rgb(b); return hexle(x.map((c, i) => c + (y[i] - c) * t)) }
const parlaklik = (hex) => {
  const k = (c) => { const s = c / 255; return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4 }
  const [r, g, b] = rgb(hex)
  return 0.2126 * k(r) + 0.7152 * k(g) + 0.0722 * k(b)
}
export function kontrast(a, b) {
  const x = parlaklik(a), y = parlaklik(b)
  return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05)
}
const uclu = (hex) => rgb(hex).join(' ')

// Kart yüzeyleri (index.css'teki --renk-yuzey ile aynı).
const YUZEY = { acik: '#FFFFFF', koyu: '#1C2539' }
const ZEMIN = { acik: '#F4F6FA', koyu: '#0D1324' }

// Veriyi güvenli biçime getirir: bilinmeyen/bozuk değerler varsayılana düşer.
export function temaCoz(t) {
  const x = t && typeof t === 'object' ? t : {}
  const k = Number(x.karartma)
  const simge = HEX.test(x.simge || '') ? x.simge : null
  return {
    vurgu: HEX.test(x.vurgu || '') ? x.vurgu : null,
    ikon: ['marka', 'tema', 'tek'].includes(x.ikon) || (x.ikon === 'ozel' && simge) ? x.ikon : 'marka',
    simge,
    zemin: ['acik', 'koyu'].includes(x.zemin) || HEX.test(x.zemin || '') ? x.zemin : '',
    karartma: Number.isInteger(k) && k >= 0 && k <= 60 ? k : KARARTMA_VARSAYILAN,
    hazir: typeof x.hazir === 'string' && /^[a-z_]{1,30}$/.test(x.hazir) ? x.hazir : null,
  }
}

// Kaydedilecek biçim: varsayılanla aynı olanlar yazılmaz; hepsi varsayılansa null.
export function temaKayit(t) {
  const c = temaCoz(t)
  const o = {}
  if (c.vurgu) o.vurgu = c.vurgu.toUpperCase()
  if (c.ikon !== 'marka') o.ikon = c.ikon
  if (c.ikon === 'ozel') o.simge = c.simge.toUpperCase()
  if (c.zemin) o.zemin = HEX.test(c.zemin) ? c.zemin.toUpperCase() : c.zemin
  if (c.karartma !== KARARTMA_VARSAYILAN) o.karartma = c.karartma
  if (c.hazir) o.hazir = c.hazir
  return Object.keys(o).length ? o : null
}

// Vurgu rengini yüzey üstünde okunur yapar (metin için 4.5:1). Açık zeminde
// koyulaştırır, koyu zeminde açar. Seçilen renk bantta olduğu gibi kalır.
export function okunurVurgu(vurgu, koyu, yuzey = koyu ? YUZEY.koyu : YUZEY.acik, esik = 4.5) {
  const hedef = koyu ? '#FFFFFF' : '#000000'
  let r = vurgu
  for (let i = 1; i <= 20 && kontrast(r, yuzey) < esik; i++) r = karistir(vurgu, hedef, i * 0.05)
  return { renk: r, ayarlandi: r.toLowerCase() !== vurgu.toLowerCase() }
}

// Özel zeminden kartın diğer yüzey ve yazı renkleri: açık zeminde bloklar
// beyaza, koyuda biraz daha açığa çekilir; yazılar okunur kontrastta tutulur.
export function zeminPaleti(zemin) {
  const koyu = parlaklik(zemin) < 0.2
  const p = koyu
    ? { zemin, yuzey: karistir(zemin, '#FFFFFF', 0.07), yuzey2: karistir(zemin, '#FFFFFF', 0.03), cizgi: karistir(zemin, '#FFFFFF', 0.18),
        metin: karistir(zemin, '#FFFFFF', 0.92), metin2: karistir(zemin, '#FFFFFF', 0.66) }
    : { zemin, yuzey: karistir(zemin, '#FFFFFF', 0.75), yuzey2: karistir(zemin, '#000000', 0.035), cizgi: karistir(zemin, '#000000', 0.12),
        metin: karistir(zemin, '#000000', 0.88), metin2: karistir(zemin, '#000000', 0.62) }
  p.metin2 = okunurVurgu(p.metin2, koyu, p.yuzey).renk
  return { ...p, koyu }
}

// Kartın kök öğesine yazılacak sınıf + CSS değişkenleri.
// ziyaretciKoyu: zemin "ziyaretçiye göre" ise ziyaretçinin o anki teması.
export function temaDegiskenleri(tema, ziyaretciKoyu = false) {
  const t = temaCoz(tema)
  const ozelZemin = HEX.test(t.zemin)
  const zp = ozelZemin ? zeminPaleti(t.zemin) : null
  const koyu = zp ? zp.koyu : t.zemin ? t.zemin === 'koyu' : ziyaretciKoyu
  const sinif = koyu ? (t.zemin ? 'dark' : '') : (t.zemin ? 'tema-acik' : '')
  const yuzey = zp ? zp.yuzey : koyu ? YUZEY.koyu : YUZEY.acik
  const yuzey2 = zp ? zp.yuzey2 : koyu ? '#121A2E' : '#EDF0F5'
  const stil = {}
  if (zp) {
    stil['--renk-zemin'] = uclu(zp.zemin)
    stil['--renk-yuzey'] = uclu(zp.yuzey)
    stil['--renk-yuzey-2'] = uclu(zp.yuzey2)
    stil['--renk-cizgi'] = uclu(zp.cizgi)
    stil['--renk-metin'] = uclu(zp.metin)
    stil['--renk-metin-2'] = uclu(zp.metin2)
  }
  let vurguAyarlandi = false
  // Özel zeminde vurgu seçilmemişse de varsayılan mavi o zemine göre denetlenir.
  const vurgu = t.vurgu || (zp ? (koyu ? '#5B9BFF' : VARSAYILAN_VURGU) : null)
  if (vurgu) {
    const o = okunurVurgu(vurgu, koyu, yuzey)
    const aksan = o.renk
    vurguAyarlandi = o.ayarlandi && !!t.vurgu
    stil['--renk-aksan'] = uclu(aksan)
    stil['--renk-aksan-koyu'] = uclu(koyu ? karistir(aksan, '#FFFFFF', 0.3) : karistir(aksan, '#000000', 0.18))
    stil['--renk-aksan-acik'] = uclu(karistir(aksan, koyu ? (zp?.zemin || ZEMIN.koyu) : '#FFFFFF', koyu ? 0.78 : 0.88))
    // Açık zeminde ana düğme (murekkep) vurgunun koyu tonu: markalı ama okunur.
    if (!koyu) {
      let m = aksan
      for (let i = 1; i <= 20 && kontrast(m, '#FFFFFF') < 7; i++) m = karistir(aksan, '#000000', i * 0.05)
      stil['--renk-murekkep'] = uclu(m)
    }
  }
  if (t.ikon === 'ozel') {
    // Dolu simge (sosyal): zemin = seçilen renk, glif beyaz ya da koyu.
    stil['--renk-simge'] = uclu(t.simge)
    stil['--renk-simge-yazi'] = uclu(kontrast(t.simge, '#FFFFFF') >= 3 ? '#FFFFFF' : '#111111')
    // Çizgi simge (iletişim satırları): renk açık simge kutusunda okunur kalsın.
    stil['--renk-simge-metin'] = uclu(okunurVurgu(t.simge, koyu, yuzey2, 3).renk)
  }
  return { sinif, stil, ikon: t.ikon, karartma: t.karartma, koyu, vurguAyarlandi }
}
