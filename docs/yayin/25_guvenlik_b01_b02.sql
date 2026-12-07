-- YAYIN 25 — SQL Editor için kopya. Kaynak: supabase/migrations/20261129130000_guvenlik_b01_b02_uyelik_rizasi.sql
-- ÖNCE 25c taramasını çalıştırın (salt okunur), sonucu saklayın; sonra bunu.

-- ============================================================================
-- TASLAK — DEMO, UYGULANMADI. Güvenlik: B-01 + B-02 (güvenlik raporu, 23.11)
-- ============================================================================
--
-- B-01 (Yüksek): Kurum yöneticisi members tablosuna REST ile doğrudan satır
--   ekleyip (ya da bekleyen davetin accepted_at alanını doldurup) bir kişiyi
--   onayı olmadan kurumuna üye yapabiliyordu. Sonuç: kurbanın herkese açık
--   kartında saldırganın kurumu, kurum rozeti, geçmiş kart ölçümleri.
-- B-02 (Yüksek): org_seats_list, üyenin kartında GİZLİ tuttuğu hesap
--   e-postasını (profiles.email) yöneticiye döndürüyordu.
--
-- 29.11.2026 depoda yeniden doğrulandı:
--   * "yonetici uye ekler" INSERT politikası duruyor (20260917140000).
--   * members için INSERT/UPDATE tablo yetkisi geri alınmamış; yalnız SELECT
--     sütun düzeyine daraltılmış (20260918110000).
--   * İstemci members'a yalnız UPDATE {role} / {status} ve DELETE yazıyor
--     (src/panel/kurumsal/veri.jsx, src/components/OrganizationManager.jsx).
--     INSERT yazan istemci kodu yok; üyelik ekleyen bütün yollar definer RPC.
--
-- Düzeltme ilkesi: rıza ve kimlik sütunları (accepted_at, profile_id,
-- organization_id, joined_at, email, name) yalnız sunucu fonksiyonlarıyla
-- değişir. Yönetici istemciden yalnız rol ve durum değiştirebilir, üye
-- çıkarabilir. Üç katman: politika + sütun yetkisi + tetikleyici.

begin;

-- ---------------------------------------------------------------------------
-- B-01 / 1) Doğrudan ekleme kapalı
-- ---------------------------------------------------------------------------
drop policy if exists "yonetici uye ekler" on public.members;
revoke insert on public.members from authenticated, anon, public;

-- ---------------------------------------------------------------------------
-- B-01 / 2) Güncellemede yalnız rol ve durum
-- ---------------------------------------------------------------------------
-- Tablo düzeyindeki yetki geri alınmadan sütun yetkisi işe yaramaz
-- (20260918110000'deki SELECT dersi): önce tümü, sonra iki sütun.
revoke update on public.members from authenticated, anon, public;
grant update (role, status) on public.members to authenticated;

-- ---------------------------------------------------------------------------
-- B-01 / 3) Ek savunma: tetikleyici
-- ---------------------------------------------------------------------------
-- SECURITY DEFINER DEĞİL: current_user çağıranı gösterir. İstemciden
-- (authenticated/anon) gelen yazımda rıza ve kimlik sütunları değişemez;
-- definer RPC'ler (invitation_respond, approve_application, …) fonksiyon
-- sahibi olarak çalıştığından etkilenmez. Yetki bir gün yanlışlıkla geri
-- verilse bile kural tutar.
create or replace function public.members_riza_korumasi()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_user not in ('authenticated', 'anon') then
    return new;
  end if;

  if tg_op = 'INSERT' then
    raise exception 'uyelik_yalniz_davetle' using errcode = '42501';
  end if;

  if new.accepted_at     is distinct from old.accepted_at
     or new.profile_id      is distinct from old.profile_id
     or new.organization_id is distinct from old.organization_id
     or new.joined_at       is distinct from old.joined_at
     or new.email           is distinct from old.email
     or new.name            is distinct from old.name then
    raise exception 'uyelik_alani_korumali' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function public.members_riza_korumasi() from public, anon, authenticated;

