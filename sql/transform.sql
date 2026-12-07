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
),
-- Each Goodreads book can be matched on its full title, or on the part
-- before or after a colon ("Magnolia Parks: The Long Way Home"). Spaces are
-- dropped so "La Rue" matches "LaRue".
goodreads_keys as (
  select g.*, replace(k.key, ' ', '') as match_key, k.form
  from raw.goodreads_rows g
  cross join lateral (values
    (clean.title_key(clean.goodreads_title(g.title)), 1),
    (clean.title_key(split_part(clean.goodreads_title(g.title), ':', 1)), 2),
    (clean.title_key(regexp_replace(clean.goodreads_title(g.title), '^[^:]*:', '')), 3)
  ) as k(key, form)
  where k.key <> ''
),
matched as (
  -- A partial-title match also needs the same author surname. When several
  -- Goodreads books fit, prefer the same author, then the fullest title.
  select distinct on (c.source, c.sheet_row)
    c.*,
    g.book_id                                      as goodreads_book_id,
    nullif(clean.try_numeric(g.my_rating), 0)      as goodreads_rating,
    nullif(clean.try_numeric(g.number_of_pages), 0)::int        as goodreads_pages,
    clean.try_numeric(g.original_publication_year)::int         as goodreads_year
  from combined c
  left join goodreads_keys g
    on g.match_key = replace(clean.title_key(c.title), ' ', '')
   and (g.form = 1 or clean.author_key(g.author) = clean.author_key(c.author))
  order by c.source, c.sheet_row,
           (clean.author_key(g.author) = clean.author_key(c.author)) desc nulls last,
           g.form, g.sheet_row
)
insert into clean.books (
  book_id, source, sheet_row, book_key, title, author, genres, status, rating,
  date_started, date_finished, days_taken, reading_period,
  page_count, page_count_source, first_publish_year,
  goodreads_book_id, goodreads_rating)
select
  m.source || ':' || m.sheet_row,
  m.source, m.sheet_row,
  clean.book_key(m.title, m.author),
  m.title, m.author, m.genres, m.status, m.rating,
  m.date_started, m.date_finished,
  m.date_finished - m.date_started,
  m.reading_period,
  -- Page count: the Goodreads edition first, Open Library's median otherwise.
  coalesce(m.goodreads_pages, (ol.payload ->> 'number_of_pages_median')::int),
  case when m.goodreads_pages is not null then 'goodreads'
       when ol.payload ->> 'number_of_pages_median' is not null then 'openlibrary' end,
  coalesce((ol.payload ->> 'first_publish_year')::int, m.goodreads_year),
  m.goodreads_book_id, m.goodreads_rating
from matched m
left join raw.openlibrary_lookups ol
  on ol.book_key = clean.book_key(m.title, m.author) and ol.found;
