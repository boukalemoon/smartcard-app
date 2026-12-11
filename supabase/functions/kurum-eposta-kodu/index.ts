// Şirket e-postasına başvuru kodu (Kurumsal paket).
//
// Akış: oturumlu kullanıcı → kurum_eposta_kodu_olustur (service_role) kodu
// üretir ve yalnız tuzlu özetini saklar → kod burada M365 (Microsoft Graph)
// üzerinden şirket e-postasına gönderilir. Kod istemciye ASLA dönmez ve
// günlüğe yazılmaz.
//
// send-invitation'ın kapatılma nedenlerine karşı (açık e-posta aktarıcısı):
//   * Yalnız oturumlu kullanıcı çağırır (anon anahtar kullanıcı değildir).
//   * Alıcı serbest değil: veritabanı yalnız kurumun DOĞRULANMIŞ alan
//     adındaki adrese kod üretir; e-posta yalnız o zaman gider.
//   * İçerik sabit; kurum adı veritabanından gelir ve HTML kaçışından geçer.
//   * Hız sınırı veritabanında: kişi 5/saat, e-posta 3/saat, kurum 200/gün.
//
// Ortam değişkenleri (Burak kendi makinesinden `supabase secrets set` ile
// yazar; hiçbiri depoda ya da sohbette durmaz):
//   M365_TENANT_ID, M365_CLIENT_ID, M365_CLIENT_SECRET — Entra uygulama
//     kaydı (yalnız Mail.Send uygulama izni; Exchange'de yalnız gönderen
//     posta kutusuyla sınırlı),
//   M365_GONDEREN — gönderen posta kutusu (ör. noreply@…).

import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const EPOSTA = /^[^@\s<>"(),;:]+@[^@\s<>"(),;:]+\.[^@\s<>"(),;:]+$/;

const kacis = (s: string) =>
  s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));

// Uygulama belirteci (client credentials). Sıcak örnekte kısa süre önbellekte.
let belirtec: { deger: string; bitis: number } | null = null;
async function graphBelirteci(): Promise<string> {
  if (belirtec && belirtec.bitis > Date.now() + 60_000) return belirtec.deger;
  const tenant = Deno.env.get("M365_TENANT_ID");
  const istemci = Deno.env.get("M365_CLIENT_ID");
  const sir = Deno.env.get("M365_CLIENT_SECRET");
  if (!tenant || !istemci || !sir) throw new Error("m365_ayar_yok");
  const res = await fetch(`https://login.microsoftonline.com/${encodeURIComponent(tenant)}/oauth2/v2.0/token`, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      client_id: istemci,
      client_secret: sir,
      scope: "https://graph.microsoft.com/.default",
      grant_type: "client_credentials",
    }),
    signal: AbortSignal.timeout(8000),
  });
  if (!res.ok) throw new Error(`m365_belirtec_${res.status}`);
  const d = await res.json();
  belirtec = { deger: d.access_token, bitis: Date.now() + Number(d.expires_in || 3000) * 1000 };
  return belirtec.deger;
}

