-- ============================================================================
-- QRtım — TEK PAKET: yayın 23 → 37 (07.12.2026)
-- ============================================================================
-- ÇALIŞTIRMA ZAMANI: Yeni panel (demo dalındaki istemci) ile AYNI ANDA.
-- Önce çalıştırılırsa canlıdaki eski panelin şu yerleri bozulur:
--   * herkese açık başvuru formu (yayın 27: tabloya doğrudan yazma kapanıyor),
--   * kurum üye ekleme/düzenleme ekranı (yayın 25: üyelik rızası),
--   * kişi defteri ve davet ekranları (yayın 28, 29),
--   * STK'da lisans geri alma (yayın 33: gerekçe zorunlu).
--
-- Tek işlem (transaction): bir yerde hata olursa HİÇBİR değişiklik kalmaz.
-- Dosyaların her biri docs/yayin/NN_*.sql olarak ayrıca duruyor.
-- Geri alma dosyaları (23b, 24b) ve salt okunur tarama (25c) bu pakette yok.
-- ============================================================================

begin;

-- ############################################################################
-- YAYIN 23 — 20261128120000_persona_bloklari.sql
-- ############################################################################
-- ============================================================================
-- TASLAK — UYGULANMADI. QRtım P0 · Adım 1: profil (persona) başına bloklar
-- ve ilk blok türü: Bağlantı.
-- ============================================================================
--
-- Hazırlayan: Claude (23.11.2026, Model C'ye göre 28.11.2026 güncellendi),
-- inceleme için. Canlıya uygulanmadan önce:
--   [KONTROL-1] persona_editor(uuid) imzası depoda doğrulandı; canlıda da aynı olmalı.
--   [KONTROL-2] Görsel adresi: proje ref'i CSP'den, kova 'avatars' (ImageUpload varsayılanı).
--
-- Paket kararları (Burak, paket kararı belgesi, Model C):
--   * Bağlantı (klasik): ücretsiz, profil başına 15 temel blok.
--   * Öne çıkan bağlantı (kapak görselli): ücretli (Öğrenci ve üstü).
--   * Ücretli planlarda blok sayısı sınırsız (block_limit = null).
--   * Yeni sınır yalnız YENİ eklemeye uygulanır; mevcut içerik eksilmez.
--
-- İlkeler (mevcut göçlerle aynı):
--   * Tabloya istemciden doğrudan yazma YOK; yalnız RPC (doğrulama + denetim).
--   * Herkese açık kart gövdesine (build_public_card_temel) DOKUNULMUYOR;
--     yalnız 19.10'da eklenen sarmalayıcıya 'bloklar' anahtarı ekleniyor.
--   * Tüm fonksiyonlar: security definer, search_path = '', anon'a kapalı.
--   * Bloklar profile (persona) aittir: içerik, sıra ve görünürlük profil
--     başına ayrıdır. Başka profilde göstermek = kopya.

-- ---------------------------------------------------------------------------
-- 1) Plan sınırı
-- ---------------------------------------------------------------------------
alter table public.plan_features
  add column if not exists block_limit int;

-- Model C: ücretsizde profil başına 15 temel blok, ücretli planlarda sınırsız.
-- Ücretli/ücretsiz ayrımı plan ADINA değil plan_features.ucretli bayrağına
-- bakar (20260922120000_plan_ucretli_bayragi ile aynı ilke). Tanımsız plan
-- ücretsiz sayılır: güvenli taraf.
update public.plan_features
   set block_limit = case when ucretli then null else 15 end;

comment on column public.plan_features.block_limit is
  'Profil (persona) basina eklenebilen ozel blok sayisi. null = sinirsiz. Arsivlenmis (enabled=false) bloklar da sayilir.';

-- ---------------------------------------------------------------------------
-- 2) Tablo
-- ---------------------------------------------------------------------------
create table if not exists public.persona_blocks (
  id          uuid primary key default gen_random_uuid(),
  persona_id  uuid not null,
  profile_id  uuid not null,
  type        text not null,
  content     jsonb not null default '{}'::jsonb,
  visibility  text not null default 'public',
  enabled     boolean not null default true,
  sort_order  int not null default 0,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  constraint persona_blocks_persona_fk
    foreign key (persona_id, profile_id)
    references public.personas(id, profile_id) on delete cascade,
  -- Adım 1'de yalnız 'baglanti'. Sonraki türler eklenirken bu kısıt genişler.
  constraint persona_blocks_type_chk       check (type in ('baglanti')),
  -- link_only / on_request alanlardaki gibi sunucu ucu hazır olunca açılır.
  constraint persona_blocks_visibility_chk check (visibility in ('public', 'private')),
  constraint persona_blocks_content_chk    check (jsonb_typeof(content) = 'object'
                                                  and pg_column_size(content) <= 8192)
);

create index if not exists persona_blocks_persona_sira_idx
  on public.persona_blocks (persona_id, sort_order);

comment on table public.persona_blocks is
  'Profil (persona) basina kullanicinin ekledigi bloklar. Yazma yalniz persona_block_* RPC lari ile.';

alter table public.persona_blocks enable row level security;

drop policy if exists "kendi bloklarini gorur" on public.persona_blocks;
create policy "kendi bloklarini gorur" on public.persona_blocks
  for select to authenticated
  using (profile_id = public.my_profile_id());

-- Doğrudan yazma kapalı: politika yok + yetki geri alınıyor (iki kat).
revoke all on table public.persona_blocks from public, anon;
revoke insert, update, delete, truncate on table public.persona_blocks from authenticated;
grant select on table public.persona_blocks to authenticated;

