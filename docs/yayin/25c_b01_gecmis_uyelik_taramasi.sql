-- ============================================================================
-- B-01 geçmiş taraması — SALT OKUNUR, kayıt değiştirmez/silmez.
-- ============================================================================
-- Amaç: düzeltmeden ÖNCE, birinin onayı olmadan kuruma eklenip eklenmediğini
-- görmek. Kişisel veri döndürmez: yalnız kurum kimliği ve sayılar.
--
-- Mantık (aday listesi, kesin hüküm değil):
--   Kabul edilmiş (accepted_at dolu) her üyelik için şunlardan biri olmalı:
--     a) üye kendi üyelik satırına dokunmuş (davet kabulü: denetim kaydında
--        actor = subject olan members.update), ya da
--     b) kurumun kurucusu, ya da
--     c) 20.09.2026 rıza göçünden ÖNCE kurulmuş eski üyelik (o göç eski
--        üyelikleri toptan kabul edilmiş saydı), ya da
--     d) başvuru onayıyla gelmiş (kurumun onaylı başvurusu var; aşağıda
--        karşılaştırma için sayısı ayrıca verilir).
--   Hiçbirine uymayan satır "aday"dır; kurum bazında elle bakılır.
--
-- Sınır: audit_log 90 günden eski satırları silebiliyor; çok eski
-- kayıtlarda (a) görünmeyebilir. Bu yüzden (c) tarih eşiği var.

with kabul as (
  select m.id, m.organization_id, m.profile_id, coalesce(m.joined_at, m.created_at) as zaman
    from public.members m
   where m.accepted_at is not null and m.profile_id is not null
),
kendi_kabul as (
  select distinct a.resource_id::uuid as uye_id
    from public.audit_log a
   where a.resource_type = 'members' and a.action = 'members.update'
     and a.actor_user_id is not null and a.actor_user_id = a.subject_user_id
),
aday as (
  select k.*
    from kabul k
    join public.organizations o on o.id = k.organization_id
   where k.zaman >= timestamptz '2026-09-20'
     and k.id not in (select uye_id from kendi_kabul)
     and k.profile_id is distinct from o.created_by
)
select a.organization_id,
       count(*) as aday_uyelik,
       (select count(*) from public.applications ap
         where ap.organization_id = a.organization_id
           and lower(coalesce(ap.status, '')) in ('approved', 'onaylandi')) as onayli_basvuru
  from aday a
 group by a.organization_id
 order by aday_uyelik desc;

-- Yorum: aday_uyelik ≤ onayli_basvuru ise büyük olasılıkla başvuru onayıdır.
-- Fazlası varsa o kurumun üyeleri elle incelenmeli.
