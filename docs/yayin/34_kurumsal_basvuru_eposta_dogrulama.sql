-- YAYIN 34 — SQL Editor için kopya. Kaynak: supabase/migrations/20261207150000_kurumsal_basvuru_eposta_dogrulama.sql

-- ============================================================================
-- TASLAK — DEMO, UYGULANMADI. Kurumsal başvuru: şirket e-postasına kod
-- ============================================================================
-- Burak kararları (07.12.2026):
--   * Kurumsal tarafta da başvuru alanı olacak. STK'da üyeleri yönetim kendi
--     sorumluluğunda onaylar; şirkette ise dışarıdan biri sisteme
--     girmemeli. Bu yüzden şirket başvurusu, kurumun DOĞRULANMIŞ alan adındaki
--     bir e-postaya giden tek kullanımlık kodla yapılır.
--   * Şimdilik e-posta kodu; Korgard (SSO) tamamlanınca o da eklenecek.
--
-- Akış:
--   1) Kurum yöneticisi alan adını doğrular (mevcut DNS TXT altyapısı:
--      verification_start_domain + alan-adi-dogrula, p_org_id ile).
--   2) Çalışan QRtım hesabıyla girer, şirket e-postasını yazar. Edge Function
--      (kurum-eposta-kodu) kimliği doğrular, kurum_eposta_kodu_olustur'u
--      service_role ile çağırır, dönen kodu M365 üzerinden gönderir. Kod
--      veritabanında yalnız tuzlu özet olarak durur; düz hâli hiçbir tabloya
--      yazılmaz ve istemciye dönmez.
--   3) Çalışan kodu girer (kurum_eposta_kodu_dogrula):
--        - kurumun üyesi değilse → doğrulanmış başvuru açılır,
--        - zaten üyeyse → üyeliği "şirket e-postası doğrulandı" olur.
--   4) Yönetici başvuruyu onaylar. Şirket türündeki kurumda e-postası
--      doğrulanmamış başvuru onaylanamaz (reddedilebilir).
--
-- Güvenlik:
--   * Kod 6 hane, 15 dakika, en çok 5 yanlış deneme; yeni kod eskisini geçersiz
--     kılar. Hız sınırı: kişi 5/saat, e-posta 3/saat, kurum 200/gün kod;
--     doğrulama denemesi kişi 20/saat.
--   * Bir şirket e-postası aynı kurumda yalnız BİR hesaba bağlanır.
--   * Alt alan adı da kabul: alan adı ornek.com.tr ise ik.ornek.com.tr olur.
--   * Başvuruların doğrulama sütunlarını yönetici dahil kimse istemciden
--     yazamaz: applications için UPDATE kapatıldı (karar approve_application
--     ile; yeni panel zaten yalnız onu kullanıyor).

begin;

-- ---------------------------------------------------------------------------
-- 1) Sütunlar
-- ---------------------------------------------------------------------------
alter table public.applications
  add column if not exists applicant_profile_id       uuid references public.profiles(id) on delete set null,
  add column if not exists kurum_eposta_dogrulandi_at timestamptz,
  add column if not exists dogrulanan_alan_adi        text;

alter table public.members
  add column if not exists kurum_eposta               text,
  add column if not exists kurum_eposta_dogrulandi_at timestamptz;

-- Aynı şirket e-postası aynı kurumda tek hesaba.
create unique index if not exists members_kurum_eposta_key
  on public.members (organization_id, lower(kurum_eposta))
  where kurum_eposta is not null;

-- Başvuru kararları yalnız approve_application ile.
drop policy if exists "yonetici basvuru gunceller" on public.applications;
revoke update on public.applications from anon, authenticated;

-- Doğrulama sütunları istemciden okunur ama members'ta sütun yetkisi dar
-- tutuluyor (B-01): yeni sütunlara yetki verilmedi; RPC ile okunur.

-- ---------------------------------------------------------------------------
-- 2) Kod kayıtları (yalnız sunucu)
-- ---------------------------------------------------------------------------
create table if not exists public.kurum_eposta_kodlari (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations(id) on delete cascade,
  profile_id       uuid not null references public.profiles(id) on delete cascade,
  eposta           text not null check (char_length(eposta) between 6 and 254),
  alan_adi         text not null,
  kod_ozeti        text not null,
  tuz              text not null,
  deneme           int  not null default 0,
  son_gecerlilik   timestamptz not null,
  kullanildi_at    timestamptz,
  iptal_at         timestamptz,
  created_at       timestamptz not null default now()
);
create index if not exists kurum_eposta_kodlari_kisi_idx
  on public.kurum_eposta_kodlari (profile_id, organization_id, created_at desc);