-- ---------------------------------------------------------------------------
-- 3) İçerik doğrulama (tür başına beyaz liste)
-- ---------------------------------------------------------------------------
-- Dönen değer: {ok:true, icerik:<normalize edilmiş jsonb>} ya da {ok:false, hata}.
-- Bilinmeyen anahtar reddedilir; böylece kart yanıtına beklenmedik veri sızmaz.
create or replace function public.persona_blok_icerik(p_type text, p_content jsonb)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  k text; v_url text; v_baslik text; v_aciklama text; v_duzen text; v_gorsel text;
begin
  if p_content is null or jsonb_typeof(p_content) <> 'object' then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_veri');
  end if;

  if p_type = 'baglanti' then
    for k in select jsonb_object_keys(p_content) loop
      if not (k = any (array['url','title','description','layout','image_url'])) then
        return jsonb_build_object('ok', false, 'hata', 'izinsiz_alan', 'alan', k);
      end if;
    end loop;

    v_url := btrim(coalesce(p_content->>'url', ''));
    -- Yalnız http/https; boşluk ve kontrol karakteri yok. İstemcideki
    -- safeUrl ile aynı kural (bulgu Y-5'in sunucu tarafı).
    if v_url !~* '^https?://[^\s<>"]+$' or length(v_url) > 2048 then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_adres');
    end if;

    v_baslik := nullif(btrim(coalesce(p_content->>'title', '')), '');
    if v_baslik is null or length(v_baslik) > 80 then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_baslik');
    end if;

    v_aciklama := nullif(btrim(coalesce(p_content->>'description', '')), '');
    if v_aciklama is not null and length(v_aciklama) > 140 then
      return jsonb_build_object('ok', false, 'hata', 'aciklama_cok_uzun');
    end if;

    v_duzen := coalesce(nullif(p_content->>'layout', ''), 'klasik');
    if v_duzen not in ('klasik', 'one_cikan') then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_duzen');
    end if;

    v_gorsel := nullif(btrim(coalesce(p_content->>'image_url', '')), '');
    -- [KONTROL-2] Görsel yalnız kendi depolamamızdan: dış adres (izleme
    -- pikseli) kabul edilmez. Proje ref'i ve kova adı canlıyla eşleşmeli.
    if v_gorsel is not null
       and v_gorsel !~ '^https://kfpnsxoxfrxepxezatsr\.supabase\.co/storage/v1/object/public/avatars/' then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_gorsel');
    end if;

    return jsonb_build_object('ok', true, 'icerik', jsonb_strip_nulls(jsonb_build_object(
      'url', v_url, 'title', v_baslik, 'description', v_aciklama,
      'layout', v_duzen, 'image_url', v_gorsel)));
  end if;

  return jsonb_build_object('ok', false, 'hata', 'gecersiz_tur');
end;
$$;

revoke all on function public.persona_blok_icerik(text, jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4) Yazma RPC'leri
-- ---------------------------------------------------------------------------

-- Ekle
create or replace function public.persona_block_add(
  p_persona_id uuid, p_type text, p_content jsonb, p_visibility text default 'public')
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_x public.personas; v_d jsonb; v_gp jsonb; v_sinir int; v_sayi int; v_id uuid; v_sira int;
begin
  v_x := public.persona_owned(p_persona_id);
  if v_x.id is null then
    return jsonb_build_object('ok', false, 'hata', 'persona_bulunamadi');
  end if;
  if coalesce(p_visibility, '') not in ('public', 'private') then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_gorunurluk');
  end if;

  v_d := public.persona_blok_icerik(p_type, p_content);
  if (v_d->>'ok')::boolean is not true then
    return v_d;
  end if;

  v_gp := public.gecerli_plan(v_x.profile_id);

  -- Öne çıkan düzen ücretli planlarda (karar: Öğrenci ve üstü).
  if v_d->'icerik'->>'layout' = 'one_cikan'
     and coalesce((v_gp->>'ucretli')::boolean, false) is not true then
    return jsonb_build_object('ok', false, 'hata', 'ucretli_ozellik', 'ozellik', 'one_cikan');
  end if;

  select pf.block_limit into v_sinir
    from public.plan_features pf
   where pf.plan = coalesce(v_gp->>'plan', 'free');
  -- Satır yoksa (tanımsız plan) ücretsiz sınırı: güvenli taraf. (SELECT INTO
  -- satır bulamazsa null atar; null burada "sınırsız" demek olurdu.)
  if not found then
    v_sinir := 15;
  end if;

  -- Aynı profile paralel eklemeyi sıraya sok (sayım yarışını önler).
  perform 1 from public.personas where id = v_x.id for update;

  select count(*), coalesce(max(sort_order), 0) into v_sayi, v_sira
    from public.persona_blocks where persona_id = v_x.id;
  if v_sinir is not null and v_sayi >= v_sinir then
    return jsonb_build_object('ok', false, 'hata', 'plan_siniri', 'sinir', v_sinir);
  end if;

  insert into public.persona_blocks (persona_id, profile_id, type, content, visibility, sort_order)
  values (v_x.id, v_x.profile_id, p_type, v_d->'icerik', p_visibility, v_sira + 10)
  returning id into v_id;

  perform public.log_event('persona.block_added', auth.uid(), 'qrtim', 'persona_block', v_id::text,
                           'success', 'info', 'user', jsonb_build_object('tur', p_type, 'persona', v_x.id));
  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;

-- Güncelle: content / visibility / enabled
create or replace function public.persona_block_update(p_block_id uuid, p_patch jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_b public.persona_blocks; v_d jsonb; k text;
begin
  select * into v_b from public.persona_blocks
   where id = p_block_id and profile_id = public.my_profile_id()
   for update;
  if v_b.id is null then
    return jsonb_build_object('ok', false, 'hata', 'blok_bulunamadi');
  end if;
  if p_patch is null or jsonb_typeof(p_patch) <> 'object' then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_veri');
  end if;
  for k in select jsonb_object_keys(p_patch) loop
    if not (k = any (array['content','visibility','enabled'])) then
      return jsonb_build_object('ok', false, 'hata', 'izinsiz_alan', 'alan', k);
    end if;
  end loop;

  if p_patch ? 'content' then
    v_d := public.persona_blok_icerik(v_b.type, p_patch->'content');
    if (v_d->>'ok')::boolean is not true then
      return v_d;
    end if;
    -- Öne çıkana GEÇİŞ ücretli plan ister. Zaten öne çıkan olan blok (plan
    -- düşmeden önce kurulmuş) başlığı/adresi düzenlenirken reddedilmez.
    if v_d->'icerik'->>'layout' = 'one_cikan'
       and coalesce(v_b.content->>'layout', 'klasik') <> 'one_cikan'
       and coalesce((public.gecerli_plan(v_b.profile_id)->>'ucretli')::boolean, false) is not true then
      return jsonb_build_object('ok', false, 'hata', 'ucretli_ozellik', 'ozellik', 'one_cikan');
    end if;
  end if;
  if p_patch ? 'visibility' and (p_patch->>'visibility') not in ('public', 'private') then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_gorunurluk');
  end if;
  if p_patch ? 'enabled' and jsonb_typeof(p_patch->'enabled') <> 'boolean' then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_veri');
  end if;

  update public.persona_blocks set
    content    = case when p_patch ? 'content' then v_d->'icerik' else content end,
    visibility = coalesce(p_patch->>'visibility', visibility),
    enabled    = coalesce((p_patch->>'enabled')::boolean, enabled),
    updated_at = now()
  where id = v_b.id;

  perform public.log_event('persona.block_updated', auth.uid(), 'qrtim', 'persona_block', v_b.id::text,
                           'success', 'info', 'user',
                           jsonb_build_object('alanlar', (select jsonb_agg(k2) from jsonb_object_keys(p_patch) k2)));
  return jsonb_build_object('ok', true);
end;
$$;

-- Sil
create or replace function public.persona_block_delete(p_block_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_id uuid;
begin
  delete from public.persona_blocks
   where id = p_block_id and profile_id = public.my_profile_id()
  returning id into v_id;
  if v_id is null then
    return jsonb_build_object('ok', false, 'hata', 'blok_bulunamadi');
  end if;
  perform public.log_event('persona.block_deleted', auth.uid(), 'qrtim', 'persona_block', v_id::text,
                           'success', 'info', 'user', '{}'::jsonb);
  return jsonb_build_object('ok', true);
end;
$$;

-- Sırala: verilen kimlik listesi o profildeki blokların TAMAMI olmalı.
create or replace function public.persona_block_reorder(p_persona_id uuid, p_ids uuid[])
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_x public.personas; v_sayi int;
begin
  v_x := public.persona_owned(p_persona_id);
  if v_x.id is null then
    return jsonb_build_object('ok', false, 'hata', 'persona_bulunamadi');
  end if;
  select count(*) into v_sayi from public.persona_blocks where persona_id = v_x.id;
  if p_ids is null or cardinality(p_ids) <> v_sayi
     or (select count(distinct i) from unnest(p_ids) i) <> v_sayi
     or exists (select 1 from unnest(p_ids) i
                 where not exists (select 1 from public.persona_blocks b
                                    where b.id = i and b.persona_id = v_x.id)) then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_sira');
  end if;

  update public.persona_blocks b
     set sort_order = s.sira * 10, updated_at = now()
    from unnest(p_ids) with ordinality as s(id, sira)
   where b.id = s.id and b.persona_id = v_x.id;

  return jsonb_build_object('ok', true);
end;
$$;

-- Başka profillere kopyala (her hedefte sona eklenir, plan sınırı hedef başına).
create or replace function public.persona_block_copy(p_block_id uuid, p_target_persona_ids uuid[])
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_b public.persona_blocks; v_hedef uuid; v_s jsonb; v_kopyalanan int := 0; v_hatalar jsonb := '[]'::jsonb;
begin
  select * into v_b from public.persona_blocks
   where id = p_block_id and profile_id = public.my_profile_id();
  if v_b.id is null then
    return jsonb_build_object('ok', false, 'hata', 'blok_bulunamadi');
  end if;
  if p_target_persona_ids is null or cardinality(p_target_persona_ids) = 0
     or cardinality(p_target_persona_ids) > 20 then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_hedef');
  end if;

  foreach v_hedef in array p_target_persona_ids loop
    if v_hedef = v_b.persona_id then continue; end if;
    -- persona_block_add sahiplik + plan sınırı + doğrulamayı yeniden yapar.
    v_s := public.persona_block_add(v_hedef, v_b.type, v_b.content, v_b.visibility);
    if (v_s->>'ok')::boolean then
      v_kopyalanan := v_kopyalanan + 1;
    else
      v_hatalar := v_hatalar || jsonb_build_object('persona', v_hedef, 'hata', v_s->>'hata');
    end if;
  end loop;

  return jsonb_build_object('ok', true, 'kopyalanan', v_kopyalanan, 'hatalar', v_hatalar);
end;
$$;

revoke all on function public.persona_block_add(uuid, text, jsonb, text)   from public, anon;
revoke all on function public.persona_block_update(uuid, jsonb)            from public, anon;
revoke all on function public.persona_block_delete(uuid)                   from public, anon;
revoke all on function public.persona_block_reorder(uuid, uuid[])          from public, anon;
revoke all on function public.persona_block_copy(uuid, uuid[])             from public, anon;
grant execute on function public.persona_block_add(uuid, text, jsonb, text) to authenticated;
grant execute on function public.persona_block_update(uuid, jsonb)          to authenticated;
grant execute on function public.persona_block_delete(uuid)                 to authenticated;
grant execute on function public.persona_block_reorder(uuid, uuid[])        to authenticated;
grant execute on function public.persona_block_copy(uuid, uuid[])           to authenticated;

-- ---------------------------------------------------------------------------
-- 5) Panel okuması: persona_editor'a 'bloklar' (sarmalayıcı kalıbı)
-- ---------------------------------------------------------------------------
-- Gövdeye dokunulmuyor; adı değişiyor (build_public_card ile aynı kalıp).
do $tasi$
begin
  if to_regprocedure('public.persona_editor_temel(uuid)') is null then
    alter function public.persona_editor(uuid) rename to persona_editor_temel;
  end if;
end $tasi$;

revoke all on function public.persona_editor_temel(uuid) from public, anon, authenticated;

create or replace function public.persona_editor(p_persona_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v jsonb; v_gp jsonb; v_sinir int;
begin
  v := public.persona_editor_temel(p_persona_id);
  if v is null or (v->>'ok')::boolean is not true then
    return v;
  end if;

  -- Panel sınırı yalnız GÖSTERİR; uygulayan persona_block_add.
  v_gp := public.gecerli_plan(public.my_profile_id());
  select pf.block_limit into v_sinir
    from public.plan_features pf where pf.plan = coalesce(v_gp->>'plan', 'free');
  if not found then
    v_sinir := 15;
  end if;

  return v || jsonb_build_object(
    'blok_sinir', v_sinir,
    'one_cikan_acik', coalesce((v_gp->>'ucretli')::boolean, false),
    'bloklar', (
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', b.id, 'type', b.type, 'content', b.content,
             'visibility', b.visibility, 'enabled', b.enabled, 'sort_order', b.sort_order)
           order by b.sort_order, b.created_at), '[]'::jsonb)
      from public.persona_blocks b
     where b.persona_id = p_persona_id and b.profile_id = public.my_profile_id()));
