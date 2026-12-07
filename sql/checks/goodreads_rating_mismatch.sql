-- severity: warn
-- The sheet's rating and the Goodreads rating differ by a star or more.
select book_id, title, rating as sheet_rating, goodreads_rating
from clean.books
where status = 'finished' and abs(rating - goodreads_rating) >= 1
