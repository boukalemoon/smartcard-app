-- YAYIN 36 — SQL Editor için kopya. Kaynak: supabase/migrations/20261207170000_kurumsal_performans.sql

-- ============================================================================
-- TASLAK — DEMO, UYGULANMADI. Kurumsal "Performans": anket, yarışma, ödül
-- ============================================================================
-- Burak kararı (07.12.2026): Kurumsal yönetim; çalışanlara kart
-- performansına dayalı yarışma, anket ve ödül tanımlayabilmeli. Panelde ayrı
-- bir "Performans" menüsü.
--
-- İlkeler:
--   * Tanımlama Kurumsal pakette, kurum yöneticisi yapar.
--   * Anket yanıtları tabloda istemciye kapalı; yönetici yalnız toplu sonucu
--     görür. Anonim ankette yanıtla kişi arasında bağ SAKLANMAZ ve 3 kişi
--     yanıtlamadan sonuç gösterilmez (tek kişinin yanıtı tahmin edilmesin).
--   * Anket yayınlandıktan sonra sorular ve anonimlik değiştirilemez.
--   * Yarışma puanı kart ölçümünden hesaplanır (org_member_analytics ile aynı
--     olaylar); üyelikten önceki hareketler sayılmaz.
--   * Ödüller kurum içinde görünür (takdir); yazma yönetici.

begin;

-- ---------------------------------------------------------------------------
-- 1) Anket
-- ---------------------------------------------------------------------------
create table if not exists public.org_anketler (
  id              uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  baslik          text not null check (char_length(btrim(baslik)) between 3 and 200),
  aciklama        text check (aciklama is null or char_length(aciklama) <= 2000),
  anonim          boolean not null default true,
  durum           text not null default 'taslak' check (durum in ('taslak','yayinda','kapandi')),
  bitis           timestamptz,
  olusturan       uuid references public.profiles(id) on delete set null,
  yayinlandi_at   timestamptz,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  constraint org_anketler_id_kurum_key unique (id, organization_id)
);

create table if not exists public.org_anket_sorulari (
  id              uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  anket_id        uuid not null,
  sira            int  not null default 0,
  tur             text not null check (tur in ('tek_secim','coklu_secim','metin','puan')),
  soru            text not null check (char_length(btrim(soru)) between 1 and 500),
  secenekler      jsonb not null default '[]'::jsonb,
  zorunlu         boolean not null default true,
  created_at      timestamptz not null default now(),
  foreign key (anket_id, organization_id) references public.org_anketler (id, organization_id) on delete cascade,
  constraint org_anket_sorulari_secenek_chk check (
    jsonb_typeof(secenekler) = 'array'
    and jsonb_array_length(secenekler) <= 20
    and (tur not in ('tek_secim','coklu_secim') or jsonb_array_length(secenekler) >= 2))
);
create index if not exists org_anket_sorulari_anket_idx on public.org_anket_sorulari (anket_id, sira);

