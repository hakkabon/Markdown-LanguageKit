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

## Reference-link bindings

`MarkdownReferenceIndex` provides single-document navigation facts and issues for
reference links and images. Call `update(source:)`, then
`definition(atUTF16Offset:)` to obtain the bound definition's label range.
Forward references work; duplicate definitions retain CommonMark's first binding
and produce a duplicate notice. Complete explicit unresolved references produce
issues, while ordinary unresolved `[bracketed prose]` does not.

This first increment covers single-line full (`[text][key]`), collapsed
(`[key][]`) and parsed shortcut (`[key]`) forms with simple labels and complete,
single-line definitions. Definitions are checked with the existing CommonMark
parser, and the original resolved link/image must agree before navigation is
allowed. Code, HTML comments, inline destinations and definition titles are not
reference occurrences. Escaped/entity labels, nested-bracket captions, multiline
definitions and footnote syntax are outside this increment.

Bindings rebuild per snapshot because a definition edit can affect references
anywhere. This is not a claim of native semantic-state reuse. Consumers must bind
navigation and diagnostics to their document revision, as with table suggestions.

## Shared tooling provider and LSP

`MarkdownLanguageTooling` exports `MarkdownProvider` for diagnostics, definitions
and table repairs through the shared language-tooling contract. Editors can add
their own highlighting while delegating language policy to this provider.
`MarkdownLanguage` and `RenderedTextCore` retain their separate rendering APIs.

The `markdown-language-server` executable wraps that provider in the shared LSP
transport. See [Language server setup and verification](Docs/LanguageServer.md)
for the implemented protocol subset, a Neovim example and real-pipe smoke test.

### YAML front matter (metadata profile)

Leading `---` headers are parsed as a separate `yaml-metadata` island by YAML-LanguageKit. Top-level scalar fields and flow lists/maps use the shared Grammar/Lexer/LL pipeline. Unsupported YAML constructs receive information notices; this is not full YAML validation. Missing quote, flow-delimiter and header closers are recovery edits.

`MarkdownProvider` composes the metadata provider automatically, including for the stdio server. Editors with their own embedded-provider registry can compose `MarkdownHostProvider` with `MarkdownProvider.metadataProvider`. Both retain the host's reference/rename services outside metadata. `MarkdownFrontMatter` exposes original UTF-16 header/body bounds. A `.frontMatter` rendered block remains editable; HTML consumers should omit that block from rendered output.

See [display-text materialization](Docs/TextMaterialization.md) for text ownership, Unicode invariants and validation.
