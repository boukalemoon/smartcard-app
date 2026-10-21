-- ============================================================================
-- senkron_sifre_hakki() koltuk planını da görsün
-- ============================================================================
--
-- BULGU (21.10.2026, İlgezdi kasa senkronu uçtan uca bağlanırken): şifre/not
-- yazma politikası `senkron_sifre_hakki()` fonksiyonuna bakıyor, o da
-- `subscriptions` tablosunu DOĞRUDAN okuyor:
--
--     select s.plan from public.subscriptions s
--      where s.profile_id = public.my_profile_id()
--        and s.status = 'active' ...
--
-- Oysa 19.10.2026'da kurum koltuğu geldi ve plan çözümü TEK yere taşındı:
-- `gecerli_plan()` kişisel abonelik ile açık kurum koltuğunun İYİ olanını
-- seçiyor (plan_features.rank'e göre). `senkron_sifre_hakki()` o taşımada
-- atlanmış.
--
-- SONUÇ: planı KOLTUKTAN gelen bir kurum üyesi, kendi aboneliği olmadığı için
-- şifre/not senkronunu açmaya çalıştığında RLS tarafından reddedilir.
-- Arayüzde "abonelik yok" der, oysa kullanıcının geçerli bir ücretli planı
-- vardır. Sessiz bir tutarsızlık: kullanıcı hatayı anlamaz, koltuğu veren
-- kurum yöneticisi de "verdim ama çalışmıyor" der.
--
-- BUGÜN KİMSE ETKİLENMİYOR: org_seats boş (0 satır, 21.10.2026 itibarıyla
-- kontrol edildi). Yani bu bir onarım değil, İLK koltuk kullanıcısından önce
-- kapatılan bir tuzak. Koltuk dağıtımı kullanılmaya başlandığında bu düzeltme
-- yapılmamışsa ilk belirti "kurum üyesinin şifre senkronu açılmıyor" olur.
--
-- DEĞİŞİKLİK: fonksiyon artık plan adını `gecerli_plan()`den alıyor. Tek
-- doğruluk kaynağı korunuyor; gelecekte plan kaynağı yine değişirse burada
-- ikinci bir kopya kalmıyor.
--
-- GÜVENLİK: fonksiyon STABLE SECURITY DEFINER ve `search_path = ''` kalıyor;
-- yetki genişlemesi yok. `gecerli_plan()` de SECURITY DEFINER, ücretsiz plana
-- düşerken `coalesce(..., false)` davranışı aynı: hakkı olmayan reddedilir.
--
-- BUGÜN HİÇBİR ŞEY DEĞİŞMİYOR — ölçtüm (21.10.2026, salt-okunur sorgu):
-- 34 profilin tamamında eski yol (subscriptions) ile yeni yol (gecerli_plan)
-- AYNI planı veriyor; 0 profilde plan farkı, 0 profilde şifre senkron hakkı
-- değişikliği var. Yani bu dosya mevcut kullanıcıların hiçbirinin hakkını
-- ne açıyor ne kapatıyor; yalnızca koltuk yolunu ileriye dönük doğru
-- bağlıyor. (Doğrulamayı aşağıdaki 3. sorgu koltuk eklendikten sonra
-- tekrar gösterir.)

create or replace function public.senkron_sifre_hakki()
returns boolean
language sql
stable security definer
set search_path to ''
as $function$
  -- gecerli_plan() kişisel abonelik ile açık kurum koltuğunun İYİ olanını
  -- döndürüyor; plan adı oradan okunuyor. Plan yoksa 'free' → hak yok.
  select coalesce((
    select pf.sync_passwords
      from public.plan_features pf
     where pf.plan = coalesce(
       (public.gecerli_plan(public.my_profile_id()) ->> 'plan'),
       'free')
  ), false);
$function$;

-- ---------------------------------------------------------------------------
-- DOĞRULAMA — çalıştırıp çıktıya bakın, veri değiştirmez
-- ---------------------------------------------------------------------------
-- 1) Fonksiyon hâlâ derleniyor ve ücretsiz planda hak VERMİYOR mu?
--    (Sahte profille: plan çözülemediği için 'free' → false beklenir.)
select
  public.senkron_sifre_hakki() as kendi_hakkim,
  (select count(*) from public.org_seats) as koltuk_sayisi;

-- 2) Her planın hakkı beklendiği gibi mi? (free dışında hepsi true olmalı)
select plan, sync_passwords, rank
  from public.plan_features
 order by rank;

-- 3) Koltuktan plan alan kullanıcıların hakkı artık DOĞRU mu?
--    Koltuk eklendikten sonra bu sorgu her satırda hak = true göstermeli.
select
  s.profile_id,
  (public.gecerli_plan(s.profile_id) ->> 'plan')   as cozulen_plan,
  (public.gecerli_plan(s.profile_id) ->> 'kaynak') as plan_kaynagi,
  coalesce((
    select pf.sync_passwords from public.plan_features pf
     where pf.plan = (public.gecerli_plan(s.profile_id) ->> 'plan')
  ), false) as sifre_senkron_hakki
from public.org_seats s
limit 20;