-- Adı "aa_" ile başlar: aynı olaydaki BEFORE tetikleyicilerinden önce çalışır
-- (PostgreSQL ada göre sıralar).
drop trigger if exists members_aa_riza_korumasi_trg on public.members;
create trigger members_aa_riza_korumasi_trg
  before insert or update on public.members
  for each row execute function public.members_riza_korumasi();

-- ---------------------------------------------------------------------------
-- B-02) org_seats_list: hesap e-postası yerine üyenin paylaştığı e-posta
-- ---------------------------------------------------------------------------
-- members.email, members_fill_from_profile kuralıyla yalnız kişinin
-- kartında herkese açık e-postasıdır (ya da yöneticinin davette kendi
-- yazdığı adres). org_member_list ile aynı kural.
create or replace function public.org_seats_list(p_org_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v_ben uuid := public.my_profile_id(); v_org record; v_acik int; v_liste jsonb;
begin
  if v_ben is null then
    return jsonb_build_object('ok', false, 'hata', 'oturum_yok');
  end if;

  if not exists (
    select 1 from public.members m
     where m.organization_id = p_org_id and m.profile_id = v_ben
       and m.role in ('admin', 'owner') and m.accepted_at is not null
  ) then
    return jsonb_build_object('ok', false, 'hata', 'yetkisiz');
  end if;

  select o.seat_quota, o.seat_plan, o.seat_quota_expires_at
    into v_org from public.organizations o where o.id = p_org_id;

  select count(*) into v_acik
    from public.org_seats s
   where s.organization_id = p_org_id and s.revoked_at is null and s.expires_at > now();

  select coalesce(jsonb_agg(jsonb_build_object(
           'profile_id', m.profile_id,
           'ad', coalesce(pr.name, m.name, m.email),
           'eposta', m.email,
           'koltuk_var', (s.id is not null),
           'koltuk_plan', s.plan,
           'koltuk_bitis', s.expires_at
         ) order by (s.id is null), coalesce(pr.name, m.name, m.email)), '[]'::jsonb)
    into v_liste
    from public.members m
    left join public.profiles pr on pr.id = m.profile_id
    left join public.org_seats s
           on s.organization_id = m.organization_id
          and s.profile_id = m.profile_id
          and s.revoked_at is null
          and s.expires_at > now()
   where m.organization_id = p_org_id and m.accepted_at is not null;

  return jsonb_build_object(
    'ok', true,
    'kota', coalesce(v_org.seat_quota, 0),
    'plan', v_org.seat_plan,
    'kota_bitis', v_org.seat_quota_expires_at,
    'acik_koltuk', v_acik,
    'kalan', greatest(coalesce(v_org.seat_quota, 0) - v_acik, 0),
    'uyeler', v_liste);
end;
$$;

revoke all on function public.org_seats_list(uuid) from public, anon;
grant execute on function public.org_seats_list(uuid) to authenticated;

commit;

-- ---------------------------------------------------------------------------
-- Yayın sonrası teyit (salt okunur, yalnız sayı/boolean döner)
-- ---------------------------------------------------------------------------
-- select has_table_privilege('authenticated', 'public.members', 'insert')        as ekleme_acik,     -- beklenen: false
--        has_column_privilege('authenticated', 'public.members', 'accepted_at', 'update') as riza_yazilir, -- false
--        has_column_privilege('authenticated', 'public.members', 'role', 'update')        as rol_yazilir,  -- true
--        (select count(*) from pg_policies where tablename = 'members' and cmd = 'INSERT') as ekleme_politikasi; -- 0
--
-- Geçmişte bu yolla eklenmiş üyelik olup olmadığı için: docs/yayin/25c
-- (yalnız sayı döndürür; kayıt silmez).
