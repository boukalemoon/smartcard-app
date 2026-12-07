-- YAYIN 27 — SQL Editor için kopya. Kaynak: supabase/migrations/20261129150000_guvenlik_b10_basvuru_rpc.sql
-- Web sürümü (PublicApplicationForm RPC kullanan) ile AYNI ANDA yayınlanmalı:
-- eski form doğrudan INSERT attığı için bu SQL tek başına çıkarsa başvuru formu çalışmaz.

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

begin;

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

commit;

-- Teyit (salt okunur):
-- select has_table_privilege('anon', 'public.applications', 'insert') as anon_yazar;  -- false
