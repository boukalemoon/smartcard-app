// Üst bölüm: kartın başı — ad, unvan, şirket, fotoğraf, kapak ve tema rengi.
// Ad soyad tüm profillerde ortaktır. Unvan ve şirket PROFİL BAŞINADIR: ana
// profil temel bilgiyi tutar; diğer profiller kendi değerini taşır (boşsa
// ana profildeki kullanılır). "Bu profilde görünen ad" da profile özeldir.
import { useState } from 'react'
import { Kart, Avatar, Dugme, Girdi, Alan } from '../../ui'
import { GorselYukle, GorunurlukSecici, SeviyeRozeti } from './parcalar'
import { alanDegeri, ortakSeviye } from './yardim'

function Form({ ctx, editor, islem, onBitti }) {
  const p = ctx.profile || {}
  const anaProfil = !!editor.persona?.is_primary
  // Form, bu profilde GÖRÜNEN değerle açılır (profile özel değer varsa o).
  const etkin = (k) => {
    const v = alanDegeri(editor.fields.find((f) => f.key === k))
    return typeof v === 'string' ? v : (p[k] || '')
  }
  const [d, setD] = useState({ name: p.name || '', title: etkin('title'), company: etkin('company'), gorunen: editor.persona?.display_name || '' })
  const [kaydediliyor, setKaydediliyor] = useState(false)
  // Kapak: ana profilde hesabın kapağı; diğerinde profile özel, yoksa ana kapak.
  const ozelKapak = !anaProfil ? editor.persona?.background_image_url || null : null
  const kapak = anaProfil ? p.background_image_url : (ozelKapak || p.background_image_url)
  const alanlar = ['title', 'company'].map((k) => editor.fields.find((f) => f.key === k)).filter(Boolean)

  const kaydet = async (e) => {
    e.preventDefault()
    setKaydediliyor(true)
    const tamam = await islem.ustBilgiKaydet(d)
    setKaydediliyor(false)
    if (tamam) onBitti()
  }

  return (
    <form onSubmit={kaydet} className="flex flex-col gap-4 border-t border-cizgi pt-4">
      <div className="grid sm:grid-cols-3 gap-3">
        <Alan etiket="Ad soyad" id="ust-ad" ipucu="Tüm profillerde ortak"><Girdi id="ust-ad" value={d.name} maxLength={100} onChange={(e) => setD({ ...d, name: e.target.value })} className="h-10 text-[14px]" /></Alan>
        <Alan etiket="Unvan" id="ust-unvan" ipucu={anaProfil ? 'Ana profil' : 'Yalnız bu profil'}><Girdi id="ust-unvan" value={d.title} maxLength={100} onChange={(e) => setD({ ...d, title: e.target.value })} className="h-10 text-[14px]" /></Alan>
        <Alan etiket="Şirket / kurum" id="ust-sirket" ipucu={anaProfil ? 'Ana profil' : 'Yalnız bu profil'}><Girdi id="ust-sirket" value={d.company} maxLength={100} onChange={(e) => setD({ ...d, company: e.target.value })} className="h-10 text-[14px]" /></Alan>
      </div>
      {!anaProfil && (
        <p className="text-xs text-metin-2 -mt-2">
          Unvan ve şirket bu profile özeldir; diğer profilleriniz değişmez. Boş bırakırsanız ana profildeki bilgi görünür.
          Bu profilde hiç göstermemek için görünürlüğü “Gizli” yapın.
        </p>
      )}
      <div className="grid sm:grid-cols-[1fr_auto] gap-3 items-start">
        <Alan etiket="Bu profilde görünen ad" id="ust-gorunen" ipucu="Boş bırakırsanız ad soyadınız görünür. Yalnız bu profili etkiler.">
          <Girdi id="ust-gorunen" value={d.gorunen} maxLength={80} placeholder={d.name} onChange={(e) => setD({ ...d, gorunen: e.target.value })} className="h-10 text-[14px]" />
        </Alan>
        <div className="flex flex-col gap-1.5">
          <span className="text-[13px] font-semibold">Unvan ve şirket</span>
          <GorunurlukSecici etiket="Unvan ve şirket görünürlüğü" deger={ortakSeviye(alanlar)} onChange={(v) => islem.alanlarAyarla(['title', 'company'], v)} className="sm:w-[170px]" />
        </div>
      </div>
      <div className="grid sm:grid-cols-2 gap-4">
        <GorselYukle kova="avatars" kare etiket="Profil fotoğrafı" mevcut={p.avatar_url} bildir={ctx.showToast} onYuklendi={(url) => ctx.updateAvatar(url)} />
        <GorselYukle
          kova="backgrounds" maksMb={5} kimlik="gorsel-kapak"
          etiket={anaProfil ? 'Kapak görseli · önerilen 1200×900' : ozelKapak ? 'Kapak görseli · yalnız bu profil' : 'Kapak görseli · şu an ana profilden'}
          mevcut={kapak} bildir={ctx.showToast}
          // Ana profilden gelen kapak paylaşılıyor: üstüne yüklerken silinmez.
          eskisiniSil={anaProfil || !!ozelKapak}
          onYuklendi={islem.kapakKaydet}
          onKaldir={anaProfil || ozelKapak ? () => islem.kapakKaydet(null) : undefined}
        />
      </div>
      {/* Renkler tek yerde: sağdaki "Kart teması" (bant, vurgu, simge, zemin, karartma). */}
      <p className="text-xs text-metin-2">Renkler, simge rengi ve kapak karartması: önizlemenin altındaki <b>Kart teması</b>.</p>
      <div className="flex gap-2 justify-end">
        <Dugme tur="sessiz" onClick={onBitti}>Vazgeç</Dugme>
        <Dugme type="submit" tur="ana" disabled={kaydediliyor}>{kaydediliyor ? 'Kaydediliyor…' : 'Kaydet'}</Dugme>
      </div>
    </form>
  )
}