-- Kim katıldı (tekrar yanıtı önler). Yanıtla bağı yok.
create table if not exists public.org_anket_katilimlari (
  anket_id   uuid not null references public.org_anketler(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (anket_id, profile_id)
);

create table if not exists public.org_anket_yanitlari (
  id         uuid primary key default gen_random_uuid(),
  anket_id   uuid not null references public.org_anketler(id) on delete cascade,
  soru_id    uuid not null references public.org_anket_sorulari(id) on delete cascade,
  -- Anonim ankette BOŞ.
  profile_id uuid references public.profiles(id) on delete set null,
  deger      jsonb not null,
  -- Anonim ankette saat yuvarlanır: sıra/zaman kişiyi ele vermesin.
  created_at timestamptz not null default date_trunc('day', now())
);
create index if not exists org_anket_yanitlari_soru_idx on public.org_anket_yanitlari (soru_id);

alter table public.org_anket_katilimlari enable row level security;
alter table public.org_anket_yanitlari  enable row level security;
revoke all on public.org_anket_katilimlari from public, anon, authenticated;
revoke all on public.org_anket_yanitlari  from public, anon, authenticated;

-- Anket kuralları (istemci yazımı için).
create or replace function public.org_anket_korumasi()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_soru int; v_katilim int;
begin
  if tg_op = 'INSERT' then
    new.olusturan := public.my_profile_id();
    new.durum := 'taslak';
    new.yayinlandi_at := null;
    new.created_at := now();
    new.updated_at := now();
    return new;
  end if;

  new.organization_id := old.organization_id;
  new.olusturan := old.olusturan;
  new.created_at := old.created_at;
  new.updated_at := now();

  select count(*) into v_katilim from public.org_anket_katilimlari where anket_id = old.id;
  if new.anonim is distinct from old.anonim and old.durum <> 'taslak' then
    raise exception 'anket_yayinda_degistirilemez' using errcode = '22023';
  end if;
  if new.durum is distinct from old.durum then
    if new.durum = 'yayinda' then
      select count(*) into v_soru from public.org_anket_sorulari where anket_id = old.id;
      if v_soru = 0 then
        raise exception 'anket_sorusuz' using errcode = '22023';
      end if;
      new.yayinlandi_at := coalesce(old.yayinlandi_at, now());
    elsif new.durum = 'taslak' and v_katilim > 0 then
      raise exception 'anket_yanitli_taslaga_donmez' using errcode = '22023';
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists org_anketler_koruma_trg on public.org_anketler;
create trigger org_anketler_koruma_trg
  before insert or update on public.org_anketler
  for each row execute function public.org_anket_korumasi();

-- Sorular yalnız taslakta değişir.
create or replace function public.org_anket_soru_korumasi()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_durum text;
begin
  select durum into v_durum from public.org_anketler
   where id = case when tg_op = 'DELETE' then old.anket_id else new.anket_id end;
  if v_durum is distinct from 'taslak' and v_durum is not null then
    raise exception 'anket_yayinda_degistirilemez' using errcode = '22023';
  end if;
  if tg_op = 'UPDATE' then
    new.anket_id := old.anket_id;
    new.organization_id := old.organization_id;
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end;
$$;
drop trigger if exists org_anket_sorulari_koruma_trg on public.org_anket_sorulari;
create trigger org_anket_sorulari_koruma_trg
  before insert or update or delete on public.org_anket_sorulari
  for each row execute function public.org_anket_soru_korumasi();

-- ---------------------------------------------------------------------------
-- 2) Yarışma ve ödül
-- ---------------------------------------------------------------------------
create table if not exists public.org_yarismalar (
  id              uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  baslik          text not null check (char_length(btrim(baslik)) between 3 and 200),
  aciklama        text check (aciklama is null or char_length(aciklama) <= 2000),
  olcut           text not null check (olcut in ('goruntulenme','rehbere_kaydetme','baglanti_tiklama','paylasim','toplam')),
  baslangic       timestamptz not null,
  bitis           timestamptz not null,
  odul            text check (odul is null or char_length(odul) <= 500),
  durum           text not null default 'taslak' check (durum in ('taslak','yayinda','iptal')),
  olusturan       uuid references public.profiles(id) on delete set null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  constraint org_yarismalar_sure_chk check (bitis > baslangic and bitis - baslangic <= interval '366 days')
);
create index if not exists org_yarismalar_kurum_idx on public.org_yarismalar (organization_id, bitis desc);

create table if not exists public.org_oduller (
  id              uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  member_id       uuid,
  uye_adi         text,
  profile_id      uuid references public.profiles(id) on delete set null,
  yarisma_id      uuid references public.org_yarismalar(id) on delete set null,
  baslik          text not null check (char_length(btrim(baslik)) between 1 and 200),
  aciklama        text check (aciklama is null or char_length(aciklama) <= 1000),
  verildi_at      timestamptz not null default now(),
  veren           uuid references public.profiles(id) on delete set null,
  foreign key (member_id, organization_id) references public.members (id, organization_id) on delete set null (member_id)
);
create index if not exists org_oduller_kurum_idx on public.org_oduller (organization_id, verildi_at desc);

create or replace function public.org_yarisma_odul_korumasi()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_table_name = 'org_yarismalar' then
    if tg_op = 'INSERT' then
      new.olusturan := public.my_profile_id(); new.created_at := now();
    else
      new.olusturan := old.olusturan; new.organization_id := old.organization_id; new.created_at := old.created_at;
    end if;
    new.updated_at := now();
    return new;
  end if;
  -- org_oduller
  if tg_op = 'INSERT' then
    new.veren := public.my_profile_id(); new.verildi_at := now();
  else
    new.veren := old.veren; new.organization_id := old.organization_id; new.verildi_at := old.verildi_at;
  end if;
  if new.member_id is not null and (tg_op = 'INSERT' or new.member_id is distinct from old.member_id) then
    select m.profile_id, coalesce(nullif(btrim(m.name), ''), nullif(btrim(p.name), ''), m.email, p.email)
      into new.profile_id, new.uye_adi
      from public.members m left join public.profiles p on p.id = m.profile_id
     where m.id = new.member_id;
  elsif tg_op = 'UPDATE' then
    new.profile_id := old.profile_id;
  end if;
  -- Yarışma aynı kurumun olmalı.
  if new.yarisma_id is not null and not exists (
       select 1 from public.org_yarismalar y where y.id = new.yarisma_id and y.organization_id = new.organization_id) then
    raise exception 'yarisma_baska_kurumun' using errcode = '22023';
  end if;
  return new;