end;
$$;

revoke all on function public.persona_editor(uuid) from public, anon;
grant execute on function public.persona_editor(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 6) Herkese açık kart: sarmalayıcıya 'bloklar'
-- ---------------------------------------------------------------------------
-- Yalnız açık (enabled) ve herkese açık (public) bloklar; içerik zaten
-- beyaz listeden geçtiği için olduğu gibi döner.
create or replace function public.build_public_card(p_profile_id uuid, p_persona_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v_kart jsonb; v_gorunum text; v_bloklar jsonb;
begin
  v_kart := public.build_public_card_temel(p_profile_id, p_persona_id);
  if v_kart is null then
    return null;
  end if;

  select pe.social_layout into v_gorunum
    from public.personas pe where pe.id = p_persona_id;

  -- Duraklatılmış kart: bugünkü davranış aynen (yalnız social_layout eklenir),
  -- bloklar dönmez.
  if coalesce((v_kart->>'paused')::boolean, false) then
    return v_kart || jsonb_build_object('social_layout', coalesce(v_gorunum, 'kutu'));
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'type', b.type, 'content', b.content)
                            order by b.sort_order, b.created_at), '[]'::jsonb)
    into v_bloklar
    from public.persona_blocks b
   where b.persona_id = p_persona_id and b.profile_id = p_profile_id
     and b.enabled and b.visibility = 'public';

  return v_kart || jsonb_build_object('social_layout', coalesce(v_gorunum, 'kutu'),
                                      'bloklar', v_bloklar);
end;
$$;

revoke all on function public.build_public_card(uuid, uuid) from public, anon, authenticated;
grant execute on function public.build_public_card(uuid, uuid) to service_role;

-- ---------------------------------------------------------------------------
-- 7) Doğrulama (yayın sonrası, yalnız SAYI döndürür; ROLLBACK ile biter)
-- ---------------------------------------------------------------------------
-- begin;
--   set local role anon;
--   select count(*) from public.persona_blocks;            -- beklenen: yetki hatası
-- rollback;
-- begin;
--   set local role authenticated;
--   select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-0000000000aa","role":"authenticated"}', true);
--   select count(*) from public.persona_blocks;            -- beklenen: 0 (yabancı kullanıcı)
--   insert into public.persona_blocks (persona_id, profile_id, type) values (gen_random_uuid(), gen_random_uuid(), 'baglanti'); -- beklenen: yetki hatası
-- rollback;

-- ############################################################################
-- YAYIN 24 — 20261129120000_persona_bloklari_2.sql
-- ############################################################################
-- ============================================================================
-- TASLAK — DEMO, UYGULANMADI. QRtım P0 · Adım 2: kalan blok türleri.
-- ============================================================================
--
-- Önkoşul: 20261128120000_persona_bloklari.sql (Adım 1).
-- Hazırlayan: Claude (29.11.2026), inceleme için.
--
-- Yeni türler: buton, baslik, metin, ayrac, video, galeri, konum, koleksiyon.
--
-- Paket kararları (Burak, paket kararı belgesi, Model C):
--   * Buton, Başlık, Metin, Ayraç, Konum: ücretsiz (15 temel blok içinde).
--   * Video: ücretsizde HESAP başına 1, ücretlide sınırsız.
--   * Galeri: ücretsizde HESAP başına 1 galeri × en fazla 3 görsel;
--     ücretlide galeri sayısı sınırsız, galeri başına 12 görsel.
--     (Burak, 29.11: ücretsiz hesap 2 profil açabildiği için hak hesap
--     başına sayılır; ikinci şirket profilinde galeri/video isteyene üst
--     paket önerilir.)
--   * Koleksiyon: ücretli. Plan düşerse mevcut koleksiyon ve içindeki
--     bağlantılar kalır; yenisi açılamaz (öne çıkan bağlantıyla aynı ilke).
--   * Konum: ayrıntı düzeyini kullanıcı seçer. "Yalnız ilçe ve şehir"
--     seçiliyse açık adres herkese açık karta HİÇ gönderilmez (yalnız
--     panelde durur).
--
-- Plan kuralları tek yerde: persona_blok_kurallari(ucretli). Ekleme,
-- güncelleme ve panel okuması bu fonksiyondan okur.

-- ---------------------------------------------------------------------------
-- 1) Tablo: yeni türler + koleksiyon bağı
-- ---------------------------------------------------------------------------
alter table public.persona_blocks drop constraint if exists persona_blocks_type_chk;
alter table public.persona_blocks add constraint persona_blocks_type_chk
  check (type in ('baglanti','buton','baslik','metin','ayrac','video','galeri','konum','koleksiyon'));

-- Bağlantı bir koleksiyonun içinde olabilir. Ebeveyn AYNI profilde olmalı:
-- bileşik anahtar bunu veritabanı düzeyinde garanti eder. Koleksiyon
-- silinince içindekiler silinmez, üst düzeye çıkar (yalnız parent_id null).
alter table public.persona_blocks add column if not exists parent_id uuid;

do $kisit$
begin
  if not exists (select 1 from pg_constraint where conname = 'persona_blocks_id_persona_uq') then
    alter table public.persona_blocks
      add constraint persona_blocks_id_persona_uq unique (id, persona_id);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'persona_blocks_parent_fk') then
    alter table public.persona_blocks
      add constraint persona_blocks_parent_fk
      foreign key (parent_id, persona_id) references public.persona_blocks(id, persona_id)
      on delete set null (parent_id);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'persona_blocks_parent_self_chk') then
    alter table public.persona_blocks
      add constraint persona_blocks_parent_self_chk check (parent_id is null or parent_id <> id);
  end if;
