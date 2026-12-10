alter table public.school_payment_settings add column if not exists verification_mode text not null default 'manual' check (verification_mode in ('manual','automatic','both'));
alter table public.school_payment_settings add column if not exists bank_account_holder text;
alter table public.school_payment_settings add column if not exists bank_name text;
alter table public.school_payment_settings add column if not exists bank_account_number text;
alter table public.school_payment_settings add column if not exists bank_ifsc text;
alter table public.school_payment_settings add column if not exists bank_branch text;
alter table public.school_payment_settings add column if not exists bank_transfer_enabled boolean not null default false;
