# Display-text materialization

RenderedTextCore prepares native UTF-8 display strings when RenderedRun values
are created. This avoids repeatedly decoding Cocoa-backed substrings during
whole-document assembly, equality checks and presentation. Already-native strings
are reused. String spelling, canonical equality/hashing and UTF-16 lengths retain
their existing semantics; this is a storage conversion, not Unicode normalization.

RenderedDocument still validates complete source coverage and eagerly builds its
immutable source/display map and cached display string. Map entries reserve the
known run count, and display text is appended directly from runs without temporary
per-block strings. Public types and offset/affinity policies are unchanged.

DisplayMaterializationTests covers decomposed text and emoji crossing run
boundaries, exact UTF-8/UTF-16 spelling, repaired Cocoa input, canonical equality,
hidden/expanding runs and mapping offsets. Run `swift test` for the complete kit,
including incremental rendering and language-server tests.

Text is prepared earlier and retained in reusable values. This changes allocation
lifetimes; it does not make flat document construction sublinear. Peak memory has
not been profiled. ModEdit's ProjectionBenchmarkTests records separate parser,
document-construction and complete presentation timings for this campaign.
