-- severity: warn
-- A TBR book is ticked as read but has no Tracker row.
select t.sheet_row, clean.tidy(t.title) as title, clean.tidy(t.author) as author
from raw.tbr_rows t
where upper(btrim(t.is_read)) = 'TRUE' and clean.tidy(t.title) is not null
  and not exists (
    select 1 from raw.tracker_rows r
    where clean.title_key(r.title) = clean.title_key(t.title))
