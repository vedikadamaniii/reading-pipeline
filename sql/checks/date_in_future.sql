-- severity: error
-- A start or end date is later than today.
select sheet_row, title, start_date, end_date
from raw.tracker_rows
where greatest(clean.try_date(start_date), clean.try_date(end_date)) > current_date + 1