end $kisit$;

-- Galeri 12 görsel taşıyabilir; 8 KB yetmez. Tavan 16 KB.
alter table public.persona_blocks drop constraint if exists persona_blocks_content_chk;
alter table public.persona_blocks add constraint persona_blocks_content_chk
  check (jsonb_typeof(content) = 'object' and pg_column_size(content) <= 16384);

-- ---------------------------------------------------------------------------
-- 2) Plan kuralları (tek kaynak)
-- ---------------------------------------------------------------------------
-- null = sınırsız.
create or replace function public.persona_blok_kurallari(p_ucretli boolean)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select case when coalesce(p_ucretli, false) then jsonb_build_object(
           'ucretli', true,  'one_cikan', true,  'koleksiyon', true,
           'video_sinir', null, 'galeri_sinir', null, 'galeri_gorsel_sinir', 12)
         else jsonb_build_object(
           'ucretli', false, 'one_cikan', false, 'koleksiyon', false,
           'video_sinir', 1,    'galeri_sinir', 1,    'galeri_gorsel_sinir', 3)
         end;
$$;
revoke all on function public.persona_blok_kurallari(boolean) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3) Ortak doğrulayıcılar
-- ---------------------------------------------------------------------------
create or replace function public.persona_blok_metin(p_deger text, p_en_az int, p_en_fazla int)
returns text
language sql
immutable
set search_path = ''
as $$
  -- Kırpılmış metin; kural dışıysa null. Kontrol karakteri (satır sonu ve
  -- sekme hariç) kabul edilmez.
  select case
    when p_deger is null then (case when p_en_az = 0 then '' end)
    when btrim(p_deger) ~ '[\x01-\x08\x0B\x0C\x0E-\x1F\x7F]' then null
    when length(btrim(p_deger)) between p_en_az and p_en_fazla then btrim(p_deger)
  end;
$$;
revoke all on function public.persona_blok_metin(text, int, int) from public, anon, authenticated;

