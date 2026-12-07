-- YAYIN 35 — SQL Editor için kopya. Kaynak: supabase/migrations/20261207160000_stk_uye_crm.sql

-- ============================================================================
-- TASLAK — DEMO, UYGULANMADI. STK mini üye CRM'i
-- ============================================================================
-- Burak kararı (07.12.2026): STK paneli mini bir üye takip CRM'i gibi
-- kullanılabilmeli. Kapsam (onaylı sıra, 3. adım): etiket, not, aidat
-- durumu, iletişim geçmişi, hatırlatma.
--
-- İlkeler:
--   * Yalnız kurum YÖNETİCİLERİ görür; üyeler kendileri hakkındaki CRM
--     kayıtlarını görmez (iç not).
--   * Yazma STK Özel paketinde. Paket düşerse kayıtlar silinmez, okunur.
--   * Her kayıt, kurumun kendi üye satırına bağlıdır (bileşik yabancı anahtar:
--     başka kurumun üyesine kayıt açılamaz).
--   * Üye kurumdan çıkarılırsa notlar, iletişim, aidat ve hatırlatmalar
--     SİLİNMEZ (aidat geçmişi STK için kayıttır): member_id boşalır, kayıttaki
--     üye adı kalır. Etiket bağları silinir.
--   * "Yazan" ve kurum sütunları istemciden değiştirilemez.

begin;

-- Bileşik anahtar için: (id, organization_id) tekil.
do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'members_id_kurum_key') then
    alter table public.members add constraint members_id_kurum_key unique (id, organization_id);
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 1) Tablolar
-- ---------------------------------------------------------------------------
create table if not exists public.org_uye_etiketleri (
  id              uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  ad              text not null check (char_length(btrim(ad)) between 1 and 40),
  renk            text not null default 'gri'
                  check (renk in ('gri','mavi','yesil','sari','turuncu','kirmizi','mor','pembe')),
  created_at      timestamptz not null default now(),
  constraint org_uye_etiketleri_id_kurum_key unique (id, organization_id)
);
create unique index if not exists org_uye_etiketleri_ad_key
  on public.org_uye_etiketleri (organization_id, lower(btrim(ad)));

create table if not exists public.org_uye_etiket_baglari (
  organization_id uuid not null,
  member_id       uuid not null,
  etiket_id       uuid not null,
  created_at      timestamptz not null default now(),
  primary key (member_id, etiket_id),
  foreign key (member_id, organization_id) references public.members (id, organization_id) on delete cascade,
  foreign key (etiket_id, organization_id) references public.org_uye_etiketleri (id, organization_id) on delete cascade
);
create index if not exists org_uye_etiket_baglari_kurum_idx on public.org_uye_etiket_baglari (organization_id);

create table if not exists public.org_uye_notlari (
  id              uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  member_id       uuid,
  uye_adi         text,
  metin           text not null check (char_length(btrim(metin)) between 1 and 4000),
  yazan           uuid references public.profiles(id) on delete set null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  foreign key (member_id, organization_id) references public.members (id, organization_id) on delete set null (member_id)
);
create index if not exists org_uye_notlari_uye_idx on public.org_uye_notlari (organization_id, member_id, created_at desc);

create table if not exists public.org_uye_iletisimleri (
  id              uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  member_id       uuid,
  uye_adi         text,
  kanal           text not null check (kanal in ('telefon','eposta','yuz_yuze','mesaj','etkinlik','diger')),
  konu            text check (konu is null or char_length(konu) <= 200),
  ozet            text check (ozet is null or char_length(ozet) <= 4000),
  tarih           timestamptz not null default now(),
  yazan           uuid references public.profiles(id) on delete set null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  foreign key (member_id, organization_id) references public.members (id, organization_id) on delete set null (member_id)
);
create index if not exists org_uye_iletisimleri_uye_idx on public.org_uye_iletisimleri (organization_id, member_id, tarih desc);

create table if not exists public.org_aidatlar (
  id               uuid primary key default gen_random_uuid(),
  organization_id  uuid not null references public.organizations(id) on delete cascade,
  member_id        uuid,
  uye_adi          text,
  -- Dönem: yıllık '2026' ya da aylık '2026-03'.
  donem            text not null check (donem ~ '^[0-9]{4}(-(0[1-9]|1[0-2]))?$'),
  tutar            numeric(12,2) not null check (tutar >= 0 and tutar < 10000000),
  para_birimi      text not null default 'TRY' check (para_birimi in ('TRY','USD','EUR')),
  durum            text not null default 'bekliyor' check (durum in ('bekliyor','odendi','muaf')),
  son_odeme_tarihi date,
  odeme_tarihi     date,
  aciklama         text check (aciklama is null or char_length(aciklama) <= 500),
  yazan            uuid references public.profiles(id) on delete set null,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  constraint org_aidatlar_odeme_chk check (durum <> 'odendi' or odeme_tarihi is not null),
  foreign key (member_id, organization_id) references public.members (id, organization_id) on delete set null (member_id)
);
create unique index if not exists org_aidatlar_donem_key
  on public.org_aidatlar (organization_id, member_id, donem) where member_id is not null;
