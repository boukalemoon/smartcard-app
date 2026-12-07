/*
 * QRtım → Nexus trafik ölçümü (26.11.2026)
 * Sayfa görüntüleme ve iletişim tıklamalarını sayar; olayları paketleyip
 * aynı alan adındaki /api/nexus-olay ucuna gönderir. Çerez, kullanıcı adı,
 * IP ya da form içeriği TOPLANMAZ. Yalnız qartim.com ve qrtim.com.tr'de çalışır
 * (Vercel önizleme ve yerel geliştirme sayılmaz).
 */
(function () {
  'use strict'
  var host = location.hostname.replace(/^www\./, '')
  if (host !== 'qartim.com' && host !== 'qrtim.com.tr') return

  var UC = '/api/nexus-olay'
  var kuyruk = []
  var sonYol = null

  function cihaz() {
    var w = Math.min(screen.width || 0, window.innerWidth || 0) || window.innerWidth
    if (/iPad|Tablet/i.test(navigator.userAgent) || (w >= 600 && w < 1024 && 'ontouchstart' in window)) return 'tablet'
    return w < 600 || /Mobi|Android/i.test(navigator.userAgent) ? 'mobil' : 'masaustu'
  }

  function kaynak() {
    var q = new URLSearchParams(location.search)
    var utm = (q.get('utm_source') || q.get('ref') || '').toLowerCase()
    var med = (q.get('utm_medium') || '').toLowerCase()
    if (med === 'qr' || med === 'nfc' || utm === 'qr' || utm === 'nfc') return 'qr'
    var r = ''
    try { r = document.referrer ? new URL(document.referrer).hostname.replace(/^www\./, '') : '' } catch (e) { r = '' }
    if (r === host) r = ''
    var ad = utm || r
    if (!ad) return 'dogrudan'
    var esles = [
      ['google', /google\./], ['bing', /bing\./], ['yandex', /yandex\./], ['instagram', /instagram/], ['facebook', /facebook|fb\.(com|me)/],
      ['linkedin', /linkedin|lnkd\.in/], ['x', /^(x|twitter)\.com$|t\.co$|twitter/], ['youtube', /youtube|youtu\.be/], ['tiktok', /tiktok/],
      ['whatsapp', /whatsapp|wa\.me/], ['telegram', /telegram|t\.me/], ['eposta', /mail|outlook|email/],
    ]
    for (var i = 0; i < esles.length; i++) if (esles[i][1].test(ad)) return esles[i][0]
    return 'diger'
  }

  function yeniOturumMu() {
    try {
      if (sessionStorage.getItem('qrtim_oturum')) return false
      sessionStorage.setItem('qrtim_oturum', '1')
      return true
    } catch (e) { return false }
  }

  function gonder(kapanis) {
    if (!kuyruk.length) return
    var paket = JSON.stringify({ olaylar: kuyruk.splice(0, 50) })
    if (kapanis && navigator.sendBeacon) {
      navigator.sendBeacon(UC, new Blob([paket], { type: 'application/json' }))
    } else {
      fetch(UC, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: paket, keepalive: true }).catch(function () {})
    }
    if (kuyruk.length) gonder(kapanis)
  }

  function ekle(olay) {
    olay.ts = Date.now()
    kuyruk.push(olay)
    if (kuyruk.length >= 20) gonder(false)
  }

  function sayfa() {
    var yol = location.pathname
    if (yol === sonYol) return
    var ilk = sonYol === null
    sonYol = yol
    var yeni = ilk && yeniOturumMu()
    ekle({ tur: 'sayfa', yol: yol, kaynak: ilk ? kaynak() : 'dogrudan', cihaz: cihaz(), yeniOturum: yeni })
  }

  // SPA gezinmeleri: history API'si sarılır (React Router pushState kullanır).
  ;['pushState', 'replaceState'].forEach(function (ad) {
    var asil = history[ad]
    history[ad] = function () { var s = asil.apply(this, arguments); setTimeout(sayfa, 0); return s }
  })
  window.addEventListener('popstate', function () { setTimeout(sayfa, 0) })

  document.addEventListener('click', function (e) {
    var el = e.target && e.target.closest ? e.target.closest('a,[data-nexus-tik]') : null
    if (!el) return
    var etiket = el.getAttribute('data-nexus-tik')
    if (etiket) return ekle({ tur: 'tiklama', tiklama: etiket })
    var h = (el.getAttribute('href') || '').toLowerCase()
    if (h.indexOf('tel:') === 0) ekle({ tur: 'tiklama', tiklama: 'telefon' })
    else if (h.indexOf('mailto:') === 0) ekle({ tur: 'tiklama', tiklama: 'eposta' })
    else if (/wa\.me|whatsapp\.com/.test(h)) ekle({ tur: 'tiklama', tiklama: 'whatsapp' })
    else if (/^https?:\/\//.test(h) && h.indexOf(location.host.toLowerCase()) === -1) ekle({ tur: 'tiklama', tiklama: 'baglanti' })
  }, true)

  setInterval(function () { gonder(false) }, 5000)
  document.addEventListener('visibilitychange', function () { if (document.visibilityState === 'hidden') gonder(true) })
  window.addEventListener('pagehide', function () { gonder(true) })

  sayfa()
})()