end;
$$;
drop trigger if exists org_yarismalar_koruma_trg on public.org_yarismalar;
create trigger org_yarismalar_koruma_trg before insert or update on public.org_yarismalar
  for each row execute function public.org_yarisma_odul_korumasi();
drop trigger if exists org_oduller_koruma_trg on public.org_oduller;
create trigger org_oduller_koruma_trg before insert or update on public.org_oduller
  for each row execute function public.org_yarisma_odul_korumasi();

-- ---------------------------------------------------------------------------
-- 3) Erişim
-- ---------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['org_anketler','org_anket_sorulari','org_yarismalar','org_oduller'] loop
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
                      with check (public.is_admin_of_org(organization_id) and public.org_paketim(organization_id) = 'kurumsal')$p$, t);
    execute format($p$create policy "yonetici gunceller" on public.%I for update to authenticated
                      using (public.is_admin_of_org(organization_id) and public.org_paketim(organization_id) = 'kurumsal')
                      with check (public.is_admin_of_org(organization_id) and public.org_paketim(organization_id) = 'kurumsal')$p$, t);
    execute format($p$create policy "yonetici siler" on public.%I for delete to authenticated
                      using (public.is_admin_of_org(organization_id) and public.org_paketim(organization_id) = 'kurumsal')$p$, t);
  end loop;
end $$;

-- Çalışanlar: yayındaki yarışmaları ve kurumdaki ödülleri görür.
drop policy if exists "uye yayindaki yarismayi gorur" on public.org_yarismalar;
create policy "uye yayindaki yarismayi gorur" on public.org_yarismalar for select to authenticated
  using (durum = 'yayinda' and public.is_member_of_org(organization_id));
drop policy if exists "uye kurum odullerini gorur" on public.org_oduller;
create policy "uye kurum odullerini gorur" on public.org_oduller for select to authenticated
  using (public.is_member_of_org(organization_id));

-- ---------------------------------------------------------------------------
-- 4) Çalışan: anketler ve yanıt
-- ---------------------------------------------------------------------------
create or replace function public.my_kurum_anketleri(p_org_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $f$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', a.id, 'baslik', a.baslik, 'aciklama', a.aciklama, 'anonim', a.anonim,
           'bitis', a.bitis,
           'yanitladim', exists (select 1 from public.org_anket_katilimlari k
                                  where k.anket_id = a.id and k.profile_id = public.my_profile_id()),
           'sorular', (select coalesce(jsonb_agg(jsonb_build_object(
                                'id', s.id, 'tur', s.tur, 'soru', s.soru,
                                'secenekler', s.secenekler, 'zorunlu', s.zorunlu) order by s.sira, s.created_at), '[]'::jsonb)
                         from public.org_anket_sorulari s where s.anket_id = a.id)
         ) order by a.yayinlandi_at desc), '[]'::jsonb)
    from public.org_anketler a
   where a.organization_id = p_org_id
     and a.durum = 'yayinda'
     and (a.bitis is null or a.bitis > now())
     and public.is_member_of_org(p_org_id)
     and public.org_paketi(p_org_id) = 'kurumsal';
$f$;
revoke all on function public.my_kurum_anketleri(uuid) from public, anon;
grant execute on function public.my_kurum_anketleri(uuid) to authenticated;

