-- Metric definitions. Each metric is defined once, here, and everything
-- downstream reads these views.
--
-- "Finished" = status 'finished' in clean.books.
-- Time-based metrics use date_finished, so finished books with no dates
-- (most of 2021-2023) are counted in genre_mix but not in the monthly or
-- yearly views.
-- "Pages" = Open Library's median page count across editions; books with no
-- match contribute 0 pages and are counted in books_without_pages.

create or replace view metrics.books_per_month as
select
  date_trunc('month', date_finished)::date          as month,
  count(*)                                          as books_finished,
  coalesce(sum(page_count), 0)                      as pages_read,
  count(*) filter (where page_count is null)        as books_without_pages,
  round(avg(rating), 2)                             as avg_rating
from clean.books
where status = 'finished' and date_finished is not null
group by 1;

create or replace view metrics.yearly_summary as
select
  extract(year from date_finished)::int             as year,
  count(*)                                          as books_finished,
  coalesce(sum(page_count), 0)                      as pages_read,
  round(avg(rating), 2)                             as avg_rating,
  round(avg(days_taken), 1)                         as avg_days_per_book
from clean.books
where status = 'finished' and date_finished is not null
group by 1;

-- A book with two genre tags counts once under each, so shares sum to more
-- than 100%.
create or replace view metrics.genre_mix as
select
  g                                                 as genre,
  count(*)                                          as books_finished,
  round(100.0 * count(*) /
        (select count(*) from clean.books where status = 'finished'), 1) as pct_of_finished,
  round(avg(rating), 2)                             as avg_rating
from clean.books, unnest(genres) as g
where status = 'finished'
group by 1;
