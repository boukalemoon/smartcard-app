// Kullanıcının profile eklediği bloklar (persona_blocks): panel ve herkese
// açık kart aynı tanımları kullanır. Doğrulamanın asıl yeri sunucudaki
// persona_blok_icerik; buradaki kurallar yalnız erken ve anlaşılır uyarı
// ve güvenli çizim (adres kurma) içindir.
import {
  AlignLeft, Heading, Images, Link2, Map, MapPin, Mail, MessageCircle, Minus, Phone, PlayCircle, FolderOpen, Globe,
} from 'lucide-react'

export const TUR = {
  baglanti:   { ad: 'Bağlantı',   ikon: Link2 },
  buton:      { ad: 'Buton',      ikon: MessageCircle },
  koleksiyon: { ad: 'Koleksiyon', ikon: FolderOpen },
  baslik:     { ad: 'Başlık',     ikon: Heading },
  metin:      { ad: 'Metin',      ikon: AlignLeft },
  ayrac:      { ad: 'Ayraç',      ikon: Minus },
  video:      { ad: 'Video',      ikon: PlayCircle },
  galeri:     { ad: 'Galeri',     ikon: Images },
  konum:      { ad: 'Konum',      ikon: MapPin },
}

export const BUTON_EYLEMLERI = {
  whatsapp: { ad: 'WhatsApp', ikon: MessageCircle, yer: '+90 5xx xxx xx xx', etiket: "WhatsApp'tan yazın" },
  tel:      { ad: 'Arama',    ikon: Phone,         yer: '+90 216 xxx xx xx', etiket: 'Hemen ara' },
  email:    { ad: 'E-posta',  ikon: Mail,          yer: 'ad@ornek.com',      etiket: 'E-posta gönderin' },
  url:      { ad: 'Web adresi', ikon: Globe,       yer: 'https://ornek.com', etiket: 'Siteyi açın' },
}

export const HARITA_IKONU = Map

// Sunucunun bilmediği bir değer gelirse çizilmez (null).
export function butonAdresi(c) {
  const v = String(c?.value || '')
  if (c?.action === 'whatsapp' && /^\+?[0-9]{7,15}$/.test(v)) return `https://wa.me/${v.replace('+', '')}`
  if (c?.action === 'tel' && /^\+?[0-9]{7,15}$/.test(v)) return `tel:${v}`
  if (c?.action === 'email' && /^[^@\s<>"(),;:]+@[^@\s<>"(),;:]+\.[^@\s<>"(),;:]+$/.test(v)) return `mailto:${v}`
  if (c?.action === 'url') {
    try {
      const u = new URL(v)
      return ['http:', 'https:'].includes(u.protocol) ? u.href : null
    } catch {
      return null
    }
  }
  return null
}

// Video: yalnız sağlayıcı + kimlikten kurulur; kullanıcı adresi hiç kullanılmaz.
const YT_KIMLIK = /^[A-Za-z0-9_-]{11}$/
const VIMEO_KIMLIK = /^[0-9]{6,12}$/
export function videoOynatici(c) {
  if (c?.provider === 'youtube' && YT_KIMLIK.test(c.video_id || '')) {
    return `https://www.youtube-nocookie.com/embed/${c.video_id}?autoplay=1&rel=0`
  }
  if (c?.provider === 'vimeo' && VIMEO_KIMLIK.test(c.video_id || '')) {
    return `https://player.vimeo.com/video/${c.video_id}?autoplay=1&dnt=1`
  }
  return null
}

// Panelde adres girilirken: geçerli mi + sağlayıcı (sunucu kuralının aynısı).
export function videoCoz(adres) {
  const u = String(adres || '').trim()
  let m = u.match(/^https:\/\/(?:www\.|m\.)?(?:youtube\.com\/(?:watch\?(?:.*&)?v=|shorts\/|embed\/|live\/)|youtu\.be\/)([A-Za-z0-9_-]{11})(?:[?&#/].*)?$/)
  if (m) return { provider: 'youtube', video_id: m[1] }
  m = u.match(/^https:\/\/(?:www\.|player\.)?vimeo\.com\/(?:video\/)?([0-9]{6,12})(?:[?#/].*)?$/)
  if (m) return { provider: 'vimeo', video_id: m[1] }
  return null
}

// Konum: kartta gösterilen metin ve harita araması. Ayrıntı düzeyi 'ilce'
// ise sunucu açık adresi zaten göndermez; burada yine de kullanılmaz.
export function konumMetni(c) {
  const ilce = [c?.district, c?.city].filter(Boolean).join(', ')
  return c?.precision === 'tam' && c?.address ? `${c.address}, ${ilce}` : ilce
}
export function haritaAdresi(c) {
  const sorgu = konumMetni(c)
  return sorgu ? `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(sorgu)}` : null
}

// Panel listesindeki satır başlığı ve özeti.
const kisa = (u) => String(u || '').replace(/^https?:\/\/(www\.)?/i, '').replace(/\/$/, '')
export function blokAdi(k) {
  const c = k.content || {}
  const t = TUR[k.type]?.ad || 'Blok'
  const ek = {
    baglanti: c.title, buton: c.label, koleksiyon: c.title, baslik: c.text,
    video: c.title, galeri: c.title, konum: c.name,
  }[k.type]
  return ek ? `${t} · ${ek}` : t
}
export function blokOzeti(k, koleksiyonlar = {}) {
  const c = k.content || {}
  const parca = {
    baglanti: [kisa(c.url), c.layout === 'one_cikan' ? 'öne çıkan' : 'klasik'],
    buton: [BUTON_EYLEMLERI[c.action]?.ad, c.action === 'url' ? kisa(c.value) : c.value],
    koleksiyon: [c.description || 'Bağlantıları gruplar'],
    baslik: ['Bölüm başlığı'],
    metin: [c.text?.length > 60 ? `${c.text.slice(0, 60)}…` : c.text],
    ayrac: [c.style === 'bosluk' ? 'Boşluk' : 'Çizgi'],
    video: [c.provider === 'vimeo' ? 'Vimeo' : 'YouTube', 'dokununca yüklenir'],
    galeri: [`${c.images?.length || 0} görsel`],
    konum: [konumMetni(c), c.precision === 'tam' ? 'tam adres' : 'yalnız ilçe ve şehir'],
  }[k.type] || []
  if (k.parent_id && koleksiyonlar[k.parent_id]) parca.push(`koleksiyon: ${koleksiyonlar[k.parent_id]}`)
  if (k.enabled === false) parca.push('arşivde')
  return parca.filter(Boolean).join(' · ')
}

// Düz liste → kartta çizim sırası: koleksiyonun bağlantıları koleksiyonun
// içine alınır, üst düzeyden düşer. Ebeveyni listede olmayan (gizli/arşivli)
// bağlantı sunucudan zaten gelmez; panel önizlemesi için de gösterilmez.
export function bloklariGrupla(liste) {
  const cocuk = {}
  for (const k of liste) {
    if (k.parent_id) (cocuk[k.parent_id] ||= []).push(k)
  }
  return liste
    .filter((k) => !k.parent_id)
    .map((k) => (k.type === 'koleksiyon' ? { ...k, cocuklar: cocuk[k.id] || [] } : k))
}
