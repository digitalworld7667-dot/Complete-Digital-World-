-- The dashboard ad feed is read-only for signed-in users.
-- Revoke default view privileges before granting only SELECT.
revoke all on public.active_dashboard_ads from anon, authenticated, public;
grant select on public.active_dashboard_ads to authenticated;
