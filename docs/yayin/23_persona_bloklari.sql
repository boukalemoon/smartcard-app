-- YAYIN 23 — SQL Editor için kopya. Kaynak: supabase/migrations/20261128120000_persona_bloklari.sql
-- İki dosya birebir aynı kalmalı; biri değişirse diğeri de.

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