alter table public.kurum_eposta_kodlari enable row level security;
revoke all on public.kurum_eposta_kodlari from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3) Yardımcılar
-- ---------------------------------------------------------------------------
-- Kurumun şu an geçerli doğrulanmış alan adları.
create or replace function public.org_dogrulanmis_alan_adlari(p_org_id uuid)
returns text[]
language sql
stable
security definer
set search_path = ''
as $f$
  select coalesce(array_agg(distinct v.konu order by v.konu), '{}')
    from public.identity_verifications v
   where v.organization_id = p_org_id
     and v.tur = 'alan_adi' and v.durum = 'dogrulandi' and v.iptal_at is null
     and (v.gecerlilik_bitis is null or v.gecerlilik_bitis > now());
$f$;
revoke all on function public.org_dogrulanmis_alan_adlari(uuid) from public, anon, authenticated;

-- E-postanın alan adı listedekilerden biri (ya da alt alan adı) mi?
-- Eşleşen alan adını döner, yoksa null.
create or replace function public.eposta_alan_adi_eslesmesi(p_eposta text, p_alanlar text[])
returns text
language sql
immutable
set search_path = ''
as $f$
  select d
    from unnest(coalesce(p_alanlar, '{}')) d
   where lower(split_part(p_eposta, '@', 2)) = d
      or lower(split_part(p_eposta, '@', 2)) like '%.' || d
   order by length(d) desc
   limit 1;
$f$;
revoke all on function public.eposta_alan_adi_eslesmesi(text, text[]) from public, anon, authenticated;

create or replace function public.kurum_eposta_kod_ozeti(p_tuz text, p_kod text)
returns text
language sql
immutable
set search_path = ''
as $f$
  select encode(sha256(convert_to(p_tuz || ':' || p_kod, 'UTF8')), 'hex');
