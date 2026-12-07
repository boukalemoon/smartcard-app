// Kullanıcı bloklarının (persona_blocks) düzenleyicileri. Ortak kabuk:
// kaydet / vazgeç / taşı / sil / diğer profillere kopyala / (yenide)
// görünürlük. Her tür yalnız kendi alanlarını ve içerik nesnesini kurar.
//
// Kurallar sunucudadır (persona_blok_icerik + persona_blok_plan_denetle);
// buradaki denetim yalnız kullanıcıya erken ve anlaşılır uyarı içindir.
import { useCallback, useEffect, useMemo, useState } from 'react'
import { ArrowDown, ArrowUp, Lock, Trash2, X } from 'lucide-react'
import { Dugme, Girdi, Alan, Secim } from '../../ui'
import { birlestir } from '../../bicim'
import { GorselYukle, GorunurlukSecici } from './parcalar'
import { adresKisa } from './yardim'
import { BUTON_EYLEMLERI, videoCoz } from '../../../lib/ozelBloklar'

const adresDuzelt = (u) => {
  const t = String(u || '').trim()
  if (!t) return ''
  return /^https?:\/\//i.test(t) ? t : `https://${t}`
}
const adresGecerli = (u) => {
  try {
    const x = new URL(u)
    return (x.protocol === 'https:' || x.protocol === 'http:') && !/[\s<>"]/.test(u) && u.length <= 2048
  } catch {
    return false
  }
}
const sayac = (s, n) => `${String(s || '').trim().length} / ${n}`

function MetinAlani({ id, value, onChange, maxLength, rows = 4, ...p }) {
  return (
    <textarea
      id={id} value={value} onChange={onChange} maxLength={maxLength} rows={rows}
      className="w-full rounded-[10px] border border-cizgi bg-yuzey px-3 py-2 text-[14px] text-metin placeholder:text-metin-2/70 focus:outline-none focus:ring-2 focus:ring-aksan/40"
      {...p}
    />
  )
}

function SecimDugmesi({ secili, kilitli, onClick, children, alt }) {
  return (
    <button
      type="button"
      aria-pressed={secili}
      onClick={onClick}
      className={birlestir(
        'flex-1 min-w-0 flex flex-col items-start gap-0.5 rounded-xl border px-3 py-2.5 text-left transition-colors',
        secili ? 'border-aksan ring-[3px] ring-aksan/15 bg-yuzey' : 'border-cizgi bg-yuzey hover:border-aksan/60',
      )}
    >
      <span className="text-[13px] font-semibold flex items-center gap-1.5">{children}</span>
      {alt && <span className="text-[11px] text-metin-2">{alt}</span>}
      {kilitli && (
        <span className="text-[11px] font-semibold text-metin-2 inline-flex items-center gap-1"><Lock size={11} aria-hidden="true" />Ücretli plan</span>
      )}
    </button>
  )
}

export function YukseltKutusu({ baslik, metin, ctx, onVazgec }) {
  return (
    <div role="status" className="rounded-xl border border-vurgu/40 bg-vurgu-acik/50 px-3.5 py-3 flex flex-col gap-2">
      <p className="text-[13px]"><b>{baslik}</b> {metin} Öğrenci planı ayda 49 ₺.</p>
      <div className="flex gap-2">
        <Dugme boyut="k" tur="ana" onClick={() => ctx.odemeyiAc?.('student', 'monthly')}>Planları gör</Dugme>
        {onVazgec && <Dugme boyut="k" tur="sessiz" onClick={onVazgec}>Vazgeç</Dugme>}
      </div>
    </div>
  )
}

// ------------------------------------------------------------------ kabuk
function Kabuk({ tur, kayit, icerik, denetle, ekYama, persona, profiller = [], islem, mesgul, onTaslak, onKapat, siraBilgisi, children }) {
  const [gorunurluk, setGorunurluk] = useState(kayit?.visibility || 'public')
  const [hedefler, setHedefler] = useState([])
  const [kopyaAcik, setKopyaAcik] = useState(false)
  const digerleri = profiller.filter((p) => p.id !== persona?.id)

  // Canlı önizleme taslağı izlesin; düzenleyici kapanınca taslak düşer.
  useEffect(() => {
    if (!icerik) return
    onTaslak?.({
      id: kayit?.id || 'yeni', type: tur, content: icerik, visibility: gorunurluk,
      enabled: kayit ? kayit.enabled : true,
      parent_id: ekYama && 'parent_id' in ekYama ? ekYama.parent_id : kayit?.parent_id ?? null,
    })
  }, [icerik, gorunurluk, kayit, tur, ekYama, onTaslak])
  useEffect(() => () => onTaslak?.(null), [onTaslak])

  const kaydet = async (e) => {
    e.preventDefault()
    if (!denetle()) return
    const ok = kayit
      ? await islem.blokGuncelle(kayit.id, { content: icerik, ...(ekYama || {}) }, 'Kaydedildi', hedefler)
      : await islem.blokEkle({ tur, content: icerik, visibility: gorunurluk, hedefler, parent_id: ekYama?.parent_id ?? null })
    if (ok) onKapat()
  }

  return (
    <form onSubmit={kaydet} className="flex flex-col gap-3.5" noValidate>
      {children}

      {!kayit && (
        <div className="flex flex-col gap-1.5">
          <span className="text-[13px] font-semibold" aria-hidden="true">Kimler görsün</span>
          <GorunurlukSecici etiket="Kimler görsün" deger={gorunurluk} ikiSeviye onChange={setGorunurluk} className="self-start w-[170px]" />
        </div>
      )}

      {digerleri.length > 0 && (
        <div className="rounded-xl border border-cizgi px-3.5 py-2.5 flex flex-col gap-2">
          <label className="flex items-start gap-2 text-[13px]">
            <input type="checkbox" checked={kopyaAcik} onChange={(e) => { setKopyaAcik(e.target.checked); if (!e.target.checked) setHedefler([]) }} className="w-4 h-4 mt-0.5 accent-aksan" />
            <span>
              <b className="font-semibold">Diğer profillerde de göster</b>
              <span className="block text-xs text-metin-2">Kopya olarak eklenir; her profilde ayrı düzenlenir, sırası ve görünürlüğü ayrıdır.</span>
            </span>
          </label>
          {kopyaAcik && (
            <div className="flex flex-wrap gap-x-4 gap-y-1.5 pl-6">
              {digerleri.map((p) => (
                <label key={p.id} className="inline-flex items-center gap-1.5 text-[13px]">
                  <input
                    type="checkbox"
                    checked={hedefler.includes(p.id)}
                    onChange={(e) => setHedefler((l) => (e.target.checked ? [...l, p.id] : l.filter((x) => x !== p.id)))}
                    className="w-4 h-4 accent-aksan"
                  />
                  {p.name || p.kind_label || 'Profil'}
                </label>
              ))}
            </div>
          )}
        </div>
      )}

      <div className="flex items-center gap-2 flex-wrap pt-1">
        {kayit && (
          <>
            <Dugme boyut="k" tur="sessiz" ikon={ArrowUp} aria-label="Yukarı taşı" disabled={mesgul || siraBilgisi?.ilk} onClick={() => islem.blokTasi(kayit.id, -1)} />
            <Dugme boyut="k" tur="sessiz" ikon={ArrowDown} aria-label="Aşağı taşı" disabled={mesgul || siraBilgisi?.son} onClick={() => islem.blokTasi(kayit.id, 1)} />
            <Dugme boyut="k" tur="sessiz" ikon={Trash2} className="text-red-600 dark:text-red-400" disabled={mesgul} onClick={() => islem.blokSil(kayit, onKapat)}>Sil</Dugme>
          </>
        )}
        <span className="flex-1" />
        <Dugme boyut="k" tur="sessiz" onClick={onKapat}>Vazgeç</Dugme>
        <Dugme boyut="k" tur="ana" type="submit" disabled={mesgul}>{kayit ? 'Kaydet' : 'Ekle'}</Dugme>
      </div>
    </form>
  )
}

// ------------------------------------------------------------------ bağlantı
function BaglantiAlanlari(p) {
  const { blok, kayit, kurallar, koleksiyonlar = [], ctx } = p
  const ilk = kayit?.content || {}
  const [url, setUrl] = useState(ilk.url || '')
  const [baslik, setBaslik] = useState(ilk.title || '')
  const [aciklama, setAciklama] = useState(ilk.description || '')
  const [duzen, setDuzen] = useState(ilk.layout || 'klasik')
  const [gorsel, setGorsel] = useState(ilk.image_url || '')
  const [ebeveyn, setEbeveyn] = useState(kayit?.parent_id || '')
  const [upsell, setUpsell] = useState(false)
  const [hata, setHata] = useState({})
  const a = blok.anahtar

  // Plan düşmeden önce öne çıkan yapılmış blok öne çıkan kalabilir (sunucu
  // da böyle davranıyor); yeniden seçmek için ücretli plan gerekir.
  const oneCikanAcik = !!kurallar?.one_cikan
  const oneCikanKilitli = !oneCikanAcik && ilk.layout !== 'one_cikan'

  const icerik = useMemo(() => {
    const c = { url: adresDuzelt(url), title: baslik.trim(), layout: duzen }
    if (aciklama.trim()) c.description = aciklama.trim()
    if (gorsel) c.image_url = gorsel
    return c
  }, [url, baslik, aciklama, duzen, gorsel])
  const ekYama = useMemo(
    () => ((ebeveyn || null) !== (kayit?.parent_id || null) ? { parent_id: ebeveyn || null } : null),
    [ebeveyn, kayit],
  )

  const adrestenBaslik = () => {
    const d = adresDuzelt(url)
    if (d !== url) setUrl(d)
    if (!baslik.trim() && adresGecerli(d)) setBaslik(adresKisa(d).split('/')[0].slice(0, 80))
  }
  const denetle = () => {
    const h = {}
    if (!adresGecerli(icerik.url)) h.url = 'Geçerli bir web adresi girin (https://…).'
    if (!icerik.title) h.title = 'Başlık gerekli.'
    setHata(h)
    return !Object.keys(h).length
  }

  return (
    <Kabuk {...p} tur="baglanti" icerik={icerik} denetle={denetle} ekYama={ekYama}>
      <Alan etiket="Adres" id={`blok-url-${a}`} hata={hata.url} ipucu="Yalnız http:// ve https:// adresler kabul edilir. Başlık boşsa adresten doldurulur.">
        <Girdi id={`blok-url-${a}`} value={url} onChange={(e) => setUrl(e.target.value)} onBlur={adrestenBaslik}
          inputMode="url" autoComplete="url" spellCheck={false} maxLength={2048} placeholder="https://ornek.com"
          aria-invalid={!!hata.url} className="h-9 text-[14px]" />
      </Alan>
      <Alan etiket="Başlık" id={`blok-baslik-${a}`} hata={hata.title} ipucu={sayac(baslik, 80)}>
        <Girdi id={`blok-baslik-${a}`} value={baslik} onChange={(e) => setBaslik(e.target.value)} maxLength={80} aria-invalid={!!hata.title} className="h-9 text-[14px]" />
      </Alan>
      <Alan etiket="Açıklama (isteğe bağlı)" id={`blok-aciklama-${a}`} ipucu={sayac(aciklama, 140)}>
        <Girdi id={`blok-aciklama-${a}`} value={aciklama} onChange={(e) => setAciklama(e.target.value)} maxLength={140} className="h-9 text-[14px]" />
      </Alan>

      <div className="flex flex-col gap-1.5">
        <span className="text-[13px] font-semibold" id={`blok-duzen-${a}`}>Düzen</span>
        <div className="flex gap-2" role="group" aria-labelledby={`blok-duzen-${a}`}>
          <SecimDugmesi secili={duzen === 'klasik'} onClick={() => { setDuzen('klasik'); setUpsell(false) }}>Klasik</SecimDugmesi>
          <SecimDugmesi secili={duzen === 'one_cikan'} kilitli={oneCikanKilitli}
            onClick={() => (oneCikanKilitli ? setUpsell(true) : setDuzen('one_cikan'))}>Öne çıkan</SecimDugmesi>
        </div>
        {upsell && (
          <YukseltKutusu ctx={ctx} onVazgec={() => setUpsell(false)} baslik="Öne çıkan düzen ücretli planlarda."
            metin="Kapak görselli büyük kart, en önemli bağlantınıza daha çok tıklama getirir." />
        )}
        {!oneCikanAcik && ilk.layout === 'one_cikan' && (
          <p className="text-xs text-metin-2">Bu bağlantı öne çıkan düzende kalabilir. Klasiğe çevirirseniz yeniden öne çıkarmak için ücretli plan gerekir.</p>
        )}
      </div>

      <GorselYukle kimlik={`gorsel-blok-${a}`} kova="avatars" kare={duzen !== 'one_cikan'}
        etiket={duzen === 'one_cikan' ? 'Kapak görseli (16:9)' : 'Küçük görsel (isteğe bağlı)'}
        mevcut={gorsel || null} eskisiniSil={false} bildir={ctx.showToast}
        onYuklendi={(u) => setGorsel(u)} onKaldir={() => setGorsel('')} />

      {koleksiyonlar.length > 0 && (
        <Alan etiket="Koleksiyon" id={`blok-kol-${a}`} ipucu="Kartta bu koleksiyonun başlığı altında gruplanır.">
          <Secim etiket="Koleksiyon" value={ebeveyn} onChange={setEbeveyn} className="self-start min-w-[200px]">
            <option value="">Koleksiyonsuz</option>
            {koleksiyonlar.map((k) => <option key={k.id} value={k.id}>{k.content?.title}</option>)}
          </Secim>
        </Alan>
      )}
    </Kabuk>
  )
}

// ------------------------------------------------------------------ buton
function ButonAlanlari(p) {
  const { blok, kayit } = p
  const ilk = kayit?.content || {}
  const [eylem, setEylem] = useState(ilk.action || 'whatsapp')
  const [deger, setDeger] = useState(ilk.value || '')
  const [etiket, setEtiket] = useState(ilk.label || BUTON_EYLEMLERI[ilk.action || 'whatsapp'].etiket)
  const [hata, setHata] = useState({})
  const a = blok.anahtar

  const eylemDegistir = (v) => {
    // Kullanıcı etiketi değiştirmediyse yeni eylemin önerisine geç.
    if (Object.values(BUTON_EYLEMLERI).some((x) => x.etiket === etiket)) setEtiket(BUTON_EYLEMLERI[v].etiket)
    setEylem(v)
  }
  const icerik = useMemo(() => ({
    action: eylem,
    value: eylem === 'url' ? adresDuzelt(deger) : deger.trim(),
    label: etiket.trim(),
  }), [eylem, deger, etiket])
  const denetle = () => {
    const h = {}
    const v = icerik.value
    if (eylem === 'whatsapp' || eylem === 'tel') {
      if (!/^\+?[0-9]{7,15}$/.test(v.replace(/[\s().-]/g, ''))) h.value = 'Geçerli bir telefon numarası girin (ülke koduyla, örn. +90…).'
    } else if (eylem === 'email') {
      if (!/^[^@\s<>"(),;:]+@[^@\s<>"(),;:]+\.[^@\s<>"(),;:]+$/.test(v)) h.value = 'Geçerli bir e-posta adresi girin.'
    } else if (!adresGecerli(v)) h.value = 'Geçerli bir web adresi girin (https://…).'
    if (!icerik.label) h.label = 'Buton yazısı gerekli.'
    setHata(h)
    return !Object.keys(h).length
  }

  return (
    <Kabuk {...p} tur="buton" icerik={icerik} denetle={denetle}>
      <div className="flex flex-col gap-1.5">
        <span className="text-[13px] font-semibold" id={`blok-eylem-${a}`}>Dokununca</span>
        <div className="grid grid-cols-2 sm:grid-cols-4 gap-2" role="group" aria-labelledby={`blok-eylem-${a}`}>
          {Object.entries(BUTON_EYLEMLERI).map(([k, x]) => (
            <SecimDugmesi key={k} secili={eylem === k} onClick={() => eylemDegistir(k)}>{x.ad}</SecimDugmesi>
          ))}
        </div>
      </div>
      <Alan etiket={eylem === 'email' ? 'E-posta adresi' : eylem === 'url' ? 'Adres' : 'Telefon numarası'} id={`blok-deger-${a}`} hata={hata.value}>
        <Girdi id={`blok-deger-${a}`} value={deger} onChange={(e) => setDeger(e.target.value)} placeholder={BUTON_EYLEMLERI[eylem].yer}
          inputMode={eylem === 'email' ? 'email' : eylem === 'url' ? 'url' : 'tel'} spellCheck={false} maxLength={eylem === 'url' ? 2048 : 254}
          aria-invalid={!!hata.value} className="h-9 text-[14px]" />
      </Alan>
      <Alan etiket="Buton yazısı" id={`blok-etiket-${a}`} hata={hata.label} ipucu={sayac(etiket, 40)}>
        <Girdi id={`blok-etiket-${a}`} value={etiket} onChange={(e) => setEtiket(e.target.value)} maxLength={40} aria-invalid={!!hata.label} className="h-9 text-[14px]" />
      </Alan>
    </Kabuk>
  )
}

// ------------------------------------------------------------------ başlık / metin / ayraç
function BaslikAlanlari(p) {
  const [metin, setMetin] = useState(p.kayit?.content?.text || '')
  const [hata, setHata] = useState(null)
  const icerik = useMemo(() => ({ text: metin.trim() }), [metin])
  const denetle = () => { const h = icerik.text ? null : 'Başlık gerekli.'; setHata(h); return !h }
  return (
    <Kabuk {...p} tur="baslik" icerik={icerik} denetle={denetle}>
      <Alan etiket="Başlık" id={`blok-text-${p.blok.anahtar}`} hata={hata} ipucu={`Kartta bölüm başlığı olarak görünür · ${sayac(metin, 80)}`}>
        <Girdi id={`blok-text-${p.blok.anahtar}`} value={metin} onChange={(e) => setMetin(e.target.value.replace(/[\r\n]/g, ' '))} maxLength={80} className="h-9 text-[14px]" />
      </Alan>
    </Kabuk>
  )
}

function MetinAlanlari(p) {
  const [metin, setMetin] = useState(p.kayit?.content?.text || '')
  const [hata, setHata] = useState(null)
  const icerik = useMemo(() => ({ text: metin.trim() }), [metin])
  const denetle = () => { const h = icerik.text ? null : 'Metin gerekli.'; setHata(h); return !h }
  return (
    <Kabuk {...p} tur="metin" icerik={icerik} denetle={denetle}>
      <Alan etiket="Metin" id={`blok-text-${p.blok.anahtar}`} hata={hata} ipucu={`Düz metin; satır sonları korunur · ${sayac(metin, 1000)}`}>
        <MetinAlani id={`blok-text-${p.blok.anahtar}`} value={metin} onChange={(e) => setMetin(e.target.value)} maxLength={1000} rows={5} />
      </Alan>
    </Kabuk>
  )
}

function AyracAlanlari(p) {
  const [stil, setStil] = useState(p.kayit?.content?.style || 'cizgi')
  const icerik = useMemo(() => ({ style: stil }), [stil])
  return (
    <Kabuk {...p} tur="ayrac" icerik={icerik} denetle={() => true}>
      <div className="flex gap-2" role="group" aria-label="Ayraç türü">
        <SecimDugmesi secili={stil === 'cizgi'} onClick={() => setStil('cizgi')} alt="İnce bir yatay çizgi">Çizgi</SecimDugmesi>
        <SecimDugmesi secili={stil === 'bosluk'} onClick={() => setStil('bosluk')} alt="Yalnız boşluk">Boşluk</SecimDugmesi>
      </div>
    </Kabuk>
  )
}

// ------------------------------------------------------------------ video
function VideoAlanlari(p) {
  const ilk = p.kayit?.content || {}
  const [url, setUrl] = useState(ilk.url || '')
  const [baslik, setBaslik] = useState(ilk.title || '')
  const [hata, setHata] = useState(null)
  const cozum = useMemo(() => videoCoz(url), [url])
  const icerik = useMemo(() => {
    const c = { url: url.trim() }
    if (baslik.trim()) c.title = baslik.trim()
    return c
  }, [url, baslik])
  // Önizleme sunucunun saklayacağı biçimi (sağlayıcı + kimlik) çizer.
  const ustTaslak = p.onTaslak
  const onTaslak = useCallback(
    (t) => ustTaslak?.(t && { ...t, content: cozum ? { ...cozum, title: icerik.title } : t.content }),
    [ustTaslak, cozum, icerik.title],
  )
  const denetle = () => { const h = cozum ? null : 'YouTube ya da Vimeo video adresi girin (https://…).'; setHata(h); return !h }
  return (
    <Kabuk {...p} tur="video" icerik={icerik} denetle={denetle} onTaslak={onTaslak}>
      <Alan etiket="Video adresi" id={`blok-video-${p.blok.anahtar}`} hata={hata}
        ipucu={cozum ? `${cozum.provider === 'youtube' ? 'YouTube' : 'Vimeo'} videosu tanındı. Oynatıcı ziyaretçi dokununca yüklenir.` : 'YouTube ya da Vimeo. Oynatıcı ziyaretçi dokununca yüklenir; kart hızlı açılır.'}>
        <Girdi id={`blok-video-${p.blok.anahtar}`} value={url} onChange={(e) => setUrl(e.target.value)} inputMode="url" spellCheck={false} maxLength={300}
          placeholder="https://www.youtube.com/watch?v=…" aria-invalid={!!hata} className="h-9 text-[14px]" />
      </Alan>
      <Alan etiket="Başlık (isteğe bağlı)" id={`blok-vbaslik-${p.blok.anahtar}`} ipucu={sayac(baslik, 80)}>
        <Girdi id={`blok-vbaslik-${p.blok.anahtar}`} value={baslik} onChange={(e) => setBaslik(e.target.value)} maxLength={80} className="h-9 text-[14px]" />
      </Alan>
    </Kabuk>
  )
}

// ------------------------------------------------------------------ galeri
function GaleriAlanlari(p) {
  const { kayit, kurallar, ctx, blok } = p
  const ilk = kayit?.content || {}
  const [baslik, setBaslik] = useState(ilk.title || '')
  const [gorseller, setGorseller] = useState(ilk.images || [])
  const [hata, setHata] = useState(null)
  // Plan düşmüşse mevcut görseller kalır; yeni görsel planın sınırına kadar.
  const sinir = Math.max(kurallar?.galeri_gorsel_sinir ?? 12, (ilk.images || []).length)
  const doldu = gorseller.length >= sinir
  const icerik = useMemo(() => {
    const c = { images: gorseller.map((g) => (g.alt?.trim() ? { url: g.url, alt: g.alt.trim() } : { url: g.url })) }
    if (baslik.trim()) c.title = baslik.trim()
    return c
  }, [baslik, gorseller])
  const denetle = () => { const h = gorseller.length ? null : 'En az bir görsel yükleyin.'; setHata(h); return !h }
  return (
    <Kabuk {...p} tur="galeri" icerik={icerik} denetle={denetle}>
      <Alan etiket="Galeri başlığı (isteğe bağlı)" id={`blok-gbaslik-${blok.anahtar}`} ipucu={sayac(baslik, 80)}>
        <Girdi id={`blok-gbaslik-${blok.anahtar}`} value={baslik} onChange={(e) => setBaslik(e.target.value)} maxLength={80} className="h-9 text-[14px]" />
      </Alan>
      <div className="flex flex-col gap-2">
        <span className="text-[13px] font-semibold">Görseller <span className="font-normal text-metin-2">· {gorseller.length} / {sinir}</span></span>
        {gorseller.length > 0 && (
          <ul className="grid grid-cols-1 sm:grid-cols-2 gap-2">
            {gorseller.map((g, i) => (
              <li key={g.url} className="flex items-center gap-2 rounded-xl border border-cizgi p-2">
                <img src={g.url} alt="" className="w-12 h-12 rounded-lg object-cover shrink-0" />
                <Girdi aria-label={`${i + 1}. görselin açıklaması`} value={g.alt || ''} maxLength={120} placeholder="Görsel açıklaması (erişilebilirlik)"
                  onChange={(e) => setGorseller((l) => l.map((x, j) => (j === i ? { ...x, alt: e.target.value } : x)))} className="h-8 text-[13px]" />
                <button type="button" aria-label={`${i + 1}. görseli kaldır`} onClick={() => setGorseller((l) => l.filter((_, j) => j !== i))}
                  className="w-8 h-8 shrink-0 inline-flex items-center justify-center rounded-lg text-metin-2 hover:text-red-600 hover:bg-yuzey-2"><X size={15} /></button>
              </li>
            ))}
          </ul>
        )}
        {!doldu && (
          <GorselYukle kimlik={`gorsel-galeri-${blok.anahtar}`} kova="avatars" etiket="Görsel ekle" mevcut={null} eskisiniSil={false} bildir={ctx.showToast}
            onYuklendi={(u) => setGorseller((l) => (l.length < sinir ? [...l, { url: u, alt: '' }] : l))} />
        )}
        {doldu && !kurallar?.ucretli && (
          <YukseltKutusu ctx={ctx} baslik={`Ücretsiz planda ${kurallar?.galeri_gorsel_sinir ?? 3} görsel.`} metin="Daha fazla görsel eklemek için üst pakete geçin: ücretli planlarda galeri başına 12 görsel ve her şirket profiline ayrı galeri." />
        )}
        {hata && <span className="text-xs text-red-600 dark:text-red-400">{hata}</span>}
      </div>
    </Kabuk>
  )
}

// ------------------------------------------------------------------ konum
function KonumAlanlari(p) {
  const ilk = p.kayit?.content || {}
  const a = p.blok.anahtar
  const [ad, setAd] = useState(ilk.name || '')
  const [ilce, setIlce] = useState(ilk.district || '')
  const [il, setIl] = useState(ilk.city || '')
  const [adres, setAdres] = useState(ilk.address || '')
  const [ayrinti, setAyrinti] = useState(ilk.precision || 'ilce')
  const [hata, setHata] = useState({})
  const icerik = useMemo(() => {
    const c = { name: ad.trim(), district: ilce.trim(), city: il.trim(), precision: ayrinti }
    if (adres.trim()) c.address = adres.trim()
    return c
  }, [ad, ilce, il, adres, ayrinti])
  const denetle = () => {
    const h = {}
    if (!icerik.name) h.name = 'Yer adı gerekli.'
    if (!icerik.city) h.city = 'Şehir gerekli.'
    if (ayrinti === 'tam' && !icerik.address) h.address = 'Tam adres seçiliyken adres gerekli.'
    setHata(h)
    return !Object.keys(h).length
  }
  return (
    <Kabuk {...p} tur="konum" icerik={icerik} denetle={denetle}>
      <Alan etiket="Yer adı" id={`blok-kad-${a}`} hata={hata.name} ipucu="Örn. TrendTech ofisi">
        <Girdi id={`blok-kad-${a}`} value={ad} onChange={(e) => setAd(e.target.value)} maxLength={80} className="h-9 text-[14px]" />
      </Alan>
      <div className="grid grid-cols-2 gap-3">
        <Alan etiket="İlçe" id={`blok-ilce-${a}`}>
          <Girdi id={`blok-ilce-${a}`} value={ilce} onChange={(e) => setIlce(e.target.value)} maxLength={60} className="h-9 text-[14px]" />
        </Alan>
        <Alan etiket="Şehir" id={`blok-il-${a}`} hata={hata.city}>
          <Girdi id={`blok-il-${a}`} value={il} onChange={(e) => setIl(e.target.value)} maxLength={60} className="h-9 text-[14px]" />
        </Alan>
      </div>
      <Alan etiket="Açık adres" id={`blok-adres-${a}`} hata={hata.address} ipucu="Yalnız aşağıda tam adres seçerseniz kartta görünür.">
        <Girdi id={`blok-adres-${a}`} value={adres} onChange={(e) => setAdres(e.target.value)} maxLength={200} className="h-9 text-[14px]" />
      </Alan>
      <div className="flex flex-col gap-1.5">
        <span className="text-[13px] font-semibold" id={`blok-ayr-${a}`}>Kartta ne kadar ayrıntı görünsün</span>
        <div className="flex gap-2" role="group" aria-labelledby={`blok-ayr-${a}`}>
          <SecimDugmesi secili={ayrinti === 'ilce'} onClick={() => setAyrinti('ilce')} alt="Açık adres karta hiç gönderilmez">Yalnız ilçe ve şehir</SecimDugmesi>
          <SecimDugmesi secili={ayrinti === 'tam'} onClick={() => setAyrinti('tam')} alt="Adres ve yol tarifi bağlantısı">Tam adres</SecimDugmesi>
        </div>
        <p className="text-xs text-metin-2">Seçim tamamen sizde; varsayılan yalnız ilçe ve şehir.</p>
      </div>
    </Kabuk>
  )
}

// ------------------------------------------------------------------ koleksiyon
function KoleksiyonAlanlari(p) {
  const ilk = p.kayit?.content || {}
  const a = p.blok.anahtar
  const [baslik, setBaslik] = useState(ilk.title || '')
  const [aciklama, setAciklama] = useState(ilk.description || '')
  const [hata, setHata] = useState(null)
  const icerik = useMemo(() => {
    const c = { title: baslik.trim() }
    if (aciklama.trim()) c.description = aciklama.trim()
    return c
  }, [baslik, aciklama])
  const denetle = () => { const h = icerik.title ? null : 'Koleksiyon adı gerekli.'; setHata(h); return !h }
  return (
    <Kabuk {...p} tur="koleksiyon" icerik={icerik} denetle={denetle}>
      <Alan etiket="Koleksiyon adı" id={`blok-kbaslik-${a}`} hata={hata} ipucu={sayac(baslik, 80)}>
        <Girdi id={`blok-kbaslik-${a}`} value={baslik} onChange={(e) => setBaslik(e.target.value)} maxLength={80} placeholder="Örn. Şirketlerim" className="h-9 text-[14px]" />
      </Alan>
      <Alan etiket="Açıklama (isteğe bağlı)" id={`blok-kaciklama-${a}`} ipucu={sayac(aciklama, 140)}>
        <Girdi id={`blok-kaciklama-${a}`} value={aciklama} onChange={(e) => setAciklama(e.target.value)} maxLength={140} className="h-9 text-[14px]" />
      </Alan>
      <p className="text-xs text-metin-2">Bağlantıları bu koleksiyona, bağlantının düzenleyicisindeki "Koleksiyon" seçiminden alırsınız. Koleksiyonu silmek içindeki bağlantıları silmez.</p>
    </Kabuk>
  )
}

const ALANLAR = {
  baglanti: BaglantiAlanlari, buton: ButonAlanlari, baslik: BaslikAlanlari, metin: MetinAlanlari, ayrac: AyracAlanlari,
  video: VideoAlanlari, galeri: GaleriAlanlari, konum: KonumAlanlari, koleksiyon: KoleksiyonAlanlari,
}

// blok: panel satırı (veri = kayıt; yeniTur = henüz kaydedilmemiş tür)
export default function OzelBlokDuzenleyici(p) {
  const tur = p.blok.veri?.type || p.blok.yeniTur
  const Bilesen = ALANLAR[tur]
  if (!Bilesen) return null
  return <Bilesen {...p} kayit={p.blok.veri || null} />
}
