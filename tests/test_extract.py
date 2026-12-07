import pytest

from pipeline.extract import SchemaDrift, parse_tbr, parse_tracker

TRACKER = (
    "Year,Number,Title,Author,Start Date,End Date,Days Taken,Genre,Rating (1-5)\n"
    '2024,1,Dune ,Frank Herbert,6/1/2024,6/9/2024,8,"Scifi, Classic",4.5\n'
    ",2,,,,,,,\n"
)
TBR = "TBR:,,,\n,,,\nRead,Book,Author,Genre\nTRUE,Emma,Jane Austen,Classic\n"


def test_tracker_rows_keep_raw_text_and_sheet_row():
    rows = parse_tracker(TRACKER)
    assert rows[0] == {
        "sheet_row": 2, "year_label": "2024", "number": "1", "title": "Dune ",
        "author": "Frank Herbert", "start_date": "6/1/2024", "end_date": "6/9/2024",
        "days_taken": "8", "genre": "Scifi, Classic", "rating": "4.5",
    }
    assert rows[1]["sheet_row"] == 3 and rows[1]["title"] == ""


def test_tbr_header_is_found_below_the_title_lines():
    rows = parse_tbr(TBR)
    assert rows == [{"sheet_row": 4, "is_read": "TRUE", "title": "Emma",
                     "author": "Jane Austen", "genre": "Classic"}]


def test_renamed_column_is_reported():
    with pytest.raises(SchemaDrift, match="Rating"):
        parse_tracker(TRACKER.replace("Rating (1-5)", "Stars"))
