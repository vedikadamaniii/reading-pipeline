-- severity: warn
-- The author's surname is spelled differently in the sheet and on Goodreads.
select b.book_id, b.title, b.author as sheet_author, clean.tidy(g.author) as goodreads_author
from clean.books b
join raw.goodreads_rows g on g.book_id = b.goodreads_book_id
where clean.author_key(b.author) is distinct from clean.author_key(g.author)
