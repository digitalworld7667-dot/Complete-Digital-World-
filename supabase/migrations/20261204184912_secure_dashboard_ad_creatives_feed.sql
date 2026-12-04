create table public.dashboard_ad_creatives (
  id uuid primary key references public.super_admin_dashboard_ads(id) on delete cascade,
  title text not null,
  advertiser_name text not null,
  image_url text not null,
  target_url text not null,
  starts_at timestamptz,
  ends_at timestamptz,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

alter table public.dashboard_ad_creatives enable row level security;
revoke all on public.dashboard_ad_creatives from anon, authenticated, public;
grant select on public.dashboard_ad_creatives to authenticated;

create policy "Signed-in users can read active dashboard ad creatives"
on public.dashboard_ad_creatives
for select
to authenticated
using (
  is_active is true
  and (starts_at is null or starts_at <= now())
  and (ends_at is null or ends_at > now())
);

create or replace function private.sync_dashboard_ad_creative()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.dashboard_ad_creatives (
    id, title, advertiser_name, image_url, target_url,
    starts_at, ends_at, is_active, created_at
  )
  values (
    new.id, new.title, new.advertiser_name, new.image_url, new.target_url,
    new.starts_at, new.ends_at, new.is_active, new.created_at
  )
  on conflict (id) do update set
    title = excluded.title,
    advertiser_name = excluded.advertiser_name,
    image_url = excluded.image_url,
    target_url = excluded.target_url,
    starts_at = excluded.starts_at,
    ends_at = excluded.ends_at,
    is_active = excluded.is_active,
    created_at = excluded.created_at;
  return new;
end;
$$;

revoke all on function private.sync_dashboard_ad_creative() from public, anon, authenticated;

create trigger sync_dashboard_ad_creative
after insert or update of title, advertiser_name, image_url, target_url, starts_at, ends_at, is_active
on public.super_admin_dashboard_ads
for each row
execute function private.sync_dashboard_ad_creative();

insert into public.dashboard_ad_creatives (
  id, title, advertiser_name, image_url, target_url,
  starts_at, ends_at, is_active, created_at
)
select
  id, title, advertiser_name, image_url, target_url,
  starts_at, ends_at, is_active, created_at
from public.super_admin_dashboard_ads
on conflict (id) do update set
  title = excluded.title,
  advertiser_name = excluded.advertiser_name,
  image_url = excluded.image_url,
  target_url = excluded.target_url,
  starts_at = excluded.starts_at,
  ends_at = excluded.ends_at,
  is_active = excluded.is_active,
  created_at = excluded.created_at;