create or replace function public.persona_blok_gorsel_mi(p_url text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  -- [KONTROL-2] Yalnız kendi depolamamız (Adım 1 ile aynı kural).
  select p_url ~ '^https://kfpnsxoxfrxepxezatsr\.supabase\.co/storage/v1/object/public/avatars/[A-Za-z0-9._/-]+$'
     and p_url !~ '\.\.|//[^/]*//' and p_url !~ '/avatars/.*//'  -- yol kaçışı yok
     and length(p_url) <= 512;
$$;
revoke all on function public.persona_blok_gorsel_mi(text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4) İçerik doğrulama: tüm türler (Adım 1'deki baglanti kuralı aynen)
-- ---------------------------------------------------------------------------
create or replace function public.persona_blok_icerik(p_type text, p_content jsonb)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  k text; v_izinli text[]; v_url text; v_baslik text; v_aciklama text; v_duzen text; v_gorsel text;
  v_eylem text; v_deger text; v_rakam text; v_saglayici text; v_vid text; v_m text[];
  v_gorseller jsonb := '[]'::jsonb; g jsonb; v_alt text; v_ilce text; v_il text; v_adres text; v_ayrinti text;
begin
  if p_content is null or jsonb_typeof(p_content) <> 'object' then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_veri');
  end if;

  v_izinli := case p_type
    when 'baglanti'   then array['url','title','description','layout','image_url']
    when 'buton'      then array['action','value','label']
    when 'baslik'     then array['text']
    when 'metin'      then array['text']
    when 'ayrac'      then array['style']
    when 'video'      then array['url','title']
    when 'galeri'     then array['title','images']
    when 'konum'      then array['name','district','city','address','precision']
    when 'koleksiyon' then array['title','description']
  end;
  if v_izinli is null then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_tur');
  end if;
  for k in select jsonb_object_keys(p_content) loop
    if not (k = any (v_izinli)) then
      return jsonb_build_object('ok', false, 'hata', 'izinsiz_alan', 'alan', k);
    end if;
  end loop;

  -- ------------------------------------------------------------ baglanti
  if p_type = 'baglanti' then
    v_url := btrim(coalesce(p_content->>'url', ''));
    if v_url !~* '^https?://[^\s<>"]+$' or length(v_url) > 2048 then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_adres');
    end if;
    v_baslik := nullif(btrim(coalesce(p_content->>'title', '')), '');
    if v_baslik is null or length(v_baslik) > 80 then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_baslik');
    end if;
    v_aciklama := nullif(btrim(coalesce(p_content->>'description', '')), '');
    if v_aciklama is not null and length(v_aciklama) > 140 then
      return jsonb_build_object('ok', false, 'hata', 'aciklama_cok_uzun');
    end if;
    v_duzen := coalesce(nullif(p_content->>'layout', ''), 'klasik');
    if v_duzen not in ('klasik', 'one_cikan') then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_duzen');
    end if;
    v_gorsel := nullif(btrim(coalesce(p_content->>'image_url', '')), '');
    if v_gorsel is not null and not public.persona_blok_gorsel_mi(v_gorsel) then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_gorsel');
    end if;
    return jsonb_build_object('ok', true, 'icerik', jsonb_strip_nulls(jsonb_build_object(
      'url', v_url, 'title', v_baslik, 'description', v_aciklama, 'layout', v_duzen, 'image_url', v_gorsel)));
  end if;

  -- ------------------------------------------------------------ buton
  -- Kartta tek dokunuşla eylem: WhatsApp, arama, e-posta ya da web adresi.
  if p_type = 'buton' then
    v_eylem := p_content->>'action';
    v_deger := btrim(coalesce(p_content->>'value', ''));
    v_baslik := public.persona_blok_metin(p_content->>'label', 1, 40);
    if v_baslik is null then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_etiket');
    end if;
    if v_eylem in ('whatsapp', 'tel') then
      v_rakam := regexp_replace(v_deger, '[\s().-]', '', 'g');
      if v_rakam !~ '^\+?[0-9]{7,15}$' then
        return jsonb_build_object('ok', false, 'hata', 'gecersiz_telefon');
      end if;
      v_deger := v_rakam;
    elsif v_eylem = 'email' then
      if v_deger !~ '^[^@\s<>"(),;:]+@[^@\s<>"(),;:]+\.[^@\s<>"(),;:]+$' or length(v_deger) > 254 then
        return jsonb_build_object('ok', false, 'hata', 'gecersiz_eposta');
      end if;
    elsif v_eylem = 'url' then
      if v_deger !~* '^https?://[^\s<>"]+$' or length(v_deger) > 2048 then
        return jsonb_build_object('ok', false, 'hata', 'gecersiz_adres');
      end if;
    else
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_eylem');
    end if;
    return jsonb_build_object('ok', true, 'icerik',
      jsonb_build_object('action', v_eylem, 'value', v_deger, 'label', v_baslik));
  end if;

  -- ------------------------------------------------------------ baslik / metin
  if p_type = 'baslik' then
    v_baslik := public.persona_blok_metin(p_content->>'text', 1, 80);
    if v_baslik is null or v_baslik ~ '[\r\n]' then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_baslik');
    end if;
    return jsonb_build_object('ok', true, 'icerik', jsonb_build_object('text', v_baslik));
  end if;
  if p_type = 'metin' then
    v_aciklama := public.persona_blok_metin(p_content->>'text', 1, 1000);
    if v_aciklama is null then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_metin');
    end if;
    -- Düz metin: kart bunu metin olarak basar, HTML yorumlanmaz.
    return jsonb_build_object('ok', true, 'icerik', jsonb_build_object('text', v_aciklama));
  end if;

  -- ------------------------------------------------------------ ayrac
  if p_type = 'ayrac' then
    v_duzen := coalesce(nullif(p_content->>'style', ''), 'cizgi');
    if v_duzen not in ('cizgi', 'bosluk') then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_duzen');
    end if;
    return jsonb_build_object('ok', true, 'icerik', jsonb_build_object('style', v_duzen));
  end if;

  -- ------------------------------------------------------------ video
  -- Yalnız YouTube ve Vimeo. Ham adres SAKLANMAZ: sağlayıcı + kimlik saklanır,
  -- kart oynatıcı adresini kendisi kurar (youtube-nocookie / player.vimeo).
  if p_type = 'video' then
    v_url := btrim(coalesce(p_content->>'url', ''));
    if length(v_url) > 300 then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_video');
    end if;
    v_m := regexp_match(v_url,
      '^https://(?:www\.|m\.)?(?:youtube\.com/(?:watch\?(?:.*&)?v=|shorts/|embed/|live/)|youtu\.be/)([A-Za-z0-9_-]{11})(?:[?&#/].*)?$');
    if v_m is not null then
      v_saglayici := 'youtube'; v_vid := v_m[1];
    else
      v_m := regexp_match(v_url, '^https://(?:www\.|player\.)?vimeo\.com/(?:video/)?([0-9]{6,12})(?:[?#/].*)?$');
      if v_m is not null then
        v_saglayici := 'vimeo'; v_vid := v_m[1];
      end if;
    end if;
    if v_saglayici is null then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_video');
    end if;
    v_baslik := nullif(public.persona_blok_metin(p_content->>'title', 0, 80), '');
    if p_content ? 'title' and public.persona_blok_metin(p_content->>'title', 0, 80) is null then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_baslik');
    end if;
    return jsonb_build_object('ok', true, 'icerik', jsonb_strip_nulls(jsonb_build_object(
      'provider', v_saglayici, 'video_id', v_vid, 'title', v_baslik,
      -- Panelde düzenlerken geri göstermek için kanonik adres (kullanıcı
      -- girdisi değil, kimlikten kurulur).
      'url', case v_saglayici when 'youtube' then 'https://www.youtube.com/watch?v=' || v_vid
                              else 'https://vimeo.com/' || v_vid end)));
  end if;

  -- ------------------------------------------------------------ galeri
  -- Görsel sayısının PLAN sınırı ekleme/güncellemede; burada mutlak tavan 12.
  if p_type = 'galeri' then
    if jsonb_typeof(p_content->'images') <> 'array'
       or jsonb_array_length(p_content->'images') not between 1 and 12 then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_galeri');
    end if;
    for g in select value from jsonb_array_elements(p_content->'images') loop
      if jsonb_typeof(g) <> 'object'
         or exists (select 1 from jsonb_object_keys(g) x where x not in ('url', 'alt')) then
        return jsonb_build_object('ok', false, 'hata', 'gecersiz_galeri');
      end if;
      v_gorsel := btrim(coalesce(g->>'url', ''));
      if not public.persona_blok_gorsel_mi(v_gorsel) then
        return jsonb_build_object('ok', false, 'hata', 'gecersiz_gorsel');
      end if;
      v_alt := public.persona_blok_metin(g->>'alt', 0, 120);
      if v_alt is null then
        return jsonb_build_object('ok', false, 'hata', 'gecersiz_galeri');
      end if;
      v_gorseller := v_gorseller || jsonb_strip_nulls(jsonb_build_object('url', v_gorsel, 'alt', nullif(v_alt, '')));
    end loop;
    v_baslik := public.persona_blok_metin(p_content->>'title', 0, 80);
    if v_baslik is null then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_baslik');
    end if;
    return jsonb_build_object('ok', true, 'icerik', jsonb_strip_nulls(jsonb_build_object(
      'title', nullif(v_baslik, ''), 'images', v_gorseller)));
  end if;

  -- ------------------------------------------------------------ konum
  -- precision: 'ilce' (varsayılan: yalnız ilçe + şehir kartta) | 'tam'.
  if p_type = 'konum' then
    v_baslik := public.persona_blok_metin(p_content->>'name', 1, 80);
    v_ilce := public.persona_blok_metin(p_content->>'district', 0, 60);
    v_il := public.persona_blok_metin(p_content->>'city', 1, 60);
    v_adres := public.persona_blok_metin(p_content->>'address', 0, 200);
    v_ayrinti := coalesce(nullif(p_content->>'precision', ''), 'ilce');
    if v_baslik is null then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_baslik');
    end if;
    if v_il is null or v_ilce is null then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_konum');
    end if;
    if v_adres is null or v_ayrinti not in ('ilce', 'tam') then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_konum');
    end if;
    if v_ayrinti = 'tam' and v_adres = '' then
      return jsonb_build_object('ok', false, 'hata', 'adres_gerekli');
    end if;
    return jsonb_build_object('ok', true, 'icerik', jsonb_strip_nulls(jsonb_build_object(
      'name', v_baslik, 'district', nullif(v_ilce, ''), 'city', v_il,
      'address', nullif(v_adres, ''), 'precision', v_ayrinti)));
  end if;

  -- ------------------------------------------------------------ koleksiyon
  if p_type = 'koleksiyon' then
    v_baslik := public.persona_blok_metin(p_content->>'title', 1, 80);
    v_aciklama := public.persona_blok_metin(p_content->>'description', 0, 140);
    if v_baslik is null then
      return jsonb_build_object('ok', false, 'hata', 'gecersiz_baslik');
    end if;
    if v_aciklama is null then
      return jsonb_build_object('ok', false, 'hata', 'aciklama_cok_uzun');
    end if;
    return jsonb_build_object('ok', true, 'icerik', jsonb_strip_nulls(jsonb_build_object(
      'title', v_baslik, 'description', nullif(v_aciklama, ''))));
  end if;

  return jsonb_build_object('ok', false, 'hata', 'gecersiz_tur');
end;
$$;

revoke all on function public.persona_blok_icerik(text, jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 5) Plan denetimi (ekleme ve güncellemede ortak)
-- ---------------------------------------------------------------------------
-- Video ve galeri sayısı HESAP (profile_id) başına sayılır: kullanıcının
-- bütün profillerindeki toplam.
-- p_eski: güncellemede bloğun mevcut hâli (eklemede null). Plan düşmüş
-- kullanıcının mevcut içeriği korunur: yalnız YENİ hak kullanımı denetlenir.
create or replace function public.persona_blok_plan_denetle(
  p_persona_id uuid, p_type text, p_icerik jsonb, p_kurallar jsonb, p_eski public.persona_blocks)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare v_sayi int; v_sinir int; v_gorsel int; v_eski_gorsel int; v_hesap uuid;
begin
  select profile_id into v_hesap from public.personas where id = p_persona_id;

  -- Öne çıkan bağlantı
  if p_type = 'baglanti' and p_icerik->>'layout' = 'one_cikan'
     and (p_kurallar->>'one_cikan')::boolean is not true
     and coalesce(p_eski.content->>'layout', 'klasik') <> 'one_cikan' then
    return jsonb_build_object('ok', false, 'hata', 'ucretli_ozellik', 'ozellik', 'one_cikan');
  end if;

  -- Koleksiyon: yalnız YENİ koleksiyon ücretli plan ister.
  if p_type = 'koleksiyon' and p_eski.id is null
     and (p_kurallar->>'koleksiyon')::boolean is not true then
    return jsonb_build_object('ok', false, 'hata', 'ucretli_ozellik', 'ozellik', 'koleksiyon');
  end if;

  -- Video sayısı (hesap başına)
  if p_type = 'video' and p_eski.id is null then
    v_sinir := (p_kurallar->>'video_sinir')::int;
    if v_sinir is not null then
      select count(*) into v_sayi from public.persona_blocks
       where profile_id = v_hesap and type = 'video';
      if v_sayi >= v_sinir then
        return jsonb_build_object('ok', false, 'hata', 'tur_siniri', 'tur', 'video', 'sinir', v_sinir, 'kapsam', 'hesap');
      end if;
    end if;
  end if;

  if p_type = 'galeri' then
    -- Galeri sayısı (hesap başına)
    if p_eski.id is null then
      v_sinir := (p_kurallar->>'galeri_sinir')::int;
      if v_sinir is not null then
        select count(*) into v_sayi from public.persona_blocks
         where profile_id = v_hesap and type = 'galeri';
        if v_sayi >= v_sinir then
          return jsonb_build_object('ok', false, 'hata', 'tur_siniri', 'tur', 'galeri', 'sinir', v_sinir, 'kapsam', 'hesap');
        end if;
      end if;
    end if;
    -- Galeri başına görsel. Plan düşmüşse mevcut görsel sayısını aşmadıkça
    -- düzenleme serbest (görsel silinmeye zorlanmaz).
    v_sinir := (p_kurallar->>'galeri_gorsel_sinir')::int;
    v_gorsel := jsonb_array_length(p_icerik->'images');
    v_eski_gorsel := coalesce(jsonb_array_length(p_eski.content->'images'), 0);
    if v_gorsel > v_sinir and v_gorsel > v_eski_gorsel then
      return jsonb_build_object('ok', false, 'hata', 'gorsel_siniri', 'sinir', v_sinir);
    end if;
  end if;

  return jsonb_build_object('ok', true);
end;
$$;
revoke all on function public.persona_blok_plan_denetle(uuid, text, jsonb, jsonb, public.persona_blocks)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 6) Ekle (Adım 1'in yerine; imza aynı)
-- ---------------------------------------------------------------------------
create or replace function public.persona_block_add(
  p_persona_id uuid, p_type text, p_content jsonb, p_visibility text default 'public')
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_x public.personas; v_d jsonb; v_gp jsonb; v_k jsonb; v_p jsonb; v_sinir int; v_sayi int;
        v_id uuid; v_sira int; v_bos public.persona_blocks;
begin
  v_x := public.persona_owned(p_persona_id);
  if v_x.id is null then
    return jsonb_build_object('ok', false, 'hata', 'persona_bulunamadi');
  end if;
  if coalesce(p_visibility, '') not in ('public', 'private') then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_gorunurluk');
  end if;

  v_d := public.persona_blok_icerik(p_type, p_content);
  if (v_d->>'ok')::boolean is not true then
    return v_d;
  end if;

  v_gp := public.gecerli_plan(v_x.profile_id);
  v_k := public.persona_blok_kurallari((v_gp->>'ucretli')::boolean);

  select pf.block_limit into v_sinir
    from public.plan_features pf where pf.plan = coalesce(v_gp->>'plan', 'free');
  if not found then
    v_sinir := 15;
  end if;

  -- Aynı HESABA paralel eklemeyi sıraya sok: profil başına blok sayısı ve
  -- hesap başına video/galeri sayımı yarışa girmesin.
  perform pg_advisory_xact_lock(hashtextextended('persona_blocks:' || v_x.profile_id::text, 0));

  v_p := public.persona_blok_plan_denetle(v_x.id, p_type, v_d->'icerik', v_k, v_bos);
  if (v_p->>'ok')::boolean is not true then
    return v_p;
  end if;

  select count(*), coalesce(max(sort_order), 0) into v_sayi, v_sira
    from public.persona_blocks where persona_id = v_x.id;
  if v_sinir is not null and v_sayi >= v_sinir then
    return jsonb_build_object('ok', false, 'hata', 'plan_siniri', 'sinir', v_sinir);
  end if;

  insert into public.persona_blocks (persona_id, profile_id, type, content, visibility, sort_order)
  values (v_x.id, v_x.profile_id, p_type, v_d->'icerik', p_visibility, v_sira + 10)
  returning id into v_id;

  perform public.log_event('persona.block_added', auth.uid(), 'qrtim', 'persona_block', v_id::text,
                           'success', 'info', 'user', jsonb_build_object('tur', p_type, 'persona', v_x.id));
  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;

-- ---------------------------------------------------------------------------
-- 7) Güncelle: content / visibility / enabled / parent_id
-- ---------------------------------------------------------------------------
create or replace function public.persona_block_update(p_block_id uuid, p_patch jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_b public.persona_blocks; v_d jsonb; v_p jsonb; k text; v_ebeveyn uuid; v_eb_tur text;
begin
  select * into v_b from public.persona_blocks
   where id = p_block_id and profile_id = public.my_profile_id()
   for update;
  if v_b.id is null then
    return jsonb_build_object('ok', false, 'hata', 'blok_bulunamadi');
  end if;
  if p_patch is null or jsonb_typeof(p_patch) <> 'object' then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_veri');
  end if;
  for k in select jsonb_object_keys(p_patch) loop
    if not (k = any (array['content','visibility','enabled','parent_id'])) then
      return jsonb_build_object('ok', false, 'hata', 'izinsiz_alan', 'alan', k);
    end if;
  end loop;

  if p_patch ? 'content' then
    v_d := public.persona_blok_icerik(v_b.type, p_patch->'content');
    if (v_d->>'ok')::boolean is not true then
      return v_d;
    end if;
    v_p := public.persona_blok_plan_denetle(v_b.persona_id, v_b.type, v_d->'icerik',
             public.persona_blok_kurallari((public.gecerli_plan(v_b.profile_id)->>'ucretli')::boolean), v_b);
    if (v_p->>'ok')::boolean is not true then
      return v_p;
    end if;
  end if;
  if p_patch ? 'visibility' and (p_patch->>'visibility') not in ('public', 'private') then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_gorunurluk');
  end if;
  if p_patch ? 'enabled' and jsonb_typeof(p_patch->'enabled') <> 'boolean' then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_veri');
  end if;

  -- Koleksiyona al / çıkar: yalnız bağlantı, yalnız aynı profildeki bir
  -- koleksiyona. (Aynı profil kuralını bileşik yabancı anahtar da korur.)
  if p_patch ? 'parent_id' then
    if jsonb_typeof(p_patch->'parent_id') = 'null' then
      v_ebeveyn := null;
    else
      if v_b.type <> 'baglanti' or jsonb_typeof(p_patch->'parent_id') <> 'string'
         or (p_patch->>'parent_id') !~ '^[0-9a-fA-F-]{36}$' then
        return jsonb_build_object('ok', false, 'hata', 'gecersiz_koleksiyon');
      end if;
      v_ebeveyn := (p_patch->>'parent_id')::uuid;
      select type into v_eb_tur from public.persona_blocks
       where id = v_ebeveyn and persona_id = v_b.persona_id;
      if v_eb_tur is distinct from 'koleksiyon' then
        return jsonb_build_object('ok', false, 'hata', 'gecersiz_koleksiyon');
      end if;
    end if;
  end if;

  update public.persona_blocks set
    content    = case when p_patch ? 'content' then v_d->'icerik' else content end,
    visibility = coalesce(p_patch->>'visibility', visibility),
    enabled    = coalesce((p_patch->>'enabled')::boolean, enabled),
    parent_id  = case when p_patch ? 'parent_id' then v_ebeveyn else parent_id end,
    updated_at = now()
  where id = v_b.id;

  perform public.log_event('persona.block_updated', auth.uid(), 'qrtim', 'persona_block', v_b.id::text,
                           'success', 'info', 'user',
                           jsonb_build_object('alanlar', (select jsonb_agg(k2) from jsonb_object_keys(p_patch) k2)));
  return jsonb_build_object('ok', true);
end;
$$;

revoke all on function public.persona_block_add(uuid, text, jsonb, text) from public, anon;
revoke all on function public.persona_block_update(uuid, jsonb)          from public, anon;
grant execute on function public.persona_block_add(uuid, text, jsonb, text) to authenticated;
grant execute on function public.persona_block_update(uuid, jsonb)          to authenticated;

-- Kopyala: hata ayrıntısı (tür, sınır) da dönsün; panel nedenini söylesin.
-- Koleksiyon bağı kopyalanmaz (hedef profilde o koleksiyon yok).
create or replace function public.persona_block_copy(p_block_id uuid, p_target_persona_ids uuid[])
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_b public.persona_blocks; v_hedef uuid; v_s jsonb; v_kopyalanan int := 0; v_hatalar jsonb := '[]'::jsonb;
begin
  select * into v_b from public.persona_blocks
   where id = p_block_id and profile_id = public.my_profile_id();
  if v_b.id is null then
    return jsonb_build_object('ok', false, 'hata', 'blok_bulunamadi');
  end if;
  if p_target_persona_ids is null or cardinality(p_target_persona_ids) = 0
     or cardinality(p_target_persona_ids) > 20 then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_hedef');
  end if;

  foreach v_hedef in array p_target_persona_ids loop
    if v_hedef = v_b.persona_id then continue; end if;
    v_s := public.persona_block_add(v_hedef, v_b.type, v_b.content, v_b.visibility);
    if (v_s->>'ok')::boolean then
      v_kopyalanan := v_kopyalanan + 1;
    else
      v_hatalar := v_hatalar || ((v_s - 'ok') || jsonb_build_object('persona', v_hedef));
    end if;
  end loop;

  return jsonb_build_object('ok', true, 'kopyalanan', v_kopyalanan, 'hatalar', v_hatalar);
end;
$$;
revoke all on function public.persona_block_copy(uuid, uuid[]) from public, anon;
grant execute on function public.persona_block_copy(uuid, uuid[]) to authenticated;

-- ---------------------------------------------------------------------------
-- 8) Panel okuması: parent_id + kurallar
-- ---------------------------------------------------------------------------
create or replace function public.persona_editor(p_persona_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v jsonb; v_gp jsonb; v_sinir int; v_k jsonb;
begin
  v := public.persona_editor_temel(p_persona_id);
  if v is null or (v->>'ok')::boolean is not true then
    return v;
  end if;

  -- Panel sınırları yalnız GÖSTERİR; uygulayan persona_block_add/update.
  v_gp := public.gecerli_plan(public.my_profile_id());
  v_k := public.persona_blok_kurallari((v_gp->>'ucretli')::boolean);
  select pf.block_limit into v_sinir
    from public.plan_features pf where pf.plan = coalesce(v_gp->>'plan', 'free');
  if not found then
    v_sinir := 15;
  end if;

  return v || jsonb_build_object(
    'blok_sinir', v_sinir,
    'one_cikan_acik', (v_k->>'one_cikan')::boolean,
    'blok_kurallari', v_k,
    -- Hesap başına sayılan haklar (bütün profiller): panel yükseltme önerisi için.
    'hesap_sayilari', (select jsonb_build_object(
        'video', count(*) filter (where b.type = 'video'),
        'galeri', count(*) filter (where b.type = 'galeri'))
      from public.persona_blocks b where b.profile_id = public.my_profile_id()),
    'bloklar', (
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', b.id, 'type', b.type, 'content', b.content, 'parent_id', b.parent_id,
             'visibility', b.visibility, 'enabled', b.enabled, 'sort_order', b.sort_order)
           order by b.sort_order, b.created_at), '[]'::jsonb)
      from public.persona_blocks b
     where b.persona_id = p_persona_id and b.profile_id = public.my_profile_id()));
