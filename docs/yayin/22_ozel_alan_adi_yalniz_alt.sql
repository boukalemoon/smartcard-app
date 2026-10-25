-- ============================================================================
-- ÖZEL ALAN ADI: yalnızca ALT alan adı bağlanabilir (kök reddedilir)
-- ============================================================================
--
-- KARAR (Burak, 25.10.2026): "panel içerisinde alan adı ekleme alanı var
-- buraya kendi kişisel web sitemi girdiğimde dns kaydı veriyor buradaki tam
-- olarak amacımız nedir?" → Kök alan adı artık kabul edilmiyor; kartvizit
-- kurumsal sitenin yerine geçmemeli.
--
-- BULGU — ÜÇ KATMANLI, ÜÇÜ DE AYNI KÖKTEN:
--
-- 1) custom_domain_claim sahiplik koşulu şöyleydi:
--        and (v_host = v.konu or v_host like '%.' || v.konu)
--    Yani doğrulanan alan adının KENDİSİ de kabul ediliyordu. Kullanıcı
--    `trendtech.com.tr` girip CNAME'i kurduğunda ŞİRKET SİTESİ yayından
--    çıkar, yerine kartvizit açılırdı. Hiçbir uyarı yoktu.
--
-- 2) Kök alan adı için CNAME zaten GEÇERSİZ: zone apex'te CNAME, orada
--    zorunlu olan SOA/NS kayıtlarıyla bir arada olamaz (RFC 1034/2181).
--    Sağlayıcı ya reddeder ya ALIAS/ANAME ister; plain CNAME'i kabul eden
--    bir sağlayıcıda MX dahil tüm zone bozulur — kullanıcının MAİLLERİ de
--    düşer. Vercel de CNAME'i alt alan adı için veriyor, kökü ayrı
--    yapılandırıyor.
--
-- 3) Arayüz yönergesi kökte anlamsızdı: `host.split('.')[0]` ile
--    `trendtech.com.tr` için "trendtech için CNAME oluşturun" yazıyordu.
--
-- ÇÖZÜM: sahiplik koşulundan tam eşitlik ÇIKARILDI. Artık adres,
-- doğrulanmış bir alan adının KESİN ALTI olmak zorunda. Bu tek değişiklik
-- üçünü de kapatıyor: kök bağlanamaz, CNAME hep geçerli bir yere yazılır,
-- yönerge hep doğru etikete işaret eder.
--
-- NEDEN "DOĞRULANANIN ALTI" KURALI YETERLİ: `.com.tr` gibi çok etiketli
-- uzantılarda etiket SAYMAK işe yaramaz — `trendtech.com.tr` üç etiketlidir
-- ama köktür. Kullanıcı yalnızca SAHİBİ olduğu alan adını doğrulayabildiği
-- için, "doğrulananın kesin altı" koşulu kökü kendiliğinden dışarıda
-- bırakıyor; kamuya açık uzantı listesi (PSL) taşımaya gerek kalmıyor.
--
-- MEVCUT VERİ: custom_domains BOŞ (0 satır, 25.10.2026 ölçtüm). Yani bu
-- dosya kimsenin bağlı adresini düşürmüyor; ileriye dönük bir kapı
-- kapatıyor.
--
-- AYRICA: iki yeni alan döndürülüyor —
--   • kayit_adi     : DNS panelinde yazılacak KAYIT ADI (ör. 'kart')
--   • alan_adi_koku : kaydın yazılacağı zone (ör. 'trendtech.com.tr')
-- Arayüz bunları gösteriyor; `split('.')[0]` tahmini kalktı, çünkü
-- `bio.app.trendtech.com.tr` gibi derin adreslerde o tahmin yanlıştı
-- ('bio' derdi, doğrusu 'bio.app').

