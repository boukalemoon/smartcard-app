// Şirket başvurusu: şirket e-postasına giden kodla (Kurumsal paket).
//
// Dışarıdan biri şirkete katılamasın diye başvuru yalnız kurumun DOĞRULANMIŞ
// alan adındaki bir e-postaya giden 6 haneli kodla yapılır:
//   1) QRtım hesabıyla giriş (başvuru hesaba bağlanır),
//   2) şirket e-postası → kurum-eposta-kodu (Edge Function) kodu üretir ve
//      M365 üzerinden gönderir; kod istemciye hiç dönmez,
//   3) kod → kurum_eposta_kodu_dogrula: üye değilse doğrulanmış başvuru açılır,
//      zaten üyeyse üyeliği "şirket e-postası doğrulandı" olur.
import { useEffect, useState } from 'react'
import { Link, useLocation } from 'react-router-dom'
import { BadgeCheck, CheckCircle2, LogIn, Mail, Send, UserPlus } from 'lucide-react'
import { supabase } from '../lib/supabaseClient'
import { donusKaydet } from '../lib/donusYolu'
import { birlestir } from '../panel/bicim'

const GIRDI = 'w-full h-12 rounded-xl border border-cizgi bg-yuzey px-4 text-[15px] text-metin placeholder:text-metin-2/70 focus:outline-none focus:ring-2 focus:ring-aksan/40 focus:border-aksan transition-colors'
const ETIKET = 'block text-[13px] font-semibold text-metin mb-1.5'
const DUGME = 'inline-flex items-center justify-center gap-2 h-12 px-[22px] rounded-xl text-[15px] font-semibold border whitespace-nowrap transition-colors focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-aksan disabled:opacity-45 disabled:cursor-not-allowed'
const ANA = 'bg-aksan text-white border-transparent hover:bg-aksan-koyu dark:text-zemin'
const IKINCIL = 'bg-yuzey text-metin border-cizgi hover:bg-yuzey-2'

const HATALAR = {
  oturum_yok: 'Oturumunuz sona ermiş. Tekrar giriş yapın.',
  profil_yok: 'QRtım profiliniz bulunamadı.',
  gecersiz_eposta: 'Geçerli bir e-posta adresi girin.',
  kurum_bulunamadi: 'Kurum bulunamadı.',
  basvuru_kapali: 'Bu kurum şu an başvuru kabul etmiyor.',
  alan_adi_uyusmuyor: 'Bu e-posta kurumun doğrulanmış alan adında değil. Şirket e-postanızı yazın.',
  eposta_baska_hesapta: 'Bu şirket e-postası kurumda başka bir hesaba bağlı.',
  basvuru_bekliyor: 'Bu kuruma bekleyen bir başvurunuz var. Yönetici incelediğinde bilgilendirileceksiniz.',
  cok_fazla_deneme: 'Çok fazla deneme yapıldı. Lütfen bir saat sonra tekrar deneyin.',
  eposta_gonderilemedi: 'Kod e-postası gönderilemedi. Birkaç dakika sonra tekrar deneyin.',
  kod_hatali: 'Kod hatalı.',
  kod_suresi_doldu: 'Kodun süresi doldu. Yeni kod isteyin.',
  kod_kilitlendi: 'Çok fazla yanlış deneme. Yeni kod isteyin.',
  mesaj_cok_uzun: 'Not en fazla 2000 karakter olabilir.',
  kurum_dolu: 'Bu kurum bugün çok sayıda başvuru aldı. Lütfen yarın tekrar deneyin.',
}

const SONUCLAR = {
  basvuru_alindi: ['Başvurunuz alındı', 'Şirket e-postanız doğrulandı. Kurum yöneticisi onayladığında üyeliğiniz QRtım hesabınıza tanımlanır.'],
  basvuru_zaten_var: ['Başvurunuz zaten var', 'Bu kuruma bekleyen bir başvurunuz bulunuyor. Yönetici incelediğinde üyeliğiniz tanımlanır.'],
  uyelik_dogrulandi: ['Şirket e-postanız doğrulandı', 'Zaten bu kurumun üyesisiniz; üyeliğiniz artık şirket e-postasıyla doğrulanmış görünür.'],
}

