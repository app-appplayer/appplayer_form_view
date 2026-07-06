/// Read-only Flutter viewer for mcp_form documents.
///
/// Renders a [FormDocument] as the ACTUAL paper form — the template's own
/// borders, font effects, shading, tables and images on a white sheet —
/// so both people and LLMs see the document, not its schema. Blocks are
/// tagged (MetaData) for coordinate scans, tappable for inspectors and
/// editors, and the whole sheet captures to PNG.
library;

export 'src/form_view.dart'
    show FormView, FormViewController, FormBlockRef;
export 'src/uidsl_adapter.dart' show formDocumentFromUiDsl;