create index if not exists org_aidatlar_kurum_idx on public.org_aidatlar (organization_id, donem, durum);

create table if not exists public.org_hatirlatmalar (
  id              uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  member_id       uuid,
  uye_adi         text,
  baslik          text not null check (char_length(btrim(baslik)) between 1 and 200),
  aciklama        text check (aciklama is null or char_length(aciklama) <= 2000),
  tarih           timestamptz not null,
  tamamlandi_at   timestamptz,
  atanan          uuid references public.profiles(id) on delete set null,
  yazan           uuid references public.profiles(id) on delete set null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  foreign key (member_id, organization_id) references public.members (id, organization_id) on delete set null (member_id)
);
create index if not exists org_hatirlatmalar_kurum_idx
  on public.org_hatirlatmalar (organization_id, tarih) where tamamlandi_at is null;

-- ---------------------------------------------------------------------------
-- 2) Ortak tetikleyici: yazan, kurum, üye adı
-- ---------------------------------------------------------------------------
-- SECURITY DEFINER değil: current_user istemciyi gösterir.
create or replace function public.org_crm_kayit_korumasi()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if current_user in ('authenticated', 'anon') then
      new.yazan := public.my_profile_id();
    end if;
    new.created_at := now();
  else
    new.yazan := old.yazan;
    new.organization_id := old.organization_id;
    new.created_at := old.created_at;
  end if;
  new.updated_at := now();
  -- Üye adı kayda yazılır: üye çıkarılsa da kayıt kimin olduğunu söyler.
  if new.member_id is not null and (tg_op = 'INSERT' or new.member_id is distinct from old.member_id) then
    select coalesce(nullif(btrim(m.name), ''), nullif(btrim(p.name), ''), m.email, p.email)
      into new.uye_adi
      from public.members m left join public.profiles p on p.id = m.profile_id
     where m.id = new.member_id;
  end if;
  return new;
end;
$$;

do $$
declare t text;
begin
  foreach t in array array['org_uye_notlari','org_uye_iletisimleri','org_aidatlar','org_hatirlatmalar'] loop
    execute format('drop trigger if exists %I on public.%I', t || '_koruma_trg', t);
    execute format('create trigger %I before insert or update on public.%I for each row execute function public.org_crm_kayit_korumasi()', t || '_koruma_trg', t);
  end loop;
end $$;

-- Hatırlatma yalnız o kurumun yöneticisine atanabilir.
create or replace function public.org_hatirlatma_atanan_denetimi()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.atanan is not null and not exists (
       select 1 from public.members m
        where m.organization_id = new.organization_id and m.profile_id = new.atanan
          and m.role in ('admin','owner') and m.accepted_at is not null) then
    raise exception 'atanan_yonetici_degil' using errcode = '22023';
  end if;
  return new;
end;
$$;
drop trigger if exists org_hatirlatmalar_atanan_trg on public.org_hatirlatmalar;
create trigger org_hatirlatmalar_atanan_trg
  before insert or update of atanan on public.org_hatirlatmalar
  for each row execute function public.org_hatirlatma_atanan_denetimi();

-- ---------------------------------------------------------------------------
-- 3) Erişim: okuma yönetici, yazma yönetici + STK Özel
-- ---------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['org_uye_etiketleri','org_uye_etiket_baglari','org_uye_notlari',
                           'org_uye_iletisimleri','org_aidatlar','org_hatirlatmalar'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
    execute format('drop policy if exists %I on public.%I', 'yonetici okur', t);
    execute format('drop policy if exists %I on public.%I', 'yonetici ekler', t);
    execute format('drop policy if exists %I on public.%I', 'yonetici gunceller', t);
    execute format('drop policy if exists %I on public.%I', 'yonetici siler', t);
    execute format($p$create policy "yonetici okur" on public.%I for select to authenticated
                      using (public.is_admin_of_org(organization_id))$p$, t);
    execute format($p$create policy "yonetici ekler" on public.%I for insert to authenticated
                      with check (public.is_admin_of_org(organization_id) and public.org_paketim(organization_id) = 'stk')$p$, t);
    execute format($p$create policy "yonetici gunceller" on public.%I for update to authenticated
                      using (public.is_admin_of_org(organization_id) and public.org_paketim(organization_id) = 'stk')
                      with check (public.is_admin_of_org(organization_id) and public.org_paketim(organization_id) = 'stk')$p$, t);
    execute format($p$create policy "yonetici siler" on public.%I for delete to authenticated
                      using (public.is_admin_of_org(organization_id) and public.org_paketim(organization_id) = 'stk')$p$, t);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- 4) Panel okumaları
