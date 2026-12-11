// KURUM — Alan adı doğrulama (Ayarlar).
//
// Kurumun alan adı DNS TXT kaydıyla doğrulanır. Altyapı bireysel doğrulamayla
// aynı: verification_start_domain (p_org_id ile), alan-adi-dogrula (sonucu
// SUNUCU yazar, iki DNS çözümleyicisine sorar), verification_cancel.
// Doğrulanmış alan adı:
//   * üyelerin kartında kurum rozetini "doğrulanmış kurum" yapar,
//   * şirkette (Kurumsal paket) çalışan başvurusunu açar: yalnız bu alan
//     adındaki e-postaya giden kodla başvurulur.
import { useCallback, useState } from 'react'
import { Building2, Check, Copy, Plus, RefreshCw, Trash2 } from 'lucide-react'
import { supabase } from '../../lib/supabaseClient'
import { Kart, Dugme, IkonDugme, Rozet, Girdi, Yukleniyor } from '../ui'
import { tarih, birlestir } from '../bicim'
import { useVeri, rpc, kurumAdresi, kisaAdres } from './veri'
import { KartBas, OnayPenceresi } from './ortak'
import { paketi } from './paket'

const HATALAR = {
  gecersiz_alan_adi: 'Alan adı geçerli görünmüyor. Örnek: ornek.com.tr',
  yetki_yok: 'Bu işlem için kurum yöneticisi olmanız gerekiyor.',
  cok_fazla_deneme: 'Çok fazla deneme yapıldı. Bir saat sonra tekrar deneyin.',
  kayit_yok: 'Kayıt bulunamadı.',
  deneme_siniri: 'Bu alan adı için deneme sınırına ulaşıldı. Kaldırıp yeniden başlatın.',
  kayit_bulunamadi: 'DNS kaydı bulunamadı. Kaydı eklediyseniz yayılması biraz zaman alabilir.',
  yayiliyor: 'Kayıt bazı DNS sunucularında görünüyor, hepsinde değil. Birazdan tekrar deneyin.',
  islem_tamamlanamadi: 'Kontrol tamamlanamadı. Lütfen tekrar deneyin.',
}

const MESAJ_TON = {
  basari: 'bg-emerald-50 text-emerald-800 border-emerald-300 dark:bg-emerald-400/10 dark:text-emerald-300 dark:border-emerald-400/30',
  uyari: 'bg-amber-50 text-amber-800 border-amber-300 dark:bg-amber-400/10 dark:text-amber-300 dark:border-amber-400/30',
  hata: 'bg-red-50 text-red-700 border-red-300 dark:bg-red-500/10 dark:text-red-300 dark:border-red-500/30',
}

const dogrulanmisMi = (k) => k.durum === 'dogrulandi' && !k.suresi_gecti

function Durum({ k }) {
  if (dogrulanmisMi(k)) return <Rozet ton="olumlu">Doğrulandı</Rozet>
  if (k.durum === 'dogrulandi') return <Rozet ton="uyari">Yeniden doğrulanmalı</Rozet>
  if (k.durum === 'basarisiz') return <Rozet ton="tehlike">Kayıt bulunamadı</Rozet>
  return <Rozet ton="uyari">Bekliyor</Rozet>
}

