-- Requirement tags on startup credits, so founders can filter /credits by what each deal asks for.
-- Keys: investor (needs an investor or accelerator connection), funded (must have raised money),
-- paystack (Paystack account), new_customer (new customers only), company_age (company age limit),
-- founder_age (founder age limit), programme (must be in a programme or be a customer of a platform first),
-- us_company (US-incorporated company), local (Nigeria or Lagos only). An empty list means open to anyone.
alter table public.startup_credits add column if not exists requirements text[] not null default '{}';

create or replace function public.credits_list() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', c.id, 'slug', c.slug, 'provider', c.provider, 'title', c.title, 'domain', c.domain, 'logo_url', c.logo_url,
      'category', c.category, 'value_text', c.value_text, 'value_usd', c.value_usd, 'description', c.description,
      'eligibility', c.eligibility, 'how_to', c.how_to, 'region', c.region, 'countries', c.countries, 'via', c.via,
      'requirements', c.requirements,
      'featured', c.featured, 'checked_at', c.checked_at, 'created_at', c.created_at,
      'apply_url', case when auth.uid() is not null then c.apply_url end,
      'code', case when auth.uid() is not null then nullif(c.code, '') end,
      'has_code', c.code <> '')
    order by c.featured desc, (c.region = 'ng') desc, c.value_usd desc nulls last, c.provider), '[]'::jsonb)
  from startup_credits c where c.active;
$$;
grant execute on function public.credits_list() to anon, authenticated;
