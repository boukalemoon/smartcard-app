-- YAYIN 33 — SQL Editor için kopya. Kaynak: supabase/migrations/20261207140000_ozel_paket_ve_lisans_iptali.sql

-- ============================================================================
-- TASLAK — DEMO, UYGULANMADI. Kuruma özel paket ataması + lisans iptal gerekçesi
-- ============================================================================
-- Burak kararları (07.12.2026):
--   1) Bir hesap hem şirket hem STK yönetebilir; paket yalnız yöneticinin
--      kendi aboneliğinden türeyince bu kurumlar kişisel plana bağlı
--      kalıyordu. Çözüm: platform
--      yöneticisi bir kuruma paketi DOĞRUDAN atayabilir (süreli ya da
--      süresiz). Atanan paketin türü kurumun türünden gelir: STK türü →
--      STK Özel, diğerleri → Kurumsal. Aynı yol, teklifle satılan kurumsal
--      anlaşmalar için de kullanılır.
--   2) STK'ya dışarıdan kişiler gelir; yanlış lisans ataması geri alınırken
--      yönetim MUTLAKA açıklama yazar. Açıklama saklanır ve lisansı geri
--      alınan kişi kendi hesabında görür. Şirketlerde açıklama isteğe bağlı.
--
-- org_paketim: RLS politikalarının çağırabildiği dar sürüm. Yalnız kurumun
-- kabul edilmiş üyesine paket adını döner; başkasına null.

begin;

-- ---------------------------------------------------------------------------
-- 1) Kuruma doğrudan paket
-- ---------------------------------------------------------------------------
alter table public.organizations
  add column if not exists ozel_paket_acik    boolean not null default false,
  add column if not exists ozel_paket_bitis   timestamptz,
  add column if not exists ozel_paket_notu    text,
  add column if not exists ozel_paket_atayan  uuid references public.profiles(id) on delete set null,
  add column if not exists ozel_paket_atandi  timestamptz;

-- İstemci (kurum yöneticisi dahil) bu sütunları yazamaz. Mevcut koruma
-- tetikleyicisinin aynısı + yeni sütunlar (yayın 15 sürümü temel alındı).
create or replace function public.organizations_protect_system_columns()
returns trigger
language plpgsql
set search_path = ''
as $$
declare v_deneme text[] := '{}';
begin
  if current_user in ('authenticated', 'anon') then
    if new.subscription_plan    is distinct from old.subscription_plan    then v_deneme := v_deneme || 'subscription_plan'::text;    new.subscription_plan    := old.subscription_plan;    end if;
    if new.subscription_status  is distinct from old.subscription_status  then v_deneme := v_deneme || 'subscription_status'::text;  new.subscription_status  := old.subscription_status;  end if;
    if new.bulk_discount_active is distinct from old.bulk_discount_active then v_deneme := v_deneme || 'bulk_discount_active'::text; new.bulk_discount_active := old.bulk_discount_active; end if;
    if new.member_count         is distinct from old.member_count         then v_deneme := v_deneme || 'member_count'::text;         new.member_count         := old.member_count;         end if;
    if new.created_by           is distinct from old.created_by           then v_deneme := v_deneme || 'created_by'::text;           new.created_by           := old.created_by;           end if;
    -- KOLTUK KOTASI: para karşılığı verilen yetki. İstemci yazamaz.
    if new.seat_quota             is distinct from old.seat_quota             then v_deneme := v_deneme || 'seat_quota'::text;             new.seat_quota             := old.seat_quota;             end if;
    if new.seat_plan              is distinct from old.seat_plan              then v_deneme := v_deneme || 'seat_plan'::text;              new.seat_plan              := old.seat_plan;              end if;
    if new.seat_quota_expires_at  is distinct from old.seat_quota_expires_at  then v_deneme := v_deneme || 'seat_quota_expires_at'::text;  new.seat_quota_expires_at  := old.seat_quota_expires_at;  end if;
    -- KURUMA ÖZEL PAKET: yalnız platform yöneticisi (admin_kurum_paketi_ata).
    if new.ozel_paket_acik    is distinct from old.ozel_paket_acik    then v_deneme := v_deneme || 'ozel_paket_acik'::text;    new.ozel_paket_acik    := old.ozel_paket_acik;    end if;
    if new.ozel_paket_bitis   is distinct from old.ozel_paket_bitis   then v_deneme := v_deneme || 'ozel_paket_bitis'::text;   new.ozel_paket_bitis   := old.ozel_paket_bitis;   end if;
    if new.ozel_paket_notu    is distinct from old.ozel_paket_notu    then v_deneme := v_deneme || 'ozel_paket_notu'::text;    new.ozel_paket_notu    := old.ozel_paket_notu;    end if;
    if new.ozel_paket_atayan  is distinct from old.ozel_paket_atayan  then v_deneme := v_deneme || 'ozel_paket_atayan'::text;  new.ozel_paket_atayan  := old.ozel_paket_atayan;  end if;
    if new.ozel_paket_atandi  is distinct from old.ozel_paket_atandi  then v_deneme := v_deneme || 'ozel_paket_atandi'::text;  new.ozel_paket_atandi  := old.ozel_paket_atandi;  end if;

    if array_length(v_deneme, 1) > 0 then
      perform public.log_protected_write('organization', old.id::text, v_deneme);
    end if;
  end if;

  new.bulk_discount_active := coalesce(new.member_count, 0) >= 10;
  return new;
