// Kart teması paneli (11.12.2026): hazır temalar, bant ve vurgu rengi, simge
// rengi, kart zemini, kapak karartması. Değişiklikler önce taslaktır ve
// telefon önizlemesinde anında görünür; "Kaydet" ile yazılır.
//
// Kural: ana profilin teması, kendi teması olmayan profillerin de temasıdır.
// Diğer profil kendi temasını kaydedince yalnız o profil değişir.
import { useEffect, useMemo, useState } from 'react'
import { Check, TriangleAlert } from 'lucide-react'
import { Kart, Dugme } from '../../ui'
import { birlestir } from '../../bicim'
import { RenkSecici } from './parcalar'
import {
  HAZIR_TEMALAR, IKON_MODLARI, KARARTMA_VARSAYILAN, VARSAYILAN_VURGU, ZEMINLER,
  okunurVurgu, temaCoz, temaKayit,
} from '../../../lib/kartTema'

function Secenekler({ etiket, secenekler, deger, onSec }) {
  return (
    <div className="flex flex-col gap-1.5">
      <span className="text-[13px] font-semibold">{etiket}</span>
      <div className="grid grid-cols-3 gap-1.5" role="group" aria-label={etiket}>
        {secenekler.map((s) => (
          <button
            key={s.deger || 'bos'}
            type="button"
            aria-pressed={deger === s.deger}
            title={s.aciklama}
            onClick={() => onSec(s.deger)}
            className={birlestir(
              'h-9 px-2 rounded-lg border text-[12px] font-semibold transition-colors',
              deger === s.deger ? 'border-aksan bg-aksan-acik text-aksan-koyu dark:text-aksan' : 'border-cizgi text-metin-2 hover:bg-yuzey-2',
            )}
          >
            {s.ad}
          </button>
        ))}
      </div>
    </div>
  )
}

