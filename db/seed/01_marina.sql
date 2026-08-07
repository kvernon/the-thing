-- F1 seed — one marina for local development.
-- Seeds re-run on every `npm run db:seed`, so each insert must be idempotent.

insert into marina (name, timezone)
select 'Harborview Marina', 'America/New_York'
where not exists (
  select 1 from marina where name = 'Harborview Marina'
);
