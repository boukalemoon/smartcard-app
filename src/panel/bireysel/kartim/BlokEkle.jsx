// "Blok ekle" paneli (tasarım: BlokEkle). İki tür kutu var:
//  * Kullanıcı blokları (persona_blocks): profile yeni kayıt ekler. Plan
//    kuralları sunucudan gelir (persona_editor.blok_kurallari); sınırı sunucu
//    uygular, burada yalnız gösterilir.
//  * Hazır bloklar (randevu, ödeme…): profilin mevcut alanlarının görünümü;
//    içeriği girilmemişse buradan listeye alınır.
// Arka ucu olmayan tür (Form, Adım 3) "Yakında" olarak devre dışı durur.
import { useState } from 'react'
import { X, ClipboardList, Lock } from 'lucide-react'
import { Dugme, Kart } from '../../ui'
import { birlestir } from '../../bicim'
import { Yakinda } from './parcalar'
import { TUR } from '../../../lib/ozelBloklar'

const GRUPLAR = [
  { ad: 'Bağlantılar ve düzen', turler: ['baglanti', 'buton', 'koleksiyon', 'baslik', 'metin', 'ayrac'] },
  { ad: 'İçerik ve etkileşim', turler: ['video', 'galeri', 'konum'], yakinda: [{ anahtar: 'form', ad: 'Form', ikon: ClipboardList, not: 'Ayda 10 konuşma' }] },
]

const KILIT_METNI = {
  koleksiyon: <><b>Koleksiyon ücretli planlarda.</b> Bağlantılarınızı şirket ya da konu başlıkları altında gruplar.</>,
  video: <><b>Ücretsiz planda hesap başına 1 video.</b> Diğer şirket profillerinize de video eklemek için üst pakete geçin; ücretli planlarda video sınırsız.</>,
  galeri: <><b>Ücretsiz planda hesap başına 1 galeri (3 görsel).</b> Her şirket profiline ayrı galeri için üst pakete geçin; ücretli planlarda galeri sınırsız, galeri başına 12 görsel.</>,
}

function Kutu({ ikon, ad, yakinda, onClick, kapali, kilitli, not }) {
  const Ikon = ikon
  return (
    <button
      type="button"
      disabled={yakinda || kapali}
      onClick={onClick}
      aria-label={kilitli ? `${ad} · ücretli plan` : undefined}
      className={birlestir(
        'flex flex-col items-center gap-1.5 px-2 py-3 rounded-xl border border-cizgi bg-yuzey text-xs font-semibold text-center min-w-0',
        yakinda || kapali ? 'cursor-not-allowed text-metin-2' : 'hover:border-aksan transition-colors',
      )}
    >
      <span className={birlestir('relative w-[34px] h-[34px] rounded-[9px] inline-flex items-center justify-center bg-yuzey-2', yakinda || kapali ? 'text-metin-2' : 'text-metin')}>
        <Ikon size={16} aria-hidden="true" />
        {kilitli && (
          <span className="absolute -right-1 -bottom-1 w-4 h-4 rounded-full bg-vurgu text-white inline-flex items-center justify-center" aria-hidden="true">
            <Lock size={9} />
          </span>
        )}
      </span>
      <span className="leading-tight">{ad}</span>
      {yakinda && <Yakinda />}
      {not && <span className="text-[10px] font-medium text-metin-2 leading-tight">{not}</span>}
    </button>
  )
}

// Bir türün bu profilde ve bu planda eklenip eklenemeyeceği.
// Video ve galeri hakkı ücretsizde HESAP başına sayılır (bütün profiller);
// sayı sunucudan gelir (persona_editor.hesap_sayilari).
function turDurumu(tur, { kurallar, ozelBloklar, doldu, taslakTur, hesapSayilari }) {
  const sayi = hesapSayilari?.[tur] ?? ozelBloklar.filter((k) => k.type === tur).length
  if (taslakTur === tur) return { kapali: true, not: 'Düzenleniyor' }
  if (doldu) return { kapali: true, not: 'Sınır doldu' }
  if (tur === 'koleksiyon' && !kurallar.koleksiyon) return { kilitli: true, not: 'Ücretli plan' }
  if (tur === 'video') {
    const s = kurallar.video_sinir
    if (s != null && sayi >= s) return { kilitli: true, not: 'Hesaptaki ücretsiz video kullanıldı' }
    return { not: s != null ? `Hesap başına ${s} video ücretsiz` : 'Sınırsız' }
  }
  if (tur === 'galeri') {
    const s = kurallar.galeri_sinir
    if (s != null && sayi >= s) return { kilitli: true, not: 'Hesaptaki ücretsiz galeri kullanıldı' }
    return { not: kurallar.ucretli ? `Galeri başına ${kurallar.galeri_gorsel_sinir} görsel` : `Hesap başına 1 galeri · ${kurallar.galeri_gorsel_sinir} görsel` }
  }
  return { not: 'Ücretsiz' }
}