export default function KurumAlanAdlari({ kurum, bildir }) {
  const [alanAdi, setAlanAdi] = useState('')
  const [mesgul, setMesgul] = useState(null)
  const [mesaj, setMesaj] = useState(null)
  const [kopyalanan, setKopyalanan] = useState(null)
  const [onay, setOnay] = useState(null)

  // my_verifications yöneticisi olunan kurumların kayıtlarını da döner.
  const yukle = useCallback(async () => {
    const d = await rpc('my_verifications')
    return (d?.liste || []).filter((k) => k.kurum_id === kurum.id && k.tur === 'alan_adi')
  }, [kurum.id])
  const { veri: liste, yukleniyor, yenile } = useVeri(yukle)

  const sirket = !kurum.is_stk
  const kurumsalAcik = sirket && paketi(kurum) === 'kurumsal'
  const dogrulananVar = (liste || []).some(dogrulanmisMi)

  const ekle = async (e) => {
    e.preventDefault()
    setMesaj(null)
    setMesgul('ekle')
    try {
      const { data, error } = await supabase.rpc('verification_start_domain', { p_domain: alanAdi, p_org_id: kurum.id })
      if (error) throw error
      if (!data?.ok) { setMesaj({ tur: 'hata', metin: HATALAR[data?.hata] || 'İşlem tamamlanamadı.' }); return }
      setAlanAdi('')
      if (data.zaten_dogrulandi) setMesaj({ tur: 'basari', metin: `${data.alan_adi} zaten doğrulanmış.` })
      yenile()
    } catch (err) {
      setMesaj({ tur: 'hata', metin: 'Bağlantı hatası: ' + err.message })
    } finally {
      setMesgul(null)
    }
  }

  const kontrolEt = async (k) => {
    setMesaj(null)
    setMesgul(k.id)
    try {
      const { data: { session } } = await supabase.auth.getSession()
      if (!session) { setMesaj({ tur: 'hata', metin: 'Oturumunuz sona ermiş. Tekrar giriş yapın.' }); return }
      const res = await fetch(`${import.meta.env.VITE_SUPABASE_URL}/functions/v1/alan-adi-dogrula`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${session.access_token}` },
        body: JSON.stringify({ id: k.id }),
      })
      const sonuc = await res.json().catch(() => ({}))
      if (sonuc?.ok) setMesaj({ tur: 'basari', metin: `${k.konu} doğrulandı.` })
      else setMesaj({ tur: 'uyari', metin: HATALAR[sonuc?.hata] || 'Doğrulama tamamlanamadı.' })
      yenile()
    } catch (err) {
      setMesaj({ tur: 'hata', metin: 'Bağlantı hatası: ' + err.message })
    } finally {
      setMesgul(null)
    }
  }

  const kaldir = (k) => setOnay({
    baslik: 'Alan adı kaldırılsın mı?',
    mesaj: `${k.konu} doğrulaması kaldırılır.${sirket ? ' Bu alan adındaki e-postayla yeni başvuru yapılamaz; çalışanların e-posta doğrulaması geçersiz görünür.' : ''} Üyelerin kartındaki doğrulanmış kurum rozeti, başka doğrulanmış alan adı yoksa kalkar.`,
    onay: 'Kaldır',
    tehlike: true,
    onEvet: async () => {
      const { data, error } = await supabase.rpc('verification_cancel', { p_id: k.id })
      if (error || !data?.ok) { bildir(HATALAR[data?.hata] || 'Kaldırılamadı.', 'error'); return }
      bildir('Alan adı kaldırıldı.', 'success')
      yenile()
    },
  })

  const kopyala = async (metin, anahtar) => {
    try {
      await navigator.clipboard.writeText(metin)
      setKopyalanan(anahtar)
      setTimeout(() => setKopyalanan(null), 1500)
    } catch {
      setMesaj({ tur: 'uyari', metin: 'Kopyalanamadı; değeri elle seçip kopyalayın.' })
    }
  }

  const basvuruAdresi = kurumAdresi(kurum.id, 'apply')

  return (
    <Kart className="p-5 flex flex-col gap-3" aria-labelledby="ka-alan">
      <KartBas id="ka-alan">Alan adı doğrulama</KartBas>
      <p className="text-[13px] text-metin-2">
        Kurumunuzun alan adını (ör. <span className="font-mono">ornek.com.tr</span>) DNS kaydıyla doğrulayın. Üyelerin kartındaki kurum rozeti
        “doğrulanmış kurum” olur.
        {sirket && ' Kurumsal pakette çalışanlar, bu alan adındaki şirket e-postalarına gelen kodla başvurur; dışarıdan biri katılamaz.'}
      </p>

      {mesaj && <div role="status" className={birlestir('rounded-xl border px-3.5 py-2.5 text-[13px]', MESAJ_TON[mesaj.tur])}>{mesaj.metin}</div>}

      {yukleniyor && !liste ? <Yukleniyor /> : (
        <div className="flex flex-col">
          {(liste || []).map((k) => {
            const acik = !dogrulanmisMi(k) && k.kayit_degeri
            return (
              <div key={k.id} className="py-3 border-b border-cizgi/70 last:border-b-0">
                <div className="flex items-center gap-3 flex-wrap sm:flex-nowrap">
                  <span className="w-10 h-10 rounded-[10px] bg-aksan-acik text-aksan-koyu dark:text-aksan inline-flex items-center justify-center shrink-0">
                    <Building2 size={18} aria-hidden="true" />
                  </span>
                  <div className="flex-1 min-w-[160px]">
                    <b className="text-sm break-all">{k.konu}</b>
                    <div className="text-xs text-metin-2">
                      {dogrulanmisMi(k) ? `doğrulandı ${tarih(k.dogrulandi_at)} · ${tarih(k.gecerlilik_bitis)} tarihine kadar geçerli`
                        : k.durum === 'basarisiz' ? `son deneme ${tarih(k.son_deneme_at)}`
                        : k.durum === 'dogrulandi' ? 'süresi doldu · yeniden doğrulayın' : 'DNS kaydı bekleniyor'}
                    </div>
                  </div>
                  <div className="flex items-center gap-1.5 shrink-0 ml-auto">
                    <Durum k={k} />
                    {!dogrulanmisMi(k) && (
                      <Dugme boyut="k" tur="ana" ikon={RefreshCw} onClick={() => kontrolEt(k)} disabled={mesgul === k.id}>
                        {mesgul === k.id ? 'Kontrol ediliyor…' : 'Doğrula'}
                      </Dugme>
                    )}
                    <IkonDugme etiket={`${k.konu} alan adını kaldır`} ikon={Trash2} onClick={() => kaldir(k)} className="w-8 h-8 hover:text-red-600 dark:hover:text-red-400" />
                  </div>
                </div>

                {acik && (
                  <div className="mt-3 rounded-xl bg-yuzey-2 p-3 flex flex-col gap-2">
                    <p className="text-xs text-metin-2">
                      Alan adının DNS ayarlarına (alan adını aldığınız firma ya da Cloudflare, Azure DNS…) aşağıdaki <b className="text-metin">TXT</b> kaydını ekleyin,
                      sonra “Doğrula”ya basın. Ad: <code className="font-mono text-metin">{k.konu}</code> (kök, “@”) ya da <code className="font-mono text-metin">_qrtim.{k.konu}</code>.
                    </p>
                    <div className="flex items-center gap-2 rounded-lg border border-cizgi bg-yuzey px-2.5 py-1.5">
                      <code className="flex-1 min-w-0 font-mono text-xs break-all">{k.kayit_degeri}</code>
                      <button type="button" onClick={() => kopyala(k.kayit_degeri, k.id)} aria-label="TXT değerini kopyala" className="p-1.5 rounded-md text-metin-2 hover:text-metin hover:bg-yuzey-2 shrink-0">
                        {kopyalanan === k.id ? <Check size={15} className="text-emerald-700 dark:text-emerald-300" aria-hidden="true" /> : <Copy size={15} aria-hidden="true" />}
                      </button>
                    </div>
                    <p className="text-[11px] text-metin-2">Kayıt birkaç dakika ile birkaç saat arasında yayılır. Doğrulama 180 gün geçerlidir; kaydı DNS'te bırakın.</p>
                  </div>
                )}
              </div>
            )
          })}
          {liste?.length === 0 && <p className="text-[13px] text-metin-2 py-1">Henüz alan adı eklenmedi.</p>}
        </div>
      )}

      <form onSubmit={ekle} className="flex gap-2 flex-wrap">
        <Girdi
          value={alanAdi}
          onChange={(e) => setAlanAdi(e.target.value)}
          placeholder="ornek.com.tr"
          aria-label="Alan adı"
          className="flex-1 min-w-[180px]"
          autoComplete="off"
          spellCheck={false}
        />
        <Dugme type="submit" tur="ikincil" ikon={Plus} disabled={!alanAdi.trim() || mesgul === 'ekle'}>Alan adı ekle</Dugme>
      </form>

      {sirket && (
        <div className="rounded-xl bg-yuzey-2 p-3 text-xs text-metin-2 flex flex-col gap-1">
          <b className="text-metin text-[13px]">Çalışan başvuru sayfası</b>
          {!kurumsalAcik ? 'Kurumsal paket açık olduğunda çalışanlar şirket e-postasıyla başvurabilir.'
            : !dogrulananVar ? 'Bir alan adı doğrulandığında başvuru sayfası açılır.'
            : (
              <span className="flex items-center gap-2 flex-wrap">
                Çalışanlarınızla paylaşın: <code className="font-mono text-metin break-all">{kisaAdres(basvuruAdresi)}</code>
                <button type="button" onClick={() => kopyala(basvuruAdresi, 'basvuru')} className="font-semibold text-aksan hover:underline">
                  {kopyalanan === 'basvuru' ? 'Kopyalandı' : 'Kopyala'}
                </button>
              </span>
            )}
        </div>
      )}

      <OnayPenceresi istek={onay} onKapat={() => setOnay(null)} />
    </Kart>
  )
}