-- ---------------------------------------------------------------------------
-- 1) custom_domain_claim — kök alan adı reddedilir
-- ---------------------------------------------------------------------------
create or replace function public.custom_domain_claim(
  p_host text,
  p_persona_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_prof uuid := public.my_profile_id();
  v_host text := public.normalize_domain(p_host);
  v_dog  public.identity_verifications;
  v_id   uuid; v_var public.custom_domains; v_adet int;
begin
  if v_prof is null then return jsonb_build_object('ok', false, 'hata', 'profil_yok'); end if;
  if not public.is_valid_domain(v_host) then
    return jsonb_build_object('ok', false, 'hata', 'gecersiz_alan_adi');
  end if;
  if not public.check_rate_limit('ozel-alan:' || v_prof::text, 10, 3600) then
    return jsonb_build_object('ok', false, 'hata', 'cok_fazla_deneme');
  end if;

  -- Sahiplik: adres doğrulanmış alan adının KESİN ALTI olmalı VE kanıt hâlâ
  -- geçerli olmalı.
  --
  -- ⛔ TAM EŞİTLİK ARTIK YOK (`v_host = v.konu` kaldırıldı): kök alan adını
  --    bağlamak kullanıcının kendi sitesini yayından düşürürdü ve apex'te
  --    CNAME zaten geçersizdir. Bu satırı geri eklemek o iki tuzağı birden
  --    geri getirir.
  select * into v_dog
    from public.identity_verifications v
   where v.profile_id = v_prof
     and v.tur = 'alan_adi' and v.durum = 'dogrulandi' and v.iptal_at is null
     and (v.gecerlilik_bitis is null or v.gecerlilik_bitis > now())
     and v_host like '%.' || v.konu
   order by char_length(v.konu) desc
   limit 1;

  if v_dog.id is null then
    -- Kullanıcı doğruladığı alan adının KENDİSİNİ girdiyse "doğrulanmamış"
    -- demek yanlış yönlendirir ("ama doğruladım!"). Ayrı hata kodu veriyoruz
    -- ki arayüz ne yapması gerektiğini söyleyebilsin.
    if exists (
      select 1 from public.identity_verifications v
       where v.profile_id = v_prof
         and v.tur = 'alan_adi' and v.durum = 'dogrulandi' and v.iptal_at is null
         and (v.gecerlilik_bitis is null or v.gecerlilik_bitis > now())
         and v_host = v.konu
    ) then
      return jsonb_build_object('ok', false, 'hata', 'kok_alan_adi',
                                'oneri', 'kart.' || v_host);
    end if;
    return jsonb_build_object('ok', false, 'hata', 'alan_adi_dogrulanmamis');
  end if;

  if p_persona_id is not null and not exists (
       select 1 from public.personas where id = p_persona_id and profile_id = v_prof) then
    return jsonb_build_object('ok', false, 'hata', 'kart_yok');
  end if;

  -- Adet sınırı: tek bir ucuz alan adını doğrulayan biri sınırsız alt alan
  -- adı bağlayıp paylaşılan barındırma projesinin alan adı ve sertifika
  -- kotasını tüketebilirdi.
  select count(*) into v_adet from public.custom_domains
   where profile_id = v_prof and durum <> 'iptal';
  if v_adet >= 5 and not exists (select 1 from public.custom_domains
                                  where host = v_host and profile_id = v_prof) then
    return jsonb_build_object('ok', false, 'hata', 'adres_siniri');
  end if;

  select * into v_var from public.custom_domains where host = v_host;
  if v_var.id is not null then
    -- İPTAL edilmiş kayıt çakışma sayılmaz: yoksa adres kalıcı kilitlenir ve
    -- gerçek sahip bile bağlayamaz.
    if v_var.profile_id <> v_prof and v_var.durum <> 'iptal' then
      return jsonb_build_object('ok', false, 'hata', 'adres_kullanimda');
    end if;
    update public.custom_domains
       set persona_id   = p_persona_id,
           profile_id   = v_prof,
           -- Kanıt da TAZELENİR; eski/iptal kanıta bağlı kalırsa adres
           -- bağlanır ama sessizce hiç açılmazdı.
           dogrulama_id = v_dog.id,
           durum        = 'beklemede',
           updated_at   = now()
     where id = v_var.id;
    v_id := v_var.id;
  else
    insert into public.custom_domains (profile_id, persona_id, host, dogrulama_id)
    values (v_prof, p_persona_id, v_host, v_dog.id)
    returning id into v_id;
  end if;

  perform public.log_event('custom_domain.claimed', auth.uid(), 'qrtim',
                           'custom_domain', v_id::text, 'success', 'notice', 'user',
                           jsonb_build_object('host', v_host),
                           'user', null, public.request_client_ip(), null, auth.uid());

  return jsonb_build_object('ok', true, 'id', v_id, 'host', v_host,
                            'kayit_turu', 'CNAME',
                            'kayit_hedefi', 'cname.vercel-dns.com',
                            -- DNS panelinde yazılacak KAYIT ADI ve zone.
                            'kayit_adi', left(v_host, char_length(v_host) - char_length(v_dog.konu) - 1),
                            'alan_adi_koku', v_dog.konu);
end;
$function$;

-- ---------------------------------------------------------------------------
-- 2) my_custom_domains — kayıt adı ve zone da dönsün
-- ---------------------------------------------------------------------------
-- Arayüz CNAME etiketini `host.split('.')[0]` ile TAHMİN ediyordu; derin
-- adreslerde ('bio.app.trendtech.com.tr') bu yanlış sonuç veriyordu. Etiketi
-- yalnızca doğrulanan zone'u bilen taraf hesaplayabilir, o da burası.
create or replace function public.my_custom_domains()
returns jsonb
language sql
stable security definer
set search_path to ''
as $function$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', d.id, 'host', d.host, 'durum', d.durum,
           'persona_id', d.persona_id,
           'kart_adi', coalesce(x.display_name, x.name),
           'baglandi_at', d.baglandi_at,
           'created_at', d.created_at,
           'alan_adi_koku', v.konu,
           -- Zone bilinmiyorsa (kanıt silinmişse) etiket uydurmuyoruz: null
           -- döner ve arayüz tam adresi gösterir.
           'kayit_adi', case
             when v.konu is not null and d.host like '%.' || v.konu
               then left(d.host, char_length(d.host) - char_length(v.konu) - 1)
             else null
           end) order by d.created_at desc), '[]'::jsonb)
    from public.custom_domains d
    left join public.personas x on x.id = d.persona_id
    left join public.identity_verifications v on v.id = d.dogrulama_id
   where d.profile_id = public.my_profile_id() and d.durum <> 'iptal';