async function kodGonder(alici: string, kod: string, kurumAdi: string, dakika: number, amac: string) {
  const gonderen = Deno.env.get("M365_GONDEREN");
  if (!gonderen || !EPOSTA.test(gonderen)) throw new Error("m365_ayar_yok");
  const kurum = kacis(kurumAdi || "Kurum");
  const neden = amac === "uyelik"
    ? `${kurum} üyeliğinizi şirket e-postanızla doğrulamak için`
    : `${kurum} çalışan başvurunuz için`;
  const html = `<!doctype html><html lang="tr"><body style="margin:0;padding:24px;background:#f4f6fa;font-family:Segoe UI,Arial,sans-serif;color:#121a2e">
<div style="max-width:480px;margin:0 auto;background:#fff;border:1px solid #d9dee8;border-radius:16px;padding:28px">
<p style="margin:0 0 6px;font-size:13px;color:#556070">QRtım</p>
<h1 style="margin:0 0 14px;font-size:20px">Doğrulama kodunuz</h1>
<p style="margin:0 0 18px;font-size:15px;line-height:1.5">${neden} bu kodu QRtım'daki başvuru sayfasına girin:</p>
<p style="margin:0 0 18px;font-size:32px;font-weight:700;letter-spacing:8px;font-family:Consolas,monospace">${kod}</p>
<p style="margin:0 0 8px;font-size:13px;color:#556070">Kod ${dakika} dakika geçerlidir ve yalnız bir kez kullanılabilir.</p>
<p style="margin:0;font-size:13px;color:#556070">Bu isteği siz yapmadıysanız bu e-postayı yok sayın; kodu kimseyle paylaşmayın.</p>
</div></body></html>`;

  const res = await fetch(`https://graph.microsoft.com/v1.0/users/${encodeURIComponent(gonderen)}/sendMail`, {
    method: "POST",
    headers: { Authorization: `Bearer ${await graphBelirteci()}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      message: {
        subject: `QRtım doğrulama kodu: ${kod}`,
        body: { contentType: "HTML", content: html },
        toRecipients: [{ emailAddress: { address: alici } }],
      },
      saveToSentItems: false,
    }),
    signal: AbortSignal.timeout(10000),
  });
  if (res.status !== 202) throw new Error(`m365_gonderim_${res.status}`);
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ ok: false, hata: "yontem" }, 405);

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) return json({ ok: false, hata: "oturum_yok" }, 401);

    const kullaniciIstemci = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_ANON_KEY")!,
      { global: { headers: { Authorization: authHeader } }, auth: { persistSession: false } },
    );
    const { data: { user } } = await kullaniciIstemci.auth.getUser();
    if (!user) return json({ ok: false, hata: "oturum_yok" }, 401);

    const govde = await req.json().catch(() => ({}));
    const orgId = typeof govde?.org_id === "string" ? govde.org_id : "";
    const eposta = typeof govde?.eposta === "string" ? govde.eposta.trim().toLowerCase() : "";
    if (!UUID.test(orgId)) return json({ ok: false, hata: "kurum_bulunamadi" }, 400);
    if (!eposta || eposta.length > 254 || !EPOSTA.test(eposta)) return json({ ok: false, hata: "gecersiz_eposta" }, 400);

    const yonetici = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
      { auth: { persistSession: false } },
    );
    const { data, error } = await yonetici.rpc("kurum_eposta_kodu_olustur", {
      p_user_id: user.id, p_org_id: orgId, p_eposta: eposta,
    });
    if (error) {
      console.error("kurum_eposta_kodu_olustur:", error.message);
      return json({ ok: false, hata: "islem_tamamlanamadi" }, 500);
    }
    if (!data?.ok) return json({ ok: false, hata: data?.hata || "islem_tamamlanamadi" });

    try {
      await kodGonder(data.eposta, String(data.kod), String(data.kurum_adi || ""), Number(data.gecerlilik_dakika || 15), String(data.amac || ""));
    } catch (e) {
      // Kod gönderilemediyse geçersiz say: kullanıcı yeniden istediğinde yenisi üretilir.
      console.error("kurum-eposta-kodu gönderim:", (e as Error).message);
      await yonetici.from("kurum_eposta_kodlari")
        .update({ iptal_at: new Date().toISOString() })
        .eq("organization_id", orgId).eq("eposta", data.eposta)
        .is("kullanildi_at", null).is("iptal_at", null);
      return json({ ok: false, hata: "eposta_gonderilemedi" });
    }

    return json({ ok: true, eposta: data.eposta, gecerlilik_dakika: data.gecerlilik_dakika });
  } catch (e) {
    console.error("kurum-eposta-kodu:", (e as Error).message);
    return json({ ok: false, hata: "islem_tamamlanamadi" }, 500);
  }
});
