-- YAYIN 41 — SQL Editor için kopya. Push'tan ÖNCE çalıştırın.
-- Kart teması: özel zemin rengi ve özel simge rengi (11.12.2026)
-- Burak: "kart zeminini de simge renklerini de vurgu renkleri ve bant rengi
-- gibi istediği rengi yapabilecek şekilde revize edelim."
--   zemin: acik | koyu | '#RRGGBB'
--   ikon : marka | tema | tek | ozel   (ozel ise simge '#RRGGBB' zorunlu)
-- Yalnız doğrulama fonksiyonu genişler; tablo kısıtı (personas_tema_chk) ve
-- persona_update aynı fonksiyonu çağırdığı için başka değişiklik gerekmez.
-- Kaynak: supabase/migrations/20261211180000_tema_ozel_renk.sql

create or replace function public.tema_gecerli(t jsonb)
returns boolean
language sql immutable
set search_path to ''
as $f$
  select t is null or coalesce((
    jsonb_typeof(t) = 'object'
    and pg_column_size(t) < 1000
    and not exists (select 1 from jsonb_object_keys(t) k
                     where k not in ('vurgu','ikon','simge','zemin','karartma','hazir'))
    and (not t ? 'vurgu' or (jsonb_typeof(t->'vurgu') = 'string' and t->>'vurgu' ~ '^#[0-9A-Fa-f]{6}$'))
    and (not t ? 'simge' or (jsonb_typeof(t->'simge') = 'string' and t->>'simge' ~ '^#[0-9A-Fa-f]{6}$'))
    and (not t ? 'ikon'  or (jsonb_typeof(t->'ikon')  = 'string' and t->>'ikon'  in ('marka','tema','tek','ozel')))
    and (coalesce(t->>'ikon', '') <> 'ozel' or t ? 'simge')
    and (not t ? 'zemin' or (jsonb_typeof(t->'zemin') = 'string'
                             and (t->>'zemin' in ('acik','koyu') or t->>'zemin' ~ '^#[0-9A-Fa-f]{6}$')))
    and (not t ? 'karartma' or (jsonb_typeof(t->'karartma') = 'number'
                                and (t->>'karartma')::numeric between 0 and 60
                                and (t->>'karartma')::numeric = trunc((t->>'karartma')::numeric)))
    and (not t ? 'hazir' or (jsonb_typeof(t->'hazir') = 'string' and t->>'hazir' ~ '^[a-z_]{1,30}$'))
  ), false)
$f$;