end;
$$;

-- Yeni kurum açılırken de istemci bu sütunları dolduramasın.
create or replace function public.organizations_ozel_paket_ekleme_korumasi()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_user in ('authenticated', 'anon') then
    new.ozel_paket_acik   := false;
    new.ozel_paket_bitis  := null;
    new.ozel_paket_notu   := null;
    new.ozel_paket_atayan := null;
    new.ozel_paket_atandi := null;
  end if;
  return new;
end;
$$;
drop trigger if exists organizations_ozel_paket_ekleme_trg on public.organizations;
create trigger organizations_ozel_paket_ekleme_trg
  before insert on public.organizations
  for each row execute function public.organizations_ozel_paket_ekleme_korumasi();

-- Paket kuralı: önce kuruma atanmış paket, yoksa yöneticinin aboneliği.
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
    when o.ozel_paket_acik and (o.ozel_paket_bitis is null or o.ozel_paket_bitis > now()) then
      case when public.is_stk_org_type(o.type) then 'stk' else 'kurumsal' end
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

-- RLS politikaları için: yalnız kurumun kabul edilmiş üyesine döner.
create or replace function public.org_paketim(p_org_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $f$
  select case when exists (select 1 from public.members m
                            where m.organization_id = p_org_id
                              and m.profile_id = public.my_profile_id()
                              and m.accepted_at is not null)
              then public.org_paketi(p_org_id) end;
$f$;
revoke all on function public.org_paketim(uuid) from public, anon;
grant execute on function public.org_paketim(uuid) to authenticated;

-- Platform yöneticisi: kuruma paket ata / kaldır.
create or replace function public.admin_kurum_paketi_ata(
  p_org_id uuid,
  p_acik   boolean,
  p_bitis  timestamptz default null,
  p_not    text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_o public.organizations%rowtype; v_not text := nullif(btrim(coalesce(p_not, '')), '');
begin
  if not public.is_admin() then
    perform public.log_event('admin.org_package', auth.uid(), 'qrtim', 'organization',
                             p_org_id::text, 'denied', 'critical', 'internal',
                             jsonb_build_object('acik', p_acik));
    return jsonb_build_object('ok', false, 'hata', 'yetkisiz');
  end if;
  if p_acik is null then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_istek');
  end if;
  if p_acik and p_bitis is not null and p_bitis <= now() then
    return jsonb_build_object('ok', false, 'hata', 'bitis_gecmiste');
  end if;
  if v_not is not null and length(v_not) > 500 then
    return jsonb_build_object('ok', false, 'hata', 'not_cok_uzun');
  end if;

  select * into v_o from public.organizations where id = p_org_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'hata', 'kurum_bulunamadi');
  end if;

  update public.organizations
     set ozel_paket_acik   = p_acik,
         ozel_paket_bitis  = case when p_acik then p_bitis end,
         ozel_paket_notu   = v_not,
         ozel_paket_atayan = public.my_profile_id(),
         ozel_paket_atandi = now(),
         updated_at        = now()
   where id = p_org_id;

  perform public.log_event('admin.org_package', auth.uid(), 'qrtim', 'organization',
                           p_org_id::text, 'success', 'critical', 'user',
                           jsonb_build_object('kurum', v_o.name, 'acik', p_acik,
                                              'bitis', p_bitis, 'not', v_not,
                                              'onceki_acik', v_o.ozel_paket_acik,
                                              'onceki_bitis', v_o.ozel_paket_bitis));

  return jsonb_build_object('ok', true, 'paket', public.org_paketi(p_org_id));
end;
$$;
revoke all on function public.admin_kurum_paketi_ata(uuid, boolean, timestamptz, text) from public, anon;
grant execute on function public.admin_kurum_paketi_ata(uuid, boolean, timestamptz, text) to authenticated;

-- Platform yöneticisi paneli: kurumlar ve paket durumu.
create or replace function public.admin_kurum_paketleri()
returns table (id uuid, name text, type text, paket text, ozel_paket_acik boolean,
               ozel_paket_bitis timestamptz, ozel_paket_notu text, uye_sayisi int)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.is_admin() then
    return;
  end if;
  return query
    select o.id, public.unquote_text(o.name), public.unquote_text(o.type),
           public.org_paketi(o.id), o.ozel_paket_acik, o.ozel_paket_bitis, o.ozel_paket_notu,
           (select count(*)::int from public.members m
             where m.organization_id = o.id and m.accepted_at is not null)
      from public.organizations o
     order by o.name;
end;
$$;
revoke all on function public.admin_kurum_paketleri() from public, anon;
grant execute on function public.admin_kurum_paketleri() to authenticated;

-- ---------------------------------------------------------------------------
-- 2) Lisans (koltuk) iptal gerekçesi
-- ---------------------------------------------------------------------------
alter table public.org_seats
  add column if not exists revoke_reason text;