end;
$$;

revoke all on function public.persona_editor(uuid) from public, anon;
grant execute on function public.persona_editor(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 9) Herkese açık kart
-- ---------------------------------------------------------------------------
-- * Yalnız açık + herkese açık bloklar.
-- * Gizli ya da arşivlenmiş koleksiyonun içindeki bağlantılar da gönderilmez.
-- * Konum 'ilce' ise açık adres karta gönderilmez.
create or replace function public.build_public_card(p_profile_id uuid, p_persona_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v_kart jsonb; v_gorunum text; v_bloklar jsonb;
begin
  v_kart := public.build_public_card_temel(p_profile_id, p_persona_id);
  if v_kart is null then
    return null;
  end if;

  select pe.social_layout into v_gorunum
    from public.personas pe where pe.id = p_persona_id;

  if coalesce((v_kart->>'paused')::boolean, false) then
    return v_kart || jsonb_build_object('social_layout', coalesce(v_gorunum, 'kutu'));
  end if;

  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'id', b.id, 'type', b.type, 'parent_id', b.parent_id,
           'content', case when b.type = 'konum' and b.content->>'precision' = 'ilce'
                           then b.content - 'address' else b.content end))
         order by b.sort_order, b.created_at), '[]'::jsonb)
    into v_bloklar
    from public.persona_blocks b
    left join public.persona_blocks e on e.id = b.parent_id and e.persona_id = b.persona_id
   where b.persona_id = p_persona_id and b.profile_id = p_profile_id
     and b.enabled and b.visibility = 'public'
     and (b.parent_id is null or (e.enabled and e.visibility = 'public'));

  return v_kart || jsonb_build_object('social_layout', coalesce(v_gorunum, 'kutu'),
                                      'bloklar', v_bloklar);