export default function TemaPaneli({ anaProfil, renk, tema, ozelTema, onTaslak, onKaydet, onAnaTema, onTumune, onKapat, mesgul }) {
  const ilk = useMemo(() => ({ bant: renk, tema: temaCoz(tema) }), [renk, tema])
  const [t, setT] = useState(ilk)
  const [tumuneOnay, setTumuneOnay] = useState(false)
  const degisti = t.bant !== ilk.bant || JSON.stringify(temaKayit(t.tema)) !== JSON.stringify(temaKayit(ilk.tema))

  // Taslak önizlemeye gider; panel kapanınca önizleme kayıtlı temaya döner.
  useEffect(() => { onTaslak(degisti ? { bant: t.bant, tema: temaKayit(t.tema) } : null) }, [t, degisti, onTaslak])
  useEffect(() => () => onTaslak(null), [onTaslak])

  const degis = (yama) => setT((o) => ({ ...o, ...yama, tema: { ...o.tema, ...(yama.tema || {}), hazir: yama.hazir ?? null } }))
  const hazirSec = (h) => setT({ bant: h.bant, tema: temaCoz({ ...(h.tema || {}), hazir: h.id }) })

  const vurgu = t.tema.vurgu || VARSAYILAN_VURGU
  const uyari = t.tema.vurgu && ((t.tema.zemin !== 'koyu' && okunurVurgu(vurgu, false).ayarlandi)
    || (t.tema.zemin !== 'acik' && okunurVurgu(vurgu, true).ayarlandi))

  const kaydet = async () => {
    if (await onKaydet({ bant: t.bant, tema: temaKayit(t.tema) })) onTaslak(null)
  }

  return (
    <Kart className="p-4 flex flex-col gap-4" aria-labelledby="kartim-tema">
      <div className="flex items-center justify-between gap-2">
        <div>
          <h2 id="kartim-tema" className="font-baslik text-[15px] font-bold">Kart teması</h2>
          <p className="text-xs text-metin-2">
            {anaProfil ? 'Ana profil · kendi teması olmayan profiller de bunu kullanır'
              : ozelTema ? 'Yalnız bu profil' : 'Şu an ana profilin teması'}
          </p>
        </div>
        <Dugme tur="sessiz" boyut="k" onClick={onKapat}>Kapat</Dugme>
      </div>

      <div className="flex flex-col gap-1.5">
        <span className="text-[13px] font-semibold">Hazır temalar</span>
        <div className="grid grid-cols-3 gap-1.5">
          {HAZIR_TEMALAR.map((h) => {
            const secili = t.tema.hazir === h.id
            return (
              <button
                key={h.id}
                type="button"
                aria-pressed={secili}
                onClick={() => hazirSec(h)}
                className={birlestir('flex items-center gap-1.5 h-9 px-2 rounded-lg border text-[12px] font-semibold text-left', secili ? 'border-aksan' : 'border-cizgi hover:bg-yuzey-2')}
              >
                <span className="flex shrink-0" aria-hidden="true">
                  <span className="w-3.5 h-3.5 rounded-full ring-1 ring-cizgi" style={{ background: h.bant }} />
                  <span className="w-3.5 h-3.5 -ml-1 rounded-full ring-1 ring-cizgi" style={{ background: h.tema?.vurgu || VARSAYILAN_VURGU }} />
                </span>
                <span className="truncate">{h.ad}</span>
                {secili && <Check size={12} className="ml-auto shrink-0 text-aksan" aria-hidden="true" />}
              </button>
            )
          })}
        </div>
      </div>

      <div className="flex flex-col gap-1.5">
        <span className="text-[13px] font-semibold">Bant rengi <span className="font-normal text-metin-2">· kapak yoksa başlık zemini</span></span>
        <RenkSecici deger={t.bant} onSec={(r) => degis({ bant: r })} />
      </div>

      <div className="flex flex-col gap-1.5">
        <span className="text-[13px] font-semibold">Vurgu rengi <span className="font-normal text-metin-2">· düğme, bağlantı, simge</span></span>
        <RenkSecici deger={vurgu} onSec={(r) => degis({ tema: { vurgu: r } })} />
        <div className="flex gap-3">
          <button type="button" onClick={() => degis({ tema: { vurgu: t.bant } })} className="text-xs font-semibold text-aksan hover:underline">Bant rengiyle aynı</button>
          {t.tema.vurgu && <button type="button" onClick={() => degis({ tema: { vurgu: null } })} className="text-xs font-semibold text-metin-2 hover:underline">Varsayılana dön</button>}
        </div>
        {uyari && (
          <p className="flex gap-1.5 text-xs text-metin-2">
            <TriangleAlert size={14} className="shrink-0 text-vurgu" aria-hidden="true" />
            Bu renk yazı için fazla açık ya da koyu. Kartta okunur kalsın diye düğme ve bağlantılarda tonu ayarlanır; bantta olduğu gibi görünür.
          </p>
        )}
      </div>

      <Secenekler etiket="Simge rengi" secenekler={IKON_MODLARI} deger={t.tema.ikon} onSec={(v) => degis({ tema: { ikon: v } })} />
      <Secenekler etiket="Kart zemini" secenekler={ZEMINLER} deger={t.tema.zemin} onSec={(v) => degis({ tema: { zemin: v } })} />

      <div className="flex flex-col gap-1.5">
        <label htmlFor="tema-karartma" className="text-[13px] font-semibold flex justify-between">
          <span>Kapak karartma <span className="font-normal text-metin-2">· logo ve renkler için azaltın</span></span>
          <span className="tabular-nums">%{t.tema.karartma}</span>
        </label>
        <input
          id="tema-karartma" type="range" min="0" max="60" step="5"
          value={t.tema.karartma}
          onChange={(e) => degis({ tema: { karartma: Number(e.target.value) } })}
          className="w-full accent-aksan"
        />
        {t.tema.karartma !== KARARTMA_VARSAYILAN && (
          <button type="button" onClick={() => degis({ tema: { karartma: KARARTMA_VARSAYILAN } })} className="self-start text-xs font-semibold text-metin-2 hover:underline">
            Varsayılan (%{KARARTMA_VARSAYILAN})
          </button>
        )}
      </div>

      <div className="flex flex-wrap gap-2 justify-end pt-1 border-t border-cizgi">
        {!anaProfil && ozelTema && (
          <Dugme tur="sessiz" boyut="k" onClick={onAnaTema} disabled={mesgul}>Ana profilin temasını kullan</Dugme>
        )}
        {degisti && <Dugme tur="sessiz" boyut="k" onClick={() => setT(ilk)}>Vazgeç</Dugme>}
        <Dugme tur="ana" boyut="k" onClick={kaydet} disabled={!degisti || mesgul}>
          {anaProfil ? 'Kaydet' : 'Bu profile kaydet'}
        </Dugme>
      </div>

      <div className="flex flex-col gap-1.5">
        {tumuneOnay ? (
          <div className="flex flex-col gap-2 rounded-lg bg-yuzey-2 p-3 text-xs">
            <span>Bu tema ana profile yazılır; diğer profillerin özel temaları kaldırılır ve hepsi bunu kullanır.</span>
            <div className="flex gap-2 justify-end">
              <Dugme tur="sessiz" boyut="k" onClick={() => setTumuneOnay(false)}>Vazgeç</Dugme>
              <Dugme tur="ana" boyut="k" disabled={mesgul} onClick={async () => { if (await onTumune({ bant: t.bant, tema: temaKayit(t.tema) })) { setTumuneOnay(false); onTaslak(null) } }}>
                Tüm profillere uygula
              </Dugme>
            </div>
          </div>
        ) : (
          <button type="button" onClick={() => setTumuneOnay(true)} className="self-end text-xs font-semibold text-aksan hover:underline">
            Tüm profillere uygula
          </button>
        )}
      </div>
    </Kart>
  )
}