export default function BlokEkle({
  eklenebilir, onEkle, onYeni, onKapat, plan, ozelBloklar = [], ozelSinir = null, kurallar = {}, onYukselt, profilAdi, taslakTur, hesapSayilari,
}) {
  const ozelSayi = ozelBloklar.length
  const doldu = ozelSinir != null && ozelSayi >= ozelSinir
  const baglam = { kurallar, ozelBloklar, doldu, taslakTur, hesapSayilari }
  // Kilitli bir türe tıklanınca neden kilitli olduğu açıklanır, sonra plan.
  const [kilitNedeni, setKilitNedeni] = useState(null)
  return (
    <Kart vurgu="aksan" className="p-5 flex flex-col gap-3.5" aria-labelledby="kartim-blok-ekle" id="kartim-blok-ekle-panel">
      <div className="flex justify-between items-start gap-3">
        <div className="min-w-0">
          <h2 id="kartim-blok-ekle" className="font-baslik text-[15px] font-bold">Blok ekle</h2>
          {profilAdi && <p className="text-xs text-metin-2">Yeni blok yalnız <b className="font-semibold text-metin">{profilAdi}</b> profiline eklenir; diğer profilleriniz etkilenmez.</p>}
        </div>
        <div className="flex items-center gap-2 shrink-0">
          {ozelSinir != null && (
            <span className="text-xs text-metin-2 whitespace-nowrap"><b className="font-semibold text-metin">{ozelSayi} / {ozelSinir}</b> temel blok</span>
          )}
          <button type="button" aria-label="Kapat" onClick={onKapat} className="w-8 h-8 inline-flex items-center justify-center rounded-lg text-metin-2 hover:text-metin hover:bg-yuzey-2">
            <X size={18} aria-hidden="true" />
          </button>
        </div>
      </div>

      {GRUPLAR.map((g) => (
        <section key={g.ad} className="flex flex-col gap-2" aria-label={g.ad}>
          <h3 className="text-[11px] font-bold tracking-[0.06em] uppercase text-metin-2">{g.ad}</h3>
          <div className="grid grid-cols-3 sm:grid-cols-4 lg:grid-cols-6 gap-2">
            {g.turler.map((t) => {
              const d = turDurumu(t, baglam)
              return (
                <Kutu key={t} ikon={TUR[t].ikon} ad={TUR[t].ad} kapali={d.kapali} kilitli={d.kilitli} not={d.not}
                  onClick={() => (d.kilitli ? setKilitNedeni(t) : onYeni(t))} />
              )
            })}
            {g.ad === 'İçerik ve etkileşim' && eklenebilir.map((b) => <Kutu key={b.anahtar} ikon={b.ikon} ad={b.ad} not="Mevcut" onClick={() => onEkle(b.anahtar)} />)}
            {(g.yakinda || []).map((t) => <Kutu key={t.anahtar} ikon={t.ikon} ad={t.ad} not={t.not} yakinda />)}
          </div>
        </section>
      ))}

      {kilitNedeni && (
        <div role="status" className="rounded-xl border border-vurgu/40 bg-vurgu-acik/50 px-3.5 py-3 flex flex-col gap-2">
          <p className="text-[13px]">{KILIT_METNI[kilitNedeni]} Öğrenci planı ayda 49 ₺.</p>
          <div className="flex gap-2">
            <Dugme boyut="k" tur="ana" onClick={onYukselt}>Planları gör</Dugme>
            <Dugme boyut="k" tur="sessiz" onClick={() => setKilitNedeni(null)}>Vazgeç</Dugme>
          </div>
        </div>
      )}
      <p className="text-xs text-metin-2">
        Eklenen blok listeye alınır; içeriğini girip kimlerin göreceğini siz seçersiniz.
        {plan ? ` ${plan}` : ''}
      </p>
      {!kurallar.ucretli && (
        <p className="text-xs text-metin-2">
          Ücretli planlarda: sınırsız blok, koleksiyon, öne çıkan bağlantı, sınırsız video ve galeri.{' '}
          <button type="button" onClick={onYukselt} className="font-semibold text-aksan-koyu dark:text-aksan hover:underline">Planları karşılaştır</button>
        </p>
      )}
    </Kart>
  )
}
