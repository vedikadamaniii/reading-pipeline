-- Idempotent: runs at the start of every pipeline run.
create schema if not exists raw;
create schema if not exists clean;
create schema if not exists metrics;
create schema if not exists ops;

-- One row per pipeline run.
create table if not exists ops.pipeline_runs (
  run_id         bigserial primary key,
  started_at     timestamptz not null default now(),
  finished_at    timestamptz,
  status         text not null default 'running',  -- running | success | failed
  tracker_rows   int,   -- titled rows in the Tracker tab
  tbr_rows       int,   -- titled rows in the TBR tab
  clean_books    int,
  new_lookups    int,
  checks_failed  int,
  checks_warned  int,
  error          text
);

-- One row per check per run, with a few sample failing rows.
create table if not exists ops.check_results (
  run_id        bigint not null references ops.pipeline_runs(run_id),
  check_name    text not null,
  severity      text not null,      -- error | warn
  description   text,
  failing_rows  int not null,
  sample        jsonb not null,
  primary key (run_id, check_name)
);

-- Raw layer: the sheet exactly as exported, every cell as text.
-- Replaced on each run; sheet_row is the row number in the sheet.
create table if not exists raw.tracker_rows (
  sheet_row   int primary key,
  year_label  text, number text, title text, author text,
  start_date  text, end_date text, days_taken text, genre text, rating text,
  run_id      bigint not null,
  loaded_at   timestamptz not null default now()
);
create table if not exists raw.tbr_rows (
  sheet_row  int primary key,
  is_read    text, title text, author text, genre text,
  run_id     bigint not null,
  loaded_at  timestamptz not null default now()
);

-- The Goodreads library export, imported by hand into its own sheet tab.
create table if not exists raw.goodreads_rows (
  sheet_row    int primary key,
  book_id      text, title text, author text, my_rating text,
  number_of_pages text, original_publication_year text,
  date_read    text, date_added text, exclusive_shelf text,
  my_review    text, isbn13 text,
  run_id       bigint not null,
  loaded_at    timestamptz not null default now()
);

-- Open Library responses, fetched once per book and kept.
create table if not exists raw.openlibrary_lookups (
  book_key    text primary key,
  fetched_at  timestamptz not null default now(),
  found       boolean not null,
  payload     jsonb
);

-- Parsing helpers. They return null instead of raising, so one bad cell
-- cannot stop the load; the checks then report the cell.
create or replace function clean.try_date(t text) returns date
language plpgsql immutable as $$
begin
  if t is null or btrim(t) !~ '^\d{1,2}/\d{1,2}/\d{4}$' then return null; end if;
  return to_date(btrim(t), 'MM/DD/YYYY');
exception when others then return null;
end $$;

-- Goodreads writes dates as YYYY/MM/DD.
create or replace function clean.try_date_ymd(t text) returns date
language plpgsql immutable as $$
begin
  if t is null or btrim(t) !~ '^\d{4}/\d{1,2}/\d{1,2}$' then return null; end if;
  return to_date(btrim(t), 'YYYY/MM/DD');
exception when others then return null;
end $$;

create or replace function clean.try_numeric(t text) returns numeric
language sql immutable as $$
  select case when btrim(t) ~ '^\d+(\.\d+)?$' then btrim(t)::numeric end
$$;

create or replace function clean.tidy(t text) returns text
language sql immutable as $$
  select nullif(btrim(regexp_replace(t, '\s+', ' ', 'g')), '')
$$;

-- Identity of a book: tidied, lower-cased title and author.
create or replace function clean.book_key(title text, author text) returns text
language sql immutable as $$
  select lower(clean.tidy(title)) || '|' || coalesce(lower(clean.tidy(author)), '')
$$;

-- Looser title match used between the two tabs: ignores case, punctuation,
-- a leading article and a plural "s" ("Thorn" / "Thorns").
create or replace function clean.title_key(title text) returns text
language sql immutable as $$
  select regexp_replace(
           regexp_replace(
             btrim(regexp_replace(lower(title), '[^a-z0-9]+', ' ', 'g')),
             '^(the|a|an) ', ''),
           's\M', '', 'g')
$$;

-- Goodreads appends the series to the title: "Title (Series, #1)".
create or replace function clean.goodreads_title(title text) returns text
language sql immutable as $$
  select clean.tidy(regexp_replace(title, '\s*\([^()]*\)\s*$', ''))
$$;

-- Author surname, for telling apart two books with the same title.
create or replace function clean.author_key(author text) returns text
language sql immutable as $$
  select (regexp_match(lower(coalesce(author, '')), '([a-z]+)[^a-z]*$'))[1]
$$;

create or replace function clean.split_genres(t text) returns text[]
language sql immutable as $$
  select coalesce(array_agg(g order by ord), '{}')
  from (select lower(clean.tidy(x)) as g, ord
        from unnest(string_to_array(coalesce(t, ''), ',')) with ordinality as u(x, ord)) s
  where g is not null
$$;

-- Clean layer: one row per book.
create table if not exists clean.books (
  book_id             text primary key,   -- '<source>:<sheet_row>', traces back to raw
  source              text not null,      -- tracker | tbr
  sheet_row           int  not null,
  book_key            text not null,
  title               text not null,
  author              text,
  genres              text[] not null,
  status              text not null,      -- finished | reading | tbr
  rating              numeric(3,2),
  date_started        date,
  date_finished       date,
  days_taken          int,
  reading_period      text,
  page_count          int,
  first_publish_year  int
);
alter table clean.books add column if not exists page_count_source   text;  -- goodreads | openlibrary
alter table clean.books add column if not exists goodreads_book_id   text;
alter table clean.books add column if not exists goodreads_rating    numeric(3,2);
