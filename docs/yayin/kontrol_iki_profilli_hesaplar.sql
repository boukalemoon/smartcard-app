-- ============================================================================
-- KONTROL — İki ve daha fazla profili (persona) olan hesaplar. SALT OKUNUR.
-- ============================================================================
-- Supabase SQL Editor'de çalıştırın. Hiçbir kaydı değiştirmez/silmez.
-- 1. sorgu yalnız SAYI döndürür (paylaşmak güvenli).
-- 2. sorgu kişileri listeler (ad, kullanıcı adı, e-posta): yalnız sizin için.
-- "Şirket" = o profilin şirket alanı: profile özel değer varsa o,
-- yoksa hesabın ana şirket değeri.

-- ---------------------------------------------------------------------------
-- 1) ÖZET: plan × profil sayısı
-- ---------------------------------------------------------------------------
with profil as (
  select x.profile_id, count(*) as profil_sayisi,
         count(distinct nullif(lower(btrim(coalesce(f.field_value #>> '{}', p.company))), '')) as farkli_sirket
    from public.personas x
    join public.profiles p on p.id = x.profile_id
    left join public.profile_fields f on f.persona_id = x.id and f.field_key = 'company'
   group by x.profile_id
)
select coalesce(s.plan, 'free') as plan,
       count(*)                                            as hesap,
       count(*) filter (where pr.profil_sayisi = 1)        as tek_profilli,
       count(*) filter (where pr.profil_sayisi = 2)        as iki_profilli,
       count(*) filter (where pr.profil_sayisi > 2)        as ikiden_fazla,
       count(*) filter (where pr.farkli_sirket >= 2)       as iki_farkli_sirket_yazan,
       max(pr.profil_sayisi)                               as en_cok_profil
  from profil pr
  left join public.subscriptions s on s.profile_id = pr.profile_id
 group by 1
 order by 1;

-- ---------------------------------------------------------------------------
-- 2) LİSTE: 2+ profili olan hesaplar ve profillerinin şirket bilgisi
-- ---------------------------------------------------------------------------
select p.name                                  as ad,
       p.username                              as kullanici_adi,
       p.email                                 as eposta,
       coalesce(s.plan, 'free')                as plan,
       s.status                                as abonelik_durumu,
       count(x.id)                             as profil_sayisi,
       string_agg(
         x.name || ' [' || x.kind || coalesce(', ' || nullif(x.status, 'active'), '') || ']'
         || coalesce(' → ' || nullif(btrim(coalesce(f.field_value #>> '{}', p.company)), ''), ''),
         ' | ' order by x.is_primary desc, x.created_at) as profiller_ve_sirketleri,
       min(x.created_at)::date                 as ilk_profil,
       max(x.created_at)::date                 as son_profil
  from public.personas x
  join public.profiles p on p.id = x.profile_id
  left join public.subscriptions s on s.profile_id = p.id
  left join public.profile_fields f on f.persona_id = x.id and f.field_key = 'company'
 group by p.id, p.name, p.username, p.email, s.plan, s.status
having count(x.id) >= 2
 order by count(x.id) desc, coalesce(s.plan, 'free'), p.name;
