-- severity: error
-- A rating is not a number between 0 and 5.
select sheet_row, title, rating
from raw.tracker_rows
where clean.tidy(rating) is not null
  and (clean.try_numeric(rating) is null or clean.try_numeric(rating) not between 0 and 5)
