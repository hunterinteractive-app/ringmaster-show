-- A missing row or a null address means that copies are off.
create table public.show_email_copy_preferences (
  show_id uuid not null references public.shows(id) on delete cascade,
  kind text not null check (kind in ('closeout_reports', 'checkin_sheets')),
  email text check (
    char_length(email) <= 254 and
    email ~ '^[^[:space:]@,;<>]+@[^[:space:]@,;<>]+[.][^[:space:]@,;<>]+$'
  ),
  primary key (show_id, kind)
);

alter table public.show_email_copy_preferences enable row level security;
revoke all on table public.show_email_copy_preferences from public, anon, authenticated;
grant select, insert, update on table public.show_email_copy_preferences to authenticated;
grant select on table public.show_email_copy_preferences to service_role;

create policy manage_show_email_copy_preferences
  on public.show_email_copy_preferences for all to authenticated
  using (public.user_can_manage_show_settings(show_id))
  with check (public.user_can_manage_show_settings(show_id));
