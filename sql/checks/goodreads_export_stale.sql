-- severity: warn
-- The Goodreads export has had nothing added for over 30 days; re-import it.
select max(clean.try_date_ymd(date_added)) as newest_date_added, count(*) as goodreads_rows
from raw.goodreads_rows
having max(clean.try_date_ymd(date_added)) < current_date - 30