create or replace function public.org_seat_revoke(
  p_org_id     uuid,
  p_profile_id uuid,
  p_reason     text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ben    uuid := public.my_profile_id();
  v_seat   uuid;
  v_neden  text := nullif(btrim(coalesce(p_reason, '')), '');
  v_stk    boolean;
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

  select public.is_stk_org_type(o.type) into v_stk
    from public.organizations o where o.id = p_org_id;

  -- STK'da açıklama zorunlu (en az 10 karakter); her yerde en çok 500.
  if coalesce(v_stk, false) and (v_neden is null or char_length(v_neden) < 10) then
    return jsonb_build_object('ok', false, 'hata', 'gerekce_zorunlu');
  end if;
  if v_neden is not null and char_length(v_neden) > 500 then
    return jsonb_build_object('ok', false, 'hata', 'gerekce_cok_uzun');
  end if;

  update public.org_seats
     set revoked_at = now(), revoked_by = v_ben, revoke_reason = v_neden
   where organization_id = p_org_id and profile_id = p_profile_id
     and revoked_at is null
  returning id into v_seat;

  if v_seat is null then
    return jsonb_build_object('ok', false, 'hata', 'koltuk_bulunamadi');
  end if;

  -- Kişinin KENDİ aboneliğine dokunulmadı: koltuk kalkınca kendi planına
  -- döner, ücretsizse ücretsize. gecerli_plan() bunu kendiliğinden yapar.
  perform public.log_event('org.seat_revoke', auth.uid(), 'qrtim', 'org_seat',
                           v_seat::text, 'success', 'critical', 'user',
                           jsonb_build_object('kurum', p_org_id, 'gerekce', v_neden),
                           null, null, null, null,
                           (select user_id from public.profiles where id = p_profile_id));

  return jsonb_build_object('ok', true);
end;
$$;
revoke all on function public.org_seat_revoke(uuid,uuid,text) from public, anon;
grant execute on function public.org_seat_revoke(uuid,uuid,text) to authenticated;

-- Kişi kendi lisans geçmişini görür (geri alınanların açıklamasıyla).
create or replace function public.my_seat_history()
returns table (organization_id uuid, kurum text, plan text, verildi timestamptz,
               bitis timestamptz, geri_alindi timestamptz, gerekce text, aktif boolean)
language sql
stable
security definer
set search_path = ''
as $f$
  select s.organization_id, public.unquote_text(o.name), s.plan, s.granted_at,
         s.expires_at, s.revoked_at, s.revoke_reason,
         (s.revoked_at is null and s.expires_at > now())
    from public.org_seats s
    join public.organizations o on o.id = s.organization_id
   where s.profile_id = public.my_profile_id()
   order by s.granted_at desc
   limit 50;
$f$;
revoke all on function public.my_seat_history() from public, anon;
grant execute on function public.my_seat_history() to authenticated;

commit;
