import { PGlite } from '@electric-sql/pglite'
import fs from 'node:fs'
import { fileURLToPath } from 'node:url'

// NEXUS ÖZETİ — veritabanı davranış testi. Gerçek migration'ı bellek içi
// PostgreSQL'e (PGlite) uygular. Canlı veritabanına dokunmaz.
// Çalıştırma: node supabase/tests/nexus_ozet.test.mjs
// Not: gecerli_plan burada taklit edilir (asıl hali çok tabloya bağlı); bu test
// nexus_ozet'in sayım ve yetki mantığını sınar.
const M = fileURLToPath(new URL('../migrations/', import.meta.url))
const db = new PGlite()
const run = (s) => db.exec(s)
await run(`
create role anon; create role authenticated; create role service_role;
create schema auth;
create function auth.role() returns text language sql stable as $$ select nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role' $$;
create table public.profiles (id uuid primary key default gen_random_uuid(), user_id uuid, name text, email text, created_at timestamptz default now());
create table public.organizations (id uuid primary key default gen_random_uuid(), name text, type text);
create table public.members (organization_id uuid, profile_id uuid, accepted_at timestamptz);
create table public.test_plan (profile_id uuid primary key, plan text, ucretli boolean);
create function public.gecerli_plan(p uuid) returns jsonb language sql stable as $$
  select case when t.profile_id is null then null else jsonb_build_object('plan', t.plan, 'ucretli', t.ucretli) end
    from (select 1) d left join public.test_plan t on t.profile_id = p $$;
`)
await run(fs.readFileSync(M + '20261126120000_nexus_ozet.sql', 'utf8'))
const P = (n) => `0000000${n}-0000-0000-0000-000000000000`
await run(`
insert into profiles (id, name, email, created_at) values
  ('${P(1)}','Ali','ali@x.com', now() - interval '2 hours'),
  ('${P(2)}','Ayşe','ayse@x.com', now() - interval '3 days'),
  ('${P(3)}','Can','can@x.com', now() - interval '20 days'),
  ('${P(4)}','Deniz','deniz@x.com', now() - interval '200 days');
insert into organizations (id, name, type) values (gen_random_uuid(), 'Kurum A', 'company'), (gen_random_uuid(), 'Dernek B', 'association');
insert into members (organization_id, profile_id, accepted_at) select id, '${P(3)}', now() from organizations where name = 'Kurum A';
insert into test_plan values ('${P(1)}','professional',true),('${P(2)}','free',false),('${P(3)}','corporate',true);
`)
const rol = async (r) => run(`select set_config('request.jwt.claims', '${r ? JSON.stringify({ role: r }) : ''}', false)`)
const ozet = async () => (await db.query('select public.nexus_ozet() as o')).rows[0].o
let pass = 0, fail = 0
const esit = (ad, a, b) => { const ok = JSON.stringify(a) === JSON.stringify(b); ok ? pass++ : fail++; console.log(ok ? 'ok  ' : 'FAIL', ad, ok ? '' : `→ ${JSON.stringify(a)} ≠ ${JSON.stringify(b)}`) }

await rol('service_role')
const o = await ozet()
esit('toplam profil', o.toplam, 4)
esit('bireysel (kuruma üye olmayan)', o.bireysel, 3)
esit('kurumsal (kurum sayısı)', o.kurumsal, 2)
esit('yeni 24s / 7g / 30g', [o.yeni24s, o.yeni7g, o.yeni30g], [1, 2, 3])
esit('plan dağılımı (planı olmayan free sayılır)', o.planlar, { free: 2, corporate: 1, professional: 1 })
esit('ücretli / ücretsiz', [o.ucretli, o.ucretsiz], [2, 2])
esit('kişisel veri yok', Object.keys(o).sort(), ['bireysel', 'kurumsal', 'planlar', 'toplam', 'ucretli', 'ucretsiz', 'yeni24s', 'yeni30g', 'yeni7g'])
esit('kişisel değer sızmıyor', /ali@x|Ayşe|Deniz/.test(JSON.stringify(o)), false)
await rol('authenticated'); esit('authenticated → null', await ozet(), null)
await rol('anon'); esit('anon → null', await ozet(), null)
await rol(null); esit('rol yok → null', await ozet(), null)
const yetki = (await db.query(`select has_function_privilege('anon', 'public.nexus_ozet()', 'execute') a, has_function_privilege('authenticated', 'public.nexus_ozet()', 'execute') b, has_function_privilege('service_role', 'public.nexus_ozet()', 'execute') c`)).rows[0]
esit('çalıştırma yetkisi yalnız service_role', [yetki.a, yetki.b, yetki.c], [false, false, true])
console.log(`\n${pass} geçti, ${fail} kaldı`)
process.exit(fail ? 1 : 0)
