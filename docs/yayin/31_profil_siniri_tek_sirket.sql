-- YAYIN 31 — SQL Editor için kopya. Kaynak: supabase/migrations/20261207120000_profil_siniri_tek_sirket.sql

-- ============================================================================
-- TASLAK — DEMO, UYGULANMADI. Profil (persona) sınırı + ücretsizde tek şirket
-- ============================================================================
-- Burak kararı (07.12.2026): ücretsiz planda 2 profil kalır; ŞİRKET BİLGİSİ
-- (company alanı) yalnız birinde açık olabilir. İkinci şirket için yükseltme.
--
-- Aynı adımda düzeltilen iki hata (30.11 karşılaştırması):
--   1) persona_create plan sınırını abonelik satırından durum/bitişe
--      bakmadan okuyordu. Doğru fonksiyon (persona_plan_limit, 20.09)
--      yazılmış ama çağrılmıyordu.
--   2) Kurum koltuğu (org_seats) profil sınırına yansımıyordu: panel
--      (my_plan_limits → gecerli_plan) 5 derken sunucu 2'de durduruyordu.
--   Artık panel ve sunucu aynı yerden okur: gecerli_plan.
--
-- Kapsam dışı (karar bekliyor): mevcut ücretsiz kullanıcılardan iki profilde
-- şirket açık olanlar. Bu göç onlara DOKUNMAZ; kural yalnız yeni açmada
-- uygulanır. Sayı için: docs/yayin/kontrol_iki_profilli_hesaplar.sql

begin;

-- 1) Plan başına "şirket bilgisi açık profil" sınırı. null = sınırsız.
alter table public.plan_features add column if not exists company_persona_limit int;
update public.plan_features set company_persona_limit = case when ucretli then null else 1 end;
comment on column public.plan_features.company_persona_limit is
  'Şirket alanı (company) herkese açık olabilen profil sayısı. null = sınırsız. Ücretsiz: 1.';

-- 2) Profil sınırı: tek kaynak gecerli_plan (durum, bitiş, kurum koltuğu).
create or replace function public.persona_plan_limit(p_profile uuid)
returns int
language sql
stable
security definer
set search_path = ''
as $f$
  select coalesce(
    (select pf.persona_limit from public.plan_features pf
      where pf.plan = coalesce(public.gecerli_plan(p_profile)->>'plan', 'free')),
    (select persona_limit from public.plan_features where plan = 'free'),
    2);
$f$;
revoke all on function public.persona_plan_limit(uuid) from public, anon, authenticated;

create or replace function public.persona_sirket_siniri(p_profile uuid)
returns int
language sql
stable
security definer
set search_path = ''
as $f$
  -- Satır yoksa ücretsiz kuralı (1): güvenli taraf.
  select case when exists (select 1 from public.plan_features pf
                            where pf.plan = coalesce(public.gecerli_plan(p_profile)->>'plan', 'free'))
              then (select pf.company_persona_limit from public.plan_features pf
                     where pf.plan = coalesce(public.gecerli_plan(p_profile)->>'plan', 'free'))
              else 1 end;
$f$;
revoke all on function public.persona_sirket_siniri(uuid) from public, anon, authenticated;

