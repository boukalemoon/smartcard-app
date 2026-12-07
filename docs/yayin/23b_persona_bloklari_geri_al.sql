-- ============================================================================
-- GERİ ALMA — 20261128120000_persona_bloklari.sql (yayın 23)
-- ============================================================================
-- Yalnız Adım 1 bozulursa elle çalıştırılır; göç klasörüne KONMAZ.
--
-- DİKKAT: persona_blocks tablosu SİLİNİR, kullanıcıların eklediği bağlantı
-- blokları geri gelmez. Önce yedek alın:
--   create table public.persona_blocks_yedek as table public.persona_blocks;
--
-- Sıra önemli: önce okuma sarmalayıcıları eski hâline, sonra RPC'ler, en son tablo.

begin;

-- 1) Herkese açık kart: 19.10 sarmalayıcısına dönüş (yalnız social_layout).
create or replace function public.build_public_card(p_profile_id uuid, p_persona_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v_kart jsonb; v_gorunum text;
begin
  v_kart := public.build_public_card_temel(p_profile_id, p_persona_id);
  if v_kart is null then
    return null;
  end if;

  select pe.social_layout into v_gorunum
    from public.personas pe where pe.id = p_persona_id;

  return v_kart || jsonb_build_object('social_layout', coalesce(v_gorunum, 'kutu'));
end;
$$;
revoke all on function public.build_public_card(uuid, uuid) from public, anon, authenticated;
grant execute on function public.build_public_card(uuid, uuid) to service_role;

-- 2) Panel okuması: sarmalayıcıyı kaldır, temeli eski adına geri al.
do $geri$
begin
  if to_regprocedure('public.persona_editor_temel(uuid)') is not null then
    drop function if exists public.persona_editor(uuid);
    alter function public.persona_editor_temel(uuid) rename to persona_editor;
  end if;
end $geri$;
revoke all on function public.persona_editor(uuid) from public, anon;
grant execute on function public.persona_editor(uuid) to authenticated;

-- 3) Yazma RPC'leri ve doğrulayıcı.
drop function if exists public.persona_block_copy(uuid, uuid[]);
drop function if exists public.persona_block_reorder(uuid, uuid[]);
drop function if exists public.persona_block_delete(uuid);
drop function if exists public.persona_block_update(uuid, jsonb);
drop function if exists public.persona_block_add(uuid, text, jsonb, text);
drop function if exists public.persona_blok_icerik(text, jsonb);

-- 4) Tablo ve plan sütunu.
drop table if exists public.persona_blocks;
alter table public.plan_features drop column if exists block_limit;

commit;