end;
$$;

revoke all on function public.build_public_card(uuid, uuid) from public, anon, authenticated;
grant execute on function public.build_public_card(uuid, uuid) to service_role;

-- ############################################################################
-- YAYIN 25 — 20261129130000_guvenlik_b01_b02_uyelik_rizasi.sql
-- ############################################################################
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

-- ############################################################################
-- YAYIN 26 — 20261129140000_guvenlik_b05_b13_b16.sql
-- ############################################################################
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


-- ---------------------------------------------------------------------------
-- Yayın sonrası teyit (salt okunur)
-- ---------------------------------------------------------------------------
-- select has_table_privilege('authenticated', 'public.profile_fields', 'update') as alan_yazilir,     -- false
--        has_table_privilege('anon', 'public.analytics_sessions', 'insert')       as oturum_yazilir,   -- false
--        (select count(*) from pg_policies where tablename = 'profile_fields' and cmd <> 'SELECT') as yazma_politikasi; -- 0

-- ############################################################################
-- YAYIN 27 — 20261129150000_guvenlik_b10_basvuru_rpc.sql
-- ############################################################################
-- ============================================================================
-- TASLAK — DEMO, UYGULANMADI. Güvenlik: B-10 (rapor 23.11.2026)
-- ============================================================================
-- B-10 (Orta): applications tablosuna anon ve authenticated doğrudan INSERT
--   yapabiliyordu; hız sınırı ve alan uzunluğu sınırı yoktu. Herhangi bir
--   kurumun başvuru kutusu sınırsız sayıda ve boyutta kayıtla doldurulabilir.
-- 29.11.2026 depoda yeniden doğrulandı: politika "herkes basvuru gonderebilir"
--   duruyor; tek yazan istemci src/components/PublicApplicationForm.jsx.
--
-- Düzeltme: yazma yalnız submit_application RPC'si ile. Diğer kimliksiz
-- yazma yolları gibi (leave_card_contact, book_appointment) IP ve kurum
-- başına sınır, alan uzunlukları ve gizli tuzak alanı.
--   * IP başına 5 başvuru / saat
--   * Kurum başına 50 başvuru / gün
--   * Aynı e-postayla aynı kuruma bekleyen başvuru varken yenisi açılmaz
--     (yanıt yine "alındı": e-posta kayıtlı mı kâhini olmasın).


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

revoke all on function public.submit_application(uuid, text, text, text, text, text) from public;
grant execute on function public.submit_application(uuid, text, text, text, text, text) to anon, authenticated;

drop policy if exists "herkes basvuru gonderebilir" on public.applications;
revoke insert on public.applications from anon, authenticated, public;


-- Teyit (salt okunur):
-- select has_table_privilege('anon', 'public.applications', 'insert') as anon_yazar;  -- false

-- ############################################################################
-- YAYIN 28 — 20261129160000_guvenlik_b07_kisi_defteri.sql
-- ############################################################################
-- ============================================================================
-- TASLAK — DEMO, UYGULANMADI. Güvenlik: B-07 (rapor 23.11.2026)
-- ============================================================================
-- B-07 (Orta): leave_card_contact anon'a açık ve aynı e-posta/telefonla gelen
--   kaydı SİLİP yenisini yazıyordu. Saldırgan, kart sahibinin defterindeki
--   bir müşterinin e-postasıyla formu doldurup o kaydı kendi telefonu ve
--   notuyla değiştirebiliyordu (kimliksiz bütünlük kaybı).
-- 29.11.2026 depoda yeniden doğrulandı (20260921110000_kisi_defteri.sql).
--
-- Düzeltme: silme kaldırıldı; tekrar gelen bilgi yeni satır olur. Defter
-- okuması her satır için "aynı e-posta/telefonla daha önce bırakılmış kayıt
-- sayısı"nı döndürür (onceki_kayit); panel bunu işaret olarak gösterir.
--
-- Bu adımda YAPILMAYAN (karar bekliyor): kart başına günlük 20 kotanın
-- birkaç IP'den doldurulup gerçek ziyaretçinin "kart dolu" alması. Kalıcı
-- çözüm kota dolunca reddetmek yerine insan doğrulaması (ör. Cloudflare
-- Turnstile) istemek; bu dış bir hizmet ve anahtar gerektirir.


