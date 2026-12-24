# Changelog

## [1.0.3] — 2026-12-24

- Undo works after renumbering files, and can be tried again if it fails.
- Quitting waits for changes that are still being written.
- Remove location clears coordinates it used to leave behind.
- One bad file no longer stops a whole import.
- ExifTool has its latest security update, and reading many photos is faster.

## [1.0.2] — 2026-12-19

- With backups on, Metadata Kit changes nothing if it can't make the backup folder, and tells you why.
- If writing to a file fails part-way, the original is put back from its backup.
- You now get a warning when a change couldn't be added to History.

## [1.0.1] — 2026-12-11

- The file list now fits the window, so you no longer scroll sideways to see the new dates.
- The "After Change" column shows the full new date; hover over it to see the seconds.
- "File Created" starts hidden; right-click the column header to show it.
- History no longer shows grey striped rows when there are only a few changes.

## [1.0.0] — 2026-12-10

- Change the dates of photos and videos in batches: set, shift, number in sequence, read from file names or copy between dates
- Writes EXIF, XMP, IPTC, QuickTime and Finder dates, including RAW files and their XMP sidecars
- Set or convert the time zone, set or remove the location, and rename files from their dates
- See every new date before it is written, and undo any batch from History
- Needs Attention lists files with missing or conflicting dates
- Includes the metadatakit command-line tool
