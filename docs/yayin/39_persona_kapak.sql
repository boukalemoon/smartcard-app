-- YAYIN 39 — SQL Editor için kopya. Kaynak: supabase/migrations/20261211120000_persona_kapak.sql

-- ============================================================================
-- Profil başına kapak görseli (11.12.2026)
-- ============================================================================
-- Burak: "arka plan görselleri ortak duruyor, onları da ayırmamız gerekiyor."
-- Unvan/şirket gibi kapak da profil başına: profilin kendi kapağı varsa o,
-- yoksa hesabın (ana profilin) kapağı.
--
-- İki fonksiyon canlıdaki tanımları METİN DEĞİŞTİRMEYLE güncellenir; aranan
-- satır bulunamazsa göç durur (canlıdaki sürüm beklenenden farklıysa
-- körlemesine yazılmasın).

begin;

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

commit;
