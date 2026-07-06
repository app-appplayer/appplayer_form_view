import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:mcp_bundle/mcp_bundle.dart';
import 'package:path/path.dart' as p;

/// A tapped block, handed to [FormView.onBlockTap] — enough for an
/// inspector (properties panel) or an editor to act on.
class FormBlockRef {
  const FormBlockRef({
    required this.sectionId,
    required this.block,
  });

  final String sectionId;
  final FormBlock block;
}

/// Imperative surface for the hosting app / an LLM driver:
/// capture the rendered sheet as PNG bytes.
class FormViewController {
  final GlobalKey _boundaryKey = GlobalKey();

  /// PNG of the whole rendered form (the paper sheet, not the viewport) —
  /// how an LLM VERIFIES what it built instead of trusting the JSON.
  Future<Uint8List?> capturePng({double pixelRatio = 2.0}) async {
    final ctx = _boundaryKey.currentContext;
    if (ctx == null) return null;
    final ro = ctx.findRenderObject();
    if (ro is! RenderRepaintBoundary) return null;
    final image = await ro.toImage(pixelRatio: pixelRatio);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      return bytes?.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }
}

/// Read-only renderer of a [FormDocument] as the ACTUAL paper form.
///
/// - Styles come straight from each block's `style` map (borders, colors,
///   font marks, shading, alignment) — typed `FormBlock` input, so nothing
///   is lost to intermediate serialisations.
/// - [paged] gives a FULL-PAGE sheet (sparse content still fills one
///   A4-proportioned page); [sectionPerPage] renders each section as its
///   own sheet — the page-model for multi-page document kinds.
/// - Every block is tagged with `MetaData {type: formBlock, id: <blockId>}`
///   so coordinate-scanning drivers (`studio.ui.find`-style) can locate it,
///   and tappable via [onBlockTap] for inspector/editor hosts;
///   [selectedBlockId] draws the selection highlight.
/// - [controller] captures the sheet as PNG.
class FormView extends StatelessWidget {
  const FormView({
    super.key,
    required this.document,
    this.imageBaseDir,
    this.pageWidthMm = 210,
    this.pageHeightMm = 297,
    this.paged = true,
    this.sectionPerPage = false,
    this.onBlockTap,
    this.selectedBlockId,
    this.controller,
    this.sheetWidth = 640,
    this.showMetrics = false,
    this.pageBorder,
  });

  final FormDocument document;

  /// Relative image `src` values resolve against this directory
  /// (project-root convention).
  final String? imageBaseDir;

  /// Page geometry in mm (template `layoutPolicy.pageSize`).
  final double pageWidthMm;
  final double pageHeightMm;

  /// Full-page sheet vs continuous web-like flow.
  final bool paged;

  /// Each section becomes its own page sheet (page-break by section).
  final bool sectionPerPage;

  /// Show document METRICS: page-size label + 10mm ruler ticks along the
  /// sheet edges — a shared coordinate language for humans and LLMs
  /// ("put the seal 20mm from the bottom-left").
  final bool showMetrics;

  /// Page frame drawn around the WHOLE sheet (template
  /// `layoutPolicy.pageBorder`): `{width, color, radius}`.
  final Map<String, dynamic>? pageBorder;

  final void Function(FormBlockRef ref)? onBlockTap;
  final String? selectedBlockId;
  final FormViewController? controller;

  /// Logical sheet width in px; height follows the page ratio when [paged].
  final double sheetWidth;

  double get _minSheetHeight =>
      paged ? sheetWidth * (pageHeightMm / pageWidthMm) : 0;

