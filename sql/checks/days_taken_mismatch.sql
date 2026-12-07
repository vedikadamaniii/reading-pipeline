-- severity: warn
-- The sheet's Days Taken differs from end date minus start date.
select sheet_row, title, start_date, end_date, days_taken as sheet_days,
       clean.try_date(end_date) - clean.try_date(start_date) as computed_days
from raw.tracker_rows
where clean.try_numeric(days_taken) is not null
  and clean.try_date(start_date) is not null and clean.try_date(end_date) is not null
  and clean.try_numeric(days_taken) <> clean.try_date(end_date) - clean.try_date(start_date)
