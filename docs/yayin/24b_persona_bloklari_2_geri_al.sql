-- ============================================================================
-- GERİ ALMA — 20261129120000_persona_bloklari_2.sql (yayın 24)
-- ============================================================================
-- Adım 2'yi geri alır, Adım 1'i (Bağlantı) yerinde bırakır. Elle çalıştırılır.
--
-- DİKKAT: Bağlantı dışındaki bütün bloklar (buton, başlık, metin, ayraç,
-- video, galeri, konum, koleksiyon) SİLİNİR. Önce yedek alın:
--   create table public.persona_blocks_yedek_2 as table public.persona_blocks;
--
-- Bu betikten HEMEN SONRA docs/yayin/23_persona_bloklari.sql yeniden
-- çalıştırılmalı: Adım 1'in ekle/güncelle/okuma fonksiyonlarını geri kurar.
-- (23 tekrar çalıştırılabilir; testte iki kez çalıştırıldı.)

begin;

delete from public.persona_blocks where type <> 'baglanti';

alter table public.persona_blocks drop constraint if exists persona_blocks_parent_fk;
alter table public.persona_blocks drop constraint if exists persona_blocks_parent_self_chk;
alter table public.persona_blocks drop constraint if exists persona_blocks_id_persona_uq;
alter table public.persona_blocks drop column if exists parent_id;

alter table public.persona_blocks drop constraint if exists persona_blocks_type_chk;
alter table public.persona_blocks add constraint persona_blocks_type_chk check (type in ('baglanti'));
alter table public.persona_blocks drop constraint if exists persona_blocks_content_chk;
alter table public.persona_blocks add constraint persona_blocks_content_chk
  check (jsonb_typeof(content) = 'object' and pg_column_size(content) <= 8192);

drop function if exists public.persona_blok_plan_denetle(uuid, text, jsonb, jsonb, public.persona_blocks);
drop function if exists public.persona_blok_kurallari(boolean);
drop function if exists public.persona_blok_gorsel_mi(text);
drop function if exists public.persona_blok_metin(text, int, int);

commit;