-- ---------------------------------------------------------------------------
-- Üye listesi için CRM özeti (tek sorgu).
create or replace function public.org_crm_uyeleri(p_org_id uuid)
returns table (member_id uuid, profile_id uuid, ad text, etiketler jsonb,
               son_iletisim timestamptz, bekleyen_aidat int, geciken_aidat int,
               acik_hatirlatma int, not_sayisi int)
language sql
stable
security definer
set search_path = ''
as $f$
  select m.id, m.profile_id,
         coalesce(nullif(btrim(public.unquote_text(m.name)), ''), p.name, m.email, 'İsimsiz üye'),
         coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'ad', e.ad, 'renk', e.renk) order by e.ad)
                     from public.org_uye_etiket_baglari b
                     join public.org_uye_etiketleri e on e.id = b.etiket_id
                    where b.member_id = m.id), '[]'::jsonb),
         (select max(i.tarih) from public.org_uye_iletisimleri i where i.member_id = m.id),
         (select count(*)::int from public.org_aidatlar a where a.member_id = m.id and a.durum = 'bekliyor'),
         (select count(*)::int from public.org_aidatlar a where a.member_id = m.id and a.durum = 'bekliyor'
                                                          and a.son_odeme_tarihi < current_date),
         (select count(*)::int from public.org_hatirlatmalar h where h.member_id = m.id and h.tamamlandi_at is null),
         (select count(*)::int from public.org_uye_notlari n where n.member_id = m.id)
    from public.members m
    left join public.profiles p on p.id = m.profile_id
   where m.organization_id = p_org_id
     and m.accepted_at is not null
     and public.is_admin_of_org(p_org_id)
   order by 3;
$f$;
revoke all on function public.org_crm_uyeleri(uuid) from public, anon;
grant execute on function public.org_crm_uyeleri(uuid) to authenticated;

-- Toplu aidat dönemi: aktif üyelerin hepsine (eksik olanlara) "bekliyor" kaydı.
create or replace function public.org_aidat_donemi_olustur(
  p_org_id uuid, p_donem text, p_tutar numeric, p_son_odeme date default null,
  p_para_birimi text default 'TRY')
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_n int;
begin
  if not public.is_admin_of_org(p_org_id) then
    return jsonb_build_object('ok', false, 'hata', 'yetkisiz');
  end if;
  if public.org_paketi(p_org_id) <> 'stk' then
    return jsonb_build_object('ok', false, 'hata', 'paket_gerekli');
  end if;
  if p_donem is null or p_donem !~ '^[0-9]{4}(-(0[1-9]|1[0-2]))?$' then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_donem');
  end if;
  if p_tutar is null or p_tutar < 0 or p_tutar >= 10000000 then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_tutar');
  end if;
  if coalesce(p_para_birimi, '') not in ('TRY','USD','EUR') then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_para_birimi');
  end if;

  insert into public.org_aidatlar (organization_id, member_id, donem, tutar, para_birimi,
                                   son_odeme_tarihi, yazan)
  select p_org_id, m.id, p_donem, p_tutar, p_para_birimi, p_son_odeme, public.my_profile_id()
    from public.members m
   where m.organization_id = p_org_id and m.accepted_at is not null
     and lower(coalesce(public.unquote_text(m.status), 'active')) = 'active'
  on conflict (organization_id, member_id, donem) where member_id is not null do nothing;
  get diagnostics v_n = row_count;

  perform public.log_event('org.dues_period', auth.uid(), 'qrtim', 'organization',
                           p_org_id::text, 'success', 'notice', 'internal',
                           jsonb_build_object('donem', p_donem, 'eklenen', v_n));
  return jsonb_build_object('ok', true, 'eklenen', v_n);
end;
$$;
revoke all on function public.org_aidat_donemi_olustur(uuid, text, numeric, date, text) from public, anon;
grant execute on function public.org_aidat_donemi_olustur(uuid, text, numeric, date, text) to authenticated;

-- Dönem özeti (pano kartı).
create or replace function public.org_aidat_ozeti(p_org_id uuid, p_donem text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $f$
  select case when public.is_admin_of_org(p_org_id) then jsonb_build_object(
    'donem', p_donem,
    'kayit', count(*),
    'odendi', count(*) filter (where durum = 'odendi'),
    'bekliyor', count(*) filter (where durum = 'bekliyor'),
    'geciken', count(*) filter (where durum = 'bekliyor' and son_odeme_tarihi < current_date),
    'muaf', count(*) filter (where durum = 'muaf'),
    'tahsil_edilen', coalesce(sum(tutar) filter (where durum = 'odendi'), 0),
    'beklenen', coalesce(sum(tutar) filter (where durum = 'bekliyor'), 0))
  end
  from public.org_aidatlar
  where organization_id = p_org_id and donem = p_donem;
$f$;
revoke all on function public.org_aidat_ozeti(uuid, text) from public, anon;
grant execute on function public.org_aidat_ozeti(uuid, text) to authenticated;

commit;
