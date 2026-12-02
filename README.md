# Markdown-LanguageKit

Use `MarkdownLanguage` for incremental Markdown projection, inline recovery and fenced-language regions. Keep one `MarkdownRenderedText` per document and pass each edit in UTF-16 source coordinates.

The independent `RenderedTextCore` product provides block and run types, source edits, and source-to-display mapping for any renderer. Its target depends only on Foundation. Neither product depends on ModEdit.

Run `swift test` to exercise Markdown rendering, incremental edits, range ownership and projection conformance.