$f$;
revoke all on function public.kurum_eposta_kod_ozeti(text, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4) Kod üret — YALNIZ Edge Function (service_role)
-- ---------------------------------------------------------------------------
-- p_user_id Edge Function'ın JWT'den doğruladığı auth.users.id'dir.
-- Dönen 'kod' yalnız e-postaya yazılmak içindir; istemciye dönmez.
create or replace function public.kurum_eposta_kodu_olustur(
  p_user_id uuid, p_org_id uuid, p_eposta text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_prof    uuid;
  v_eposta  text := lower(nullif(btrim(coalesce(p_eposta, '')), ''));
  v_org     public.organizations%rowtype;
  v_alan    text;
  v_uye     boolean;
  v_kod     text;
  v_tuz     text;
begin
  select p.id into v_prof from public.profiles p where p.user_id = p_user_id;
  if v_prof is null then
    return jsonb_build_object('ok', false, 'hata', 'profil_yok');
  end if;

  if v_eposta is null or length(v_eposta) > 254
     or v_eposta !~ '^[^@\s<>"(),;:]+@[^@\s<>"(),;:]+\.[^@\s<>"(),;:]+$' then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_eposta');
  end if;

  select * into v_org from public.organizations where id = p_org_id;
  if not found then
    return jsonb_build_object('ok', false, 'hata', 'kurum_bulunamadi');
  end if;
  if public.is_stk_org_type(v_org.type) or public.org_paketi(v_org.id) <> 'kurumsal' then
    return jsonb_build_object('ok', false, 'hata', 'basvuru_kapali');
  end if;

  v_alan := public.eposta_alan_adi_eslesmesi(v_eposta, public.org_dogrulanmis_alan_adlari(v_org.id));
  if v_alan is null then
    return jsonb_build_object('ok', false, 'hata', 'alan_adi_uyusmuyor');
  end if;

  -- Bu e-posta bu kurumda başka bir hesaba bağlı mı?
  if exists (select 1 from public.members m
              where m.organization_id = v_org.id and lower(m.kurum_eposta) = v_eposta
                and m.profile_id is distinct from v_prof) then
    return jsonb_build_object('ok', false, 'hata', 'eposta_baska_hesapta');
  end if;

  select exists (select 1 from public.members m
                  where m.organization_id = v_org.id and m.profile_id = v_prof
                    and m.accepted_at is not null) into v_uye;

  if not v_uye and exists (select 1 from public.applications a
                            where a.organization_id = v_org.id and a.applicant_profile_id = v_prof
                              and coalesce(a.status, 'pending') = 'pending') then
    return jsonb_build_object('ok', false, 'hata', 'basvuru_bekliyor');
  end if;

  if not public.check_rate_limit('kurum-kod-kisi:' || v_prof::text, 5, 3600)
     or not public.check_rate_limit('kurum-kod-eposta:' || v_eposta, 3, 3600)
     or not public.check_rate_limit('kurum-kod-kurum:' || v_org.id::text, 200, 86400) then
    return jsonb_build_object('ok', false, 'hata', 'cok_fazla_deneme');
  end if;

  -- Önceki açık kodlar geçersiz.
  update public.kurum_eposta_kodlari
     set iptal_at = now()
   where profile_id = v_prof and organization_id = v_org.id
     and kullanildi_at is null and iptal_at is null;

  v_kod := lpad(((('x' || encode(extensions.gen_random_bytes(4), 'hex'))::bit(32)::bigint) % 1000000)::text, 6, '0');
  v_tuz := encode(extensions.gen_random_bytes(16), 'hex');

  insert into public.kurum_eposta_kodlari
    (organization_id, profile_id, eposta, alan_adi, kod_ozeti, tuz, son_gecerlilik)
  values
    (v_org.id, v_prof, v_eposta, v_alan, public.kurum_eposta_kod_ozeti(v_tuz, v_kod), v_tuz,
     now() + interval '15 minutes');

  perform public.log_event('org.email_code_sent', p_user_id, 'qrtim', 'organization',
                           v_org.id::text, 'success', 'notice', 'internal',
                           jsonb_build_object('alan_adi', v_alan, 'uye', v_uye));

  return jsonb_build_object('ok', true, 'kod', v_kod, 'eposta', v_eposta,
                            'kurum_adi', public.unquote_text(v_org.name),
                            'gecerlilik_dakika', 15, 'amac', case when v_uye then 'uyelik' else 'basvuru' end);
end;
$$;
revoke all on function public.kurum_eposta_kodu_olustur(uuid, uuid, text) from public, anon, authenticated;
grant execute on function public.kurum_eposta_kodu_olustur(uuid, uuid, text) to service_role;

-- ---------------------------------------------------------------------------
-- 5) Kodu doğrula — çalışan (authenticated)
-- ---------------------------------------------------------------------------
create or replace function public.kurum_eposta_kodu_dogrula(
  p_org_id uuid, p_eposta text, p_kod text, p_mesaj text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_prof   uuid := public.my_profile_id();
  v_eposta text := lower(nullif(btrim(coalesce(p_eposta, '')), ''));
  v_kod    text := regexp_replace(coalesce(p_kod, ''), '\s', '', 'g');
  v_mesaj  text := nullif(btrim(coalesce(p_mesaj, '')), '');
  v_k      public.kurum_eposta_kodlari%rowtype;
  v_org    public.organizations%rowtype;
  v_alan   text;
  v_uye_id uuid;
  v_ad     text;
begin
  if v_prof is null then
    return jsonb_build_object('ok', false, 'hata', 'oturum_yok');
  end if;
  if v_kod !~ '^[0-9]{6}$' then
    return jsonb_build_object('ok', false, 'hata', 'kod_hatali');
  end if;
  if v_mesaj is not null and length(v_mesaj) > 2000 then
    return jsonb_build_object('ok', false, 'hata', 'mesaj_cok_uzun');
  end if;
  if not public.check_rate_limit('kurum-kod-dogrula:' || v_prof::text, 20, 3600) then
    return jsonb_build_object('ok', false, 'hata', 'cok_fazla_deneme');
  end if;

  select * into v_k
    from public.kurum_eposta_kodlari k
   where k.profile_id = v_prof and k.organization_id = p_org_id and k.eposta = v_eposta
     and k.kullanildi_at is null and k.iptal_at is null
   order by k.created_at desc
   limit 1
   for update;
  if not found or v_k.son_gecerlilik <= now() then
    return jsonb_build_object('ok', false, 'hata', 'kod_suresi_doldu');
  end if;
  if v_k.deneme >= 5 then
    return jsonb_build_object('ok', false, 'hata', 'kod_kilitlendi');
  end if;

  if public.kurum_eposta_kod_ozeti(v_k.tuz, v_kod) <> v_k.kod_ozeti then
    update public.kurum_eposta_kodlari set deneme = deneme + 1 where id = v_k.id;
    return jsonb_build_object('ok', false, 'hata', 'kod_hatali', 'kalan_hak', greatest(4 - v_k.deneme, 0));
  end if;

  update public.kurum_eposta_kodlari set kullanildi_at = now() where id = v_k.id;

  -- Kod üretildikten sonra koşullar değişmiş olabilir: yeniden denetle.
  select * into v_org from public.organizations where id = p_org_id;
  if not found or public.is_stk_org_type(v_org.type) or public.org_paketi(v_org.id) <> 'kurumsal' then
    return jsonb_build_object('ok', false, 'hata', 'basvuru_kapali');
  end if;
  v_alan := public.eposta_alan_adi_eslesmesi(v_eposta, public.org_dogrulanmis_alan_adlari(v_org.id));
  if v_alan is null then
    return jsonb_build_object('ok', false, 'hata', 'alan_adi_uyusmuyor');
  end if;
  if exists (select 1 from public.members m
              where m.organization_id = v_org.id and lower(m.kurum_eposta) = v_eposta
                and m.profile_id is distinct from v_prof) then
    return jsonb_build_object('ok', false, 'hata', 'eposta_baska_hesapta');
  end if;

  -- Zaten üye: üyeliği doğrulanmış yap.
  select m.id into v_uye_id
    from public.members m
   where m.organization_id = v_org.id and m.profile_id = v_prof and m.accepted_at is not null;
  if v_uye_id is not null then
    update public.members
       set kurum_eposta = v_eposta, kurum_eposta_dogrulandi_at = now()
     where id = v_uye_id;
    perform public.log_event('org.member_email_verified', auth.uid(), 'qrtim', 'organization',
                             v_org.id::text, 'success', 'notice', 'user',
                             jsonb_build_object('alan_adi', v_alan));
    return jsonb_build_object('ok', true, 'sonuc', 'uyelik_dogrulandi');
  end if;

  -- Üye değil: doğrulanmış başvuru.
  if exists (select 1 from public.applications a
              where a.organization_id = v_org.id and a.applicant_profile_id = v_prof
                and coalesce(a.status, 'pending') = 'pending') then
    return jsonb_build_object('ok', true, 'sonuc', 'basvuru_zaten_var');
  end if;
  if not public.check_rate_limit('basvuru-kurum:' || v_org.id::text, 50, 86400) then
    return jsonb_build_object('ok', false, 'hata', 'kurum_dolu');
  end if;

  select coalesce(nullif(btrim(p.name), ''), v_eposta) into v_ad
    from public.profiles p where p.id = v_prof;

  insert into public.applications
    (organization_id, applicant_name, applicant_email, applicant_message, status,
     applicant_profile_id, kurum_eposta_dogrulandi_at, dogrulanan_alan_adi)
  values
    (v_org.id, left(v_ad, 100), v_eposta, v_mesaj, 'pending', v_prof, now(), v_alan);

  perform public.log_event('org.verified_application', auth.uid(), 'qrtim', 'organization',
                           v_org.id::text, 'success', 'notice', 'user',
                           jsonb_build_object('alan_adi', v_alan));

  return jsonb_build_object('ok', true, 'sonuc', 'basvuru_alindi');
end;
$$;
revoke all on function public.kurum_eposta_kodu_dogrula(uuid, text, text, text) from public, anon;
grant execute on function public.kurum_eposta_kodu_dogrula(uuid, text, text, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 6) Yönetici: çalışanların doğrulama durumu
-- ---------------------------------------------------------------------------
-- Alan adı doğrulaması düşerse çalışan doğrulaması da "geçersiz" görünür.
create or replace function public.org_calisan_dogrulamalari(p_org_id uuid)
returns table (member_id uuid, profile_id uuid, kurum_eposta text,
               dogrulandi_at timestamptz, gecerli boolean)
language sql
stable
security definer
set search_path = ''
as $f$
  select m.id, m.profile_id, m.kurum_eposta, m.kurum_eposta_dogrulandi_at,
         (m.kurum_eposta_dogrulandi_at is not null
          and public.eposta_alan_adi_eslesmesi(m.kurum_eposta,
                public.org_dogrulanmis_alan_adlari(p_org_id)) is not null)
    from public.members m
   where m.organization_id = p_org_id
     and m.accepted_at is not null
     and public.is_admin_of_org(p_org_id);
$f$;
revoke all on function public.org_calisan_dogrulamalari(uuid) from public, anon;
grant execute on function public.org_calisan_dogrulamalari(uuid) to authenticated;

-- Çalışan kendi doğrulama durumunu görür (Hesap / Kurumlarım).
create or replace function public.my_kurum_eposta_dogrulamalari()
returns table (organization_id uuid, kurum_eposta text, dogrulandi_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $f$
  select m.organization_id, m.kurum_eposta, m.kurum_eposta_dogrulandi_at
    from public.members m
   where m.profile_id = public.my_profile_id() and m.accepted_at is not null
     and m.kurum_eposta is not null;
$f$;
revoke all on function public.my_kurum_eposta_dogrulamalari() from public, anon;
grant execute on function public.my_kurum_eposta_dogrulamalari() to authenticated;

-- ---------------------------------------------------------------------------
-- 7) Herkese açık kurum sayfası: STK formu + şirket başvurusu
-- ---------------------------------------------------------------------------
create or replace function public.get_public_organization(p_org_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $fn$
declare
  v_o      public.organizations%rowtype;
  v_id     uuid;
  v_paket  text;
  v_alanlar text[];
  v_tur    text;
begin
  if p_org_id is null then return null; end if;
  v_id := public.resolve_organization_id(p_org_id);
  select * into v_o from public.organizations where id = v_id;
  if not found then return null; end if;

  v_paket := public.org_paketi(v_o.id);
  if public.is_stk_org_type(v_o.type) then
    -- STK: açık başvuru formu, STK Özel paketinde.
    if v_paket <> 'stk' then return null; end if;
    v_tur := 'acik';
  else
    -- Şirket: Kurumsal pakette ve en az bir doğrulanmış alan adı varsa;
    -- başvuru yalnız o alan adındaki e-postaya giden kodla.
    if v_paket <> 'kurumsal' then return null; end if;
    v_alanlar := public.org_dogrulanmis_alan_adlari(v_o.id);
    if coalesce(array_length(v_alanlar, 1), 0) = 0 then return null; end if;
    v_tur := 'kurumsal_eposta';
  end if;

  -- 'id' HER ZAMAN güncel kimliktir: form bununla başvuru gönderir.
  return jsonb_build_object(
    'id',          v_o.id,
    'name',        public.unquote_text(v_o.name),
    'type',        public.unquote_text(v_o.type),
    'description', public.unquote_text(v_o.description),
    'logo_url',    v_o.logo_url,
    'website',     v_o.website,
    'city',        public.unquote_text(v_o.city),
    'theme_color', v_o.theme_color,
    'basvuru_turu', v_tur,
    'alan_adlari', case when v_tur = 'kurumsal_eposta' then to_jsonb(v_alanlar) end,
    'allow_public_directory',
      case when v_tur = 'acik' then coalesce((v_o.settings->>'allowPublicDirectory')::boolean, false) else false end,
    'auto_approve',
      case when v_tur = 'acik' then coalesce((v_o.settings->>'autoApprove')::boolean, false) else false end
  );
end;
$fn$;
revoke all on function public.get_public_organization(uuid) from public;
grant execute on function public.get_public_organization(uuid) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- 8) Başvuru kararı: şirkette doğrulanmamış başvuru onaylanamaz
-- ---------------------------------------------------------------------------
-- Canlıdaki sürüm (20.09) temel alındı; değişen yerler işaretli.
create or replace function public.approve_application(p_application_id uuid, p_decision text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_app public.applications; v_prof uuid; v_eklendi boolean := false; v_stk boolean;
begin
  select * into v_app from public.applications a where a.id = p_application_id;
  if v_app.id is null then
    return jsonb_build_object('ok', false, 'hata', 'basvuru_bulunamadi');
  end if;
  if not public.is_admin_of_org(v_app.organization_id) then
    return jsonb_build_object('ok', false, 'hata', 'yetkisiz');
  end if;
  if p_decision not in ('approved', 'rejected') then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_karar');
  end if;
  if v_app.status <> 'pending' then
    return jsonb_build_object('ok', false, 'hata', 'zaten_sonuclandi', 'durum', v_app.status);
  end if;

  -- YENİ: şirket türündeki kurumda yalnız şirket e-postası doğrulanmış
  -- başvuru onaylanır.
  select public.is_stk_org_type(o.type) into v_stk
    from public.organizations o where o.id = v_app.organization_id;
  if p_decision = 'approved' and not coalesce(v_stk, false)
     and (v_app.kurum_eposta_dogrulandi_at is null or v_app.applicant_profile_id is null) then
    return jsonb_build_object('ok', false, 'hata', 'eposta_dogrulanmadi');
  end if;
  if p_decision = 'approved' and v_app.kurum_eposta_dogrulandi_at is not null
     and exists (select 1 from public.members m
                  where m.organization_id = v_app.organization_id
                    and lower(m.kurum_eposta) = lower(v_app.applicant_email)
                    and m.profile_id is distinct from v_app.applicant_profile_id) then
    return jsonb_build_object('ok', false, 'hata', 'eposta_baska_hesapta');
  end if;

  update public.applications
     set status = p_decision, reviewed_at = now(), reviewed_by = public.my_profile_id()
   where id = v_app.id;

  if p_decision = 'approved' then
    if v_app.applicant_profile_id is not null then
      -- YENİ: kodla doğrulanmış başvuru — hesap belli, e-postadan arama yok.
      v_prof := v_app.applicant_profile_id;
      if exists (select 1 from public.members m
                  where m.organization_id = v_app.organization_id and m.profile_id = v_prof) then
        -- Bekleyen davet varsa başvuru rızadır: kabul edilmiş say.
        update public.members
           set accepted_at = coalesce(accepted_at, now()),
               status = 'active',
               kurum_eposta = case when v_app.kurum_eposta_dogrulandi_at is not null
                                   then v_app.applicant_email else kurum_eposta end,
               kurum_eposta_dogrulandi_at = coalesce(v_app.kurum_eposta_dogrulandi_at, kurum_eposta_dogrulandi_at)
         where organization_id = v_app.organization_id and profile_id = v_prof;
      else
        insert into public.members (organization_id, profile_id, role, status, accepted_at,
                                    kurum_eposta, kurum_eposta_dogrulandi_at)
        values (v_app.organization_id, v_prof, 'member', 'active', now(),
                case when v_app.kurum_eposta_dogrulandi_at is not null then v_app.applicant_email end,
                v_app.kurum_eposta_dogrulandi_at);
        v_eklendi := true;
      end if;
    else
      select p.id into v_prof
        from auth.users u
        join public.profiles p on p.user_id = u.id
       where lower(u.email) = lower(btrim(v_app.applicant_email))
         and u.email_confirmed_at is not null
       limit 1;

      if v_prof is not null then
        if not exists (select 1 from public.members m
                        where m.organization_id = v_app.organization_id and m.profile_id = v_prof) then
          insert into public.members (organization_id, profile_id, role, status, accepted_at)
          values (v_app.organization_id, v_prof, 'member', 'active', now());
          v_eklendi := true;
        end if;
      else
        if not exists (select 1 from public.members m
                        where m.organization_id = v_app.organization_id and m.profile_id is null
                          and lower(m.email) = lower(btrim(v_app.applicant_email))) then
          insert into public.members (organization_id, profile_id, name, email, phone, role, status, accepted_at)
          values (v_app.organization_id, null, v_app.applicant_name, v_app.applicant_email,
                  v_app.applicant_phone, 'member', 'active', now());
          v_eklendi := true;
        end if;
      end if;
    end if;
  end if;

  perform public.log_event('application.decided', auth.uid(), 'qrtim', 'application', v_app.id::text,
                           'success', 'notice', 'internal',
                           jsonb_build_object('karar', p_decision, 'uye_eklendi', v_eklendi,
                                              'hesap_bagli', v_prof is not null,
                                              'eposta_dogrulandi', v_app.kurum_eposta_dogrulandi_at is not null));

  return jsonb_build_object('ok', true, 'karar', p_decision,
                            'uye_eklendi', v_eklendi, 'hesap_bagli', v_prof is not null);
end;
$function$;
revoke all on function public.approve_application(uuid, text) from public, anon;
grant execute on function public.approve_application(uuid, text) to authenticated;

-- Panel: bekleyen başvuru sayısı STK'da ve Kurumsal şirkette görünsün.
-- (my_organizations yayın 32'de; değişiklik gerekmiyor: sayı paketten
-- bağımsız sayılıyor.)

commit;
