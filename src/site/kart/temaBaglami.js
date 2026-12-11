// Kartın ikon modu (kart teması) alt bileşenlere bağlamla iner.
import { createContext, useContext } from 'react'

export const KartTemaBaglami = createContext({ ikon: 'marka' })
export const useKartTema = () => useContext(KartTemaBaglami)

// Sosyal platform simgesinin rengi: marka → platformun kendi tonu,
// tema → vurgu rengi, tek → sade tek ton, ozel → kart sahibinin seçtiği renk.
export function platformTonu(ton, ikon) {
  if (ikon === 'ozel') return 'bg-[rgb(var(--renk-simge))] text-[rgb(var(--renk-simge-yazi))]'
  if (ikon === 'tema') return 'bg-aksan text-white dark:text-zemin'
  if (ikon === 'tek') return 'bg-murekkep text-yuzey dark:bg-yuzey-2 dark:text-metin'
  return ton
}
