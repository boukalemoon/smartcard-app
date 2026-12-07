-- YAYIN 24 — SQL Editor için kopya. Kaynak: supabase/migrations/20261129120000_persona_bloklari_2.sql
-- Önkoşul: yayın 23. İki dosya birebir aynı kalmalı.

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
