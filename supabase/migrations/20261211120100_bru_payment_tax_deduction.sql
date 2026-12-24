alter table public.expedisi_bru_payments add column if not exists tax_deduction numeric(14,2) not null default 0;
