-- YAYIN 37 — SQL Editor için kopya. Kaynak: supabase/migrations/20261207180000_kurumlar_arasi_baglanti_mesaj.sql

-- ============================================================================
-- TASLAK — DEMO, UYGULANMADI. Kurumlar arası davet, bağlantı ve mesajlaşma
-- ============================================================================
-- Burak kararı (07.12.2026): Kurumsal şirketler birbirine referans daveti
-- gönderebilmeli, bağlantı (connection) kurabilmeli. İki şirketin yönetimi
-- de onay verirse çalışanlar karşı şirketin çalışanlarına mesaj atabilir.
-- Mesajlar özeldir.
--
-- Kurallar:
--   * Bağlantı ve mesajlaşma Kurumsal paketteki şirketler arasında.
--   * Bağlantıyı bir şirketin yöneticisi ister, karşı şirketin yöneticisi
--     kabul eder. Mesajlaşma izni AYRI: iki taraf da kendi tarafında açar;
--     biri kapatırsa yeni mesaj gönderilemez (eski mesajlar okunur).
--   * Mesajlaşabilen kişi: iki tarafta da kurumun aktif üyesi VE şirket
--     e-postası doğrulanmış (kurumsal_basvuru_eposta_dogrulama). Böylece
--     şirket adına konuşan herkesin o şirketin alan adında e-postası var.
--   * Mesajları yalnız iki katılımcı görür; kurum yöneticileri dahil kimse
--     okuyamaz. Yazma yalnız RPC ile, her gönderimde izin yeniden denetlenir.
--   * Referans daveti: platformda olmayan bir şirkete e-posta ile kod gider.
--     Kod, yalnız davet edilen adresin sahibi ya da o alan adını doğrulamış
--     bir şirket tarafından kullanılabilir.

begin;

-- ---------------------------------------------------------------------------
-- 1) Bağlantılar
-- ---------------------------------------------------------------------------
create table if not exists public.org_baglantilari (
  id                  uuid primary key default gen_random_uuid(),
  kaynak_org          uuid not null references public.organizations(id) on delete cascade,
  hedef_org           uuid not null references public.organizations(id) on delete cascade,
  durum               text not null default 'bekliyor' check (durum in ('bekliyor','kabul','red','iptal')),
  davet_mesaji        text check (davet_mesaji is null or char_length(davet_mesaji) <= 500),
  davet_eden          uuid references public.profiles(id) on delete set null,
  yanitlayan          uuid references public.profiles(id) on delete set null,
  yanit_at            timestamptz,
  sonlandiran         uuid references public.profiles(id) on delete set null,
  sonlandi_at         timestamptz,
  kaynak_mesaj_izni   boolean not null default false,
  hedef_mesaj_izni    boolean not null default false,
  izin_guncellendi_at timestamptz,
  created_at          timestamptz not null default now(),
  constraint org_baglantilari_farkli_chk check (kaynak_org <> hedef_org)
);
create unique index if not exists org_baglantilari_canli_key
  on public.org_baglantilari (least(kaynak_org, hedef_org), greatest(kaynak_org, hedef_org))
  where durum in ('bekliyor','kabul');
create index if not exists org_baglantilari_hedef_idx on public.org_baglantilari (hedef_org, durum);
create index if not exists org_baglantilari_kaynak_idx on public.org_baglantilari (kaynak_org, durum);

create table if not exists public.org_referans_davetleri (
  id              uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  eposta          text not null check (char_length(eposta) between 6 and 254),
  sirket_adi      text check (sirket_adi is null or char_length(sirket_adi) <= 200),
  kod             text not null unique,
  durum           text not null default 'gonderildi' check (durum in ('gonderildi','kabul','iptal')),
  davet_eden      uuid references public.profiles(id) on delete set null,
  kabul_org       uuid references public.organizations(id) on delete set null,
  kabul_at        timestamptz,
  son_gecerlilik  timestamptz not null default now() + interval '30 days',
  created_at      timestamptz not null default now()
);
create index if not exists org_referans_davetleri_kurum_idx on public.org_referans_davetleri (organization_id, created_at desc);

