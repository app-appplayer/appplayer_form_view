import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_bundle/mcp_bundle.dart';

import 'package:appplayer_form_view/appplayer_form_view.dart';

// FormView renders a typed FormDocument as the actual paper form: styled
// blocks, tables, placeholder fields, project-relative images — plus the
// LLM-driver surface (block MetaData tags, tap-to-inspect) this package
// exists for.
void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('formview_'));
  tearDown(() => tmp.existsSync() ? tmp.deleteSync(recursive: true) : null);

  FormDocument doc(
    List<Map<String, dynamic>> blocks, {
    Map<String, dynamic> data = const {},
    int sections = 1,
  }) {
    return FormDocument(
      documentId: 'd1',
      templateId: 't1',
      templateVersion: '1.0.0',
      metadata: FormDocumentMetadata(
        author: 'test',
        createdAt: DateTime(2026),
      ),
      data: data,
      sections: [
        for (var i = 0; i < sections; i++)
          FormSection.fromJson({
            'sectionId': 's$i',
            'index': i,
            'blocks': i == 0 ? blocks : const <Map<String, dynamic>>[],
          }),
      ],
    );
  }

  Future<void> pump(
    WidgetTester tester,
    FormDocument document, {
    void Function(FormBlockRef)? onTap,
    bool sectionPerPage = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FormView(
            document: document,
            imageBaseDir: tmp.path,
            onBlockTap: onTap,
            sectionPerPage: sectionPerPage,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('styled heading, placeholder field, missing-image alt', (
    tester,
  ) async {
    await pump(
      tester,
      doc([
        {
          'blockId': 'title',
          'type': 'heading',
          'index': 0,
          'level': 1,
          'content': '견 적 서',
          'style': {
            'align': 'center',
            'color': '#1A3C6E',
            'border': {'width': 2, 'color': '#1A3C6E'},
          },
        },
        {
          'blockId': 'recv',
          'type': 'formField',
          'index': 1,
          'fieldName': '수신',
          'fieldType': 'text',
        },
        {
          'blockId': 'seal',
          'type': 'image',
          'index': 2,
          'src': 'nope.png',
          'alt': '직인',
        },
      ]),
    );
    expect(find.text('견 적 서'), findsOneWidget);
    expect(find.text('《수신》'), findsOneWidget);
    expect(find.text('직인'), findsOneWidget);
  });

  testWidgets('table rows and filled field values render', (tester) async {
    await pump(
      tester,
      doc(
        [
          {
            'blockId': 'items',
            'type': 'table',
            'index': 0,
            'columns': [
              {'id': 'name', 'title': '품목', 'type': 'string'},
              {'id': 'amount', 'title': '금액', 'type': 'string'},
            ],
            'rows': [
              {
                'cells': {'name': '브래킷', 'amount': '₩2,850,000'},
              },
            ],
          },
          {
            'blockId': 'recv',
            'type': 'formField',
            'index': 1,
            'fieldName': '수신',
            'fieldType': 'text',
          },
        ],
        data: {'수신': '대성전자 귀중'},
      ),
    );
    expect(find.text('₩2,850,000'), findsOneWidget);
    // Issued-artifact parity: engine renderers print "fieldName: value",
    // so the sheet shows the SAME line (label bold), not the bare value.
    expect(
      find.text('수신: 대성전자 귀중', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('blocks are MetaData-tagged and tappable (inspector seed)', (
    tester,
  ) async {
    FormBlockRef? tapped;
    await pump(
      tester,
      doc([
        {
          'blockId': 'title',
          'type': 'heading',
          'index': 0,
          'level': 1,
          'content': 'Doc',
        },
      ]),
      onTap: (ref) => tapped = ref,
    );
    // Coordinate-scan target: MetaData {type: formBlock, id: title}.
    final metas = tester
        .widgetList<MetaData>(find.byType(MetaData))
        .map((m) => m.metaData)
        .whereType<Map<String, dynamic>>()
        .where((m) => m['type'] == 'formBlock')
        .toList();
    expect(metas.map((m) => m['id']), contains('title'));
    await tester.tap(find.text('Doc'));
    expect(tapped?.block.blockId, 'title');
    expect(tapped?.sectionId, 's0');
  });

  testWidgets('sectionPerPage renders one sheet per section', (tester) async {
    await pump(
      tester,
      doc(
        [
          {
            'blockId': 'h',
            'type': 'heading',
            'index': 0,
            'level': 1,
            'content': 'P1',
          },
        ],
        sections: 2,
      ),
      sectionPerPage: true,
    );
    // Two white page sheets (Containers with the paper decoration).
    final sheets = tester
        .widgetList<Container>(find.byType(Container))
        .where(
          (c) =>
              c.decoration is BoxDecoration &&
              (c.decoration as BoxDecoration).color == Colors.white,
        );
    expect(sheets.length, 2);
  });

  testWidgets('controller captures the sheet as PNG bytes', (tester) async {
    final controller = FormViewController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FormView(
            document: doc([
              {
                'blockId': 'h',
                'type': 'heading',
                'index': 0,
                'level': 1,
                'content': 'Capture me',
              },
            ]),
            controller: controller,
          ),
        ),
      ),
    );
    await tester.pump();
    final bytes = await tester.runAsync(() => controller.capturePng());
    expect(bytes, isNotNull);
    // PNG magic header.
    expect(bytes!.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
  });

  testWidgets('placement anchors a block bottom-left, out of flow', (
    tester,
  ) async {
    await pump(
      tester,
      doc([
        {
          'blockId': 'body',
          'type': 'text',
          'index': 0,
          'content': 'flow text',
        },
        {
          'blockId': 'seal',
          'type': 'text',
          'index': 1,
          'content': 'SEAL',
          'style': {
            'placement': {'anchor': 'bottom-left', 'x': 20, 'y': 20},
          },
        },
      ]),
    );
    final seal = tester.getBottomLeft(find.text('SEAL'));
    final flow = tester.getBottomLeft(find.text('flow text'));
    // Positioned near the sheet's bottom-left corner — far below the flow.
    expect(seal.dy, greaterThan(flow.dy + 100));
    final positioned = tester
        .widgetList<Positioned>(find.byType(Positioned))
        .where((w) => w.bottom != null && w.left != null);
    expect(positioned, isNotEmpty);
  });

  testWidgets('bottom-center placement centres the block on that edge', (
    tester,
  ) async {
    await pump(
      tester,
      doc([
        {
          'blockId': 'company',
          'type': 'text',
          'index': 0,
          'content': '(주) 메이크마인드',
          'style': {
            'placement': {'anchor': 'bottom-center', 'y': 24},
          },
        },
      ]),
    );
    final rect = tester.getRect(find.text('(주) 메이크마인드'));
    final sheet = tester.getRect(
      find
          .ancestor(
            of: find.text('(주) 메이크마인드'),
            matching: find.byType(Stack),
          )
          .first,
    );
    // Horizontally centred within the sheet, sitting near its bottom.
    expect(
      (rect.center.dx - sheet.center.dx).abs(),
      lessThan(2),
    );
    expect(sheet.bottom - rect.bottom, greaterThan(10));
  });

  testWidgets('pageBorder draws a frame; metrics mode shows the size label', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FormView(
            document: doc([
              {
                'blockId': 'h',
                'type': 'heading',
                'index': 0,
                'level': 1,
                'content': 'Doc',
              },
            ]),
            pageBorder: const {'width': 2, 'color': '#1A3C6E'},
            showMetrics: true,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('210 × 297 mm'), findsOneWidget);
    final framed = tester.widgetList<Container>(find.byType(Container)).where(
          (c) =>
              c.foregroundDecoration is BoxDecoration &&
              (c.foregroundDecoration as BoxDecoration).border != null,
        );
    expect(framed, isNotEmpty);
  });

  test('uiDsl adapter: flat table rows, field values, image fields', () {
    final docFromUiDsl = formDocumentFromUiDsl({
      'type': 'Scaffold',
      'metadata': {'documentId': 'doc-9', 'templateId': 'quote'},
      'body': {
        'type': 'ScrollView',
        'children': [
          {
            'type': 'Card',
            'id': 'main',
            'children': [
              {'type': 'Heading', 'id': 'h', 'level': 1, 'content': 'T'},
              {
                'type': 'FormField',
                'id': 'f',
                'fieldName': '수신',
                'value': '대성전자',
              },
              {
                'type': 'DataTable',
                'id': 'items',
                'columns': [
                  {'id': 'name', 'title': '품목', 'type': 'string'},
                ],
                'rows': [
                  {'name': 'PATCHED'},
                ],
              },
              {'type': 'Image', 'id': 'seal', 'src': 'stamp.png'},
            ],
          },
        ],
      },
    });
    expect(docFromUiDsl.documentId, 'doc-9');
    expect(docFromUiDsl.data['수신'], '대성전자');
    final table = docFromUiDsl.sections.first.blocks
        .whereType<FormTableBlock>()
        .first;
    expect(table.rows.first.cells['name'], 'PATCHED');
    final image = docFromUiDsl.sections.first.blocks
        .whereType<FormImageBlock>()
        .first;
    expect(image.src, 'stamp.png');
  });
}
