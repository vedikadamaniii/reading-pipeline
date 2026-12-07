-- severity: error
-- A book was finished before it was started.
select sheet_row, title, start_date, end_date
from raw.tracker_rows
where clean.try_date(end_date) < clean.try_date(start_date)
