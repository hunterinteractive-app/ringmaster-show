-- Keep the Overview payload limited to the same totals as Show Finances.
create or replace function public.get_show_finance_summary(p_show_id uuid)
returns jsonb
language sql stable security invoker
set search_path = ''
as $$
  select public.get_show_finances(p_show_id)->'summaries';
$$;

revoke all on function public.get_show_finance_summary(uuid) from public, anon;
grant execute on function public.get_show_finance_summary(uuid) to authenticated, service_role;
