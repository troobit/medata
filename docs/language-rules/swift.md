# Swift and SwiftUI rules

- With `MemberImportVisibility` enabled, importing the module containing a
  wrapper does not make members of its dependency types visible. Import the
  defining module explicitly where its properties are read, including inside
  SwiftUI closures and key paths. Example: a readout carrying `GlucoseSnapshot`
  and `ActivityEvent` requires `GlucoseWidgetShared` and `Persistence` at the view.
- A Form section with both a header and footer uses `Section { ... } header:
  { Text(...) } footer: { Text(...) }`. The title-string convenience initializer
  does not accept the same trailing footer shape.
