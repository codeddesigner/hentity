import re, sys, json
sys.path.insert(0, __import__('os').path.dirname(__file__))
from credits_data import *

rows = []
def slug(*parts):
    s = re.sub(r'[^a-z0-9]+', '-', ' '.join(parts).lower()).strip('-')
    return s[:80]

for p, d, c, desc in PAYSTACK_PARTNERS:
    rows.append(dict(slug=slug(p, 'paystack-perk'), provider=p, title=f'{p} perk for Paystack startups', domain=d, category=c,
        value_text='Exclusive startup perk', value_usd=None, description=desc, eligibility=PS_ELIG, how_to=PS_HOW,
        apply_url=PAYSTACK_BUNDLE, region='ng', countries=['NG'], via='Paystack Startup Perks Bundle', source_url=PAYSTACK_BUNDLE))
for p, t, d, c, v, usd, desc in PAYSTACK_SMB:
    rows.append(dict(slug=slug(t, 'smb'), provider=p, title=t, domain=d, category=c, value_text=v, value_usd=usd, description=desc,
        eligibility=SMB_ELIG, how_to=SMB_HOW, apply_url=PAYSTACK_SMB_URL, region='ng', countries=['NG'], via='Paystack Small Business Bundle',
        source_url=PAYSTACK_SMB_URL, featured=p in ('Paystack', 'Canva')))
for p, t, d, c, v, usd, desc, el, how, url, src in NG_PROGRAMS:
    rows.append(dict(slug=slug(t), provider=p, title=t, domain=d, category=c, value_text=v, value_usd=usd, description=desc,
        eligibility=el, how_to=how, apply_url=url, region='ng', countries=['NG'], via='', source_url=src, featured=p in ('NITDA', 'Galaxy Backbone')))
for p, t, d, c, v, usd, desc, el, url in GLOBAL:
    africa = 'Africa' in t or p == 'Tony Elumelu Foundation'
    rows.append(dict(slug=slug(t), provider=p, title=t, domain=d, category=c, value_text=v, value_usd=usd, description=desc,
        eligibility=el, how_to='Apply on ' + p + '’s startup page.', apply_url=url, region='africa' if africa else 'global',
        countries=[], via='', source_url=url, featured=p in ('Amazon Web Services', 'Google Cloud', 'Microsoft', 'Cloudflare')))

seen = set()
for r in rows:
    while r['slug'] in seen: r['slug'] += '-2'
    seen.add(r['slug'])

print(len(rows), file=sys.stderr)
data = json.dumps(rows, ensure_ascii=False)
sql = ("insert into public.startup_credits (slug, provider, title, domain, category, value_text, value_usd, description, eligibility, how_to, apply_url, region, countries, via, source_url, featured, checked_at)\n"
       "select slug, provider, title, coalesce(domain,''), category, value_text, value_usd, description, eligibility, how_to, apply_url, region, "
       "coalesce(array(select jsonb_array_elements_text(r.j->'countries')), '{}'), coalesce(via,''), source_url, coalesce(featured,false), current_date\n"
       "from jsonb_array_elements($j$" + data.replace('$j$', '') + "$j$::jsonb) r(j), jsonb_to_record(r.j) as x(slug text, provider text, title text, domain text, category text, value_text text, value_usd numeric, description text, eligibility text, how_to text, apply_url text, region text, via text, source_url text, featured bool)\n"
       "on conflict (slug) do update set provider=excluded.provider, title=excluded.title, domain=excluded.domain, category=excluded.category, value_text=excluded.value_text, value_usd=excluded.value_usd, description=excluded.description, eligibility=excluded.eligibility, how_to=excluded.how_to, apply_url=excluded.apply_url, region=excluded.region, countries=excluded.countries, via=excluded.via, source_url=excluded.source_url, featured=excluded.featured, checked_at=excluded.checked_at, updated_at=now();\n")
open(sys.argv[1], 'w').write(sql)
