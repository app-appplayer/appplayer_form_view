import 'package:mcp_bundle/mcp_bundle.dart';

/// Adapts mcp_form's `uiDsl` render output (a widget-tree JSON:
/// Scaffold → ScrollView → Card(section) → Heading/Text/FormField/
/// DataTable/Image) back into a typed [FormDocument] so [FormView] can
/// render frozen `uiDsl` artifacts — currently the only tool-surface
/// serialisation that carries `form.patch` results (per-document table
/// rows etc.). Prefer a real document JSON once the engine exposes one.
FormDocument formDocumentFromUiDsl(
  Map<String, dynamic> tree, {
  String documentId = 'uidsl',
  String templateId = 'unknown',
  String templateVersion = '0',
}) {
  final meta = (tree['metadata'] as Map?)?.cast<String, dynamic>();
  final body = (tree['body'] as Map?)?.cast<String, dynamic>() ?? tree;
  final cards = <Map<String, dynamic>>[];
  void collectCards(Map<String, dynamic> node) {
    if (node['type'] == 'Card') {
      cards.add(node);
      return;
    }
    for (final c in ((node['children'] as List?) ?? const [])) {
      if (c is Map) collectCards(c.cast<String, dynamic>());
    }
    final inner = node['body'];
    if (inner is Map) collectCards(inner.cast<String, dynamic>());
  }

  collectCards(body);

  final data = <String, dynamic>{};
  final sections = <FormSection>[];
  for (var i = 0; i < cards.length; i++) {
    final card = cards[i];
    final blocks = <Map<String, dynamic>>[];
    var index = 0;
    for (final raw in ((card['children'] as List?) ?? const [])) {
      if (raw is! Map) continue;
      final node = raw.cast<String, dynamic>();
      final block = _blockJson(node, index);
      if (block == null) continue;
      blocks.add(block);
      index++;
      // FormField nodes carry the filled value inline; a FormDocument
      // keeps values in `data`.
      if (node['type'] == 'FormField' && node['fieldName'] != null) {
        final v = node['value'];
        if (v != null) data['${node['fieldName']}'] = v;
      }
    }
    sections.add(
      FormSection.fromJson(<String, dynamic>{
        'sectionId': '${card['id'] ?? 'section-$i'}',
        'index': i,
        if (card['title'] != null) 'title': card['title'],
        'blocks': blocks,
      }),
    );
  }

  return FormDocument(
    documentId: '${meta?['documentId'] ?? documentId}',
    templateId: '${meta?['templateId'] ?? templateId}',
    templateVersion: templateVersion,
    metadata: FormDocumentMetadata(
      author: 'uidsl',
      createdAt: DateTime.fromMillisecondsSinceEpoch(0),
    ),
    sections: sections,
    data: data,
  );
}

/// uiDsl node → canonical `FormBlock` JSON (`FormBlock.fromJson` shape).
Map<String, dynamic>? _blockJson(Map<String, dynamic> node, int index) {
  final id = '${node['id'] ?? 'b$index'}';
  final style = (node['style'] as Map?)?.cast<String, dynamic>();
  switch (node['type']) {
    case 'Heading':
      return {
        'blockId': id,
        'type': 'heading',
        'index': index,
        'level': node['level'] ?? 1,
        'content': '${node['content'] ?? ''}',
        if (style != null) 'style': style,
      };
    case 'Text':
      return {
        'blockId': id,
        'type': 'text',
        'index': index,
        'content': '${node['content'] ?? ''}',
        if (style != null) 'style': style,
      };
    case 'FormField':
      return {
        'blockId': id,
        'type': 'formField',
        'index': index,
        'fieldName': '${node['fieldName'] ?? id}',
        'fieldType': '${node['fieldType'] ?? 'text'}',
        if (style != null) 'style': style,
      };
    case 'DataTable':
    case 'Table':
      return {
        'blockId': id,
        'type': 'table',
        'index': index,
        'columns': node['columns'] ?? const [],
        // uiDsl rows are FLAT ({colId: value}); canonical rows wrap them.
        'rows': [
          for (final r in ((node['rows'] as List?) ?? const []))
            if (r is Map)
              (r.containsKey('cells') ? r : {'cells': r}),
        ],
        if (node['headerRepeat'] != null)
          'headerRepeat': node['headerRepeat'],
        if (style != null) 'style': style,
      };
    case 'Image':
      return {
        'blockId': id,
        'type': 'image',
        'index': index,
        'src': '${node['src'] ?? ''}',
        if (node['alt'] != null) 'alt': node['alt'],
        if (node['maxWidth'] != null) 'maxWidth': node['maxWidth'],
        if (style != null) 'style': style,
      };
    default:
      return null;
  }
}
