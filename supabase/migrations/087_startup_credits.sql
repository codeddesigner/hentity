-- Startup credits & perks directory (hentity.com/credits).
-- Anyone can browse the list; the apply link and any promo code are only returned to signed-in members.
-- Nigerian offers are tagged region = 'ng' and listed first.

create table if not exists public.startup_credits (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique,
  provider text not null,                 -- company giving the credit, e.g. "Amazon Web Services"
  title text not null,                    -- the offer, e.g. "AWS Activate"
  domain text not null default '',        -- provider's website domain, used for the logo
  logo_url text not null default '',      -- optional override
  category text not null default 'Other', -- Cloud & hosting, AI, Dev tools, Payments & banking, Marketing, Sales & CRM, Productivity, Design, Analytics, HR & legal, Customer support, Security, Connectivity, Workspace, Other
  value_text text not null default '',    -- "Up to $100,000 in credits", "50% off for 12 months"
  value_usd numeric,                      -- rough dollar value for sorting
  description text not null default '',
  eligibility text not null default '',
  how_to text not null default '',
  apply_url text not null default '',
  code text not null default '',
  region text not null default 'global' check (region in ('ng', 'africa', 'global')),
  countries text[] not null default '{}',
  via text not null default '',           -- if it's unlocked through a programme, e.g. "Google for Startups"
  source_url text not null default '',
  checked_at date not null default current_date,
  featured boolean not null default false,
  active boolean not null default true,
  opens int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists startup_credits_list on public.startup_credits (active, region, category);
alter table public.startup_credits enable row level security;
drop policy if exists "credits admin" on public.startup_credits;
create policy "credits admin" on public.startup_credits for all using (public.is_admin()) with check (public.is_admin());
-- no public select policy: everyone reads through the functions below, which hide links from signed-out visitors

create or replace function public.credits_list() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', c.id, 'slug', c.slug, 'provider', c.provider, 'title', c.title, 'domain', c.domain, 'logo_url', c.logo_url,
      'category', c.category, 'value_text', c.value_text, 'value_usd', c.value_usd, 'description', c.description,
      'eligibility', c.eligibility, 'how_to', c.how_to, 'region', c.region, 'countries', c.countries, 'via', c.via,
      'featured', c.featured, 'checked_at', c.checked_at, 'created_at', c.created_at,
      'apply_url', case when auth.uid() is not null then c.apply_url end,
      'code', case when auth.uid() is not null then nullif(c.code, '') end,
      'has_code', c.code <> '')
    order by c.featured desc, (c.region = 'ng') desc, c.value_usd desc nulls last, c.provider), '[]'::jsonb)
  from startup_credits c where c.active;
$$;
grant execute on function public.credits_list() to anon, authenticated;

-- A member opens a deal: count it, return the link
create or replace function public.credit_open(cid uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c startup_credits;
begin
  if auth.uid() is null then raise exception 'Sign in to get this deal' using errcode = 'P0001'; end if;
  update startup_credits set opens = opens + 1 where id = cid and active returning * into c;
  if c.id is null then raise exception 'This deal isn’t available any more' using errcode = 'P0001'; end if;
  return jsonb_build_object('apply_url', c.apply_url, 'code', nullif(c.code, ''));
end $$;
grant execute on function public.credit_open(uuid) to authenticated;
revoke execute on function public.credit_open(uuid) from anon;

-- Admin: everything, including hidden ones and open counts
create or replace function public.credits_admin() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = 'P0001'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(c) order by c.active desc, (c.region = 'ng') desc, c.provider), '[]') from startup_credits c);
end $$;
grant execute on function public.credits_admin() to authenticated;
