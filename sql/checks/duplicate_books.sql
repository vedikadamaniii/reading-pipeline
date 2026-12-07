-- severity: error
-- The same title and author appears on more than one Tracker row.
select book_key, count(*) as times, array_agg(sheet_row order by sheet_row) as sheet_rows
from clean.books
where source = 'tracker'
group by book_key
having count(*) > 1