$function$;

-- ---------------------------------------------------------------------------
-- DOĞRULAMA — çalıştırıp çıktıya bakın, veri değiştirmez
-- ---------------------------------------------------------------------------
-- 1) İki fonksiyon da derlendi mi, kök reddi gövdede duruyor mu?
select
  (select not (pg_get_functiondef(oid) like '%v_host = v.konu or%')
     from pg_proc where proname = 'custom_domain_claim' and prokind = 'f')
    as kok_kabulu_kalkti,
  (select pg_get_functiondef(oid) like '%kok_alan_adi%'
     from pg_proc where proname = 'custom_domain_claim' and prokind = 'f')
    as kok_hatasi_var,
  (select pg_get_functiondef(oid) like '%kayit_adi%'
     from pg_proc where proname = 'my_custom_domains' and prokind = 'f')
    as kayit_adi_donuyor;

-- 2) Mevcut bağlı adresler etkilendi mi? (boş liste beklenir — hiç kayıt yok)
select host, durum from public.custom_domains where durum <> 'iptal';

-- 3) Etiket hesabı doğru mu? (fonksiyonun kullandığı ifadenin aynısı)
with ornek(host, zone) as (values
  ('kart.trendtech.com.tr',     'trendtech.com.tr'),
  ('bio.app.trendtech.com.tr',  'trendtech.com.tr'))
select host, zone, left(host, char_length(host) - char_length(zone) - 1) as kayit_adi
  from ornek;
-- beklenen: 'kart'  ve  'bio.app'
