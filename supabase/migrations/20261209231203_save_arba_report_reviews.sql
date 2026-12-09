-- A successful opening is recorded for the signed-in reviewer and the
-- exact generated version. Requeuing a report increments its generation.
create table public.arba_report_reviews (
  artifact_id uuid not null references public.show_report_artifacts(id) on delete cascade,
  generation integer not null,
  reviewed_by uuid not null default auth.uid() references auth.users(id) on delete cascade,
  reviewed_at timestamptz not null default now(),
  primary key (artifact_id, generation, reviewed_by)
);

create index arba_report_reviews_reviewer_idx on public.arba_report_reviews(reviewed_by);

alter table public.arba_report_reviews enable row level security;
revoke all on table public.arba_report_reviews from public, anon, authenticated;
grant select on table public.arba_report_reviews to authenticated;
grant insert (artifact_id, generation) on table public.arba_report_reviews to authenticated;

create policy "Reviewers can read their ARBA report history"
  on public.arba_report_reviews for select to authenticated
  using (
    reviewed_by = (select auth.uid())
    and exists (
      select 1 from public.show_report_artifacts a
      where a.id = arba_report_reviews.artifact_id
        and a.report_name = 'arba_report'
        and public.user_can_finalize_show(a.show_id, (select auth.uid()))
    )
  );

create policy "Reviewers can record the current ARBA report version"
  on public.arba_report_reviews for insert to authenticated
  with check (
    reviewed_by = (select auth.uid())
    and exists (
      select 1 from public.show_report_artifacts a
      where a.id = arba_report_reviews.artifact_id
        and a.generation = arba_report_reviews.generation
        and a.report_name = 'arba_report'
        and a.is_current
        and a.artifact_status = 'generated'
        and nullif(a.storage_bucket, '') is not null
        and nullif(a.storage_path, '') is not null
        and public.user_can_finalize_show(a.show_id, (select auth.uid()))
    )
  );

notify pgrst, 'reload schema';
