/**
 * Google Apps Script for the reading sheet (Extensions > Apps Script).
 *
 * Adds a "Reading Tracker" menu. Its one item copies books from the
 * Goodreads tab's want-to-read shelf into the TBR tab, skipping any title
 * already on the Tracker or TBR tab. It only fills empty TBR rows or appends
 * new ones; it never changes a row that already has a book in it.
 *
 * Run it after re-importing the Goodreads export into the Goodreads tab.
 */
const GOODREADS_TAB = 'Goodreads';
const TRACKER_TAB = 'Tracker';
const TBR_TAB = 'TBR';

function onOpen() {
  SpreadsheetApp.getUi()
    .createMenu('Reading Tracker')
    .addItem('Add Goodreads want-to-read to TBR', 'addWantToReadToTbr')
    .addToUi();
}

// Same matching rule as clean.title_key in the pipeline's sql/schema.sql:
// ignore case, punctuation, a leading article, plural "s" and spaces.
function titleKey(title) {
  return String(title).toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ').trim()
    .replace(/^(the|a|an) /, '')
    .replace(/s\b/g, '')
    .replace(/ /g, '');
}

// Goodreads appends the series: "Title (Series, #1)".
function goodreadsTitle(title) {
  return String(title).replace(/\s*\([^()]*\)\s*$/, '').replace(/\s+/g, ' ').trim();
}

function findHeaderRow(values, firstCell) {
  for (let i = 0; i < Math.min(values.length, 10); i++) {
    if (String(values[i][0]).trim() === firstCell) return i;
  }
  throw new Error('Could not find the header row starting with "' + firstCell + '".');
}

function addWantToReadToTbr() {
  const ss = SpreadsheetApp.getActive();
  const ui = SpreadsheetApp.getUi();
  const tabs = {};
  for (const name of [GOODREADS_TAB, TRACKER_TAB, TBR_TAB]) {
    tabs[name] = ss.getSheetByName(name);
    if (!tabs[name]) { ui.alert('No tab named "' + name + '".'); return; }
  }

  const known = new Set();
  const tracker = tabs[TRACKER_TAB].getDataRange().getValues();
  const trackerTitle = tracker[0].indexOf('Title');
  tracker.slice(1).forEach(r => { if (r[trackerTitle]) known.add(titleKey(r[trackerTitle])); });

  const tbrSheet = tabs[TBR_TAB];
  const tbr = tbrSheet.getDataRange().getValues();
  const head = findHeaderRow(tbr, 'Read');
  const col = name => tbr[head].map(h => String(h).trim()).indexOf(name);
  const readCol = col('Read'), bookCol = col('Book'), authorCol = col('Author');
  const emptyRows = [];  // 1-based sheet rows below the header with no book
  for (let i = head + 1; i < tbr.length; i++) {
    if (String(tbr[i][bookCol]).trim()) known.add(titleKey(tbr[i][bookCol]));
    else emptyRows.push(i + 1);
  }

  const gr = tabs[GOODREADS_TAB].getDataRange().getValues();
  const g = name => gr[0].indexOf(name);
  const added = [];
  let nextNewRow = tbr.length + 1;
  gr.slice(1).forEach(r => {
    if (String(r[g('Exclusive Shelf')]).trim() !== 'to-read') return;
    const title = goodreadsTitle(r[g('Title')]);
    const key = titleKey(title);
    if (!title || known.has(key)) return;
    known.add(key);
    let row = emptyRows.shift();
    if (!row) {
      row = nextNewRow++;
      tbrSheet.getRange(row, readCol + 1).insertCheckboxes();
    }
    tbrSheet.getRange(row, bookCol + 1).setValue(title);
    tbrSheet.getRange(row, authorCol + 1).setValue(String(r[g('Author')]).replace(/\s+/g, ' ').trim());
    added.push(title);
  });

  ui.alert(added.length
    ? 'Added ' + added.length + ' book(s) to TBR:\n\n' + added.join('\n')
    : 'Nothing to add: every want-to-read book is already in the sheet.');
}
