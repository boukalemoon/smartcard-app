-- YAYIN 30 — SQL Editor için kopya. Kaynak: supabase/migrations/20261129180000_guvenlik_b14_odeme_bilgisi.sql

-- ============================================================================
-- TASLAK — DEMO, UYGULANMADI. Güvenlik: B-14 (rapor 23.11.2026)
-- ============================================================================
-- get_card_payment_info(kullanıcı_adı) kart sahibinin açtığı IBAN/fatura
-- bilgisini döndürüyor. Depoda yalnız "from anon" geri alınmış; PUBLIC
-- yetkisi durduğu için anon yine çağırabiliyor (PUBLIC'in üyesi). Hız
-- sınırı yok: kart uçlarındaki sınır atlanıp kullanıcı adı listesiyle toplu
-- çekim mümkün.
-- 29.11.2026 depoda yeniden doğrulandı: istemci ve edge function'lar bu
-- fonksiyonu ÇAĞIRMIYOR; yalnız eski kart oluşturucuları (definer, sahibi
-- postgres) içeriden çağırıyor. Onlar etkilenmez.
--
-- Düzeltme: istemci rollerine kapalı. (Fonksiyon silinmiyor: içeriden
-- çağıranlar duruyor; ileride kart oluşturucular sadeleşince kaldırılır.)

revoke all on function public.get_card_payment_info(text) from public, anon, authenticated;

-- Teyit (salt okunur):
-- select has_function_privilege('anon', 'public.get_card_payment_info(text)', 'execute');          -- false
-- select has_function_privilege('authenticated', 'public.get_card_payment_info(text)', 'execute'); -- false