export default function UstBolum({ ctx, editor, islem, renk }) {
  const [duzenle, setDuzenle] = useState(false)
  const p = ctx.profile || {}
  const x = editor.persona || {}
  const deger = (k) => alanDegeri(editor.fields.find((f) => f.key === k))
  const ad = x.display_name || p.name || 'Adınızı ekleyin'
  const alt = [deger('title'), deger('company')].filter(Boolean)
  const seviye = ortakSeviye(['title', 'company'].map((k) => editor.fields.find((f) => f.key === k)).filter(Boolean))
  const dogrulanan = editor.fields.filter((f) => f.verified).map((f) => f.label)
  const kapakUrl = x.background_image_url || p.background_image_url
  const kapak = kapakUrl ? (x.background_image_url && !x.is_primary ? 'bu profile özel görsel' : 'kapak görseli') : `tema ${String(renk || '').toUpperCase()}`

  return (
    <Kart className="p-5 flex flex-col gap-3" aria-labelledby="kartim-ust">
      <div className="flex justify-between items-center">
        <h2 id="kartim-ust" className="font-baslik text-[15px] font-bold">Üst bölüm</h2>
        <Dugme tur="sessiz" boyut="k" aria-expanded={duzenle} onClick={() => setDuzenle((v) => !v)}>{duzenle ? 'Kapat' : 'Düzenle'}</Dugme>
      </div>
      <div className="flex gap-3.5 items-center flex-wrap">
        <Avatar ad={ad} url={x.avatar_url || p.avatar_url} boyut={56} ton={0} />
        <div className="flex-1 min-w-[180px]">
          <div className="text-[14px]"><b>{ad}</b>{alt.length > 0 && <span> · {alt.join(' · ')}</span>}</div>
          <div className="text-xs text-metin-2">
            Kapak: {kapak}{dogrulanan.length ? ` · doğrulanan: ${dogrulanan.join(', ').toLocaleLowerCase('tr-TR')}` : ''}
          </div>
        </div>
        <div className="flex gap-1.5 items-center text-xs text-metin-2">Ad, unvan, şirket: <SeviyeRozeti deger={seviye} /></div>
      </div>
      {duzenle && <Form ctx={ctx} editor={editor} islem={islem} onBitti={() => setDuzenle(false)} />}
    </Kart>
  )
}
