-- YAYIN 38 — SQL Editor için kopya. Kaynak: supabase/migrations/20261126120000_nexus_ozet.sql

-- ═══════════════════════════════════════════════════════════════════════════
-- NEXUS ÖZETİ (26.11.2026)
-- QRtım hesaplarının SAYISAL özeti — Nexus CRM'in Pazarlama → QRtım sekmesi için.
--
-- Yalnız sayı döner: ad, e-posta, kullanıcı adı, telefon YOK. Yalnız service_role
-- (nexus-ozet Edge Function'ı) çağırabilir; anon/authenticated çağıramaz.
--
--   toplam    : kişi profilleri
--   bireysel  : hiçbir kuruma üye olmayan profiller
--   kurumsal  : açılmış kurumlar (organizations)
--   planlar   : profillerin GEÇERLİ planı (kurum koltuğu dahil, gecerli_plan)
--   ucretli / ucretsiz, yeni24s / yeni7g / yeni30g (profil kayıt tarihine göre)
-- ═══════════════════════════════════════════════════════════════════════════
create or replace function public.nexus_ozet()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_toplam int; v_bireysel int; v_kurumsal int; v_ucretli int;
  v_y24 int; v_y7 int; v_y30 int; v_planlar jsonb;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    return null;
  end if;

  select count(*),
         count(*) filter (where p.created_at > now() - interval '24 hours'),
         count(*) filter (where p.created_at > now() - interval '7 days'),
         count(*) filter (where p.created_at > now() - interval '30 days')
    into v_toplam, v_y24, v_y7, v_y30
    from public.profiles p;

  -- Kurum üyeliği public.members'ta (kabul edilmiş üyelik). organization_members
  -- eski bir tablo, canlıda boş: onu saymak herkesi "bireysel" gösterirdi.
  select count(*) into v_bireysel
    from public.profiles p
   where not exists (select 1 from public.members m
                      where m.profile_id = p.id and m.accepted_at is not null);

  select count(*) into v_kurumsal from public.organizations;

  with gp as (
    select public.gecerli_plan(p.id) as g from public.profiles p
  )
  select coalesce((select jsonb_object_agg(plan, n) from (
            select coalesce(g ->> 'plan', 'free') as plan, count(*) as n from gp group by 1) x), '{}'::jsonb),
         coalesce((select count(*) from gp where coalesce((g ->> 'ucretli')::boolean, false)), 0)
    into v_planlar, v_ucretli;

  return jsonb_build_object(
    'toplam', v_toplam, 'bireysel', v_bireysel, 'kurumsal', v_kurumsal,
    'ucretli', v_ucretli, 'ucretsiz', v_toplam - v_ucretli,
    'yeni24s', v_y24, 'yeni7g', v_y7, 'yeni30g', v_y30,
    'planlar', v_planlar);
end;
$$;

revoke all on function public.nexus_ozet() from public, anon, authenticated;
grant execute on function public.nexus_ozet() to service_role;
