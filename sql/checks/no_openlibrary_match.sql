-- severity: warn
-- A finished book has no Open Library match, so no page count.
select b.book_id, b.title, b.author
from clean.books b
join raw.openlibrary_lookups ol on ol.book_key = b.book_key
where b.status = 'finished' and (not ol.found or b.page_count is null)