-- p_yanitlar: { "<soru_id>": <değer>, ... }
--   tek_secim → "seçenek", coklu_secim → ["seçenek", ...], metin → "yazı", puan → 1..5
create or replace function public.anket_yanitla(p_anket_id uuid, p_yanitlar jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_prof uuid := public.my_profile_id();
  v_a    public.org_anketler%rowtype;
  v_s    record;
  v_d    jsonb;
  v_n    int;
begin
  if v_prof is null then
    return jsonb_build_object('ok', false, 'hata', 'oturum_yok');
  end if;
  select * into v_a from public.org_anketler where id = p_anket_id;
  if not found or not public.is_member_of_org(v_a.organization_id) then
    return jsonb_build_object('ok', false, 'hata', 'anket_bulunamadi');
  end if;
  if v_a.durum <> 'yayinda' or (v_a.bitis is not null and v_a.bitis <= now())
     or public.org_paketi(v_a.organization_id) <> 'kurumsal' then
    return jsonb_build_object('ok', false, 'hata', 'anket_kapali');
  end if;
  if p_yanitlar is null or jsonb_typeof(p_yanitlar) <> 'object' or pg_column_size(p_yanitlar) > 65536 then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_yanit');
  end if;
  -- Ankette olmayan soru kimliği gönderilmesin.
  if exists (select 1 from jsonb_object_keys(p_yanitlar) k
              where not exists (select 1 from public.org_anket_sorulari s
                                 where s.anket_id = v_a.id and s.id::text = k)) then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_soru');
  end if;

  -- Tekrar yanıt yok (eşzamanlı çift gönderimde birincil anahtar korur).
  insert into public.org_anket_katilimlari (anket_id, profile_id) values (v_a.id, v_prof)
  on conflict do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    return jsonb_build_object('ok', false, 'hata', 'zaten_yanitlandi');
  end if;

  for v_s in select * from public.org_anket_sorulari where anket_id = v_a.id order by sira loop
    v_d := p_yanitlar -> v_s.id::text;
    if v_d is null or v_d = 'null'::jsonb then
      if v_s.zorunlu then
        raise exception 'eksik_yanit' using errcode = 'P0001';
      end if;
      continue;
    end if;
    if v_s.tur = 'tek_secim' then
      if jsonb_typeof(v_d) <> 'string' or not (v_s.secenekler ? (v_d #>> '{}')) then
        raise exception 'gecersiz_yanit' using errcode = 'P0001';
      end if;
    elsif v_s.tur = 'coklu_secim' then
      if jsonb_typeof(v_d) <> 'array' or jsonb_array_length(v_d) = 0
         or exists (select 1 from jsonb_array_elements(v_d) x
                     where jsonb_typeof(x) <> 'string' or not (v_s.secenekler ? (x #>> '{}')))
         or (select count(distinct x) from jsonb_array_elements(v_d) x) <> jsonb_array_length(v_d) then
        raise exception 'gecersiz_yanit' using errcode = 'P0001';
      end if;
    elsif v_s.tur = 'metin' then
      if jsonb_typeof(v_d) <> 'string' or char_length(btrim(v_d #>> '{}')) not between 1 and 2000 then
        raise exception 'gecersiz_yanit' using errcode = 'P0001';
      end if;
      v_d := to_jsonb(btrim(v_d #>> '{}'));
    elsif v_s.tur = 'puan' then
      if jsonb_typeof(v_d) <> 'number' or (v_d #>> '{}')::numeric not in (1,2,3,4,5) then
        raise exception 'gecersiz_yanit' using errcode = 'P0001';
      end if;
    end if;
    insert into public.org_anket_yanitlari (anket_id, soru_id, profile_id, deger)
    values (v_a.id, v_s.id, case when v_a.anonim then null else v_prof end, v_d);
  end loop;

  return jsonb_build_object('ok', true);
exception
  when raise_exception then
    -- Katılım kaydı da geri alınır (tüm fonksiyon gövdesi geri sarılır).
    return jsonb_build_object('ok', false, 'hata', sqlerrm);
end;
$$;
revoke all on function public.anket_yanitla(uuid, jsonb) from public, anon;
grant execute on function public.anket_yanitla(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 5) Yönetici: anket sonucu
-- ---------------------------------------------------------------------------
create or replace function public.anket_sonuclari(p_anket_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_a      public.org_anketler%rowtype;
  v_kat    int;
  v_uye    int;
  v_sorular jsonb;
begin
  select * into v_a from public.org_anketler where id = p_anket_id;
  if not found or not public.is_admin_of_org(v_a.organization_id) then
    return jsonb_build_object('ok', false, 'hata', 'yetkisiz');
  end if;
  select count(*) into v_kat from public.org_anket_katilimlari where anket_id = v_a.id;
  select count(*) into v_uye from public.members m
   where m.organization_id = v_a.organization_id and m.accepted_at is not null and m.profile_id is not null;

  if v_a.anonim and v_kat < 3 then
    return jsonb_build_object('ok', true, 'yetersiz_katilim', true, 'katilim', v_kat, 'uye', v_uye,
                              'esik', 3);
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', s.id, 'soru', s.soru, 'tur', s.tur,
           'yanit_sayisi', (select count(*) from public.org_anket_yanitlari y where y.soru_id = s.id),
           'secenekler', case when s.tur in ('tek_secim','coklu_secim') then
               (select jsonb_agg(jsonb_build_object('secenek', sec #>> '{}',
                         'sayi', (select count(*) from public.org_anket_yanitlari y
                                   where y.soru_id = s.id
                                     and (y.deger = sec or (jsonb_typeof(y.deger) = 'array' and y.deger @> jsonb_build_array(sec))))))
                  from jsonb_array_elements(s.secenekler) sec) end,
           'ortalama', case when s.tur = 'puan' then
               (select round(avg((y.deger #>> '{}')::numeric), 2) from public.org_anket_yanitlari y where y.soru_id = s.id) end,
           'dagilim', case when s.tur = 'puan' then
               (select jsonb_object_agg(p, (select count(*) from public.org_anket_yanitlari y
                                             where y.soru_id = s.id and (y.deger #>> '{}')::numeric = p))
                  from generate_series(1, 5) p) end,
           'metinler', case when s.tur = 'metin' then
               (select coalesce(jsonb_agg(case when v_a.anonim then jsonb_build_object('metin', y.deger #>> '{}')
                                               else jsonb_build_object('metin', y.deger #>> '{}', 'ad', pr.name) end
                                          order by md5(y.id::text)), '[]'::jsonb)
                  from public.org_anket_yanitlari y left join public.profiles pr on pr.id = y.profile_id
                 where y.soru_id = s.id) end
         ) order by s.sira, s.created_at), '[]'::jsonb)
    into v_sorular
    from public.org_anket_sorulari s where s.anket_id = v_a.id;

  return jsonb_build_object('ok', true, 'katilim', v_kat, 'uye', v_uye,
                            'anonim', v_a.anonim, 'sorular', v_sorular);
end;
$$;
revoke all on function public.anket_sonuclari(uuid) from public, anon;
grant execute on function public.anket_sonuclari(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 6) Yarışma sıralaması (kart ölçümünden)
-- ---------------------------------------------------------------------------
create or replace function public.yarisma_siralamasi(p_yarisma_id uuid)
returns table (sira bigint, member_id uuid, ad text, avatar_url text, puan bigint, ben boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v_y public.org_yarismalar%rowtype; v_yonetici boolean;
begin
  select * into v_y from public.org_yarismalar where id = p_yarisma_id;
  if not found then return; end if;
  v_yonetici := public.is_admin_of_org(v_y.organization_id);
  if not v_yonetici and not (v_y.durum = 'yayinda' and public.is_member_of_org(v_y.organization_id)) then
    return;
  end if;

  return query
  with puanlar as (
    select m.id as mid,
           coalesce(nullif(btrim(public.unquote_text(m.name)), ''), p.name, 'İsimsiz') as ad,
           p.avatar_url,
           m.profile_id,
           (select count(*) from public.analytics_events e
             where e.profile_id = m.profile_id
               and e.created_at >= greatest(v_y.baslangic, coalesce(m.accepted_at, m.joined_at, m.created_at))
               and e.created_at <  least(v_y.bitis, now())
               and case v_y.olcut
                     when 'goruntulenme'     then e.event_type in ('profile_view','qr_scan','nfc_tap')
                     when 'rehbere_kaydetme' then e.event_type = 'vcard_download'
                     when 'baglanti_tiklama' then e.event_type = 'link_click'
                     when 'paylasim'         then e.event_type = 'share'
                     else e.event_type in ('profile_view','qr_scan','nfc_tap','vcard_download','link_click','share')
                   end) as puan
      from public.members m
      left join public.profiles p on p.id = m.profile_id
     where m.organization_id = v_y.organization_id
       and m.accepted_at is not null
       and m.profile_id is not null
       and lower(coalesce(public.unquote_text(m.status), 'active')) = 'active'
  )
  select rank() over (order by x.puan desc), x.mid, x.ad, x.avatar_url, x.puan,
         (x.profile_id = public.my_profile_id())
    from puanlar x
   order by x.puan desc, x.ad;
end;
$$;
revoke all on function public.yarisma_siralamasi(uuid) from public, anon;
grant execute on function public.yarisma_siralamasi(uuid) to authenticated;

commit;
