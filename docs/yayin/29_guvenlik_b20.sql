-- YAYIN 29 — SQL Editor için kopya. Kaynak: supabase/migrations/20261129170000_guvenlik_b20_davet_kahini.sql

-- ============================================================================
-- TASLAK — DEMO, UYGULANMADI. Güvenlik: B-20 (rapor 23.11.2026), ilk madde
-- ============================================================================
-- org_add_member_by_email, adres kayıtlı değilse 'kullanici_bulunamadi',
-- kayıtlıysa 'davet_gonderildi' + kişinin ADI dönüyordu: kurum açan herkes
-- saatte 30 adresi "QRtım'da kayıtlı mı, kimin" diye sorgulayabiliyordu.
-- 29.11.2026 depoda yeniden doğrulandı (20260920130000).
--
-- Düzeltme: iki durumda da aynı yanıt {ok:true, durum:'davet_islendi'}, ad yok.
-- KALAN RİSK (not): davet edilen kayıtlı kişi, bekleyen davet olarak üye
-- listesinde adıyla görünür. Bu da daha yavaş bir kâhin; tamamen kapatmak
-- için bekleyen davette ad yerine yalnız yazılan e-postayı göstermek gerekir
-- (members_fill_from_profile + üye listesi değişikliği). Ayrı karar.

begin;

create or replace function public.org_add_member_by_email(p_org_id uuid, p_email text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $fn$
declare v_prof uuid; v_ad text; v_mevcut public.members;
begin
  if not public.is_admin_of_org(p_org_id) then
    return jsonb_build_object('ok', false, 'hata', 'yetkisiz');
  end if;

  if (select count(*) from public.audit_log a
       where a.action = 'org.member_lookup' and a.actor_user_id = auth.uid()
         and a.occurred_at > now() - interval '1 hour') >= 30 then
    return jsonb_build_object('ok', false, 'hata', 'cok_fazla_deneme');
  end if;

  -- Kimlik araması yetkili kayıttan (profiles.email istemciye yazılabiliyordu).
  select p.id, p.name into v_prof, v_ad
    from auth.users u
    join public.profiles p on p.user_id = u.id
   where lower(u.email) = lower(btrim(coalesce(p_email, '')))
     and u.email_confirmed_at is not null
   limit 1;

  perform public.log_event('org.member_lookup', auth.uid(), 'qrtim', 'organization',
                           p_org_id::text, case when v_prof is null then 'failure' else 'success' end,
                           'info', 'internal', jsonb_build_object('bulundu', v_prof is not null));

  -- B-20: bulunamayan adres için de AYNI yanıt. Ayrım "bu e-posta QRtım'da
  -- kayıtlı mı" sorusunun cevabını veren bir kâhindi.
  if v_prof is null then
    return jsonb_build_object('ok', true, 'durum', 'davet_islendi');
  end if;

  select * into v_mevcut from public.members m
   where m.organization_id = p_org_id and m.profile_id = v_prof;
  if v_mevcut.id is not null then
    return jsonb_build_object('ok', false,
      'hata', case when v_mevcut.accepted_at is null then 'davet_zaten_gonderildi' else 'zaten_uye' end);
  end if;

  insert into public.members (organization_id, profile_id, role, status, invited_by, invited_at)
  values (p_org_id, v_prof, 'member', 'invited', public.my_profile_id(), now());

  perform public.log_event('org.member_invited', auth.uid(), 'qrtim', 'organization', p_org_id::text,
                           'success', 'notice', 'user', jsonb_build_object('davet_edilen', v_prof),
                           'user', null, null, null,
                           (select user_id from public.profiles where id = v_prof));

  -- Ad dönmez: yanıt, kayıtlı olmayan adresle aynı olmalı.
  return jsonb_build_object('ok', true, 'durum', 'davet_islendi');
end;
$fn$;

revoke all on function public.org_add_member_by_email(uuid, text) from public, anon;
grant execute on function public.org_add_member_by_email(uuid, text) to authenticated;

commit;
