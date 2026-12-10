# Markdown language server

The `markdown-language-server` executable exposes the same `MarkdownProvider`
used by ModEdit. It supplies live reference/table diagnostics, reference-link and
image definitions, and table quick fixes. It does not depend on ModEdit, AppKit,
a preview window, or files on disk. Open buffers, including `untitled:` URIs,
are owned by the client.

## Build and run

```sh
swift build -c release --product markdown-language-server
.build/release/markdown-language-server --stdio
```

Configure an LSP client to launch the absolute executable path with `--stdio`
for the `markdown` language ID. The executable uses Content-Length framed JSON-RPC
on stdin/stdout. Logs go to stderr. Do not put a shell banner or `print` wrapper
in front of the process. `--help` prints ordinary help and is not protocol mode.

## Implemented workflow

- Initialize, initialized, shutdown and exit.
- Open/close and incremental/full-text changes, with UTF-16 positions.
- Versioned diagnostic publication, including clearing diagnostics on close.
- Definition requests for the kit's single-document Markdown reference forms.
- Quick-fix code actions for informational table consistency suggestions.
- References with optional declaration inclusion, Prepare Rename and safe label Rename.
- Validated reference-label completion and hover; full semantic tokens for labels
  and the composed YAML metadata provider.

The server advertises completion, hover, full semantic tokens, definitions,
references, negotiated rename/quick fixes and text synchronization.
Quick fixes require client support for versioned document changes and literal
code actions; clients without those capabilities still receive diagnostics and
definition results.
Formatting, completion resolution/snippets, semantic-token range/delta, workspace
indexing and cross-document Markdown bindings are not advertised. Completion and
hover exclude code, HTML and embedded metadata. Semantic colors describe the
currently supported bindings and metadata, not a full Markdown syntax theme.
The composed provider also supplies YAML metadata diagnostics and repairs. Existing MarkdownReferenceIndex/table syntax limitations still apply.
The LaTeX executable remains responsible for its separate project/include/citation
workflow; both executables share the transport driver and frame decoder.

Changes in one notification are sequential and committed atomically. Stale
client versions, reversed ranges and split-surrogate edits are rejected through
a log notification without advancing the accepted document version. Positions
past line/document ends clamp to the corresponding end. Single-range edits reach
the provider incrementally; multi-change notifications conservatively submit one
whole-document replacement after validating the complete batch.

Quick fixes are returned as versioned `WorkspaceEdit.documentChanges`. The client
applies them; the server never writes files or edits buffers autonomously. A
client must reject an edit when its document version differs. Code actions are
computed from current diagnostics and include only provider-approved literal
replacements linked to the requested diagnostic range.

Protocol references: [LSP 3.17 specification](https://microsoft.github.io/language-server-protocol/specifications/lsp/3.17/specification/)
and its [position/versioned-edit model](https://raw.githubusercontent.com/microsoft/language-server-protocol/gh-pages/_specifications/lsp/3.17/metaModel/metaModel.json).

## Neovim example

Use an absolute binary path. This setup starts the process only for Markdown
buffers and maps definition/code-action commands for that buffer:

```lua
vim.api.nvim_create_autocmd('FileType', {
  pattern = 'markdown',
  callback = function()
    vim.lsp.start({
      name = 'hakkabon-markdown',
      cmd = { '/absolute/path/markdown-language-server', '--stdio' },
      root_dir = vim.fn.getcwd(),
    })
    vim.keymap.set('n', 'gd', vim.lsp.buf.definition, { buffer = 0 })
    vim.keymap.set({ 'n', 'v' }, '<leader>ca', vim.lsp.buf.code_action, { buffer = 0 })
  end,
})
```

The configuration follows the [Neovim LSP client documentation](https://neovim.io/doc/user/lsp.html#vim.lsp.start()).
The automated verification below uses a real stdio client; this checkout does
not require Neovim. VS Code requires an LSP client extension that launches this
command; a VS Code extension is not bundled in this package.

## Verify the actual executable

```sh
swift test
python3 Scripts/lsp-smoke.py .build/debug/markdown-language-server
```

The smoke client fragments headers, exercises multibyte UTF-8/UTF-16 edits,
definition rebinding and code actions, rejects stale/invalid batches, checks close
and shutdown, and tests malformed EOF. It fails on timeouts, unexpected unframed
stdout, stderr during normal operation or an incorrect exit status.

## Reference-label rename

References and Rename use MarkdownReferenceIndex through the shared provider.
They apply to the existing single-document literal reference forms, not headings,
footnotes or cross-document links. Rename requires versioned document changes and
returns the current client version. New labels use letters, digits, spaces or
_:.+-. Duplicate/colliding definitions and newly captured unresolved references
are rejected. A candidate parse also prevents previously plain `[new-label]`
prose from unexpectedly becoming a shortcut link.

Visible captions remain unchanged. Renaming `[key]: /target` to `next` changes
`[caption][key]` to `[caption][next]`; `[key][]` and `[key]` become `[key][next]`.
Image references follow the same rule. Code examples are untouched. The operation
validates a fresh candidate reference index; no semantic-reuse claim is made.
Use `vim.lsp.buf.references()` and `vim.lsp.buf.rename()` in an attached client.

## Cancellation

The shared stdio reader accepts `$/cancelRequest` while work is active. Queued
queries are skipped and active tasks receive cooperative cancellation; a
cancelled request gets one -32800 response. Unknown or completed IDs are ignored,
and a later request may reuse an ID. Notifications that synchronize text are
never cancelled. A synchronous provider must finish before later edits execute,
so cancellation cannot corrupt the document revision or race its analysis.
