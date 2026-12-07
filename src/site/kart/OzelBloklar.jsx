// Kart sahibinin bu profile eklediği bloklar (persona_blocks). Sunucu yalnız
// açık + herkese açık olanları, beyaz listeden geçmiş içerikle gönderir
// (build_public_card). Burada adresler yine kuruluşta denetlenir (iki kat):
// kullanıcı girdisi olduğu gibi href/src'ye konmaz.
import { useEffect, useRef, useState } from 'react'
import { ExternalLink, Link2, MapPin, PlayCircle, X } from 'lucide-react'
import { birlestir } from '../../panel/bicim'
import { trackCardEvent } from '../../utils/analyticsHelpers'
import { BTN, ODAK, safeUrl } from './yardim'
import { SimgeKutu } from './parcalar'
import { BUTON_EYLEMLERI, bloklariGrupla, butonAdresi, haritaAdresi, konumMetni, videoOynatici } from '../../lib/ozelBloklar'

// Görseller yalnız kendi depolamamızdan (sunucu kuralının aynısı).
const DEPO = /^https:\/\/kfpnsxoxfrxepxezatsr\.supabase\.co\/storage\/v1\/object\/public\/avatars\/[A-Za-z0-9._/-]+$/
const gorselAdresi = (u) => (typeof u === 'string' && DEPO.test(u) && !u.includes('..') ? u : null)

const say = (hedef, blok, ek) => trackCardEvent('link_click', { ...hedef, meta: { block_id: blok.id, tur: blok.type, ...ek } })

// ---------------------------------------------------------------- bağlantı
function Baglanti({ blok, hedef }) {
  const c = blok.content || {}
  const href = safeUrl(c.url)
  if (!href || !c.title) return null
  const gorsel = gorselAdresi(c.image_url)
  const tikla = () => say(hedef, blok, { label: c.title })

  if (c.layout === 'one_cikan') {
    return (
      <a href={href} target="_blank" rel="noopener noreferrer" onClick={tikla}
        className={birlestir('block rounded-2xl border border-cizgi bg-yuzey overflow-hidden hover:bg-yuzey-2 transition-colors', ODAK)}>
        {gorsel
          ? <img src={gorsel} alt="" loading="lazy" className="w-full aspect-video object-cover" />
          : <span className="flex w-full aspect-video items-center justify-center bg-aksan-acik text-aksan-koyu dark:text-aksan" aria-hidden="true"><Link2 size={28} /></span>}
        <span className="flex items-start gap-3 px-4 py-3">
          <span className="min-w-0 flex-1">
            <span className="block font-semibold text-[15px] text-metin break-words">{c.title}</span>
            {c.description && <span className="block text-[13px] text-metin-2 mt-0.5">{c.description}</span>}
          </span>
          <ExternalLink size={16} aria-hidden="true" className="mt-1 shrink-0 text-metin-2" />
        </span>
      </a>
    )
  }
  return (
    <a href={href} target="_blank" rel="noopener noreferrer" onClick={tikla}
      className={birlestir('flex items-center gap-3 min-h-[56px] px-3 py-2 rounded-2xl border border-cizgi bg-yuzey hover:bg-yuzey-2 transition-colors', ODAK)}>
      {gorsel
        ? <img src={gorsel} alt="" loading="lazy" className="w-10 h-10 rounded-[10px] object-cover shrink-0" />
        : <SimgeKutu ikon={Link2} />}
      <span className="min-w-0 flex-1">
        <span className="block font-semibold text-[14px] text-metin break-words">{c.title}</span>
        {c.description && <span className="block text-xs text-metin-2">{c.description}</span>}
      </span>
      <ExternalLink size={16} aria-hidden="true" className="shrink-0 text-metin-2" />
    </a>
  )
}

