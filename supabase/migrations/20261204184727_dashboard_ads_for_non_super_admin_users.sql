-- Expose only currently active advertisement creatives to signed-in non-admin dashboards.
-- Payment and campaign-management fields remain private to the Super Admin base-table policy.
create or replace view public.active_dashboard_ads
with (security_barrier = true)
as
select
  id,
  title,
  advertiser_name,
  image_url,
  target_url,
  starts_at,
  ends_at,
  created_at
from public.super_admin_dashboard_ads
where is_active is true
  and (starts_at is null or starts_at <= now())
  and (ends_at is null or ends_at > now());

comment on view public.active_dashboard_ads is
  'Public-facing active advertisement creatives only. Excludes payment and management fields; managed by Super Admin through the base table.';

revoke all on public.active_dashboard_ads from anon, public;
grant select on public.active_dashboard_ads to authenticated;