export default function KurumsalEpostaBasvurusu({ organizationId, organizationName, alanAdlari = [] }) {
  const konum = useLocation()
  const [oturum, setOturum] = useState(undefined)
  const [adim, setAdim] = useState('eposta')
  const [eposta, setEposta] = useState('')
  const [kod, setKod] = useState('')
  const [not, setNot] = useState('')
  const [mesgul, setMesgul] = useState(false)
  const [hata, setHata] = useState(null)
  const [sonuc, setSonuc] = useState(null)

  useEffect(() => {
    let iptal = false
    supabase.auth.getSession().then(({ data }) => { if (!iptal) setOturum(data.session || null) })
    const { data: { subscription } } = supabase.auth.onAuthStateChange((_o, s) => setOturum(s || null))
    return () => { iptal = true; subscription.unsubscribe() }
  }, [])

  const alanlar = alanAdlari.filter(Boolean)
  const alanUygun = (e) => {
    const d = String(e).toLowerCase().split('@')[1] || ''
    return !alanlar.length || alanlar.some((a) => d === a || d.endsWith('.' + a))
  }

  const kodIste = async (e) => {
    e?.preventDefault()
    setHata(null)
    const temiz = eposta.trim().toLowerCase()
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(temiz)) { setHata(HATALAR.gecersiz_eposta); return }
    if (!alanUygun(temiz)) { setHata(HATALAR.alan_adi_uyusmuyor); return }
    setMesgul(true)
    try {
      const { data: { session } } = await supabase.auth.getSession()
      if (!session) { setHata(HATALAR.oturum_yok); return }
      const res = await fetch(`${import.meta.env.VITE_SUPABASE_URL}/functions/v1/kurum-eposta-kodu`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${session.access_token}` },
        body: JSON.stringify({ org_id: organizationId, eposta: temiz }),
      })
      const d = await res.json().catch(() => ({}))
      if (!d?.ok) { setHata(HATALAR[d?.hata] || 'Kod gönderilemedi. Lütfen tekrar deneyin.'); return }
      setEposta(temiz)
      setKod('')
      setAdim('kod')
    } catch {
      setHata('Bağlantı hatası. Lütfen tekrar deneyin.')
    } finally {
      setMesgul(false)
    }
  }

  const dogrula = async (e) => {
    e.preventDefault()
    setHata(null)
    if (!/^\d{6}$/.test(kod.trim())) { setHata('Kod 6 haneli olmalı.'); return }
    setMesgul(true)
    try {
      const { data, error } = await supabase.rpc('kurum_eposta_kodu_dogrula', {
        p_org_id: organizationId, p_eposta: eposta, p_kod: kod.trim(), p_mesaj: not.trim() || null,
      })
      if (error) throw error
      if (!data?.ok) {
        const ek = data?.hata === 'kod_hatali' && Number.isInteger(data?.kalan_hak) ? ` ${data.kalan_hak} hakkınız kaldı.` : ''
        setHata((HATALAR[data?.hata] || 'Doğrulanamadı.') + ek)
        return
      }
      setSonuc(data.sonuc)
    } catch {
      setHata('Bağlantı hatası. Lütfen tekrar deneyin.')
    } finally {
      setMesgul(false)
    }
  }

  const kutu = 'rounded-2xl border border-cizgi bg-yuzey p-6 flex flex-col gap-5'

  if (oturum === undefined) return <div className={kutu}><p className="text-[14px] text-metin-2">Yükleniyor…</p></div>

  if (sonuc) {
    const [baslik, metin] = SONUCLAR[sonuc] || SONUCLAR.basvuru_alindi
    return (
      <div className={kutu} role="status">
        <CheckCircle2 size={36} className="text-emerald-600 dark:text-emerald-400" aria-hidden="true" />
        <div>
          <h2 className="font-baslik text-[20px] font-bold text-metin">{baslik}</h2>
          <p className="mt-1.5 text-[15px] text-metin-2">{metin}</p>
        </div>
        <Link to="/dashboard" className={birlestir(DUGME, IKINCIL, 'self-start')}>Panele git</Link>
      </div>
    )
  }

  if (!oturum) {
    const kaydet = () => donusKaydet(konum.pathname)
    return (
      <div className={kutu}>
        <div>
          <h2 className="font-baslik text-[20px] font-bold text-metin">{organizationName} çalışan başvurusu</h2>
          <p className="mt-1.5 text-[15px] text-metin-2">
            Başvuru QRtım hesabınıza bağlanır ve şirket e-postanızla doğrulanır. Önce giriş yapın ya da ücretsiz hesap oluşturun; sonra bu sayfaya dönersiniz.
          </p>
        </div>
        <div className="flex gap-3 flex-wrap">
          <Link to="/login" onClick={kaydet} className={birlestir(DUGME, ANA)}><LogIn size={18} aria-hidden="true" />Giriş yap</Link>
          <Link to="/signup" onClick={kaydet} className={birlestir(DUGME, IKINCIL)}><UserPlus size={18} aria-hidden="true" />Hesap oluştur</Link>
        </div>
      </div>
    )
  }

  return (
    <div className={kutu}>
      <div>
        <h2 className="font-baslik text-[20px] font-bold text-metin">{organizationName} çalışan başvurusu</h2>
        <p className="mt-1.5 text-[15px] text-metin-2">
          Şirket e-postanıza 6 haneli bir kod göndereceğiz.
          {alanlar.length > 0 && <> Kabul edilen alan adları: <b className="text-metin">{alanlar.map((a) => '@' + a).join(', ')}</b>.</>}
        </p>
      </div>

      {hata && <div role="alert" className="rounded-xl border px-3.5 py-2.5 text-[14px] bg-red-50 text-red-700 border-red-300 dark:bg-red-500/10 dark:text-red-300 dark:border-red-500/30">{hata}</div>}

      {adim === 'eposta' ? (
        <form onSubmit={kodIste} className="flex flex-col gap-4">
          <div>
            <label htmlFor="kb-eposta" className={ETIKET}>Şirket e-postanız</label>
            <input id="kb-eposta" type="email" inputMode="email" autoComplete="email" required value={eposta}
              onChange={(e) => setEposta(e.target.value)} placeholder={alanlar[0] ? `ad.soyad@${alanlar[0]}` : 'ad.soyad@sirket.com.tr'} className={GIRDI} />
          </div>
          <button type="submit" disabled={mesgul} className={birlestir(DUGME, ANA, 'self-start')}>
            <Mail size={18} aria-hidden="true" />{mesgul ? 'Gönderiliyor…' : 'Kod gönder'}
          </button>
        </form>
      ) : (
        <form onSubmit={dogrula} className="flex flex-col gap-4">
          <p className="text-[14px] text-metin-2">
            <b className="text-metin">{eposta}</b> adresine kod gönderdik. Kod 15 dakika geçerli. Gelmediyse gereksiz klasörüne bakın.
          </p>
          <div>
            <label htmlFor="kb-kod" className={ETIKET}>Doğrulama kodu</label>
            <input id="kb-kod" inputMode="numeric" autoComplete="one-time-code" maxLength={6} required value={kod}
              onChange={(e) => setKod(e.target.value.replace(/\D/g, ''))} placeholder="123456"
              className={birlestir(GIRDI, 'font-mono tracking-[0.4em] text-[18px] max-w-[220px]')} />
          </div>
          <div>
            <label htmlFor="kb-not" className={ETIKET}>Yöneticiye not <span className="font-normal text-metin-2">(isteğe bağlı)</span></label>
            <textarea id="kb-not" rows={3} maxLength={2000} value={not} onChange={(e) => setNot(e.target.value)}
              placeholder="Ör. Satış ekibine yeni katıldım." className={birlestir(GIRDI, 'h-auto py-3 resize-y')} />
          </div>
          <div className="flex gap-3 flex-wrap">
            <button type="submit" disabled={mesgul} className={birlestir(DUGME, ANA)}>
              <BadgeCheck size={18} aria-hidden="true" />{mesgul ? 'Doğrulanıyor…' : 'Doğrula ve başvur'}
            </button>
            <button type="button" disabled={mesgul} onClick={() => kodIste()} className={birlestir(DUGME, IKINCIL)}>
              <Send size={18} aria-hidden="true" />Yeni kod gönder
            </button>
            <button type="button" onClick={() => { setAdim('eposta'); setHata(null) }} className="text-[14px] font-semibold text-aksan hover:underline">
              E-postayı değiştir
            </button>
          </div>
        </form>
      )}
    </div>
  )
}
