## 0.1.1 - 2026-12-02

- `mcp_bundle` `^0.4.16` (a whole number in an expression stays a whole number).

## 0.1.0 - 2026-07-04 - Initial release

### Added
- **`FormView`** — read-only Flutter render of an `mcp_form` `FormDocument` (borders, fonts, shading, tables, images) on a paper sheet, with `paged` / `sectionPerPage` page models.
- **`FormViewController`** — `capturePng()` for image capture and a `selectedBlockId` highlight.
- **Block tagging** (`MetaData {type: formBlock, id}`) for LLM coordinate scans; `onBlockTap(FormBlockRef)` for inspector / editor seeds.
- **`formDocumentFromUiDsl`** — reverse-maps a `form.render {format: 'uiDsl'}` tree back to a `FormDocument`.