-- 3) Profil oluştur (20260917121000 sürümü + yukarıdaki iki değişiklik)
create or replace function public.persona_create(
  p_kind      text,
  p_name      text default null,
  p_copy_from uuid default null
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_prof   uuid := public.my_profile_id();
  v_tur    public.persona_kinds;
  v_kaynak public.personas;
  v_limit  int;
  v_sayi   int;
  v_ad     text;
  v_yeni   public.personas;
  v_sirket_sinir int;
begin
  if v_prof is null then
    return jsonb_build_object('ok', false, 'hata', 'profil_yok');
  end if;

  select * into v_tur from public.persona_kinds where key = p_kind and is_active;
  if v_tur.key is null then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_tur');
  end if;

  if p_copy_from is not null then
    v_kaynak := public.persona_owned(p_copy_from);
    if v_kaynak.id is null then
      return jsonb_build_object('ok', false, 'hata', 'kaynak_persona_bulunamadi');
    end if;
  end if;

  -- Tek kaynak: abonelik durumu, bitiş ve kurum koltuğu dahil (gecerli_plan).
  -- Eskiden abonelik satırının planı durum/bitişe bakmadan okunuyordu.
  v_limit := public.persona_plan_limit(v_prof);
  v_sirket_sinir := public.persona_sirket_siniri(v_prof);

  select count(*) into v_sayi from public.personas where profile_id = v_prof;
  if v_sayi >= v_limit then
    return jsonb_build_object('ok', false, 'hata', 'limit_asildi', 'limit', v_limit);
  end if;

  v_ad := nullif(btrim(coalesce(p_name, '')), '');
  if v_ad is null then v_ad := v_tur.label; end if;
  if length(v_ad) > 40 then
    return jsonb_build_object('ok', false, 'hata', 'ad_cok_uzun');
  end if;
  if exists (select 1 from public.personas where profile_id = v_prof and lower(btrim(name)) = lower(v_ad)) then
    return jsonb_build_object('ok', false, 'hata', 'ayni_ad_var');
  end if;

  insert into public.personas (profile_id, kind, name, is_primary,
                               show_organizations, show_payment, display_name, avatar_url, sort_order)
  values (v_prof, v_tur.key, v_ad, false,
          coalesce(v_kaynak.show_organizations, v_tur.key in ('is','akademik','etkinlik')),
          false,   -- ödeme bilgisi hiçbir zaman kendiliğinden açılmaz
          v_kaynak.display_name, v_kaynak.avatar_url, v_sayi)
  returning * into v_yeni;

  if v_kaynak.id is not null then
    -- Kopyala: görünürlük ve kişiye özel değerler aynen
    insert into public.profile_fields (profile_id, persona_id, field_key, visibility, field_value, display_order)
    select v_prof, v_yeni.id, f.field_key, f.visibility, f.field_value, f.display_order
      from public.profile_fields f where f.persona_id = v_kaynak.id;

    insert into public.persona_social_links (persona_id, profile_id, social_link_id)
    select v_yeni.id, v_prof, l.social_link_id
      from public.persona_social_links l where l.persona_id = v_kaynak.id;
  else
    -- Şablon: türün önerdiği alanlar açık, HASSAS alanlar her zaman kapalı
    insert into public.profile_fields (profile_id, persona_id, field_key, visibility, display_order)
    select v_prof, v_yeni.id, c.key,
           case when c.key = any (v_tur.default_fields) and not c.sensitive then 'public' else 'private' end,
           c.sort_order
      from public.profile_field_catalog c where c.is_active;
  end if;

  -- Ücretsiz planda şirket bilgisi yalnız sınır kadar profilde açık olur:
  -- sınır doluysa yeni profilde şirket alanı kapalı başlar (kopyada da).
  if v_sirket_sinir is not null and (
       select count(*) from public.profile_fields f
        where f.profile_id = v_prof and f.field_key = 'company' and f.visibility = 'public'
          and f.persona_id <> v_yeni.id) >= v_sirket_sinir then
    update public.profile_fields set visibility = 'private'
     where persona_id = v_yeni.id and field_key = 'company';
  end if;

  perform public.log_event('persona.created', auth.uid(), 'qrtim', 'persona', v_yeni.id::text,
                           'success', 'notice', 'user',
                           jsonb_build_object('tur', v_tur.key, 'ad', v_ad,
                                              'kopya', p_copy_from is not null));

  return jsonb_build_object('ok', true, 'id', v_yeni.id, 'share_code', v_yeni.share_code);
end;
$fn$;

-- 4) Alan görünürlüğü/değeri (20260917121000 sürümü + şirket kuralı)
create or replace function public.persona_set_field(
  p_persona_id     uuid,
  p_field_key      text,
  p_visibility     text    default null,
  p_value          jsonb   default null,
  p_clear_override boolean default false
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_x   public.personas;
  v_c   public.profile_field_catalog;
  v_txt text;
  v_sirket_sinir int;
begin
  v_x := public.persona_owned(p_persona_id);
  if v_x.id is null then
    return jsonb_build_object('ok', false, 'hata', 'persona_bulunamadi');
  end if;

  select * into v_c from public.profile_field_catalog where key = p_field_key and is_active;
  if v_c.key is null then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_alan');
  end if;

  if p_visibility is not null and p_visibility not in ('public', 'private') then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_gorunurluk');
  end if;

  -- Değer doğrulama (kart herkese açık: çöp veri yayımlanmasın)
  if p_value is not null and jsonb_typeof(p_value) <> 'null' then
    if v_c.value_type = 'list' then
      if jsonb_typeof(p_value) <> 'array' or jsonb_array_length(p_value) > 50
         or pg_column_size(p_value) > 20000 then
        return jsonb_build_object('ok', false, 'hata', 'gecersiz_liste');
      end if;
    else
      if jsonb_typeof(p_value) <> 'string' then
        return jsonb_build_object('ok', false, 'hata', 'gecersiz_deger');
      end if;
      v_txt := btrim(p_value #>> '{}');
      if (v_c.value_type = 'email'    and (v_txt !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(v_txt) > 254))
      or (v_c.value_type = 'phone'    and v_txt !~ '^\+?[0-9 ()-]{6,25}$')
      or (v_c.value_type = 'url'      and (v_txt !~* '^https?://[^\s]+$' or length(v_txt) > 500))
      or (v_c.value_type = 'text'     and length(v_txt) > 120)
      or (v_c.value_type = 'longtext' and length(v_txt) > 2000) then
        return jsonb_build_object('ok', false, 'hata', 'gecersiz_deger', 'tur', v_c.value_type);
      end if;
      p_value := to_jsonb(v_txt);
    end if;
  end if;

  -- Ücretsiz planda şirket bilgisi yalnız bir profilde açık (Burak, 07.12.2026).
  -- Yalnız AÇMA denetlenir; kapatmak ve değeri düzenlemek serbest.
  if v_c.key = 'company' and p_visibility = 'public' then
    v_sirket_sinir := public.persona_sirket_siniri(v_x.profile_id);
    if v_sirket_sinir is not null and (
         select count(*) from public.profile_fields f
          where f.profile_id = v_x.profile_id and f.field_key = 'company'
            and f.visibility = 'public' and f.persona_id <> v_x.id) >= v_sirket_sinir then
      return jsonb_build_object('ok', false, 'hata', 'sirket_tek_profil', 'sinir', v_sirket_sinir);
    end if;
  end if;

  insert into public.profile_fields as f (profile_id, persona_id, field_key, visibility, field_value, display_order)
  values (v_x.profile_id, v_x.id, v_c.key, coalesce(p_visibility, 'private'),
          case when p_clear_override then null else p_value end, v_c.sort_order)
  on conflict (persona_id, field_key) do update
    set visibility  = coalesce(p_visibility, f.visibility),
        field_value = case when p_clear_override then null
                           when p_value is not null then p_value
                           else f.field_value end,
        -- Değer değişirse eski doğrulama geçerli değildir.
        verified_at = case when p_value is not null or p_clear_override then null else f.verified_at end;

  perform public.log_event('persona.field_changed', auth.uid(), 'qrtim', 'persona', v_x.id::text,
                           'success', 'info', 'user',
                           jsonb_strip_nulls(jsonb_build_object(
                             'alan', v_c.key, 'gorunurluk', p_visibility,
                             'deger_degisti', (p_value is not null or p_clear_override))));

  return jsonb_build_object('ok', true);
end;
$fn$;

commit;
