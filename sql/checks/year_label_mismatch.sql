-- severity: warn
-- A book's finish year is not in the sheet's Year label for its block.
select sheet_row, title, date_finished, reading_period as sheet_year_label
from clean.books
where date_finished is not null
  and reading_period is not null
  and position(extract(year from date_finished)::int::text in reading_period) = 0
