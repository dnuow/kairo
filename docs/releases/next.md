# Next desktop update

## Ready for testing

On Windows, Home loads its controls and recent titles before fetching artwork. Closing soon after starting a track saves pending metadata without rewriting a large library.

Discord music presence defaults to `{title}` on the first line and `{artist} / {album}` on the second. The album stays visible with cover art. Existing custom formats are preserved.

## Planned

Add two word filters to Soulseek search results. **Must contain** keeps results containing all the words entered. **Must not contain** hides results containing any of the words entered. Either field can be empty.

For example, search for `Halozy`, require `Eliminate Anthem`, and exclude `remix live` to narrow the results to the original track. Apply both filters alongside the format and free-slot filters. Editing or clearing either field should update the current results without repeating the search.