create or replace function public.leave_card_contact(
  p_code     text default null,
  p_username text default null,
  p_name     text default null,
  p_email    text default null,
  p_phone    text default null,
  p_company  text default null,
  p_note     text default null,
  p_source   text default null
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_persona uuid; v_prof uuid; v_ip text := public.request_client_ip();
  v_ad text := left(btrim(coalesce(p_name, '')), 80);
  v_eposta text := nullif(lower(btrim(coalesce(p_email, ''))), '');
  v_tel text := nullif(regexp_replace(coalesce(p_phone, ''), '[^0-9+]', '', 'g'), '');
  v_kaynak text := lower(nullif(btrim(coalesce(p_source, '')), ''));
begin
  if v_kaynak is not null and v_kaynak not in ('qr','nfc','link','direct') then
    v_kaynak := null;
  end if;

  -- Kartı çöz: kod (kalıcı kart kodu veya persona kodu) ya da kullanıcı adı.
  if p_code is not null and length(p_code) <= 40 then
    select r.profil_id, r.persona_id into v_prof, v_persona
      from public.resolve_card_code(p_code) r;
  elsif p_username is not null and length(p_username) <= 100 then
    select id into v_prof from public.profiles where username = p_username;
    if v_prof is null then
      select h.profile_id into v_prof from public.profile_username_history h
       where lower(h.username) = lower(p_username)
       order by h.changed_at desc limit 1;
    end if;
    if v_prof is not null then
      select id into v_persona from public.personas where profile_id = v_prof and is_primary;
    end if;
  end if;

  if v_prof is null then
    return jsonb_build_object('ok', false, 'hata', 'kart_bulunamadi');
  end if;

  if char_length(v_ad) < 2 then
    return jsonb_build_object('ok', false, 'hata', 'ad_gerekli');
  end if;
  if v_eposta is null and v_tel is null then
    return jsonb_build_object('ok', false, 'hata', 'iletisim_gerekli');
  end if;
  if v_eposta is not null and v_eposta !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_eposta');
  end if;

  -- Sel ve taciz koruması: aynı IP'den saatte 5, aynı karta günde 20.
  if not public.check_rate_limit('kisi:' || v_ip, 5, 3600) then
    return jsonb_build_object('ok', false, 'hata', 'cok_fazla_deneme');
  end if;
  if not public.check_rate_limit('kisi-kart:' || v_prof::text, 20, 86400) then
    return jsonb_build_object('ok', false, 'hata', 'kart_dolu');
  end if;

  -- B-07: eski kayıt SİLİNMEZ. Kimliksiz ziyaretçi, başkasının bıraktığı
  -- e-posta/telefonla gelip o kaydı kendi ad/telefon/notuyla ezemesin. Aynı
  -- iletişim bilgisi tekrar gelirse yeni satır olarak eklenir; kart sahibi
  -- panelde "daha önce de bırakıldı" işaretini görür ve kendisi birleştirir.

  insert into public.card_contacts (profile_id, persona_id, name, email, phone, company, note, source)
  values (v_prof, v_persona, v_ad, v_eposta, v_tel,
          nullif(left(btrim(coalesce(p_company, '')), 80), ''),
          nullif(left(btrim(coalesce(p_note, '')), 500), ''),
          v_kaynak);

  -- Kart sahibi kendi etkinlik geçmişinde görür.
  perform public.log_event('card.contact_left', null, 'qrtim', 'card_contact', v_prof::text,
                           'success', 'notice', 'user',
                           jsonb_build_object('kaynak', v_kaynak),
                           'service', null, null, null,
                           (select user_id from public.profiles where id = v_prof));

  return jsonb_build_object('ok', true);
end;
$fn$;

-- Kart sahibinin defteri: + onceki_kayit (dönüş tipi değiştiği için önce düşür).
drop function if exists public.my_card_contacts(timestamptz, timestamptz);
create function public.my_card_contacts(p_from timestamptz default null,
                                        p_to   timestamptz default null)
returns table (id uuid, name text, email text, phone text, company text, note text,
               source text, persona_name text, created_at timestamptz, onceki_kayit int)
language sql
stable
security definer
set search_path = ''
as $fn$
  select c.id, c.name, c.email, c.phone, c.company, c.note, c.source,
         coalesce(x.display_name, x.name), c.created_at,
         (select count(*)::int from public.card_contacts o
           where o.profile_id = c.profile_id and o.created_at < c.created_at
             and ((c.email is not null and lower(o.email) = lower(c.email))
                  or (c.phone is not null and o.phone = c.phone)))
    from public.card_contacts c
    left join public.personas x on x.id = c.persona_id
   where c.profile_id = public.my_profile_id()
     and (p_from is null or c.created_at >= date_trunc('day', p_from))
     and (p_to   is null or c.created_at <  date_trunc('day', p_to) + interval '1 day')
   order by c.created_at desc;
$fn$;

revoke all on function public.my_card_contacts(timestamptz,timestamptz) from public, anon;
grant execute on function public.my_card_contacts(timestamptz,timestamptz) to authenticated;

revoke all on function public.leave_card_contact(text,text,text,text,text,text,text,text) from public;
grant execute on function public.leave_card_contact(text,text,text,text,text,text,text,text) to anon, authenticated;


-- ############################################################################
-- YAYIN 29 — 20261129170000_guvenlik_b20_davet_kahini.sql
-- ############################################################################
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


-- ############################################################################
-- YAYIN 30 — 20261129180000_guvenlik_b14_odeme_bilgisi.sql
-- ############################################################################
-- ============================================================================
-- TASLAK — DEMO, UYGULANMADI. Güvenlik: B-14 (rapor 23.11.2026)
-- ============================================================================
-- get_card_payment_info(kullanıcı_adı) kart sahibinin açtığı IBAN/fatura
-- bilgisini döndürüyor. Depoda yalnız "from anon" geri alınmış; PUBLIC
-- yetkisi durduğu için anon yine çağırabiliyor (PUBLIC'in üyesi). Hız
-- sınırı yok: kart uçlarındaki sınır atlanıp kullanıcı adı listesiyle toplu
-- çekim mümkün.
-- 29.11.2026 depoda yeniden doğrulandı: istemci ve edge function'lar bu
-- fonksiyonu ÇAĞIRMIYOR; yalnız eski kart oluşturucuları (definer, sahibi
-- postgres) içeriden çağırıyor. Onlar etkilenmez.
--
-- Düzeltme: istemci rollerine kapalı. (Fonksiyon silinmiyor: içeriden
-- çağıranlar duruyor; ileride kart oluşturucular sadeleşince kaldırılır.)

revoke all on function public.get_card_payment_info(text) from public, anon, authenticated;

-- Teyit (salt okunur):
-- select has_function_privilege('anon', 'public.get_card_payment_info(text)', 'execute');          -- false
-- select has_function_privilege('authenticated', 'public.get_card_payment_info(text)', 'execute'); -- false

-- ############################################################################
-- YAYIN 31 — 20261207120000_profil_siniri_tek_sirket.sql
-- ############################################################################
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


-- ############################################################################
-- YAYIN 32 — 20261207130000_kurum_paketleri.sql
-- ############################################################################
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


-- ############################################################################
-- YAYIN 33 — 20261207140000_ozel_paket_ve_lisans_iptali.sql
-- ############################################################################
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


-- ############################################################################
-- YAYIN 34 — 20261207150000_kurumsal_basvuru_eposta_dogrulama.sql
-- ############################################################################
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


-- ############################################################################
-- YAYIN 35 — 20261207160000_stk_uye_crm.sql
-- ############################################################################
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


-- ############################################################################
-- YAYIN 36 — 20261207170000_kurumsal_performans.sql
-- ############################################################################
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


-- ############################################################################
-- YAYIN 37 — 20261207180000_kurumlar_arasi_baglanti_mesaj.sql
-- ############################################################################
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
