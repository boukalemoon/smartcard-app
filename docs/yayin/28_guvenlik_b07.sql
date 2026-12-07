-- YAYIN 28 — SQL Editor için kopya. Kaynak: supabase/migrations/20261129160000_guvenlik_b07_kisi_defteri.sql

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

begin;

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

commit;