// ---------------------------------------------------------------- buton
function Buton({ blok, hedef }) {
  const c = blok.content || {}
  const href = butonAdresi(c)
  if (!href || !c.label) return null
  const Ikon = BUTON_EYLEMLERI[c.action]?.ikon || Link2
  const disari = c.action === 'whatsapp' || c.action === 'url'
  return (
    <a href={href} {...(disari ? { target: '_blank', rel: 'noopener noreferrer' } : {})}
      onClick={() => say(hedef, blok, { action: c.action })}
      className={birlestir(BTN, 'w-full rounded-2xl border-transparent bg-aksan text-white hover:bg-aksan-koyu text-[15px]')}>
      <Ikon size={18} aria-hidden="true" />{c.label}
    </a>
  )
}

// ---------------------------------------------------------------- başlık / metin / ayraç
const Baslik = ({ blok }) => (blok.content?.text
  ? <h2 className="font-baslik text-[13px] font-bold tracking-[0.06em] uppercase text-metin-2 px-1 pt-2">{blok.content.text}</h2>
  : null)

// Düz metin: React metni kaçışlar; satır sonları CSS ile korunur.
const Metin = ({ blok }) => (blok.content?.text
  ? <p className="text-[15px] leading-relaxed text-metin px-1 whitespace-pre-line break-words">{blok.content.text}</p>
  : null)

const Ayrac = ({ blok }) => (blok.content?.style === 'bosluk'
  ? <div className="h-4" aria-hidden="true" />
  : <hr className="border-cizgi my-1" />)

// ---------------------------------------------------------------- video
// Oynatıcı yalnız dokununca yüklenir: kart hızlı açılır, ziyaretçi dokunmadan
// YouTube/Vimeo'ya istek gitmez (önizleme görseli de çekilmez).
function Video({ blok, hedef }) {
  const c = blok.content || {}
  const [acik, setAcik] = useState(false)
  const oynatici = videoOynatici(c)
  if (!oynatici) return null
  const saglayici = c.provider === 'vimeo' ? 'Vimeo' : 'YouTube'
  return (
    <figure className="rounded-2xl border border-cizgi bg-yuzey overflow-hidden">
      {acik ? (
        <iframe
          src={oynatici}
          title={c.title || `${saglayici} videosu`}
          className="w-full aspect-video block"
          allow="autoplay; fullscreen; picture-in-picture; encrypted-media"
          allowFullScreen
          referrerPolicy="strict-origin-when-cross-origin"
          sandbox="allow-scripts allow-same-origin allow-presentation allow-popups"
        />
      ) : (
        <button type="button" onClick={() => { setAcik(true); say(hedef, blok, { saglayici: c.provider }) }}
          className={birlestir('w-full aspect-video flex flex-col items-center justify-center gap-2 bg-lacivert-950 text-white', ODAK)}
          aria-label={`${c.title || 'Video'} — oynat (${saglayici})`}>
          <PlayCircle size={44} aria-hidden="true" />
          <span className="text-xs text-white/75">Oynatmak için dokunun · {saglayici}</span>
        </button>
      )}
      {c.title && <figcaption className="px-4 py-3 font-semibold text-[15px] text-metin">{c.title}</figcaption>}
    </figure>
  )
}

// ---------------------------------------------------------------- galeri
function Galeri({ blok }) {
  const c = blok.content || {}
  const gorseller = (c.images || []).map((g) => ({ url: gorselAdresi(g?.url), alt: g?.alt || '' })).filter((g) => g.url)
  const [hepsi, setHepsi] = useState(false)
  const [buyuk, setBuyuk] = useState(null)
  if (!gorseller.length) return null
  const ilk = hepsi ? gorseller : gorseller.slice(0, 6)
  const kalan = gorseller.length - ilk.length
  return (
    <section className="rounded-2xl border border-cizgi bg-yuzey p-3 flex flex-col gap-2.5" aria-label={c.title || 'Galeri'}>
      {c.title && <h2 className="font-semibold text-[15px] text-metin px-1">{c.title}</h2>}
      <ul className="grid grid-cols-3 gap-1.5">
        {ilk.map((g, i) => (
          <li key={g.url} className="relative">
            <button type="button" onClick={() => (i === ilk.length - 1 && kalan > 0 ? setHepsi(true) : setBuyuk(g))}
              className={birlestir('block w-full rounded-lg overflow-hidden', ODAK)}
              aria-label={i === ilk.length - 1 && kalan > 0 ? `${kalan} görsel daha göster` : g.alt || `Görsel ${i + 1}, büyüt`}>
              <img src={g.url} alt={g.alt} loading="lazy" className="w-full aspect-square object-cover" />
              {i === ilk.length - 1 && kalan > 0 && (
                <span className="absolute inset-0 bg-black/55 text-white font-bold text-lg flex items-center justify-center">+{kalan}</span>
              )}
            </button>
          </li>
        ))}
      </ul>
      {buyuk && <Buyutec gorsel={buyuk} onKapat={() => setBuyuk(null)} />}
    </section>
  )
}

