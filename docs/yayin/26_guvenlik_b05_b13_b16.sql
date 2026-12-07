-- YAYIN 26 — SQL Editor için kopya. Kaynak: supabase/migrations/20261129140000_guvenlik_b05_b13_b16.sql

-- ============================================================================
-- TASLAK — DEMO, UYGULANMADI. Güvenlik: B-05, B-13, B-16 (rapor 23.11.2026)
-- ============================================================================
-- 29.11.2026 depoda yeniden doğrulandı:
--   B-05: profile_fields için "for all" sahip politikası duruyor; istemci bu
--         tabloya HİÇ doğrudan yazmıyor/okumuyor (src'de kullanım yok). Yazan
--         bütün sunucu fonksiyonları DEFINER (seed_profile_field_defaults,
--         persona_create, persona_set_primary, persona_set_field).
--   B-13: analytics_sessions için anon INSERT/UPDATE (using true) duruyor;
--         istemcide ve edge function'larda kullanım yok.
--   B-16: get_public_org_members accepted_at'e bakmıyor; iletişim bilgisini
--         üyenin değil kurum ayarının (showMemberContact) açması yetiyor.

begin;

-- ---------------------------------------------------------------------------
-- B-05) profile_fields: istemci yalnız okur; doğrulama sütunları yazılamaz
-- ---------------------------------------------------------------------------
-- Yazma yalnız definer RPC'lerden (persona_set_field …) geçer. Böylece
-- verified_at / verify_method istemciden doldurulup kartta "doğrulanmış"
-- gösterilemez; alan türü/uzunluk/görünürlük kuralları da atlatılamaz.
drop policy if exists profile_fields_owner_all on public.profile_fields;
drop policy if exists profile_fields_owner_select on public.profile_fields;
create policy profile_fields_owner_select
  on public.profile_fields for select to authenticated
  using (profile_id in (select id from public.profiles where user_id = auth.uid()));
revoke insert, update, delete, truncate on public.profile_fields from authenticated, anon, public;

-- ---------------------------------------------------------------------------
-- B-13) analytics_sessions: kullanılmıyor; anon yazımı kapat
-- ---------------------------------------------------------------------------
-- Tablo silinmiyor (veri yalnız service_role'e okunur kalır); yeniden
-- kullanılacaksa hız sınırlı bir RPC ile açılmalı.
drop policy if exists "anon can insert sessions" on public.analytics_sessions;
drop policy if exists "anon can update own session heartbeat" on public.analytics_sessions;
revoke insert, update, delete, truncate on public.analytics_sessions from anon, authenticated, public;

-- ---------------------------------------------------------------------------
-- B-16) Herkese açık üye dizini
-- ---------------------------------------------------------------------------
-- * Yalnız kabul edilmiş (accepted_at dolu) üyelik listelenir.
-- * İletişim bilgisi kurum açsa bile yalnız ÜYENİN KENDİ kartında herkese
--   açık olan değerdir (members_fill_from_profile ile aynı ölçüt: varsayılan
--   persona, görünürlük 'public'). Kayıtlı hesabı olmayan (başvuruyla gelmiş)
--   üyenin iletişim bilgisi dizinde gösterilmez.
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
  if not public.is_stk_org_type(v_o.type) then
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

commit;

-- ---------------------------------------------------------------------------
-- Yayın sonrası teyit (salt okunur)
-- ---------------------------------------------------------------------------
-- select has_table_privilege('authenticated', 'public.profile_fields', 'update') as alan_yazilir,     -- false
--        has_table_privilege('anon', 'public.analytics_sessions', 'insert')       as oturum_yazilir,   -- false
--        (select count(*) from pg_policies where tablename = 'profile_fields' and cmd <> 'SELECT') as yazma_politikasi; -- 0
