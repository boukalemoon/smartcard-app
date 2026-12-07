-- YAYIN 32 — SQL Editor için kopya. Kaynak: supabase/migrations/20261207130000_kurum_paketleri.sql

-- ============================================================================
-- TASLAK — DEMO, UYGULANMADI. Kurum paketleri: STK Özel ve Kurumsal ayrı
-- ============================================================================
-- Burak kararı: STK ve Kurumsal ayrı paketler, ayrı panellerle. Bugüne kadar
-- kurum özellikleri plana bağlı değildi: ücretsiz kullanıcı "Dernek" türünde
-- kurum açıp başvuru sistemi, herkese açık dizin ve üye bazlı ölçümün hepsini
-- kullanabiliyordu (07.12 incelemesi).
--
-- Kural (org_paketi):
--   * Kurumun TÜRÜ hangi paneli göreceğini, kurumdaki bir YÖNETİCİNİN kendi
--     ücretli aboneliği hangi paketin açık olduğunu belirler.
--   * STK türü (dernek, vakıf, topluluk, sendika…):
--       yöneticilerden birinin planı STK Özel / Kurumsal / pazarlıklı → 'stk'
--   * Diğer türler (şirket…):
--       yöneticilerden birinin planı Kurumsal / pazarlıklı           → 'kurumsal'
--   * Aksi hâlde 'temel': kurum profili, üye listesi, davet, toplam ölçüm.
--   * Yalnız yöneticinin KENDİ aboneliği sayılır (durum + bitiş). Kurum
--     lisansı (org_seats) paket açmaz: lisans üyelere dağıtılmak içindir.
--
-- Paket isteyen yerler: başvuru formu + herkese açık dizin (stk), üye bazlı
-- ölçüm (stk, kurumsal). Paket düşerse veri silinmez; bekleyen başvurular
-- yine sonuçlandırılabilir (approve_application'a dokunulmadı).

begin;

create or replace function public.org_paketi(p_org_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $f$
  with yonetici_planlari as (
    select s.plan
      from public.members m
      join public.subscriptions s on s.profile_id = m.profile_id
     where m.organization_id = p_org_id
       and m.role in ('admin', 'owner') and m.accepted_at is not null
       and s.status = 'active' and (s.expires_at is null or s.expires_at > now())
  )
  select case
    when public.is_stk_org_type(o.type) then
      case when exists (select 1 from yonetici_planlari where plan in ('stk', 'business', 'corporate'))
           then 'stk' else 'temel' end
    else
      case when exists (select 1 from yonetici_planlari where plan in ('business', 'corporate'))
           then 'kurumsal' else 'temel' end
  end
  from public.organizations o where o.id = p_org_id;
$f$;
revoke all on function public.org_paketi(uuid) from public, anon, authenticated;

-- Panel: kurum listesine paket (dönüş tipi değiştiği için düşür/yeniden kur)
drop function if exists public.my_organizations();
create or replace function public.my_organizations()
returns table (
  id uuid, name text, type text, logo_url text, theme_color text,
  my_role text, member_count int, is_stk boolean, is_admin boolean,
  pending_applications bigint, settings jsonb, created_at timestamptz,
  paket text)
language sql
stable
security definer
set search_path = ''
as $fn$
  select o.id,
         public.unquote_text(o.name),
         public.unquote_text(o.type),
         o.logo_url,
         o.theme_color,
         m.role,
         (select count(*)::int from public.members m2
           where m2.organization_id = o.id and m2.accepted_at is not null),
         public.is_stk_org_type(o.type),
         (m.role = 'admin'),
         case when m.role = 'admin'
              then (select count(*) from public.applications a
                     where a.organization_id = o.id and a.status = 'pending')
              else 0 end,
         coalesce(o.settings, '{}'::jsonb),
         o.created_at,
         public.org_paketi(o.id)
    from public.members m
    join public.organizations o on o.id = m.organization_id
   where m.profile_id = public.my_profile_id()
     and m.accepted_at is not null
   order by (m.role = 'admin') desc, o.name;
$fn$;
revoke all on function public.my_organizations() from public, anon;
grant execute on function public.my_organizations() to authenticated;

-- Üye bazlı ölçüm: yalnız STK Özel / Kurumsal
create or replace function public.org_member_analytics(
  p_org_id uuid, p_from timestamptz default null, p_to timestamptz default null)
returns table (
  member_id uuid, profile_id uuid, name text, avatar_url text, role text, status text,
  joined_at timestamptz, has_account boolean,
  profile_views bigint, qr_views bigint, nfc_views bigint, link_views bigint, direct_views bigint,
  vcard_downloads bigint, link_clicks bigint, shares bigint,
  total bigint, last_activity timestamptz)
language sql
stable
security definer
set search_path = ''
as $fn$
  with s as (
    select case when p_from is null then null else date_trunc('day', p_from) end as bas,
           case when p_to   is null then null else date_trunc('day', p_to) + interval '1 day' end as bit
  )
  select m.id, m.profile_id,
         coalesce(public.unquote_text(m.name), p.name, 'İsimsiz üye'),
         p.avatar_url, m.role, m.status,
         coalesce(m.accepted_at, m.joined_at, m.created_at),
         (m.profile_id is not null),
         count(*) filter (where e.event_type in ('profile_view','qr_scan','nfc_tap')),
         count(*) filter (where e.event_type in ('profile_view','qr_scan','nfc_tap') and (e.source = 'qr'  or e.event_type = 'qr_scan')),
         count(*) filter (where e.event_type in ('profile_view','qr_scan','nfc_tap') and (e.source = 'nfc' or e.event_type = 'nfc_tap')),
         count(*) filter (where e.event_type = 'profile_view' and e.source = 'link'),
         count(*) filter (where e.event_type = 'profile_view' and coalesce(e.source, 'direct') = 'direct'),
         count(*) filter (where e.event_type = 'vcard_download'),
         count(*) filter (where e.event_type = 'link_click'),
         count(*) filter (where e.event_type = 'share'),
         count(e.id),
         max(e.created_at)
    from public.members m
    cross join s
    left join public.profiles p on p.id = m.profile_id
    left join public.analytics_events e
           on e.profile_id = m.profile_id
          -- Üyeliğin KABUL EDİLDİĞİ andan itibaren; öncesi kuruma ait değil.
          and e.created_at >= coalesce(m.accepted_at, m.joined_at, m.created_at)
          and (s.bas is null or e.created_at >= s.bas)
          and (s.bit is null or e.created_at <  s.bit)
   where m.organization_id = p_org_id
     and m.accepted_at is not null
     and public.is_admin_of_org(p_org_id)
     -- Üye bazlı ölçüm STK Özel / Kurumsal paketinde (07.12.2026).
     and public.org_paketi(p_org_id) in ('stk', 'kurumsal')
   group by m.id, m.profile_id, m.name, p.name, p.avatar_url, m.role, m.status,
            coalesce(m.accepted_at, m.joined_at, m.created_at)
   order by count(e.id) desc, coalesce(public.unquote_text(m.name), p.name);
$fn$;

-- Başvuru formu künyesi: yalnız STK Özel paketindeki STK
create or replace function public.get_public_organization(p_org_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $fn$
declare
  v_o  public.organizations%rowtype;
  v_id uuid;
begin
  if p_org_id is null then return null; end if;
  v_id := public.resolve_organization_id(p_org_id);
  select * into v_o from public.organizations where id = v_id;
  if not found then return null; end if;
  -- Başvuru formu ve dizin yalnız STK Özel paketindeki STK'larda (07.12.2026).
  if not public.is_stk_org_type(v_o.type) or public.org_paketi(v_o.id) <> 'stk' then
    return null;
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
    'allow_public_directory',
      coalesce((v_o.settings->>'allowPublicDirectory')::boolean, false),
    'auto_approve',
      coalesce((v_o.settings->>'autoApprove')::boolean, false)
  );
end;
$fn$;

-- Herkese açık üye dizini: yalnız STK Özel paketindeki STK (B-16 sürümü + paket)
create or replace function public.get_public_org_members(p_org_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $fn$
declare
  v_o            public.organizations%rowtype;
  v_id           uuid;
  v_show_contact boolean;
  v_rows         jsonb;
begin
  if p_org_id is null then return '[]'::jsonb; end if;
  v_id := public.resolve_organization_id(p_org_id);
  select * into v_o from public.organizations where id = v_id;
  if not found then return '[]'::jsonb; end if;
  if not public.is_stk_org_type(v_o.type) or public.org_paketi(v_o.id) <> 'stk' then
    return '[]'::jsonb;
  end if;
  if not coalesce((v_o.settings->>'allowPublicDirectory')::boolean, false) then
    return '[]'::jsonb;
  end if;
  if lower(coalesce(v_o.settings->>'memberVisibility', 'members_only')) <> 'public' then
    return '[]'::jsonb;
  end if;
  v_show_contact := coalesce((v_o.settings->>'showMemberContact')::boolean, false);

  select coalesce(jsonb_agg(t.r order by t.r->>'name'), '[]'::jsonb) into v_rows
  from (
    select jsonb_build_object(
             'id',    m.id,
             'name',  public.unquote_text(m.name),
             'role',  public.unquote_text(m.role),
             'email', case when v_show_contact and m.profile_id is not null and exists (
                              select 1 from public.profile_fields f
                               where f.profile_id = m.profile_id and f.field_key = 'email'
                                 and f.persona = 'default' and f.visibility = 'public')
                           then p.email end,
             'phone', case when v_show_contact and m.profile_id is not null and exists (
                              select 1 from public.profile_fields f
                               where f.profile_id = m.profile_id and f.field_key = 'phone'
                                 and f.persona = 'default' and f.visibility = 'public')
                           then p.phone end
           ) as r
    from public.members m
    left join public.profiles p on p.id = m.profile_id
    where m.organization_id = v_id
      and m.accepted_at is not null
      and lower(coalesce(public.unquote_text(m.status), 'active')) = 'active'
  ) t;
  return v_rows;
end;
$fn$;

-- Başvuru gönderme: yalnız STK Özel paketindeki STK (B-10 sürümü + paket)
create or replace function public.submit_application(
  p_org_id uuid, p_name text, p_email text, p_phone text default null,
  p_message text default null, p_tuzak text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_ad text; v_eposta text; v_tel text; v_mesaj text; v_org uuid;
begin
  -- Gizli tuzak alanı (insanlar görmez; botlar doldurur): sessizce "alındı".
  if nullif(btrim(coalesce(p_tuzak, '')), '') is not null then
    return jsonb_build_object('ok', true);
  end if;

  v_ad := nullif(btrim(coalesce(p_name, '')), '');
  v_eposta := lower(nullif(btrim(coalesce(p_email, '')), ''));
  v_tel := nullif(btrim(coalesce(p_phone, '')), '');
  v_mesaj := nullif(btrim(coalesce(p_message, '')), '');

  if v_ad is null or length(v_ad) > 100 then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_ad');
  end if;
  if v_eposta is null or length(v_eposta) > 254 or v_eposta !~ '^[^@\s<>"(),;:]+@[^@\s<>"(),;:]+\.[^@\s<>"(),;:]+$' then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_eposta');
  end if;
  if v_tel is not null and (length(v_tel) > 30 or v_tel !~ '^[+0-9 ()-]+$') then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_telefon');
  end if;
  if v_mesaj is not null and length(v_mesaj) > 2000 then
    return jsonb_build_object('ok', false, 'hata', 'mesaj_cok_uzun');
  end if;

  select o.id into v_org from public.organizations o where o.id = p_org_id;
  if v_org is null then
    return jsonb_build_object('ok', false, 'hata', 'kurum_bulunamadi');
  end if;
  -- Başvuru sistemi STK Özel paketinde (07.12.2026).
  if public.org_paketi(v_org) <> 'stk' then
    return jsonb_build_object('ok', false, 'hata', 'basvuru_kapali');
  end if;

  if not public.check_rate_limit('basvuru-ip:' || public.request_client_ip(), 5, 3600) then
    return jsonb_build_object('ok', false, 'hata', 'cok_fazla_deneme');
  end if;
  -- Aynı kişi aynı kuruma bekleyen başvuruyu tekrarlamasın (sessizce kabul).
  -- Kurum kotasından önce: tekrar gönderim kurumun günlük hakkını yemesin.
  if exists (select 1 from public.applications a
              where a.organization_id = v_org and lower(a.applicant_email) = v_eposta
                and coalesce(a.status, 'pending') = 'pending') then
    return jsonb_build_object('ok', true);
  end if;

  -- Kurum kotası yalnız gerçekten yazılacak başvuruyu sayar.
  if not public.check_rate_limit('basvuru-kurum:' || v_org::text, 50, 86400) then
    return jsonb_build_object('ok', false, 'hata', 'kurum_dolu');
  end if;

  insert into public.applications (organization_id, applicant_name, applicant_email,
                                   applicant_phone, applicant_message, status)
  values (v_org, v_ad, v_eposta, v_tel, v_mesaj, 'pending');

  return jsonb_build_object('ok', true);
end;
$$;

commit;
