// NEXUS ÖZETİ — QRtım hesap SAYILARINI Nexus CRM'e imzalı gönderir (26.11.2026).
//
// Akış: Supabase Cron (günde bir) → bu fonksiyon → public.nexus_ozet() (yalnız
// sayılar) → HMAC-SHA256 ile imzala → Nexus `qrtimKabul` Cloud Function'ı.
//
// Tetik: yalnız `x-nexus-tetik` başlığı NEXUS_TETIK_ANAHTARI ile eşleşirse
// çalışır (Cron işine başlık olarak eklenir). Anon anahtarı bilen biri bu ucu
// çağıramaz.
//
// Sırlar (Supabase → Edge Functions → Secrets):
//   QRTIM_IMZA_ANAHTARI   Nexus'taki Firebase secret'ı ile AYNI değer
//   NEXUS_KABUL_URL       qrtimKabul fonksiyonunun adresi
//   NEXUS_TETIK_ANAHTARI  Cron işinin gönderdiği başlık değeri
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const enc = new TextEncoder();

/** Sabit zamanlı karşılaştırma (tetik anahtarı). */
function esit(a: string, b: string): boolean {
  if (!a || !b || a.length !== b.length) return false;
  let fark = 0;
  for (let i = 0; i < a.length; i++) fark |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return fark === 0;
}

async function imzala(anahtar: string, zaman: string, govde: string): Promise<string> {
  const k = await crypto.subtle.importKey("raw", enc.encode(anahtar), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const imza = await crypto.subtle.sign("HMAC", k, enc.encode(`${zaman}.${govde}`));
  return [...new Uint8Array(imza)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("Yalnız POST.", { status: 405 });
  const tetik = Deno.env.get("NEXUS_TETIK_ANAHTARI") ?? "";
  if (!esit(req.headers.get("x-nexus-tetik") ?? "", tetik)) return new Response("Yetkisiz.", { status: 401 });

  const imzaAnahtari = Deno.env.get("QRTIM_IMZA_ANAHTARI");
  const hedef = Deno.env.get("NEXUS_KABUL_URL");
  if (!imzaAnahtari || !hedef) return new Response("Yapılandırma eksik.", { status: 500 });

  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  const { data: ozet, error } = await db.rpc("nexus_ozet");
  if (error || !ozet) {
    console.error("nexus_ozet hatası", error?.message);
    return new Response("Özet alınamadı.", { status: 500 });
  }

  const govde = JSON.stringify({ tur: "ozet", ozet });
  const zaman = String(Date.now());
  const yanit = await fetch(hedef, {
    method: "POST",
    headers: { "Content-Type": "application/json", "x-qrtim-zaman": zaman, "x-qrtim-imza": await imzala(imzaAnahtari, zaman, govde) },
    body: govde,
  });
  if (!yanit.ok) {
    console.error("Nexus reddetti", yanit.status);
    return new Response(`Nexus yanıtı: ${yanit.status}`, { status: 502 });
  }
  return new Response(JSON.stringify({ tamam: true }), { headers: { "Content-Type": "application/json" } });
});