  @override
  Widget build(BuildContext context) {
    final sheets = <Widget>[];
    if (sectionPerPage) {
      for (final section in document.sections) {
        sheets.add(_sheet([section]));
      }
    } else {
      sheets.add(_sheet(document.sections.toList()));
    }
    final content = Column(
      children: [
        for (var i = 0; i < sheets.length; i++) ...[
          if (i > 0) const SizedBox(height: 20),
          sheets[i],
        ],
      ],
    );
    return Container(
      color: const Color(0xFF3A3D42),
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: controller != null
            ? RepaintBoundary(key: controller!._boundaryKey, child: content)
            : content,
      ),
    );
  }

  /// mm → logical px at the current sheet scale.
  double _mm(num mm) => sheetWidth / pageWidthMm * mm.toDouble();

  static Map<String, dynamic>? _placementOf(FormBlock b) =>
      (b.style?['placement'] as Map?)?.cast<String, dynamic>();

  Widget _sheet(List<FormSection> sections) {
    // Blocks with a `style.placement` leave the flow and are POSITIONED on
    // the page (anchored corners/edges + mm offsets, overlapping the flow)
    // — how a seal lands bottom-left regardless of the text above it.
    final placed = <(String, FormBlock)>[];
    final flow = <Widget>[];
    for (final section in sections) {
      final flowBlocks = <Widget>[];
      for (final block in _sorted(section.blocks)) {
        if (_placementOf(block) != null) {
          placed.add((section.sectionId, block));
        } else {
          flowBlocks.add(
            _tagged(section.sectionId, block, _renderBlock(block)),
          );
        }
      }
      flow.add(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: flowBlocks,
        ),
      );
    }
    Widget sheet = Container(
      constraints: BoxConstraints(minHeight: _minSheetHeight),
      foregroundDecoration: pageBorder == null
          ? null
          : BoxDecoration(
              border: Border.all(
                width: _d(pageBorder!['width']) ?? 1,
                color: _color(pageBorder!['color']) ?? Colors.black,
              ),
              borderRadius: BorderRadius.circular(
                _d(pageBorder!['radius']) ?? 0,
              ),
            ),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(2),
        boxShadow: const [
          BoxShadow(
            color: Colors.black38,
            blurRadius: 14,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: flow,
            ),
          ),
          for (final (sectionId, block) in placed) _positioned(sectionId, block),
          if (showMetrics) ..._rulerTicks(),
        ],
      ),
    );
    if (showMetrics) {
      sheet = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              '${pageWidthMm.toStringAsFixed(0)} × '
              '${pageHeightMm.toStringAsFixed(0)} mm'
              '${paged ? '' : ' · continuous'}',
              style: const TextStyle(fontSize: 10, color: Color(0xFF9AA4B2)),
            ),
          ),
          sheet,
        ],
      );
    }
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: sheetWidth,
        minHeight: _minSheetHeight,
      ),
      child: sheet,
    );
  }

  /// Positioned (out-of-flow) block: `style.placement`
  /// `{anchor: top-left|top-center|top-right|bottom-left|bottom-center|
  ///   bottom-right|center, x: <mm>, y: <mm>, width: <mm>?}` — x/y are
  /// offsets from the anchor (page-edge coordinates, margins ignored), so
  /// "20mm in from the bottom-left corner" is
  /// `{anchor: bottom-left, x: 20, y: 20}`; a company name centred near
  /// the bottom is `{anchor: bottom-center, y: 24}`.
  Widget _positioned(String sectionId, FormBlock block) {
    final pl = _placementOf(block)!;
    final anchor = '${pl['anchor'] ?? 'top-left'}';
    final dx = _mm((pl['x'] as num?) ?? 0);
    final dy = _mm((pl['y'] as num?) ?? 0);
    final widthMm = pl['width'] as num?;
    Widget child = _tagged(sectionId, block, _renderBlock(block));
    // A Positioned child gets unbounded width unless constrained — pin it
    // to the placement width or shrink-wrap to the block's natural size
    // (block boxes stretch to double.infinity in flow).
    child = widthMm != null
        ? SizedBox(width: _mm(widthMm), child: child)
        : IntrinsicWidth(child: child);
    if (anchor == 'center') {
      return Positioned.fill(
        child: Align(
          alignment: Alignment.center,
          child: Transform.translate(offset: Offset(dx, dy), child: child),
        ),
      );
    }
    final top = anchor.startsWith('top') ? dy : null;
    final bottom = anchor.startsWith('bottom') ? dy : null;
    if (anchor.endsWith('center')) {
      // Edge-centred (top-center / bottom-center): span the width and
      // centre the shrink-wrapped child; dx shifts off-centre.
      return Positioned(
        top: top,
        bottom: bottom,
        left: 0,
        right: 0,
        child: Center(
          child: Transform.translate(offset: Offset(dx, 0), child: child),
        ),
      );
    }
    final left = anchor.endsWith('left') ? dx : null;
    final right = anchor.endsWith('right') ? dx : null;
    return Positioned(
      top: top,
      bottom: bottom,
      left: left,
      right: right,
      child: child,
    );
  }

  /// 10mm ruler ticks along the top and left sheet edges (metrics mode).
  List<Widget> _rulerTicks() {
    final ticks = <Widget>[];
    for (var mm = 0; mm <= pageWidthMm; mm += 10) {
      final major = mm % 50 == 0;
      ticks.add(
        Positioned(
          left: _mm(mm),
          top: 0,
          child: Container(
            width: 0.7,
            height: major ? 10 : 5,
            color: const Color(0x66557799),
          ),
        ),
      );
      if (major && mm > 0) {
        ticks.add(
          Positioned(
            left: _mm(mm) + 2,
            top: 1,
            child: Text(
              '$mm',
              style: const TextStyle(fontSize: 7, color: Color(0x88557799)),
            ),
          ),
        );
      }
    }
    final maxMm = paged ? pageHeightMm : pageHeightMm; // vertical extent
    for (var mm = 0; mm <= maxMm; mm += 10) {
      final major = mm % 50 == 0;
      ticks.add(
        Positioned(
          top: _mm(mm),
          left: 0,
          child: Container(
            height: 0.7,
            width: major ? 10 : 5,
            color: const Color(0x66557799),
          ),
        ),
      );
      if (major && mm > 0) {
        ticks.add(
          Positioned(
            top: _mm(mm) + 1,
            left: 2,
            child: Text(
              '$mm',
              style: const TextStyle(fontSize: 7, color: Color(0x88557799)),
            ),
          ),
        );
      }
    }
    return ticks;
  }

  List<FormBlock> _sorted(List<FormBlock> blocks) {
    final list = [...blocks];
    list.sort((a, b) => a.index.compareTo(b.index));
    return list;
  }

  /// MetaData tag (coordinate-scan target) + tap target + selection ring.
  Widget _tagged(String sectionId, FormBlock block, Widget child) {
    final selected = block.blockId == selectedBlockId;
    Widget w = child;
    if (selected) {
      w = Container(
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFF4C8DFF), width: 1.5),
          borderRadius: BorderRadius.circular(3),
        ),
        child: w,
      );
    }
    w = MetaData(
      metaData: <String, dynamic>{
        'type': 'formBlock',
        'id': block.blockId,
        'label': block.type.name,
      },
      child: w,
    );
    if (onBlockTap != null) {
      w = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () =>
            onBlockTap!(FormBlockRef(sectionId: sectionId, block: block)),
        child: w,
      );
    }
    return w;
  }

  // --- blocks ---------------------------------------------------------------

  Widget _renderBlock(FormBlock block) {
    switch (block) {
      case FormHeadingBlock():
        return _styledText(
          block.content,
          block.style,
          fallbackSize: 24.0 - 2.0 * (block.level - 1),
          fallbackBold: true,
        );
      case FormTextBlock():
        return _styledText(block.content, block.style, fallbackSize: 12.5);
      case FormFieldBlock():
        return _fieldBlock(block);
      case FormTableBlock():
        return _tableBlock(block);
      case FormImageBlock():
        return _imageBlock(block);
      case FormRepeatableBlock():
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final inner in _sorted(block.itemTemplate))
              _renderBlock(inner),
          ],
        );
      case FormConditionalBlock():
        // Condition evaluation is the engine's job; a viewer shows the
        // `then` branch (hosts pre-resolve when they need the real one).
        return _renderBlock(block.thenBlock);
      default:
        return _box(
          block.style,
          Text(
            '[${block.type.name}]',
            style: const TextStyle(fontSize: 11, color: Color(0xFF8A94A3)),
          ),
        );
    }
  }

  Widget _styledText(
    String text,
    Map<String, dynamic>? style, {
    required double fallbackSize,
    bool fallbackBold = false,
  }) {
    return _box(
      style,
      Text(
        text,
        textAlign: _textAlign(style?['align']),
        style: _textStyle(
          style,
          fallbackSize: fallbackSize,
          fallbackBold: fallbackBold,
        ),
      ),
    );
  }

  Widget _fieldBlock(FormFieldBlock block) {
    final style = block.style;
    final raw = document.data[block.fieldName];
    final value = raw?.toString() ?? '';
    final child = value.isEmpty
        ? Container(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFFB9C2CF)),
              borderRadius: BorderRadius.circular(2),
            ),
            child: Text(
              '《${block.fieldName}》',
              style: const TextStyle(color: Color(0xFF8A94A3), fontSize: 12),
            ),
          )
        // Issued-artifact parity: the engine renderers print
        // "fieldName: value" (HTML bolds the label), so the on-screen sheet
        // must show the same line, not the bare value.
        : Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '${block.fieldName}: ',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                TextSpan(text: value),
              ],
            ),
            textAlign: _textAlign(style?['align']),
            style: _textStyle(style, fallbackSize: 12.5),
          );
    return _box(style, child);
  }

  Widget _tableBlock(FormTableBlock block) {
    const headStyle = TextStyle(
      fontWeight: FontWeight.w700,
      fontSize: 12,
      color: Color(0xFF1F2937),
    );
    const cellStyle = TextStyle(fontSize: 12, color: Color(0xFF111827));
    TableRow row(List<Widget> cells, {Color? bg}) => TableRow(
          decoration: bg != null ? BoxDecoration(color: bg) : null,
          children: [
            for (final c in cells)
              Padding(
                padding:
                    const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
                child: c,
              ),
          ],
        );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Table(
        border: TableBorder.all(color: const Color(0xFF9AA4B2), width: 0.7),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          row(
            [for (final c in block.columns) Text(c.title, style: headStyle)],
            bg: const Color(0xFFEDF1F7),
          ),
          for (final r in block.rows)
            row([
              for (final c in block.columns)
                Text(
                  r.cells[c.id]?.toString() ?? '',
                  style: cellStyle,
                ),
            ]),
        ],
      ),
    );
  }

  Widget _imageBlock(FormImageBlock block) {
    final src = block.src;
    final maxWidth = block.maxWidth ?? 120;
    final base = imageBaseDir;
    final path =
        p.isAbsolute(src) || base == null ? src : p.join(base, src);
    final scheme = Uri.tryParse(src)?.scheme ?? '';
    final isNetwork = scheme == 'http' || scheme == 'https';
    Widget fallback() => Container(
          width: maxWidth,
          height: maxWidth * 0.6,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFFB9C2CF)),
          ),
          child: Text(
            block.alt ?? src,
            style: const TextStyle(fontSize: 10, color: Color(0xFF8A94A3)),
          ),
        );
    // Local files check synchronously (a missing stamp shows its alt box
    // in the SAME frame — no async errorBuilder flicker); network images
    // keep the async error path.
    final Widget child;
    if (isNetwork) {
      child = Image.network(
        src,
        width: maxWidth,
        fit: BoxFit.contain,
        errorBuilder: (c, e, st) => fallback(),
      );
    } else if (File(path).existsSync()) {
      child = Image.file(File(path), width: maxWidth, fit: BoxFit.contain);
    } else {
      child = fallback();
    }
    return _box(block.style, child);
  }

  // --- style mapping ----------------------------------------------------------

  Widget _box(Map<String, dynamic>? style, Widget child) {
    final s = style ?? const <String, dynamic>{};
    final border = (s['border'] as Map?)?.cast<String, dynamic>();
    final background = _color(s['background']);
    final height = _d(s['height']);
    if (border != null || background != null || height != null) {
      return Container(
        width: double.infinity,
        height: height,
        // A null alignment would pass TIGHT constraints and blow images up
        // to the sheet width (screenshot-verified 2026-07-03) — always align.
        alignment: _alignment(s['align']) ?? Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 8),
        decoration: BoxDecoration(
          color: background,
          border: border != null
              ? Border.all(
                  width: _d(border['width']) ?? 1,
                  color: _color(border['color']) ?? Colors.black,
                )
              : null,
          borderRadius: border != null
              ? BorderRadius.circular(_d(border['radius']) ?? 0)
              : null,
        ),
        child: child,
      );
    }
    return Container(
      width: double.infinity,
      alignment: _alignment(s['align']) ?? Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: child,
    );
  }

  TextStyle _textStyle(
    Map<String, dynamic>? style, {
    required double fallbackSize,
    bool fallbackBold = false,
  }) {
    final s = style ?? const <String, dynamic>{};
    return TextStyle(
      fontSize: _d(s['fontSize'] ?? s['size']) ?? fallbackSize,
      fontWeight: (s['bold'] == true || fallbackBold)
          ? FontWeight.w700
          : FontWeight.w400,
      fontStyle: s['italic'] == true ? FontStyle.italic : FontStyle.normal,
      decoration: TextDecoration.combine([
        if (s['underline'] == true) TextDecoration.underline,
        if (s['strike'] == true) TextDecoration.lineThrough,
      ]),
      color: _color(s['color']) ?? const Color(0xFF111827),
      backgroundColor: _color(s['highlight']),
    );
  }

  Alignment? _alignment(Object? align) => switch (align) {
        'center' => Alignment.center,
        'right' || 'end' => Alignment.centerRight,
        'left' || 'start' => Alignment.centerLeft,
        _ => null,
      };

  TextAlign? _textAlign(Object? align) => switch (align) {
        'center' => TextAlign.center,
        'right' || 'end' => TextAlign.right,
        'justify' => TextAlign.justify,
        _ => null,
      };

  double? _d(Object? v) => v is num ? v.toDouble() : null;

  Color? _color(Object? hex) {
    if (hex is! String || hex.isEmpty) return null;
    final h = hex.replaceFirst('#', '');
    final v = int.tryParse(h.length == 6 ? 'FF$h' : h, radix: 16);
    return v == null ? null : Color(v);
  }
}
