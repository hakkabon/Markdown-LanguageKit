# Markdown-LanguageKit

Use `MarkdownLanguage` for incremental Markdown projection, inline recovery and fenced-language regions. Keep one `MarkdownRenderedText` per document and pass each edit in UTF-16 source coordinates.

The independent `RenderedTextCore` product provides block and run types, source edits, and source-to-display mapping for any renderer. Its target depends only on Foundation. Neither product depends on ModEdit.

Run `swift test` to exercise Markdown rendering, incremental edits, range ownership and projection conformance.

## Optional table consistency fixes

`MarkdownTableRecovery.suggestions(in:)` returns UTF-16 insertion facts for short
rows in recognized top-level GFM tables. Short rows are valid Markdown, so these
are optional suggestions rather than syntax errors. Applying a suggestion makes
missing empty cells explicit without changing existing cell content, whitespace,
escapes or line endings. Extra cells are never deleted.

For live documents, keep a `MarkdownTableRecoverySession`, apply `SourceEdit`
values, and read its `suggestions`. It shares the existing incremental block
pipeline and caches table-relative facts with exact source checks. Edits above an
unchanged table reuse those facts and relocate their ranges. `parsedTableCount`
and `reusedTableCount` describe table-analysis work on the most recent update.

Code fences, indented code, ordinary pipe-containing prose and tables nested in
containers are excluded from this initial feature. Unrecognized/missing table
separator rows are not invented. Consumers should present these facts as
informational actions and bind them to their document revision before applying.
