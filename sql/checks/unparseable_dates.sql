-- severity: error
-- A date cell has text that is not a M/D/YYYY date.
select sheet_row, title, start_date, end_date
from raw.tracker_rows
where (clean.tidy(start_date) is not null and clean.try_date(start_date) is null)
   or (clean.tidy(end_date)   is not null and clean.try_date(end_date)   is null)
