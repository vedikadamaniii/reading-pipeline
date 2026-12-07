-- severity: warn
-- A book on the Goodreads read shelf has no matching row in the sheet.
select g.sheet_row, g.title, g.author, g.date_read
from raw.goodreads_rows g
where g.exclusive_shelf = 'read'
  and not exists (select 1 from clean.books b where b.goodreads_book_id = g.book_id)