-- ---------------------------------------------------------------------------
-- 2) Mesajlaşma
-- ---------------------------------------------------------------------------
create table if not exists public.org_konusmalar (
  id            uuid primary key default gen_random_uuid(),
  baglanti_id   uuid not null references public.org_baglantilari(id) on delete cascade,
  a_profile     uuid not null references public.profiles(id) on delete cascade,
  a_org         uuid not null references public.organizations(id) on delete cascade,
  b_profile     uuid not null references public.profiles(id) on delete cascade,
  b_org         uuid not null references public.organizations(id) on delete cascade,
  created_at    timestamptz not null default now(),
  son_mesaj_at  timestamptz,
  constraint org_konusmalar_farkli_chk check (a_profile <> b_profile and a_org <> b_org)
);
create unique index if not exists org_konusmalar_cift_key
  on public.org_konusmalar (baglanti_id, least(a_profile, b_profile), greatest(a_profile, b_profile));
create index if not exists org_konusmalar_a_idx on public.org_konusmalar (a_profile);
create index if not exists org_konusmalar_b_idx on public.org_konusmalar (b_profile);

create table if not exists public.org_mesajlar (
  id          uuid primary key default gen_random_uuid(),
  konusma_id  uuid not null references public.org_konusmalar(id) on delete cascade,
  gonderen    uuid not null references public.profiles(id) on delete cascade,
  metin       text not null check (char_length(btrim(metin)) between 1 and 4000),
  created_at  timestamptz not null default now(),
  okundu_at   timestamptz
);
create index if not exists org_mesajlar_konusma_idx on public.org_mesajlar (konusma_id, created_at desc);

-- Erişim: okuma RLS ile; yazma yalnız RPC.
alter table public.org_baglantilari      enable row level security;
alter table public.org_referans_davetleri enable row level security;
alter table public.org_konusmalar        enable row level security;
alter table public.org_mesajlar          enable row level security;
revoke all on public.org_baglantilari, public.org_referans_davetleri,
              public.org_konusmalar, public.org_mesajlar from public, anon, authenticated;
grant select on public.org_baglantilari, public.org_referans_davetleri,
                public.org_konusmalar, public.org_mesajlar to authenticated;

drop policy if exists "iki tarafin yoneticisi gorur" on public.org_baglantilari;
create policy "iki tarafin yoneticisi gorur" on public.org_baglantilari for select to authenticated
  using (public.is_admin_of_org(kaynak_org) or public.is_admin_of_org(hedef_org));
drop policy if exists "davet eden kurum gorur" on public.org_referans_davetleri;
create policy "davet eden kurum gorur" on public.org_referans_davetleri for select to authenticated
  using (public.is_admin_of_org(organization_id));
drop policy if exists "katilimci gorur" on public.org_konusmalar;
create policy "katilimci gorur" on public.org_konusmalar for select to authenticated
  using (public.my_profile_id() in (a_profile, b_profile));
drop policy if exists "katilimci okur" on public.org_mesajlar;
create policy "katilimci okur" on public.org_mesajlar for select to authenticated
  using (exists (select 1 from public.org_konusmalar k
                  where k.id = konusma_id and public.my_profile_id() in (k.a_profile, k.b_profile)));

-- Canlı yayın (Supabase Realtime), varsa.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'org_mesajlar') then
    alter publication supabase_realtime add table public.org_mesajlar;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 3) Yardımcılar
