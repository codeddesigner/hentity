-- 1) Automatic reminders for unfinished submissions (drafts older than a day, and launches with requested changes).
--    Daily at 10:07 Lagos. Each person gets at most one reminder every 3 days and 3 in total per round of work,
--    only while something is still unfinished. Uses the existing "finish your page" email (nudge_email_html) and
--    respects the "Tips to finish your page" email setting. Also leaves an in-app notification.
create or replace function public.email_draft_reminders() returns int
language plpgsql security definer set search_path = public as $$
declare p record; e jsonb; m jsonb; msgs jsonb := '[]'::jsonb; n int := 0; pr record;
begin
  for p in
    select distinct pr2.owner_id uid from products pr2
    where pr2.owner_id is not null
      and ((pr2.status = 'draft' and pr2.created_at < now() - interval '1 day') or pr2.status = 'changes')
  loop
    -- at most one every 3 days, and 3 since their last finished submission
    if exists (select 1 from email_log where user_id = p.uid and kind = 'draft_reminder' and created_at > now() - interval '3 days') then continue; end if;
    if (select count(*) from email_log where user_id = p.uid and kind = 'draft_reminder'
          and created_at > coalesce((select max(submitted_at) from products where owner_id = p.uid), '-infinity')) >= 3 then continue; end if;
    e := public.nudge_email_html(p.uid, array['p_draft', 'p_changes'], null);
    if e is null then continue; end if;
    m := public.h_email_msg(p.uid, 'draft_reminder', to_char(now(), 'YYYY-MM-DD'), 'tips', e ->> 'subject', e ->> 'html');
    if m is null then continue; end if;
    msgs := msgs || jsonb_build_array(m); n := n + 1;
    select id, name, slug, status into pr from products where owner_id = p.uid and status in ('draft', 'changes') order by updated_at desc limit 1;
    insert into notifications (user_id, type, grp, title, body, link, product_id)
    values (p.uid, 'product', 'system',
      case when pr.status = 'changes' then 'Finish the changes to ' || pr.name else 'Finish your launch: ' || pr.name end,
      case when pr.status = 'changes' then 'Make the requested changes and send it back. It only takes a few minutes.' else 'Your page is saved. Add what’s missing and launch it.' end,
      case when pr.status = 'changes' then '/changes-requested?p=' || pr.slug else '/submit?id=' || pr.id end, pr.id);
  end loop;
  if n > 0 then perform public.h_resend(msgs); end if;
  return n;
end $$;
revoke execute on function public.email_draft_reminders() from public, anon, authenticated;
select cron.unschedule('hentity-draft-reminders') where exists (select 1 from cron.job where jobname = 'hentity-draft-reminders');
select cron.schedule('hentity-draft-reminders', '7 9 * * *', $$select public.email_draft_reminders()$$);   -- 10:07 Lagos

-- 2) One call that emails members about new funding listings (used by the daily funding refresh).
--    Everyone with "The Launchpad, weekly" emails on gets it once per day at most; the daily email cap doesn't apply.
create or replace function public.email_funding_update(ids uuid[]) returns int
language plpgsql security definer set search_path = public as $$
declare rows_html text; cnt int; u record; n int := 0; subj text; top text; m jsonb; msgs jsonb := '[]'::jsonb; body text;
begin
  select count(*), string_agg(
      '<tr><td style="padding:14px 0;border-top:1px solid #EAEAEA">'
      || '<a href="https://hentity.com/funding/' || o.id || '" style="font:600 15px/21px Geist,Arial,Helvetica,sans-serif;color:#0A0A0A;text-decoration:none">' || public.h_esc(o.name) || '</a>'
      || '<div style="font:400 14px/20px Geist,Arial,Helvetica,sans-serif;color:#3D3D3D;margin-top:2px">' || public.h_esc(coalesce(nullif(o.amount_text, ''), 'Funding'))
      || coalesce(' · ' || public.h_esc(nullif(o.region_label, '')), '') || '</div>'
      || '<div style="font:400 13px/18px Geist,Arial,Helvetica,sans-serif;color:#8A8A8A;margin-top:2px">'
      || case when o.deadline is not null then 'Closes ' || to_char(o.deadline, 'FMDD Mon') else 'Open now' end || '</div></td></tr>', ''
      order by o.deadline nulls last, o.amount_usd desc nulls last)
    into cnt, rows_html
  from (select * from funding_opps where id = any(ids) and active order by deadline nulls last, amount_usd desc nulls last limit 15) o;
  if coalesce(cnt, 0) = 0 then return 0; end if;
  select name into top from funding_opps where id = any(ids) and active order by amount_usd desc nulls last limit 1;
  subj := case when cnt = 1 then 'New on Hentity Funding: ' || top else cnt || ' new funding opportunities, including ' || top end;
  for u in select id, name, username from profiles p where public.h_email_ok(p.id, 'digest') loop
    body := '<p style="margin:0 0 12px">Hi ' || public.h_esc(split_part(coalesce(nullif(u.name, ''), u.username), ' ', 1)) || ',</p>'
      || '<p style="margin:0 0 20px">' || case when cnt = 1 then 'A new opportunity was added to Hentity Funding today.' else cnt || ' new opportunities were added to Hentity Funding today.' end || '</p>'
      || '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin-bottom:24px">' || rows_html || '</table>'
      || public.h_email_button('https://hentity.com/funding', 'See all open funding');
    m := public.h_email_msg(u.id, 'funding_update', to_char(now() at time zone 'Africa/Lagos', 'YYYY-MM-DD'), null, subj,
      public.h_email_layout('minimal', 'Hentity Funding', case when cnt = 1 then 'New funding for African founders' else cnt || ' new funding opportunities' end,
        'Grants, prizes, accelerators and investors open to African founders.', body, u.id,
        'You’re getting this because you’re a Hentity member and get The Launchpad emails.', 'digest', null, null, 'https://hentity.com/funding'));
    if m is not null then
      m := jsonb_set(m, '{headers}', jsonb_build_object('List-Unsubscribe', '<' || public.h_unsub_url(u.id, 'digest') || '>'));
      msgs := msgs || jsonb_build_array(m); n := n + 1;
    end if;
  end loop;
  if n > 0 then perform public.h_resend(msgs); end if;
  return n;
end $$;
revoke execute on function public.email_funding_update(uuid[]) from public, anon, authenticated;
