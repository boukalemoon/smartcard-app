-- Profil başına kapak + kart teması. SQL Editor kopyası: docs/yayin/40_persona_kapak_ve_tema.sql
--
-- TEK DOSYA: 39 (profil başına kapak) da içinde. 39'u ayrıca çalıştırmaya
-- gerek yok; çalıştırıldıysa o bölümler "zaten güncel" deyip geçer.
--
-- Fonksiyonlar canlıdaki tanımlar METİN DEĞİŞTİRMEYLE güncellenir; aranan
-- satır bulunamazsa göç durur ve hiçbir şey yazılmaz (tek işlem).

begin;

-- ============================================================================
-- Profil başına kapak görseli (39 ile aynı)
-- ============================================================================


alter table public.personas
  add column if not exists background_image_url text;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'personas_kapak_https_chk') then
    alter table public.personas add constraint personas_kapak_https_chk
      check (background_image_url is null or (background_image_url ~* '^https://' and length(background_image_url) <= 1000));
  end if;
end $$;

-- 1) persona_update: background_image_url izinli alan.
do $$
declare d text; y text;
begin
  d := pg_get_functiondef('public.persona_update(uuid,jsonb)'::regprocedure);
  if strpos(d, 'background_image_url') > 0 then
    raise notice 'persona_update zaten güncel';
    return;
  end if;
  y := replace(d, $a$'social_layout'];$a$, $a$'social_layout','background_image_url'];$a$);
  y := replace(y,
    $a$  update public.personas set$a$,
    $a$  if p_patch ? 'background_image_url' and coalesce(p_patch->>'background_image_url', '') <> ''
     and ((p_patch->>'background_image_url') !~* '^https://' or length(p_patch->>'background_image_url') > 1000) then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_kapak_adresi');
  end if;

  update public.personas set
    background_image_url = case when p_patch ? 'background_image_url' then nullif(btrim(p_patch->>'background_image_url'), '') else background_image_url end,$a$);
  if y = d or strpos(y, 'gecersiz_kapak_adresi') = 0 or strpos(y, $a$'social_layout','background_image_url']$a$) = 0 then
    raise exception 'persona_update beklenen biçimde değil; göç durduruldu';
  end if;
  execute y;
end $$;

-- 2) Herkese açık kart: profilin kapağı, yoksa hesabın kapağı.
do $$
declare d text; y text;
begin
  d := pg_get_functiondef('public.build_public_card_temel'::regproc);
  if strpos(d, 'coalesce(v_x.background_image_url, v_p.background_image_url)') > 0 then
    raise notice 'build_public_card_temel zaten güncel';
    return;
  end if;
  y := replace(d, $a$'background_image_url', v_p.background_image_url,$a$,
                  $a$'background_image_url', coalesce(v_x.background_image_url, v_p.background_image_url),$a$);
  if y = d then
    raise exception 'build_public_card_temel beklenen biçimde değil; göç durduruldu';
  end if;
  execute y;
end $$;


-- ============================================================================
-- Profil başına kart teması (11.12.2026)
-- ============================================================================
-- Burak: "tema rengine göre ikon ve genel tema renklerini de düzenleyebileceğimiz
-- şekilde... amacımız her kişiye ve her şirkete özel tasarım."
-- Bant rengi mevcut theme_color'da kalır. Geri kalanı personas.tema (jsonb):
--   vurgu    '#RRGGBB'            düğme, bağlantı, simge rengi
--   ikon     marka | tema | tek   sosyal/iletişim simgelerinin rengi
--   zemin    acik | koyu          yoksa ziyaretçinin seçimi
--   karartma 0..60                kapak görselinin üstündeki koyu örtü (%)
--   hazir    hazır temanın adı    yalnız panelde hangisinin seçili olduğunu göstermek için
-- Profilin kendi teması yoksa ana profilin teması kullanılır.

