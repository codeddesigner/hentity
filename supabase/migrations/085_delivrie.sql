-- Hentity's emails go through Delivrie (delivrie.io) once its key is in Vault as 'delivrie_api_key'.
-- Same outbox as before (at most 90 a minute, failed sends retried, Idempotency-Key stops duplicates).
-- Without the Delivrie key it keeps using Sendbyte ('sendbyte_api_key'), then Resend, exactly as before.

create or replace function public.h_outbox_flush(n int default 90) returns int
language plpgsql security definer set search_path = public, extensions as $$
declare k text; url text; prov text; room int; r record; sent int := 0;
begin
  select decrypted_secret into k from vault.decrypted_secrets where name = 'delivrie_api_key' limit 1;
  if k is not null then prov := 'delivrie'; url := 'https://delivrie.io/api/emails';
  else
    select decrypted_secret into k from vault.decrypted_secrets where name = 'sendbyte_api_key' limit 1;
    prov := 'sendbyte'; url := 'https://api.sendbyte.africa/v1/emails';
  end if;
  if k is null then return 0; end if;
  -- sends that failed: back in the queue (the idempotency key makes a retry safe)
  update email_outbox o set sent_at = null, tries = o.tries + 1, status = x.status_code, error = left(coalesce(x.error_msg, x.content::text), 300)
  from net._http_response x
  where x.id = o.req_id and o.sent_at is not null and o.sent_at > now() - interval '6 hours'
    and (x.status_code is null or x.status_code = 429 or x.status_code >= 500) and o.tries < 5;
  update email_outbox o set status = x.status_code, error = case when x.status_code >= 300 then left(x.content::text, 300) end
  from net._http_response x where x.id = o.req_id and o.status is null;
  room := least(n, 90 - (select count(*) from email_outbox where sent_at > now() - interval '1 minute'))::int;
  if room <= 0 then return 0; end if;
  for r in select id, msg from email_outbox where sent_at is null and tries < 5 order by id limit room for update skip locked loop
    update email_outbox set sent_at = now(), status = null, error = null,
      req_id = net.http_post(url := url,
        headers := jsonb_build_object('Authorization', 'Bearer ' || k, 'Content-Type', 'application/json', 'Idempotency-Key', 'hentity-' || r.id),
        body := case when prov = 'sendbyte' then r.msg || jsonb_build_object('idempotency_key', 'hentity-' || r.id) else r.msg end,
        timeout_milliseconds := 15000)
    where id = r.id;
    sent := sent + 1;
  end loop;
  return sent;
end $$;

create or replace function public.h_resend(msgs jsonb) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare k text; i int := 0; n int;
begin
  if msgs is null then return; end if;
  if exists (select 1 from vault.decrypted_secrets where name in ('delivrie_api_key', 'sendbyte_api_key')) then
    insert into email_outbox (msg)
    select public.h_sendbyte_msg(e) from jsonb_array_elements(case when jsonb_typeof(msgs) = 'array' then msgs else jsonb_build_array(msgs) end) e;
    perform public.h_outbox_flush();
    return;
  end if;
  select decrypted_secret into k from vault.decrypted_secrets where name = 'resend_review_alerts' limit 1;
  if k is null then return; end if;
  if jsonb_typeof(msgs) = 'object' then
    perform net.http_post(url := 'https://api.resend.com/emails', headers := jsonb_build_object('Authorization', 'Bearer ' || k, 'Content-Type', 'application/json'), body := msgs);
    return;
  end if;
  n := jsonb_array_length(msgs);
  while i < n loop
    perform net.http_post(url := 'https://api.resend.com/emails/batch', headers := jsonb_build_object('Authorization', 'Bearer ' || k, 'Content-Type', 'application/json'),
      body := (select jsonb_agg(e) from jsonb_array_elements(msgs) with ordinality t(e, o) where o > i and o <= i + 100));
    i := i + 100;
  end loop;
exception when others then raise warning 'email send failed: %', sqlerrm;
end $$;

revoke execute on function public.h_resend(jsonb), public.h_outbox_flush(int) from public, anon, authenticated;