-- ---------------------------------------------------------------------------
-- Kişi bu kurumun aktif ve şirket e-postası (hâlâ) doğrulanmış üyesi mi?
create or replace function public.org_dogrulanmis_calisan_mi(p_org_id uuid, p_profile_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $f$
  select exists (
    select 1 from public.members m
     where m.organization_id = p_org_id and m.profile_id = p_profile_id
       and m.accepted_at is not null
       and lower(coalesce(public.unquote_text(m.status), 'active')) = 'active'
       and m.kurum_eposta_dogrulandi_at is not null
       and public.eposta_alan_adi_eslesmesi(m.kurum_eposta, public.org_dogrulanmis_alan_adlari(p_org_id)) is not null);
$f$;
revoke all on function public.org_dogrulanmis_calisan_mi(uuid, uuid) from public, anon, authenticated;

-- Bağlantı üzerinden mesajlaşma şu an açık mı?
create or replace function public.org_baglanti_mesaja_acik(p_baglanti_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $f$
  select exists (
    select 1 from public.org_baglantilari b
     where b.id = p_baglanti_id and b.durum = 'kabul'
       and b.kaynak_mesaj_izni and b.hedef_mesaj_izni
       and public.org_paketi(b.kaynak_org) = 'kurumsal'
       and public.org_paketi(b.hedef_org) = 'kurumsal');
$f$;
revoke all on function public.org_baglanti_mesaja_acik(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4) Yönetici: kurum bul, bağlantı iste / yanıtla / sonlandır / izin
-- ---------------------------------------------------------------------------
-- Yalnız Kurumsal paketteki ve alan adı doğrulanmış şirketler listelenir.
create or replace function public.kurum_ara(p_q text)
returns table (id uuid, ad text, logo_url text, sehir text, alan_adlari text[])
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v_q text := btrim(coalesce(p_q, ''));
begin
  if public.my_profile_id() is null or char_length(v_q) < 2 or char_length(v_q) > 100 then
    return;
  end if;
  -- Yalnız bir şirketin yöneticisi arayabilir.
  if not exists (select 1 from public.members m
                  where m.profile_id = public.my_profile_id() and m.role in ('admin','owner')
                    and m.accepted_at is not null) then
    return;
  end if;
  v_q := replace(replace(replace(v_q, '\', '\\'), '%', '\%'), '_', '\_');
  return query
    select o.id, public.unquote_text(o.name), o.logo_url, public.unquote_text(o.city),
           public.org_dogrulanmis_alan_adlari(o.id)
      from public.organizations o
     where public.unquote_text(o.name) ilike '%' || v_q || '%'
       and not public.is_stk_org_type(o.type)
       and public.org_paketi(o.id) = 'kurumsal'
       and coalesce(array_length(public.org_dogrulanmis_alan_adlari(o.id), 1), 0) > 0
     order by public.unquote_text(o.name)
     limit 20;
end;
$$;
revoke all on function public.kurum_ara(text) from public, anon;
grant execute on function public.kurum_ara(text) to authenticated;

create or replace function public.org_baglanti_iste(p_kaynak_org uuid, p_hedef_org uuid, p_mesaj text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_id uuid; v_mesaj text := nullif(btrim(coalesce(p_mesaj, '')), '');
begin
  if not public.is_admin_of_org(p_kaynak_org) then
    return jsonb_build_object('ok', false, 'hata', 'yetkisiz');
  end if;
  if p_hedef_org is null or p_hedef_org = p_kaynak_org then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_hedef');
  end if;
  if public.org_paketi(p_kaynak_org) <> 'kurumsal' then
    return jsonb_build_object('ok', false, 'hata', 'paket_gerekli');
  end if;
  if not exists (select 1 from public.organizations o where o.id = p_hedef_org)
     or public.org_paketi(p_hedef_org) <> 'kurumsal' then
    return jsonb_build_object('ok', false, 'hata', 'hedef_uygun_degil');
  end if;
  if v_mesaj is not null and char_length(v_mesaj) > 500 then
    return jsonb_build_object('ok', false, 'hata', 'mesaj_cok_uzun');
  end if;
  if exists (select 1 from public.org_baglantilari b
              where least(b.kaynak_org, b.hedef_org) = least(p_kaynak_org, p_hedef_org)
                and greatest(b.kaynak_org, b.hedef_org) = greatest(p_kaynak_org, p_hedef_org)
                and b.durum in ('bekliyor','kabul')) then
    return jsonb_build_object('ok', false, 'hata', 'baglanti_zaten_var');
  end if;
  if not public.check_rate_limit('kurum-baglanti:' || p_kaynak_org::text, 20, 86400) then
    return jsonb_build_object('ok', false, 'hata', 'cok_fazla_deneme');
  end if;

  insert into public.org_baglantilari (kaynak_org, hedef_org, davet_mesaji, davet_eden)
  values (p_kaynak_org, p_hedef_org, v_mesaj, public.my_profile_id())
  returning id into v_id;

  perform public.log_event('org.connection_requested', auth.uid(), 'qrtim', 'org_connection',
                           v_id::text, 'success', 'notice', 'user',
                           jsonb_build_object('kaynak', p_kaynak_org, 'hedef', p_hedef_org));
  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;
revoke all on function public.org_baglanti_iste(uuid, uuid, text) from public, anon;
grant execute on function public.org_baglanti_iste(uuid, uuid, text) to authenticated;

create or replace function public.org_baglanti_yanitla(p_baglanti_id uuid, p_kabul boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_b public.org_baglantilari%rowtype;
begin
  select * into v_b from public.org_baglantilari where id = p_baglanti_id for update;
  if not found or not public.is_admin_of_org(v_b.hedef_org) then
    return jsonb_build_object('ok', false, 'hata', 'yetkisiz');
  end if;
  if v_b.durum <> 'bekliyor' then
    return jsonb_build_object('ok', false, 'hata', 'zaten_sonuclandi');
  end if;
  if p_kabul and public.org_paketi(v_b.hedef_org) <> 'kurumsal' then
    return jsonb_build_object('ok', false, 'hata', 'paket_gerekli');
  end if;
  update public.org_baglantilari
     set durum = case when p_kabul then 'kabul' else 'red' end,
         yanitlayan = public.my_profile_id(), yanit_at = now()
   where id = v_b.id;
  perform public.log_event('org.connection_answered', auth.uid(), 'qrtim', 'org_connection',
                           v_b.id::text, 'success', 'notice', 'user',
                           jsonb_build_object('kabul', p_kabul));
  return jsonb_build_object('ok', true);
end;
$$;
revoke all on function public.org_baglanti_yanitla(uuid, boolean) from public, anon;
grant execute on function public.org_baglanti_yanitla(uuid, boolean) to authenticated;

create or replace function public.org_baglanti_sonlandir(p_baglanti_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_b public.org_baglantilari%rowtype;
begin
  select * into v_b from public.org_baglantilari where id = p_baglanti_id for update;
  if not found or not (public.is_admin_of_org(v_b.kaynak_org) or public.is_admin_of_org(v_b.hedef_org)) then
    return jsonb_build_object('ok', false, 'hata', 'yetkisiz');
  end if;
  if v_b.durum not in ('bekliyor','kabul') then
    return jsonb_build_object('ok', false, 'hata', 'zaten_sonuclandi');
  end if;
  update public.org_baglantilari
     set durum = 'iptal', sonlandiran = public.my_profile_id(), sonlandi_at = now(),
         kaynak_mesaj_izni = false, hedef_mesaj_izni = false, izin_guncellendi_at = now()
   where id = v_b.id;
  perform public.log_event('org.connection_ended', auth.uid(), 'qrtim', 'org_connection',
                           v_b.id::text, 'success', 'notice', 'user', '{}'::jsonb);
  return jsonb_build_object('ok', true);
end;
$$;
revoke all on function public.org_baglanti_sonlandir(uuid) from public, anon;
grant execute on function public.org_baglanti_sonlandir(uuid) to authenticated;

-- Her şirket KENDİ tarafının mesajlaşma iznini açar/kapatır.
create or replace function public.org_baglanti_mesaj_izni(p_baglanti_id uuid, p_org_id uuid, p_acik boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_b public.org_baglantilari%rowtype;
begin
  select * into v_b from public.org_baglantilari where id = p_baglanti_id for update;
  if not found or p_org_id not in (v_b.kaynak_org, v_b.hedef_org) or not public.is_admin_of_org(p_org_id) then
    return jsonb_build_object('ok', false, 'hata', 'yetkisiz');
  end if;
  if v_b.durum <> 'kabul' then
    return jsonb_build_object('ok', false, 'hata', 'baglanti_kabul_edilmedi');
  end if;
  if p_acik is null then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_istek');
  end if;
  update public.org_baglantilari
     set kaynak_mesaj_izni = case when p_org_id = kaynak_org then p_acik else kaynak_mesaj_izni end,
         hedef_mesaj_izni  = case when p_org_id = hedef_org  then p_acik else hedef_mesaj_izni end,
         izin_guncellendi_at = now()
   where id = v_b.id;
  perform public.log_event('org.connection_messaging', auth.uid(), 'qrtim', 'org_connection',
                           v_b.id::text, 'success', 'notice', 'user',
                           jsonb_build_object('kurum', p_org_id, 'acik', p_acik));
  return jsonb_build_object('ok', true, 'mesajlasma_acik', public.org_baglanti_mesaja_acik(v_b.id));
end;
$$;
revoke all on function public.org_baglanti_mesaj_izni(uuid, uuid, boolean) from public, anon;
grant execute on function public.org_baglanti_mesaj_izni(uuid, uuid, boolean) to authenticated;

-- Yönetici paneli: bağlantılar karşı kurum bilgisiyle.
create or replace function public.org_baglantilarim(p_org_id uuid)
returns table (id uuid, karsi_org uuid, karsi_ad text, karsi_logo text, yon text, durum text,
               davet_mesaji text, created_at timestamptz, benim_izin boolean, karsi_izin boolean,
               mesajlasma_acik boolean)
language sql
stable
security definer
set search_path = ''
as $f$
  select b.id,
         case when b.kaynak_org = p_org_id then b.hedef_org else b.kaynak_org end,
         public.unquote_text(o.name), o.logo_url,
         case when b.kaynak_org = p_org_id then 'giden' else 'gelen' end,
         b.durum, b.davet_mesaji, b.created_at,
         case when b.kaynak_org = p_org_id then b.kaynak_mesaj_izni else b.hedef_mesaj_izni end,
         case when b.kaynak_org = p_org_id then b.hedef_mesaj_izni else b.kaynak_mesaj_izni end,
         public.org_baglanti_mesaja_acik(b.id)
    from public.org_baglantilari b
    join public.organizations o on o.id = case when b.kaynak_org = p_org_id then b.hedef_org else b.kaynak_org end
   where p_org_id in (b.kaynak_org, b.hedef_org)
     and public.is_admin_of_org(p_org_id)
   order by (b.durum = 'bekliyor') desc, b.created_at desc;
$f$;
revoke all on function public.org_baglantilarim(uuid) from public, anon;
grant execute on function public.org_baglantilarim(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 5) Referans daveti (platformda olmayan şirkete)
-- ---------------------------------------------------------------------------
create or replace function public.org_referans_davet_et(p_org_id uuid, p_eposta text, p_sirket_adi text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_eposta text := lower(nullif(btrim(coalesce(p_eposta, '')), ''));
  v_ad     text := nullif(btrim(coalesce(p_sirket_adi, '')), '');
  v_kod    text;
  v_id     uuid;
begin
  if not public.is_admin_of_org(p_org_id) then
    return jsonb_build_object('ok', false, 'hata', 'yetkisiz');
  end if;
  if public.org_paketi(p_org_id) <> 'kurumsal' then
    return jsonb_build_object('ok', false, 'hata', 'paket_gerekli');
  end if;
  if v_eposta is null or length(v_eposta) > 254
     or v_eposta !~ '^[^@\s<>"(),;:]+@[^@\s<>"(),;:]+\.[^@\s<>"(),;:]+$' then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_eposta');
  end if;
  if v_ad is not null and char_length(v_ad) > 200 then
    return jsonb_build_object('ok', false, 'hata', 'ad_cok_uzun');
  end if;
  -- Aynı adrese açık davet varsa yenisi açılmaz.
  if exists (select 1 from public.org_referans_davetleri d
              where d.organization_id = p_org_id and d.eposta = v_eposta
                and d.durum = 'gonderildi' and d.son_gecerlilik > now()) then
    return jsonb_build_object('ok', true, 'zaten_davetli', true);
  end if;
  if not public.check_rate_limit('kurum-referans:' || p_org_id::text, 20, 86400) then
    return jsonb_build_object('ok', false, 'hata', 'cok_fazla_deneme');
  end if;

  v_kod := upper(substr(encode(extensions.gen_random_bytes(8), 'hex'), 1, 12));
  insert into public.org_referans_davetleri (organization_id, eposta, sirket_adi, kod, davet_eden)
  values (p_org_id, v_eposta, v_ad, v_kod, public.my_profile_id())
  returning id into v_id;

  -- E-posta kuyruğu: gönderimi Edge Function yapar (M365).
  insert into public.notification_outbox (user_id, channel, template, payload)
  values (null, 'email', 'kurum_referans_daveti',
          jsonb_build_object('eposta', v_eposta, 'kod', v_kod, 'davet_id', v_id,
                             'davet_eden_kurum', (select public.unquote_text(o.name) from public.organizations o where o.id = p_org_id),
                             'sirket_adi', v_ad));

  perform public.log_event('org.referral_invite', auth.uid(), 'qrtim', 'organization',
                           p_org_id::text, 'success', 'notice', 'user',
                           jsonb_build_object('davet', v_id));
  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;
revoke all on function public.org_referans_davet_et(uuid, text, text) from public, anon;
grant execute on function public.org_referans_davet_et(uuid, text, text) to authenticated;

-- Davet edilen şirket kodu kullanır → iki şirket bağlanır (kabul edilmiş).
create or replace function public.org_referans_kabul(p_kod text, p_org_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_d     public.org_referans_davetleri%rowtype;
  v_hesap text;
  v_bid   uuid;
begin
  if not public.is_admin_of_org(p_org_id) then
    return jsonb_build_object('ok', false, 'hata', 'yetkisiz');
  end if;
  if not public.check_rate_limit('kurum-referans-kod:' || coalesce(public.my_profile_id()::text, ''), 10, 3600) then
    return jsonb_build_object('ok', false, 'hata', 'cok_fazla_deneme');
  end if;
  select * into v_d from public.org_referans_davetleri
   where kod = upper(btrim(coalesce(p_kod, ''))) for update;
  if not found or v_d.durum <> 'gonderildi' or v_d.son_gecerlilik <= now() then
    return jsonb_build_object('ok', false, 'hata', 'kod_gecersiz');
  end if;
  if v_d.organization_id = p_org_id then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_hedef');
  end if;
  if public.org_paketi(p_org_id) <> 'kurumsal' then
    return jsonb_build_object('ok', false, 'hata', 'paket_gerekli');
  end if;
  -- Kodu yalnız davet edilen adresin sahibi ya da o alan adını doğrulamış
  -- şirket kullanabilir.
  select lower(u.email) into v_hesap
    from auth.users u join public.profiles p on p.user_id = u.id
   where p.id = public.my_profile_id();
  if v_hesap is distinct from v_d.eposta
     and public.eposta_alan_adi_eslesmesi(v_d.eposta, public.org_dogrulanmis_alan_adlari(p_org_id)) is null then
    return jsonb_build_object('ok', false, 'hata', 'kod_bu_kuruma_ait_degil');
  end if;

  update public.org_referans_davetleri
     set durum = 'kabul', kabul_org = p_org_id, kabul_at = now()
   where id = v_d.id;

  select b.id into v_bid from public.org_baglantilari b
   where least(b.kaynak_org, b.hedef_org) = least(v_d.organization_id, p_org_id)
     and greatest(b.kaynak_org, b.hedef_org) = greatest(v_d.organization_id, p_org_id)
     and b.durum in ('bekliyor','kabul');
  if v_bid is null then
    insert into public.org_baglantilari (kaynak_org, hedef_org, durum, davet_eden, yanitlayan, yanit_at)
    values (v_d.organization_id, p_org_id, 'kabul', v_d.davet_eden, public.my_profile_id(), now())
    returning id into v_bid;
  else
    update public.org_baglantilari
       set durum = 'kabul', yanitlayan = public.my_profile_id(), yanit_at = now()
     where id = v_bid and durum = 'bekliyor';
  end if;

  perform public.log_event('org.referral_accepted', auth.uid(), 'qrtim', 'organization',
                           p_org_id::text, 'success', 'notice', 'user',
                           jsonb_build_object('davet', v_d.id, 'baglanti', v_bid));
  return jsonb_build_object('ok', true, 'baglanti_id', v_bid);
end;
$$;
revoke all on function public.org_referans_kabul(text, uuid) from public, anon;
grant execute on function public.org_referans_kabul(text, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 6) Çalışan: kiminle mesajlaşabilirim, konuşma, mesaj
-- ---------------------------------------------------------------------------
create or replace function public.my_mesajlasma_baglantilari()
returns table (baglanti_id uuid, benim_org uuid, benim_org_adi text,
               karsi_org uuid, karsi_org_adi text, karsi_logo text)
language sql
stable
security definer
set search_path = ''
as $f$
  select b.id, m.organization_id, public.unquote_text(om.name),
         k.id, public.unquote_text(k.name), k.logo_url
    from public.members m
    join public.organizations om on om.id = m.organization_id
    join public.org_baglantilari b on m.organization_id in (b.kaynak_org, b.hedef_org)
    join public.organizations k on k.id = case when b.kaynak_org = m.organization_id then b.hedef_org else b.kaynak_org end
   where m.profile_id = public.my_profile_id()
     and public.org_dogrulanmis_calisan_mi(m.organization_id, m.profile_id)
     and public.org_baglanti_mesaja_acik(b.id)
   order by 5;
$f$;
revoke all on function public.my_mesajlasma_baglantilari() from public, anon;
grant execute on function public.my_mesajlasma_baglantilari() to authenticated;

-- Karşı şirketin mesajlaşabilen çalışanları.
create or replace function public.org_baglanti_kisileri(p_baglanti_id uuid)
returns table (profile_id uuid, ad text, unvan text, avatar_url text)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v_b public.org_baglantilari%rowtype; v_ben uuid := public.my_profile_id(); v_karsi uuid;
begin
  select * into v_b from public.org_baglantilari where id = p_baglanti_id;
  if not found or not public.org_baglanti_mesaja_acik(v_b.id) then return; end if;
  if public.org_dogrulanmis_calisan_mi(v_b.kaynak_org, v_ben) then
    v_karsi := v_b.hedef_org;
  elsif public.org_dogrulanmis_calisan_mi(v_b.hedef_org, v_ben) then
    v_karsi := v_b.kaynak_org;
  else
    return;
  end if;
  return query
    select p.id, p.name, p.title, p.avatar_url
      from public.members m join public.profiles p on p.id = m.profile_id
     where m.organization_id = v_karsi
       and public.org_dogrulanmis_calisan_mi(v_karsi, p.id)
     order by p.name;
end;
$$;
revoke all on function public.org_baglanti_kisileri(uuid) from public, anon;
grant execute on function public.org_baglanti_kisileri(uuid) to authenticated;

-- İki çalışan, bu bağlantı üzerinden şu an mesajlaşabilir mi? (iç kullanım)
create or replace function public.org_mesaj_izinli(p_baglanti_id uuid, p_a uuid, p_b uuid)
returns table (a_org uuid, b_org uuid)
language sql
stable
security definer
set search_path = ''
as $f$
  select x.ao, x.bo
    from public.org_baglantilari b
    cross join lateral (values (b.kaynak_org, b.hedef_org), (b.hedef_org, b.kaynak_org)) x(ao, bo)
   where b.id = p_baglanti_id
     and public.org_baglanti_mesaja_acik(b.id)
     and public.org_dogrulanmis_calisan_mi(x.ao, p_a)
     and public.org_dogrulanmis_calisan_mi(x.bo, p_b)
   limit 1;
$f$;
revoke all on function public.org_mesaj_izinli(uuid, uuid, uuid) from public, anon, authenticated;

create or replace function public.org_konusma_baslat(p_baglanti_id uuid, p_hedef_profile uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_ben uuid := public.my_profile_id(); v_iz record; v_id uuid;
begin
  if v_ben is null or p_hedef_profile is null or p_hedef_profile = v_ben then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_istek');
  end if;
  select * into v_iz from public.org_mesaj_izinli(p_baglanti_id, v_ben, p_hedef_profile);
  if v_iz.a_org is null then
    return jsonb_build_object('ok', false, 'hata', 'mesajlasma_kapali');
  end if;
  select k.id into v_id from public.org_konusmalar k
   where k.baglanti_id = p_baglanti_id
     and least(k.a_profile, k.b_profile) = least(v_ben, p_hedef_profile)
     and greatest(k.a_profile, k.b_profile) = greatest(v_ben, p_hedef_profile);
  if v_id is null then
    if not public.check_rate_limit('kurum-konusma:' || v_ben::text, 30, 86400) then
      return jsonb_build_object('ok', false, 'hata', 'cok_fazla_deneme');
    end if;
    insert into public.org_konusmalar (baglanti_id, a_profile, a_org, b_profile, b_org)
    values (p_baglanti_id, v_ben, v_iz.a_org, p_hedef_profile, v_iz.b_org)
    on conflict do nothing
    returning id into v_id;
    if v_id is null then
      select k.id into v_id from public.org_konusmalar k
       where k.baglanti_id = p_baglanti_id
         and least(k.a_profile, k.b_profile) = least(v_ben, p_hedef_profile)
         and greatest(k.a_profile, k.b_profile) = greatest(v_ben, p_hedef_profile);
    end if;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;
revoke all on function public.org_konusma_baslat(uuid, uuid) from public, anon;
grant execute on function public.org_konusma_baslat(uuid, uuid) to authenticated;

create or replace function public.org_mesaj_gonder(p_konusma_id uuid, p_metin text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ben   uuid := public.my_profile_id();
  v_k     public.org_konusmalar%rowtype;
  v_karsi uuid;
  v_metin text := btrim(coalesce(p_metin, ''));
  v_id    uuid;
begin
  select * into v_k from public.org_konusmalar where id = p_konusma_id;
  if not found or v_ben is null or v_ben not in (v_k.a_profile, v_k.b_profile) then
    return jsonb_build_object('ok', false, 'hata', 'konusma_bulunamadi');
  end if;
  if char_length(v_metin) not between 1 and 4000 then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_metin');
  end if;
  v_karsi := case when v_ben = v_k.a_profile then v_k.b_profile else v_k.a_profile end;
  -- İzin her gönderimde yeniden: bağlantı, iki taraf izni, paket, iki kişinin
  -- doğrulanmış çalışanlığı.
  if not exists (select 1 from public.org_mesaj_izinli(v_k.baglanti_id, v_ben, v_karsi)) then
    return jsonb_build_object('ok', false, 'hata', 'mesajlasma_kapali');
  end if;
  if not public.check_rate_limit('kurum-mesaj:' || v_ben::text, 120, 3600) then
    return jsonb_build_object('ok', false, 'hata', 'cok_fazla_deneme');
  end if;

  insert into public.org_mesajlar (konusma_id, gonderen, metin)
  values (v_k.id, v_ben, v_metin)
  returning id into v_id;
  update public.org_konusmalar set son_mesaj_at = now() where id = v_k.id;
  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;
revoke all on function public.org_mesaj_gonder(uuid, text) from public, anon;
grant execute on function public.org_mesaj_gonder(uuid, text) to authenticated;

create or replace function public.org_mesaj_okundu(p_konusma_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_ben uuid := public.my_profile_id(); v_n int;
begin
  if not exists (select 1 from public.org_konusmalar k
                  where k.id = p_konusma_id and v_ben in (k.a_profile, k.b_profile)) then
    return jsonb_build_object('ok', false, 'hata', 'konusma_bulunamadi');
  end if;
  update public.org_mesajlar
     set okundu_at = now()
   where konusma_id = p_konusma_id and gonderen <> v_ben and okundu_at is null;
  get diagnostics v_n = row_count;
  return jsonb_build_object('ok', true, 'okunan', v_n);
end;
$$;
revoke all on function public.org_mesaj_okundu(uuid) from public, anon;
grant execute on function public.org_mesaj_okundu(uuid) to authenticated;

create or replace function public.my_org_konusmalari()
returns table (konusma_id uuid, baglanti_id uuid, karsi_profile uuid, karsi_ad text, karsi_avatar text,
               karsi_kurum text, son_mesaj text, son_mesaj_at timestamptz, okunmamis int, aktif boolean)
language sql
stable
security definer
set search_path = ''
as $f$
  with ben as (select public.my_profile_id() as id)
  select k.id, k.baglanti_id,
         case when k.a_profile = ben.id then k.b_profile else k.a_profile end,
         p.name, p.avatar_url, public.unquote_text(o.name),
         (select left(m.metin, 200) from public.org_mesajlar m where m.konusma_id = k.id order by m.created_at desc limit 1),
         k.son_mesaj_at,
         (select count(*)::int from public.org_mesajlar m
           where m.konusma_id = k.id and m.gonderen <> ben.id and m.okundu_at is null),
         exists (select 1 from public.org_mesaj_izinli(k.baglanti_id, ben.id,
                   case when k.a_profile = ben.id then k.b_profile else k.a_profile end))
    from public.org_konusmalar k
    cross join ben
    join public.profiles p on p.id = case when k.a_profile = ben.id then k.b_profile else k.a_profile end
    join public.organizations o on o.id = case when k.a_profile = ben.id then k.b_org else k.a_org end
   where ben.id in (k.a_profile, k.b_profile)
   order by k.son_mesaj_at desc nulls last, k.created_at desc;
$f$;
revoke all on function public.my_org_konusmalari() from public, anon;
grant execute on function public.my_org_konusmalari() to authenticated;

commit;