create or replace function public.tema_gecerli(t jsonb)
returns boolean
language sql immutable
set search_path to ''
as $f$
  select t is null or coalesce((
    jsonb_typeof(t) = 'object'
    and pg_column_size(t) < 1000
    and not exists (select 1 from jsonb_object_keys(t) k
                     where k not in ('vurgu','ikon','zemin','karartma','hazir'))
    and (not t ? 'vurgu' or (jsonb_typeof(t->'vurgu') = 'string' and t->>'vurgu' ~ '^#[0-9A-Fa-f]{6}$'))
    and (not t ? 'ikon'  or (jsonb_typeof(t->'ikon')  = 'string' and t->>'ikon'  in ('marka','tema','tek')))
    and (not t ? 'zemin' or (jsonb_typeof(t->'zemin') = 'string' and t->>'zemin' in ('acik','koyu')))
    and (not t ? 'karartma' or (jsonb_typeof(t->'karartma') = 'number'
                                and (t->>'karartma')::numeric between 0 and 60
                                and (t->>'karartma')::numeric = trunc((t->>'karartma')::numeric)))
    and (not t ? 'hazir' or (jsonb_typeof(t->'hazir') = 'string' and t->>'hazir' ~ '^[a-z_]{1,30}$'))
  ), false)
$f$;

alter table public.personas
  add column if not exists tema jsonb;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'personas_tema_chk') then
    alter table public.personas add constraint personas_tema_chk check (public.tema_gecerli(tema));
  end if;
end $$;

-- 3) persona_update: tema izinli alan (doğrulama tema_gecerli ile).
do $$
declare d text; y text;
begin
  d := pg_get_functiondef('public.persona_update(uuid,jsonb)'::regprocedure);
  if strpos(d, 'gecersiz_tema') > 0 then
    raise notice 'persona_update (tema) zaten güncel';
    return;
  end if;
  y := replace(d, $a$'background_image_url'];$a$, $a$'background_image_url','tema'];$a$);
  y := replace(y,
    $a$  update public.personas set$a$,
    $a$  if p_patch ? 'tema' and jsonb_typeof(p_patch->'tema') <> 'null'
     and not public.tema_gecerli(p_patch->'tema') then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_tema');
  end if;

  update public.personas set
    tema = case when p_patch ? 'tema' then
             case when jsonb_typeof(p_patch->'tema') = 'object' and p_patch->'tema' <> '{}'::jsonb
                  then p_patch->'tema' end
           else tema end,$a$);
  if y = d or strpos(y, 'gecersiz_tema') = 0 or strpos(y, $a$'background_image_url','tema']$a$) = 0 then
    raise exception 'persona_update beklenen biçimde değil (tema); göç durduruldu';
  end if;
  execute y;
end $$;

-- 4) Herkese açık kart: profilin teması, yoksa ana profilin teması.
do $$
declare d text; y text;
begin
  d := pg_get_functiondef('public.build_public_card_temel'::regproc);
  if strpos(d, $a$'tema', coalesce(v_x.tema$a$) > 0 then
    raise notice 'build_public_card_temel (tema) zaten güncel';
    return;
  end if;
  y := replace(d, $a$'theme_style', v_p.theme_style,$a$,
                  $a$'theme_style', v_p.theme_style,
    'tema', coalesce(v_x.tema, (select a.tema from public.personas a
                                 where a.profile_id = v_p.id and a.is_primary limit 1)),$a$);
  if y = d then
    raise exception 'build_public_card_temel beklenen biçimde değil (tema); göç durduruldu';
  end if;
  execute y;
end $$;

-- 5) Panel listesi: ana profilin teması diğer profillerin varsayılanı olarak görünsün.
do $$
declare d text; y text;
begin
  d := pg_get_functiondef('public.persona_list'::regproc);
  if strpos(d, $a$'tema', x.tema$a$) > 0 then
    raise notice 'persona_list (tema) zaten güncel';
    return;
  end if;
  y := replace(d, $a$'created_at', x.created_at$a$,
                  $a$'theme_color', x.theme_color, 'tema', x.tema, 'created_at', x.created_at$a$);
  if y = d then
    raise exception 'persona_list beklenen biçimde değil; göç durduruldu';
  end if;
  execute y;
end $$;

commit;