function Buyutec({ gorsel, onKapat }) {
  const kapat = useRef(null)
  useEffect(() => {
    const once = document.activeElement
    kapat.current?.focus()
    const tus = (e) => { if (e.key === 'Escape') onKapat() }
    document.addEventListener('keydown', tus)
    return () => { document.removeEventListener('keydown', tus); once?.focus?.() }
  }, [onKapat])
  return (
    <div role="dialog" aria-modal="true" aria-label={gorsel.alt || 'Görsel'} className="fixed inset-0 z-50 bg-black/85 flex items-center justify-center p-4" onClick={onKapat}>
      <img src={gorsel.url} alt={gorsel.alt} className="max-w-full max-h-full rounded-lg object-contain" onClick={(e) => e.stopPropagation()} />
      <button ref={kapat} type="button" onClick={onKapat} aria-label="Kapat"
        className={birlestir('absolute top-4 right-4 w-10 h-10 rounded-full bg-white/15 text-white inline-flex items-center justify-center hover:bg-white/25', ODAK)}>
        <X size={20} aria-hidden="true" />
      </button>
    </div>
  )
}

// ---------------------------------------------------------------- konum
function Konum({ blok, hedef }) {
  const c = blok.content || {}
  const metin = konumMetni(c)
  const harita = haritaAdresi(c)
  if (!c.name || !metin) return null
  return (
    <div className="flex items-center gap-3 rounded-2xl border border-cizgi bg-yuzey px-3 py-2.5">
      <SimgeKutu ikon={MapPin} />
      <span className="min-w-0 flex-1">
        <span className="block font-semibold text-[14px] text-metin">{c.name}</span>
        <span className="block text-xs text-metin-2">{metin}</span>
      </span>
      {harita && (
        <a href={harita} target="_blank" rel="noopener noreferrer" onClick={() => say(hedef, blok, { eylem: 'yol_tarifi' })}
          className={birlestir('text-[13px] font-semibold text-aksan-koyu dark:text-aksan hover:underline shrink-0', ODAK)}>
          Yol tarifi
        </a>
      )}
    </div>
  )
}

// ---------------------------------------------------------------- koleksiyon
function Koleksiyon({ blok, hedef }) {
  const c = blok.content || {}
  const cocuklar = (blok.cocuklar || []).filter((k) => k.type === 'baglanti')
  if (!c.title || !cocuklar.length) return null
  return (
    <section className="flex flex-col gap-2" aria-label={c.title}>
      <div className="px-1 pt-1">
        <h2 className="font-baslik text-[15px] font-bold text-metin">{c.title}</h2>
        {c.description && <p className="text-[13px] text-metin-2">{c.description}</p>}
      </div>
      {cocuklar.map((k) => <Baglanti key={k.id} blok={k} hedef={hedef} />)}
    </section>
  )
}

const CIZIM = {
  baglanti: Baglanti, buton: Buton, baslik: Baslik, metin: Metin, ayrac: Ayrac,
  video: Video, galeri: Galeri, konum: Konum, koleksiyon: Koleksiyon,
}

export default function OzelBloklar({ bloklar, hedef }) {
  const liste = Array.isArray(bloklar) ? bloklariGrupla(bloklar.filter((b) => b && CIZIM[b.type])) : []
  if (!liste.length) return null
  return (
    <div className="flex flex-col gap-2.5">
      {liste.map((b) => {
        const C = CIZIM[b.type]
        return <C key={b.id} blok={b} hedef={hedef} />
      })}
    </div>
  )
}
