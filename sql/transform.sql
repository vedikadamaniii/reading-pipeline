-- Rebuilds clean.books from the raw layer. Runs inside one transaction with
-- the checks: if an error-level check fails, this is rolled back and
-- clean.books keeps the last good version.
truncate clean.books;

with tracker as (
  select
    sheet_row,
    clean.tidy(title)                as title,
    clean.tidy(author)               as author,
    clean.split_genres(genre)        as genres,
    clean.try_date(start_date)       as date_started,
    clean.try_date(end_date)         as date_ended,
    clean.try_numeric(rating)        as rating,
    -- The Year column is only filled on the first row of each block.
    count(clean.tidy(year_label)) over (order by sheet_row) as year_block,
    clean.tidy(year_label)           as year_label
  from raw.tracker_rows
),
tracker_books as (
  select
    *,
    max(year_label) over (partition by year_block) as reading_period,
    -- Started with no end date means still reading, even if a rating was
    -- entered early. Older books have a rating but no dates.
    case
      when date_started is not null and date_ended is null then 'reading'
      when rating is not null then 'finished'
      else 'tbr'
    end as status
  from tracker
  where title is not null
),
tbr_books as (
  -- Only titles that are not already in the Tracker tab.
  select distinct on (clean.title_key(t.title))
    t.sheet_row,
    clean.tidy(t.title)          as title,
    clean.tidy(t.author)         as author,
    clean.split_genres(t.genre)  as genres
  from raw.tbr_rows t
  where clean.tidy(t.title) is not null
    and not exists (
      select 1 from tracker_books b
      where clean.title_key(b.title) = clean.title_key(t.title))
  order by clean.title_key(t.title), t.sheet_row
),
combined as (
  select 'tracker' as source, sheet_row, title, author, genres, status,
         case when status = 'finished' then rating end        as rating,
         date_started,
         case when status = 'finished' then date_ended end    as date_finished,
         reading_period
  from tracker_books
  union all
  select 'tbr', sheet_row, title, author, genres, 'tbr',
         null, null, null, null
  from tbr_books
)
insert into clean.books
select
  c.source || ':' || c.sheet_row,
  c.source, c.sheet_row,
  clean.book_key(c.title, c.author),
  c.title, c.author, c.genres, c.status, c.rating,
  c.date_started, c.date_finished,
  c.date_finished - c.date_started,
  c.reading_period,
  (ol.payload ->> 'number_of_pages_median')::int,
  (ol.payload ->> 'first_publish_year')::int
from combined c
left join raw.openlibrary_lookups ol
  on ol.book_key = clean.book_key(c.title, c.author) and ol.found;
