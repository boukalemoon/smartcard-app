// NEXUS TRAFİK İLETİCİ (26.11.2026)
//
// Tarayıcıdaki /qrtim-analitik.js sayfa görüntüleme ve tıklama olaylarını
// paketler halinde buraya gönderir. Bu uç olayları Nexus CRM'in `qrtimKabul`
// Cloud Function'ına İMZALAYARAK iletir. İmza anahtarı yalnız Vercel sunucu
// ortamındadır (VITE_ öneki YOK → tarayıcıya inmez).
//
// Vercel ortam değişkenleri:
//   QRTIM_IMZA_ANAHTARI  Nexus'taki Firebase secret'ı ile AYNI değer
//   NEXUS_KABUL_URL      qrtimKabul fonksiyonunun adresi
//
// Kişisel veri iletilmez: IP, kullanıcı adı ya da çerez yok. Nexus ayrıca yolu
// ilk bölümüne indirger, kaynağı/cihazı sabit listelere oturtur.
import crypto from 'node:crypto'

const IZINLI = new Set(['qartim.com', 'www.qartim.com', 'qrtim.com.tr', 'www.qrtim.com.tr'])
const EN_FAZLA_OLAY = 50
const EN_FAZLA_BAYT = 16 * 1024

const hostAdi = (deger) => {
  try { return new URL(deger).hostname } catch { return '' }
}

export default async function handler(req, res) {
  // Yanıt her durumda içerik taşımaz: tarayıcıya iç ayrıntı sızmasın.
  if (req.method !== 'POST') { res.status(405).end(); return }
  const kaynak = hostAdi(req.headers.origin || req.headers.referer || '')
  if (!IZINLI.has(kaynak)) { res.status(204).end(); return }

  const anahtar = process.env.QRTIM_IMZA_ANAHTARI
  const hedef = process.env.NEXUS_KABUL_URL
  if (!anahtar || !hedef) { res.status(204).end(); return }

  let govde = req.body
  if (typeof govde === 'string') {
    if (govde.length > EN_FAZLA_BAYT) { res.status(413).end(); return }
    try { govde = JSON.parse(govde) } catch { res.status(400).end(); return }
  }
  const olaylar = Array.isArray(govde?.olaylar) ? govde.olaylar.slice(0, EN_FAZLA_OLAY) : []
  if (!olaylar.length) { res.status(204).end(); return }

  // Yalnız beklenen alanlar iletilir; alan adı tarayıcının beyanı değil, isteğin kaynağıdır.
  const alan = kaynak.replace(/^www\./, '')
  const temiz = olaylar.map((o) => ({
    alan,
    tur: o?.tur, ts: Number(o?.ts) || Date.now(), yol: String(o?.yol || '/').slice(0, 200),
    kaynak: String(o?.kaynak || ''), cihaz: String(o?.cihaz || ''), yeniOturum: o?.yeniOturum === true,
    tiklama: o?.tiklama ? String(o.tiklama) : undefined,
  }))

  const ileti = JSON.stringify({ tur: 'olaylar', olaylar: temiz })
  const zaman = String(Date.now())
  const imza = crypto.createHmac('sha256', anahtar).update(`${zaman}.${ileti}`).digest('hex')
  try {
    const y = await fetch(hedef, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'x-qrtim-zaman': zaman, 'x-qrtim-imza': imza },
      body: ileti,
    })
    if (!y.ok) console.warn('Nexus olay iletimi reddedildi', y.status)
  } catch (e) {
    console.warn('Nexus olay iletimi başarısız', e?.message)
  }
  res.status(204).end()
}
