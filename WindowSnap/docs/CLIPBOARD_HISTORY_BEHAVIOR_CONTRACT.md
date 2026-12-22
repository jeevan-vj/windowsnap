# Clipboard history behavior contract

WindowSnap copies the selected item and sends Cmd+V only to the app that opened clipboard history. Preserve these behaviors during UI refactors and version any changes.

## Data flow

```
ClipboardManager.getHistory()
  -> history (pinned first, then unpinned; newest first within each group)
  -> applySearchFilter(searchText, typeFilters)
  -> filteredHistory
  -> buildDisplayItems()
  -> displayItems ([header | item]*)
  -> tableView + selectedIndex
```

## Search

- Placeholder: "Search Clipboard..."
- Debounce: 250ms after typing
- Matches (case-insensitive): `preview`, `content`, `type.displayName`
- When search is non-empty: filtered results re-sort pinned/unpinned by timestamp (newest first)
- Escape while search focused and non-empty: clears search and re-filters; does not close window
- Escape when search empty or not editing: closes window
- Cmd+F: focus search field
- Return while the search field has focus: the field editor starts the same guarded paste flow as the table.
- Up/Down while the search field is focused: move the list selection (so you can filter, then arrow + Return without leaving the field)

## Type filters

- Chips: Text, URL, Rich Text, Image, File (multi-select)
- Combined with search via AND semantics
- Active chips use accent styling; inactive use secondary styling

## Selection

- Header rows ("Pinned", "Recent") are not selectable
- `selectedIndex` tracks selected row; synced with `tableView.selectedRow`
- After filter changes: selection resets to first selectable item row
- Arrow Up/Down skip header rows
- Pin toggle preserves selection on same item id after reorder

## Keyboard actions

| Input | Action |
|-------|--------|
| Enter / Return | Copy the selection, start the guarded paste flow and hide the window |
| Cmd+C | Copy selected item without paste |
| Cmd+P | Toggle pin on selected item |
| Cmd+Backspace | Delete selected item |
| Cmd+Shift+Backspace | Clear all history (with confirmation) |
| Space | Toggle Quick Look popover for selected item |
| Tab | Toggle focus between search field and table |
| Double-click row | Same as Enter (paste flow) |

## Paste flow (v2)

1. When clipboard history opens, record the frontmost app as `previousApp`.
2. On selection, cancel any pending paste, copy the item and record the clipboard change count. If the target is missing, has quit or is WindowSnap itself, stop after copying.
3. Request activation if needed. Check which app has focus immediately and on activation notifications. If no check confirms focus within 600 ms, check once more and cancel unless `previousApp` is frontmost.
4. Once the target has focus, wait 60 ms. Cancel if the target loses focus during that interval, even if it regains focus.
5. Recheck the app’s identity, focus and clipboard change count immediately before sending Cmd+V. Send it once, directly to the target process.

A clipboard change or a newer selection cancels the pending paste. Late callbacks cannot revive it. If activation fails and the clipboard still holds the item, you can paste it manually.

## History refresh

- While the window is visible, history change notifications trigger a check for changes to item order, identity, pin state, timestamps or URL previews. WindowSnap reapplies the current filters when the history changes.
- Clearing history purges cached items and images even when the window is hidden. Disabling URL previews removes cached titles and icons without deleting clipboard items.

## Footer

- Hints: Paste, Delete, Pin, Copy, Close (static)
- Count: `"N items"` or `"N of M"` when filtering; includes filter names when type chips active

## Clear history

- Trash button shows confirmation alert before clearing
- Disabled when history is empty

## Accessibility

- Search field, clear button, filter chips, table, and row action buttons must retain accessibility labels
