import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'hoja_de_ruta_extra_page.dart';
import '../utils/firebase_cache_utils.dart';
import 'package:flutter/foundation.dart';
import 'package:printing/printing.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf/pdf.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:universal_html/html.dart' as html;

String _normalizeLabelEnviadas(dynamic value) => value
    .toString()
    .toLowerCase()
    .replaceAll('\n', ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll('.', '')
    .replaceAll('(', '')
    .replaceAll(')', '')
    .trim();

Map<String, dynamic> _buildPdfParamsFromSheetEnviadas(
    Map<String, dynamic> sheet) {
  const fullColumns = <String>[
    'Docto',
    'No. Manifiesto o Remisión',
    'No. Documento',
    'No. Pedido',
    'No. Bultos',
    'No. Alm.',
    'Nombre Alm. destino',
    'No. Contenedor (HU)',
    'No. Proveedor',
    'Nombre de Proveedor',
    'SELLOS',
  ];

  const headers = <String>[
    'No. Manifiesto o Remisión',
    'No. Documento',
    'No. Pedido',
    'No. Bultos',
    'No. Alm.',
    'Nombre Alm. destino',
    'No. Contenedor (HU)',
    'No. Proveedor',
    'Nombre de Proveedor',
    'SELLOS',
  ];

  final rawHeaders = sheet['headers'] != null
      ? List<String>.from(sheet['headers'])
      : <String>[];
  final rawRows = (sheet['rows'] as List?) ?? <dynamic>[];

  final sourceIndexByCanonical = <String, int>{};
  for (int i = 0; i < rawHeaders.length; i++) {
    sourceIndexByCanonical[_normalizeLabelEnviadas(rawHeaders[i])] = i;
  }

  String getFromMapByHeader(Map row, String header) {
    if (row.containsKey(header)) return (row[header] ?? '').toString();
    final wanted = _normalizeLabelEnviadas(header);
    for (final e in row.entries) {
      if (_normalizeLabelEnviadas(e.key) == wanted) {
        return (e.value ?? '').toString();
      }
    }
    return '';
  }

  final data = rawRows.map((row) {
    final ordered = <String>[];
    if (row is List) {
      final hasDocto = row.length >= fullColumns.length;
      for (int i = 1; i < fullColumns.length; i++) {
        final srcIdx = hasDocto ? i : i - 1;
        ordered.add(srcIdx < row.length ? (row[srcIdx] ?? '').toString() : '');
      }
      return ordered;
    }
    if (row is Map) {
      for (final h in headers) {
        String value = getFromMapByHeader(row, h);
        if (value.isEmpty) {
          final srcIdx = sourceIndexByCanonical[_normalizeLabelEnviadas(h)];
          if (srcIdx != null && srcIdx < fullColumns.length) {
            value = getFromMapByHeader(row, fullColumns[srcIdx]);
          }
        }
        ordered.add(value);
      }
      return ordered;
    }
    ordered.add(row.toString());
    while (ordered.length < headers.length) {
      ordered.add('');
    }
    return ordered;
  }).toList();

  return <String, dynamic>{
    'headers': headers.toList(),
    'data': data,
    'origen': sheet['origen'] ?? '',
    'fecha': sheet['fecha'] ?? '',
    'caja': sheet['caja'] ?? '',
    'tipo': sheet['tipo'] ?? '',
    'numeroControl': sheet['numeroControl'] ?? '',
  };
}

Future<Uint8List> generatePdfBytesFromSheetEnviadas(
    Map<String, dynamic> sheet) async {
  final params = _buildPdfParamsFromSheetEnviadas(sheet);
  return generatePdfBytesEnviadas(params);
}

Future<Uint8List> generatePdfBytesEnviadas(Map<String, dynamic> params) async {
  // Eliminar columna 'Docto' solo para impresión PDF
  final headers = List<String>.from(params['headers'] as List);
  final doctoIdx = headers.indexOf('Docto');
  if (doctoIdx != -1) headers.removeAt(doctoIdx);
  final data = List<List<String>>.from(params['data'] as List)
      .map((row) => doctoIdx != -1 && row.length > doctoIdx
          ? (List<String>.from(row)..removeAt(doctoIdx))
          : row)
      .toList();
  final origen = params['origen'] as String? ?? '';
  final fecha = params['fecha'] as String? ?? '';
  final caja = params['caja'] as String? ?? '';
  final tipo = params['tipo'] as String? ?? '';
  final numeroControl = params['numeroControl'] as String? ?? '';

  final pdf = pw.Document();

  // Ajustar ancho relativo de columnas para mantener contenido visible.
  List<double> colWeights = List.filled(headers.length, 1);
  const double fontSize = 9.0;
  final int sampleLimit = data.length > 140 ? 140 : data.length;
  final int sampleStep = sampleLimit <= 0
      ? 1
      : ((data.length / sampleLimit).ceil()).clamp(1, data.length);

  for (int i = 0; i < headers.length; i++) {
    final h = headers[i];
    if (h == 'No. Manifiesto o Remisión') {
      colWeights[i] = 1.2;
      continue;
    }
    if (h == 'SELLOS') {
      colWeights[i] = 3.2;
      continue;
    }
    int maxLen = h.length;
    int nonEmptyCount = 0;
    for (int r = 0; r < data.length; r += sampleStep) {
      final row = data[r];
      if (i < row.length) {
        final cell = row[i].trim();
        final l = cell.length;
        if (l > maxLen) maxLen = l;
        if (cell.isNotEmpty) nonEmptyCount++;
      }
    }
    final int totalRows = data.isEmpty ? 1 : sampleLimit;
    final double ratioFilled = nonEmptyCount / totalRows;
    double weight = (maxLen / 10).clamp(0.9, 3.4);

    if (ratioFilled < 0.10) {
      weight *= 0.55;
    } else if (ratioFilled < 0.25) {
      weight *= 0.72;
    } else if (ratioFilled > 0.85) {
      weight *= 1.20;
    }

    colWeights[i] = weight.clamp(0.55, 4.2);
  }

  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.letter.landscape,
      margin: pw.EdgeInsets.all(24),
      build: (context) => [
        pw.Center(
          child: pw.Text('Hoja de Ruta',
              style: pw.TextStyle(
                  fontSize: 22,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.green800)),
        ),
        pw.SizedBox(height: 8),
        pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Text('Origen: $origen',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.Text('N° Caja: $caja',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.Text('Fecha: $fecha',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.Text('Tipo: $tipo',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.Text('N° de control: $numeroControl',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          ],
        ),
        pw.SizedBox(height: 16),
        if (headers.isNotEmpty)
          ...() {
            const int chunkSize = 60;
            final border = pw.TableBorder(
              top: pw.BorderSide(color: PdfColors.grey900, width: 1.0),
              bottom: pw.BorderSide(color: PdfColors.grey900, width: 1.0),
              left: pw.BorderSide(color: PdfColors.grey900, width: 1.0),
              right: pw.BorderSide(color: PdfColors.grey900, width: 1.0),
              horizontalInside:
                  pw.BorderSide(color: PdfColors.grey500, width: 0.55),
              verticalInside:
                  pw.BorderSide(color: PdfColors.grey500, width: 0.55),
            );
            final columnWidths = <int, pw.TableColumnWidth>{
              for (int i = 0; i < headers.length; i++)
                i: pw.FlexColumnWidth(colWeights[i]),
            };

            pw.TableRow buildHeaderRow() => pw.TableRow(
                  decoration: const pw.BoxDecoration(
                    color: PdfColor.fromInt(0xFFCFE8D2),
                  ),
                  children: [
                    for (int i = 0; i < headers.length; i++)
                      pw.Padding(
                        padding: const pw.EdgeInsets.symmetric(
                            horizontal: 4, vertical: 4),
                        child: pw.Center(
                          child: pw.Text(
                            headers[i].replaceAll('\n', ' '),
                            style: pw.TextStyle(
                                fontWeight: pw.FontWeight.bold,
                                fontSize: fontSize),
                            softWrap: true,
                            maxLines: 2,
                          ),
                        ),
                      ),
                  ],
                );

            final widgets = <pw.Widget>[];
            for (int start = 0; start < data.length; start += chunkSize) {
              final end = (start + chunkSize) > data.length
                  ? data.length
                  : (start + chunkSize);
              final chunk = data.sublist(start, end);

              widgets.add(
                pw.Container(
                  alignment: pw.Alignment.centerLeft,
                  padding:
                      const pw.EdgeInsets.symmetric(horizontal: 0, vertical: 4),
                  child: pw.Table(
                    border: border,
                    defaultVerticalAlignment:
                        pw.TableCellVerticalAlignment.middle,
                    columnWidths: columnWidths,
                    children: [
                      buildHeaderRow(),
                      ...chunk.asMap().entries.map((entry) {
                        final globalRowIndex = start + entry.key;
                        return pw.TableRow(
                          decoration: pw.BoxDecoration(
                            color: globalRowIndex.isEven
                                ? PdfColors.white
                                : const PdfColor.fromInt(0xFFF5F7F5),
                          ),
                          children: [
                            for (int i = 0; i < headers.length; i++)
                              pw.Padding(
                                padding: const pw.EdgeInsets.symmetric(
                                    horizontal: 4, vertical: 4),
                                child: pw.FittedBox(
                                  fit: pw.BoxFit.scaleDown,
                                  alignment: pw.Alignment.centerLeft,
                                  child: pw.Text(
                                    i < entry.value.length
                                        ? entry.value[i]
                                        : '',
                                    style: pw.TextStyle(fontSize: fontSize),
                                    softWrap: false,
                                    maxLines: 1,
                                  ),
                                ),
                              ),
                          ],
                        );
                      }),
                    ],
                  ),
                ),
              );
            }

            if (widgets.isEmpty) {
              widgets.add(
                pw.Container(
                  alignment: pw.Alignment.centerLeft,
                  padding:
                      const pw.EdgeInsets.symmetric(horizontal: 0, vertical: 4),
                  child: pw.Table(
                    border: border,
                    defaultVerticalAlignment:
                        pw.TableCellVerticalAlignment.middle,
                    columnWidths: columnWidths,
                    children: [buildHeaderRow()],
                  ),
                ),
              );
            }

            return widgets;
          }(),
      ],
    ),
  );

  return pdf.save();
}

Future<Uint8List> generatePdfBytesEnviadasWebFast(
    Map<String, dynamic> params) async {
  final headers = List<String>.from(params['headers'] as List);
  final doctoIdx = headers.indexOf('Docto');
  if (doctoIdx != -1) headers.removeAt(doctoIdx);

  final data = List<List<String>>.from(params['data'] as List)
      .map((row) => doctoIdx != -1 && row.length > doctoIdx
          ? (List<String>.from(row)..removeAt(doctoIdx))
          : row)
      .toList();

  final origen = params['origen'] as String? ?? '';
  final fecha = params['fecha'] as String? ?? '';
  final caja = params['caja'] as String? ?? '';
  final tipo = params['tipo'] as String? ?? '';
  final numeroControl = params['numeroControl'] as String? ?? '';

  final pdf = pw.Document();

  String compact(String value, {int max = 28}) {
    final v = value.replaceAll('\n', ' ').trim();
    if (v.length <= max) return v;
    return '${v.substring(0, max - 1)}…';
  }

  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.letter.landscape,
      margin: const pw.EdgeInsets.all(18),
      build: (context) {
        final widgets = <pw.Widget>[
          pw.Text(
            'Hoja de Ruta',
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          pw.Text('Origen: $origen'),
          pw.Text('Caja: $caja   |   Fecha: $fecha'),
          pw.Text('Tipo: $tipo   |   Control: $numeroControl'),
          pw.SizedBox(height: 8),
        ];

        const int chunkSize = 80;
        final normalizedHeaders =
            headers.map((h) => compact(h, max: 24)).toList();

        for (int start = 0; start < data.length; start += chunkSize) {
          final end = (start + chunkSize) > data.length
              ? data.length
              : (start + chunkSize);

          final rows = <List<String>>[];
          for (int r = start; r < end; r++) {
            final row = data[r];
            final cols = <String>[];
            for (int i = 0; i < headers.length; i++) {
              cols.add(compact(i < row.length ? row[i] : ''));
            }
            rows.add(cols);
          }

          widgets.add(
            pw.Table.fromTextArray(
              headers: normalizedHeaders,
              data: rows,
              headerStyle:
                  pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
              cellStyle: const pw.TextStyle(fontSize: 7),
              headerDecoration:
                  const pw.BoxDecoration(color: PdfColor.fromInt(0xFFE8F3EA)),
              border: pw.TableBorder.all(
                color: PdfColors.grey500,
                width: 0.4,
              ),
              cellPadding:
                  const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 3),
              headerAlignment: pw.Alignment.centerLeft,
              cellAlignment: pw.Alignment.centerLeft,
            ),
          );

          widgets.add(pw.SizedBox(height: 6));
        }

        if (data.isEmpty) {
          widgets.add(
            pw.Text('Sin registros para imprimir.',
                style: const pw.TextStyle(fontSize: 9)),
          );
        }

        return widgets;
      },
    ),
  );

  return pdf.save();
}

class HojaDeRutaEnviadasPage extends StatefulWidget {
  const HojaDeRutaEnviadasPage({super.key});

  @override
  State<HojaDeRutaEnviadasPage> createState() => _HojaDeRutaEnviadasPageState();
}

class _HojaDeRutaEnviadasPageState extends State<HojaDeRutaEnviadasPage> {
  final Map<String, Uint8List> _sheetPrintPdfCache = <String, Uint8List>{};
  bool _isPrintingSheet = false;
  bool _isDownloadingSheet = false;

  String _sheetPdfFileName(Map<String, dynamic> sheet) =>
      'hoja_ruta_${sheet['numeroControl'] ?? ''}.pdf';

  Future<void> _downloadPdfOnWeb(Uint8List bytes, String fileName) async {
    final blob = html.Blob([bytes], 'application/pdf');
    final url = html.Url.createObjectUrlFromBlob(blob);
    final anchor = html.document.createElement('a') as html.AnchorElement
      ..href = url
      ..style.display = 'none'
      ..setAttribute('download', fileName);

    html.document.body?.children.add(anchor);
    anchor.click();
    anchor.remove();

    // No revocar de inmediato: algunos navegadores cancelan la descarga.
    Future.delayed(const Duration(seconds: 30), () {
      html.Url.revokeObjectUrl(url);
    });
  }

  String _buildSheetPrintCacheKeyFast(Map<String, dynamic> sheet) {
    final id = (sheet['numeroControl'] ?? '').toString();
    final fecha = (sheet['fecha'] ?? '').toString();
    final caja = (sheet['caja'] ?? '').toString();
    final tipo = (sheet['tipo'] ?? '').toString();
    final origen = (sheet['origen'] ?? '').toString();
    final headersLen = (sheet['headers'] as List?)?.length ?? 0;
    final rows = (sheet['rows'] as List?) ?? <dynamic>[];
    final rowsLen = rows.length;

    String compactRow(dynamic row) {
      if (row is List) {
        final first = row.isNotEmpty ? '${row.first}' : '';
        final last = row.length > 1 ? '${row.last}' : '';
        return 'L${row.length}|$first|$last';
      }
      if (row is Map) {
        return 'M${row.length}|${row.values.take(2).join('|')}';
      }
      return '${row ?? ''}';
    }

    final head = rowsLen > 0 ? compactRow(rows.first) : '';
    final tail = rowsLen > 1 ? compactRow(rows.last) : '';

    return [
      id,
      fecha,
      caja,
      tipo,
      origen,
      'h:$headersLen',
      'r:$rowsLen',
      'a:$head',
      'z:$tail',
    ].join('||');
  }

  Future<Uint8List> _getSheetPdfBytes(Map<String, dynamic> sheet) async {
    final cacheKey = _buildSheetPrintCacheKeyFast(sheet);
    final cached = _sheetPrintPdfCache[cacheKey];
    if (cached != null) return cached;

    final params = _buildPdfParamsFromSheetEnviadas(sheet);
    late final Uint8List pdfBytes;

    if (kIsWeb) {
      // Generador ligero para web (evita bloqueos por tablas complejas).
      pdfBytes = await generatePdfBytesEnviadasWebFast(params);
    } else {
      try {
        pdfBytes = await compute(generatePdfBytesEnviadas, params);
      } catch (_) {
        pdfBytes = await generatePdfBytesEnviadas(params);
      }
    }

    _sheetPrintPdfCache[cacheKey] = pdfBytes;
    if (_sheetPrintPdfCache.length > 20) {
      _sheetPrintPdfCache.remove(_sheetPrintPdfCache.keys.first);
    }
    return pdfBytes;
  }

  Future<void> _downloadSheetPdf(Map<String, dynamic> sheet) async {
    if (_isDownloadingSheet) return;
    _isDownloadingSheet = true;

    final uiContext = this.context;
    bool progressVisible = false;

    if (mounted) {
      showDialog(
        context: uiContext,
        barrierDismissible: false,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      );
      progressVisible = true;
      // Permite que el loader se pinte antes del trabajo pesado.
      await Future<void>.delayed(const Duration(milliseconds: 16));
    }

    try {
      final pdfBytes = await _getSheetPdfBytes(sheet);
      final fileName = _sheetPdfFileName(sheet);

      if (progressVisible && mounted) {
        Navigator.of(uiContext, rootNavigator: true).pop();
        progressVisible = false;
      }

      if (kIsWeb) {
        await _downloadPdfOnWeb(pdfBytes, fileName);
      } else {
        await Printing.sharePdf(bytes: pdfBytes, filename: fileName);
      }
    } catch (e) {
      if (progressVisible && mounted) {
        Navigator.of(uiContext, rootNavigator: true).pop();
        progressVisible = false;
      }
      if (mounted) {
        ScaffoldMessenger.of(uiContext).showSnackBar(
            SnackBar(content: Text('Error al descargar PDF: $e')));
      }
    } finally {
      _isDownloadingSheet = false;
    }
  }

  Future<void> _printCaratulaFromSheet(
      BuildContext context, Map<String, dynamic> sheet) async {
    String normalizeLabel(dynamic value) => value
        .toString()
        .toLowerCase()
        .replaceAll('\n', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    String getFieldIgnoreCase(Map<String, dynamic> m, String name) {
      final wanted = normalizeLabel(name);
      for (final k in m.keys) {
        if (normalizeLabel(k) == wanted) {
          return m[k]?.toString() ?? '';
        }
      }
      return '';
    }

    bool parseBool(dynamic value) {
      if (value is bool) return value;
      final v = (value ?? '').toString().trim().toLowerCase();
      return v == 'true' || v == '1' || v == 'si' || v == 'sí' || v == 'on';
    }

    final origen = getFieldIgnoreCase(sheet, 'origen');
    final tipoHoja = getFieldIgnoreCase(sheet, 'tipo');
    final numeroControl = sheet['numeroControl']?.toString() ?? '';
    final fechaEnvio = getFieldIgnoreCase(sheet, 'fecha');
    final caja = getFieldIgnoreCase(sheet, 'caja');

    final esForaneo = parseBool(sheet['foraneo']) ||
        parseBool(sheet['esForaneo']) ||
        tipoHoja.toLowerCase().contains('foraneo') ||
        tipoHoja.toLowerCase().contains('foráneo');

    String destino = '';
    if (esForaneo) {
      destino = '880 PLAN';
    } else {
      // Igual que hoja nueva: destino viene de "Nombre Alm. destino"
      final fromSaved = getFieldIgnoreCase(sheet, 'destinoCaratula').trim();
      if (fromSaved.isNotEmpty) {
        destino = fromSaved;
      } else if (sheet['rows'] is List) {
        final rows = sheet['rows'] as List;
        final headers = sheet['headers'] is List
            ? List<String>.from(sheet['headers'])
            : <String>[];
        int idxNombreDestino = headers.indexWhere((h) {
          final n = normalizeLabel(h)
              .replaceAll('.', '')
              .replaceAll('(', '')
              .replaceAll(')', '');
          return n.contains('nombre') &&
              n.contains('alm') &&
              n.contains('destino');
        });
        if (idxNombreDestino == -1) {
          idxNombreDestino = headers.indexWhere((h) =>
              normalizeLabel(h).contains('nombre alm') ||
              normalizeLabel(h).contains('destino'));
        }
        // Fallback por posición histórica de la columna destino.
        // Con Docto: 6, sin Docto: 5
        if (idxNombreDestino == -1 && headers.length > 6) {
          idxNombreDestino = 6;
        } else if (idxNombreDestino == -1 && headers.length > 5) {
          idxNombreDestino = 5;
        }
        if (rows.isNotEmpty) {
          final first = rows.first;
          if (first is Map) {
            if (idxNombreDestino >= 0 && idxNombreDestino < headers.length) {
              destino = first[headers[idxNombreDestino]]?.toString() ?? '';
            }
            if (destino.trim().isEmpty) {
              for (final entry in first.entries) {
                final nk = normalizeLabel(entry.key)
                    .replaceAll('.', '')
                    .replaceAll('(', '')
                    .replaceAll(')', '');
                if (nk.contains('nombre') &&
                    nk.contains('alm') &&
                    nk.contains('destino')) {
                  destino = entry.value?.toString() ?? '';
                  break;
                }
              }
            }
          } else if (first is List &&
              idxNombreDestino >= 0 &&
              idxNombreDestino < first.length) {
            destino = first[idxNombreDestino]?.toString() ?? '';
          }

          // Último fallback para estructuras antiguas: No. Alm.
          if (destino.trim().isEmpty) {
            int idxNoAlm = headers.indexWhere((h) {
              final n = normalizeLabel(h)
                  .replaceAll('.', '')
                  .replaceAll('(', '')
                  .replaceAll(')', '');
              return n == 'no alm' || n.contains('no alm');
            });
            if (idxNoAlm == -1 && headers.length > 5) {
              idxNoAlm = 5;
            } else if (idxNoAlm == -1 && headers.length > 4) {
              idxNoAlm = 4;
            }
            if (idxNoAlm >= 0) {
              if (first is Map && idxNoAlm < headers.length) {
                destino = first[headers[idxNoAlm]]?.toString() ?? '';
              } else if (first is List && idxNoAlm < first.length) {
                destino = first[idxNoAlm]?.toString() ?? '';
              }
            }
          }
        }
      }
    }

    if (destino.trim().isEmpty) {
      destino = getFieldIgnoreCase(sheet, 'destino');
    }
    if (destino.trim().isEmpty) {
      destino = 'Sin destino';
    }

    final esZonaEspecial = tipoHoja.toLowerCase().contains('zona especial');

    final pdf = pw.Document();
    pdf.addPage(
      pw.Page(
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              if (esZonaEspecial)
                pw.Center(
                  child: pw.Text(
                    tipoHoja.toUpperCase(),
                    style: pw.TextStyle(
                      fontSize: 32,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.red800,
                    ),
                  ),
                ),
              pw.Text('Hoja de Ruta',
                  style: pw.TextStyle(
                      fontSize: 20, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 12),
              pw.Table(
                border: pw.TableBorder.all(color: PdfColors.grey300),
                children: [
                  pw.TableRow(children: [
                    pw.Container(
                      padding: pw.EdgeInsets.all(8),
                      alignment: pw.Alignment.center,
                      child: pw.Text('Tipo de hoja:',
                          style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                    ),
                    pw.Container(
                      padding: pw.EdgeInsets.all(8),
                      alignment: pw.Alignment.center,
                      child:
                          pw.Text(tipoHoja, style: pw.TextStyle(fontSize: 16)),
                    ),
                  ]),
                  pw.TableRow(children: [
                    pw.Container(
                      padding: pw.EdgeInsets.all(8),
                      alignment: pw.Alignment.center,
                      child: pw.Text('N° de control:',
                          style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                    ),
                    pw.Container(
                      padding: pw.EdgeInsets.all(8),
                      alignment: pw.Alignment.center,
                      child: pw.Text(numeroControl,
                          style: pw.TextStyle(fontSize: 16)),
                    ),
                  ]),
                  pw.TableRow(children: [
                    pw.Container(
                      padding: pw.EdgeInsets.all(8),
                      alignment: pw.Alignment.center,
                      child: pw.Text('Origen:',
                          style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                    ),
                    pw.Container(
                      padding: pw.EdgeInsets.all(8),
                      alignment: pw.Alignment.center,
                      child: pw.Text(origen, style: pw.TextStyle(fontSize: 16)),
                    ),
                  ]),
                  pw.TableRow(children: [
                    pw.Container(
                      padding: pw.EdgeInsets.all(8),
                      alignment: pw.Alignment.center,
                      child: pw.Text('Destino:',
                          style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                    ),
                    pw.Container(
                      padding: pw.EdgeInsets.all(8),
                      alignment: pw.Alignment.center,
                      child:
                          pw.Text(destino, style: pw.TextStyle(fontSize: 16)),
                    ),
                  ]),
                  pw.TableRow(children: [
                    pw.Container(
                      padding: pw.EdgeInsets.all(8),
                      alignment: pw.Alignment.center,
                      child: pw.Text('Fecha:',
                          style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                    ),
                    pw.Container(
                      padding: pw.EdgeInsets.all(8),
                      alignment: pw.Alignment.center,
                      child: pw.Text(fechaEnvio,
                          style: pw.TextStyle(fontSize: 16)),
                    ),
                  ]),
                  pw.TableRow(children: [
                    pw.Container(
                      padding: pw.EdgeInsets.all(8),
                      alignment: pw.Alignment.center,
                      child: pw.Text('N° de Caja:',
                          style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                    ),
                    pw.Container(
                      padding: pw.EdgeInsets.all(8),
                      alignment: pw.Alignment.center,
                      child: pw.Text(caja, style: pw.TextStyle(fontSize: 16)),
                    ),
                  ]),
                ],
              ),
            ],
          );
        },
      ),
    );
    await Printing.layoutPdf(onLayout: (format) async => pdf.save());
  }

  void _showSheetDetail(BuildContext context, Map<String, dynamic> sheet) {
    List<List<String>> rows = [];
    final List<String> columns =
        sheet['headers'] != null ? List<String>.from(sheet['headers']) : [];

    if (sheet['rows'] != null && sheet['rows'] is List && columns.isNotEmpty) {
      final rawRows = sheet['rows'] as List;
      for (final row in rawRows) {
        if (row is Map) {
          rows.add(columns.map((h) => row[h]?.toString() ?? '').toList());
        } else if (row is List) {
          rows.add(List<String>.from(row.map((e) => e.toString())));
        }
      }
    }

    final List<List<TextEditingController>> rowControllers = List.generate(
      rows.length,
      (i) => List.generate(
        rows[i].length,
        (j) => TextEditingController(text: rows[i][j]),
      ),
    );

    Future<void> saveEdits() async {
      final newRows = rowControllers
          .map((r) => r.map((c) => c.text.trim()).toList())
          .toList();
      await FirebaseFirestore.instance
          .collection('hoja_ruta')
          .doc(sheet['numeroControl'])
          .update({'rows': newRows});
    }

    Future<void> deleteSheet() async {
      await FirebaseFirestore.instance
          .collection('hoja_ruta')
          .doc(sheet['numeroControl'])
          .delete();
    }

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Detalle de hoja de ruta'),
          content: SizedBox(
            width: MediaQuery.of(context).size.width * 0.9,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: columns
                    .map((c) => DataColumn(
                        label: Text(c,
                            style:
                                const TextStyle(fontWeight: FontWeight.bold))))
                    .toList(),
                rows: List.generate(
                  rowControllers.length,
                  (i) => DataRow(
                    cells: List.generate(
                      columns.length,
                      (j) => DataCell(
                        SizedBox(
                          width: 130,
                          child: TextField(
                            controller: rowControllers[i][j],
                            decoration: const InputDecoration(
                              isDense: true,
                              border: InputBorder.none,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          actions: [
            if (HojaDeRutaExtraPage.isAdmin)
              ElevatedButton.icon(
                icon: const Icon(Icons.save),
                label: const Text('Guardar'),
                onPressed: () async {
                  await saveEdits();
                  if (context.mounted) Navigator.of(context).pop();
                },
              ),
            if (HojaDeRutaExtraPage.isAdmin)
              ElevatedButton.icon(
                icon: const Icon(Icons.delete),
                label: const Text('Eliminar'),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
                onPressed: () async {
                  await deleteSheet();
                  if (context.mounted) Navigator.of(context).pop();
                },
              ),
            ElevatedButton.icon(
              icon: const Icon(Icons.print),
              label: const Text('Imprimir'),
              onPressed: () async {
                Navigator.of(context).pop();
                if (!mounted) return;
                await _printSheet(sheet);
              },
            ),
            ElevatedButton.icon(
              icon: const Icon(Icons.download),
              label: const Text('Descargar PDF'),
              onPressed: () async {
                Navigator.of(context).pop();
                if (!mounted) return;
                await _downloadSheetPdf(sheet);
              },
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cerrar'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _forzarRecarga() async {
    await invalidateCache('hoja_ruta', 'sentHojaRutas');
    setState(() {}); // Forzar rebuild para que FutureBuilder recargue
  }

  String _norm(dynamic value) => value
      .toString()
      .toLowerCase()
      .replaceAll('\n', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll('.', '')
      .replaceAll('(', '')
      .replaceAll(')', '')
      .trim();

  bool _asBool(dynamic value) {
    if (value is bool) return value;
    final v = (value ?? '').toString().trim().toLowerCase();
    return v == 'true' || v == '1' || v == 'si' || v == 'sí' || v == 'on';
  }

  Future<void> _migrarRegistrosViejos() async {
    const fullColumns = <String>[
      'Docto',
      'No. Manifiesto o Remisión',
      'No. Documento',
      'No. Pedido',
      'No. Bultos',
      'No. Alm.',
      'Nombre Alm. destino',
      'No. Contenedor (HU)',
      'No. Proveedor',
      'Nombre de Proveedor',
      'SELLOS',
    ];

    String getMapValue(Map row, String key) {
      if (row.containsKey(key)) return (row[key] ?? '').toString();
      final wanted = _norm(key);
      for (final e in row.entries) {
        if (_norm(e.key) == wanted) {
          return (e.value ?? '').toString();
        }
      }
      return '';
    }

    final query =
        await FirebaseFirestore.instance.collection('hoja_ruta').get();
    var batch = FirebaseFirestore.instance.batch();
    int ops = 0;
    int updated = 0;

    for (final doc in query.docs) {
      if (doc.id == 'sentHojaRutas' ||
          doc.id == 'proveedoresCache' ||
          doc.id == 'tiendasCache') {
        continue;
      }

      final data = doc.data();
      final rawHeaders = data['headers'] is List
          ? List<String>.from(data['headers'])
          : <String>[];
      final rawRows =
          data['rows'] is List ? (data['rows'] as List) : <dynamic>[];

      final hasDoctoInHeaders =
          rawHeaders.any((h) => _norm(h).contains('docto'));

      final normalizedRows = <Map<String, dynamic>>[];
      for (final row in rawRows) {
        final mapped = <String, dynamic>{};
        if (row is Map) {
          for (final key in fullColumns) {
            mapped[key] = getMapValue(row, key);
          }
        } else if (row is List) {
          final hasDocto =
              hasDoctoInHeaders || row.length >= fullColumns.length;
          for (int i = 0; i < fullColumns.length; i++) {
            if (!hasDocto && i == 0) {
              mapped[fullColumns[i]] = '';
              continue;
            }
            final srcIdx = hasDocto ? i : i - 1;
            mapped[fullColumns[i]] = (srcIdx >= 0 && srcIdx < row.length)
                ? (row[srcIdx] ?? '').toString()
                : '';
          }
        }
        if (mapped.isNotEmpty) normalizedRows.add(mapped);
      }

      final tipo = (data['tipo'] ?? '').toString();
      final esForaneo = _asBool(data['foraneo']) ||
          _asBool(data['esForaneo']) ||
          tipo.toLowerCase().contains('foraneo') ||
          tipo.toLowerCase().contains('foráneo');

      String destinoCaratula = '';
      if (esForaneo) {
        destinoCaratula = '880 PLAN';
      } else if (normalizedRows.isNotEmpty) {
        destinoCaratula = (normalizedRows.first['Nombre Alm. destino'] ?? '')
            .toString()
            .trim();
        if (destinoCaratula.isEmpty) {
          destinoCaratula =
              (normalizedRows.first['No. Alm.'] ?? '').toString().trim();
        }
      }

      final updateData = <String, dynamic>{
        'headers': fullColumns,
        'rows': normalizedRows,
        'foraneo': esForaneo,
        'esForaneo': esForaneo,
        'destinoCaratula': destinoCaratula,
        'migratedAt': DateTime.now().toIso8601String(),
      };

      batch.set(doc.reference, updateData, SetOptions(merge: true));
      ops++;
      updated++;

      if (ops >= 300) {
        await batch.commit();
        batch = FirebaseFirestore.instance.batch();
        ops = 0;
      }
    }

    if (ops > 0) {
      await batch.commit();
    }

    await _forzarRecarga();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content:
              Text('Migración completada. Registros actualizados: $updated')),
    );
  }

  Future<void> _printSheet(Map<String, dynamic> sheet) async {
    if (_isPrintingSheet) return;
    _isPrintingSheet = true;

    final uiContext = this.context;
    bool progressVisible = false;

    if (mounted) {
      showDialog(
        context: uiContext,
        barrierDismissible: false,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      );
      progressVisible = true;
      // Permite que el loader se pinte antes del trabajo pesado.
      await Future<void>.delayed(const Duration(milliseconds: 16));
    }

    try {
      if (kDebugMode) {
        final rowsLen = (sheet['rows'] as List?)?.length ?? 0;
        debugPrint('ENVIADAS print -> rows:$rowsLen');
      }

      final pdfBytes = await _getSheetPdfBytes(sheet);

      if (progressVisible && mounted) {
        Navigator.of(uiContext, rootNavigator: true).pop();
        progressVisible = false;
      }

      final fileName = _sheetPdfFileName(sheet);

      if (kIsWeb) {
        // En web, para evitar bloqueos de vista previa se descarga directo.
        await _downloadPdfOnWeb(pdfBytes, fileName);
      } else {
        try {
          await Printing.layoutPdf(
            name: fileName,
            onLayout: (PdfPageFormat format) async => pdfBytes,
          );
        } catch (_) {
          // Fallback: descarga/compartir PDF si la vista previa no abre.
          await Printing.sharePdf(
            bytes: pdfBytes,
            filename: fileName,
          );
        }
      }
    } catch (e) {
      if (progressVisible && mounted) {
        Navigator.of(uiContext, rootNavigator: true).pop();
        progressVisible = false;
      }
      if (mounted) {
        ScaffoldMessenger.of(uiContext)
            .showSnackBar(SnackBar(content: Text('Error al imprimir: $e')));
      }
    } finally {
      _isPrintingSheet = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    // final searchController = TextEditingController();
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('hoja_ruta').snapshots(),
      builder: (context, snapshot) {
        List<Map<String, dynamic>> sent = [];
        if (snapshot.hasData) {
          for (final doc in snapshot.data!.docs) {
            final id = doc.id;
            if (id == 'sentHojaRutas' ||
                id == 'proveedoresCache' ||
                id == 'tiendasCache') continue;
            final data = doc.data();
            if (data.isNotEmpty) {
              sent.add({...data, 'numeroControl': id});
            }
          }
        }
        // Ordenar descendente por fecha (más reciente arriba)
        sent.sort((a, b) {
          final fa = DateTime.tryParse(a['fecha'] ?? '') ?? DateTime(2000);
          final fb = DateTime.tryParse(b['fecha'] ?? '') ?? DateTime(2000);
          return fb.compareTo(fa);
        });
        if (kDebugMode && sent.length <= 5) {
          debugPrint('Hojas de ruta individuales (sent):\n$sent');
        }
        List<Map<String, dynamic>> filtered = List.from(sent);

        return StatefulBuilder(
          builder: (context, setModalState) {
            void filterSheets(String query) {
              final q = query.toLowerCase();
              filtered = sent.where((sheet) {
                bool match = (sheet['numeroControl']
                            ?.toString()
                            .toLowerCase()
                            .contains(q) ??
                        false) ||
                    (sheet['origen']?.toString().toLowerCase().contains(q) ??
                        false) ||
                    (sheet['tipo']?.toString().toLowerCase().contains(q) ??
                        false) ||
                    (sheet['caja']?.toString().toLowerCase().contains(q) ??
                        false) ||
                    (sheet['fecha']?.toString().toLowerCase().contains(q) ??
                        false);
                if (!match && sheet['rows'] != null) {
                  for (final row in (sheet['rows'] as List)) {
                    for (final cell in (row is Map ? row.values : row)) {
                      if (cell.toString().toLowerCase().contains(q)) {
                        match = true;
                        break;
                      }
                    }
                  }
                }
                return match;
              }).toList();
              setModalState(() {});
            }

            return Scaffold(
              backgroundColor: const Color(0xFFF4F6FB),
              appBar: AppBar(
                elevation: 4,
                backgroundColor: const Color(0xFF2D6A4F),
                title: Row(
                  children: [
                    const Icon(Icons.assignment_turned_in,
                        color: Colors.white, size: 30),
                    SizedBox(width: 12),
                    const Text('Hojas de Ruta Enviadas',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 22,
                          letterSpacing: 1.2,
                        )),
                  ],
                ),
                actions: [
                  if (HojaDeRutaExtraPage.isAdmin)
                    IconButton(
                      icon:
                          const Icon(Icons.auto_fix_high, color: Colors.white),
                      tooltip: 'Migrar registros viejos',
                      onPressed: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Migrar registros viejos'),
                            content: const Text(
                                'Esto normaliza encabezados/filas para que "Imprimir hoja" e "Imprimir carátula" en Enviadas salgan igual que en Hoja nueva. ¿Continuar?'),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.of(ctx).pop(false),
                                child: const Text('Cancelar'),
                              ),
                              ElevatedButton(
                                onPressed: () => Navigator.of(ctx).pop(true),
                                child: const Text('Migrar'),
                              ),
                            ],
                          ),
                        );
                        if (ok != true) return;
                        if (!mounted) return;
                        showDialog(
                          context: context,
                          barrierDismissible: false,
                          builder: (_) =>
                              const Center(child: CircularProgressIndicator()),
                        );
                        try {
                          await _migrarRegistrosViejos();
                        } finally {
                          if (mounted) Navigator.of(context).pop();
                        }
                      },
                    ),
                  IconButton(
                    icon: const Icon(Icons.refresh, color: Colors.white),
                    tooltip: 'Forzar recarga',
                    onPressed: _forzarRecarga,
                  ),
                ],
              ),
              body: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 0, vertical: 18),
                child: Center(
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 1100),
                    child: Card(
                      elevation: 10,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 24, vertical: 18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.search,
                                    color: Color(0xFF2D6A4F)),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextField(
                                    decoration: InputDecoration(
                                      hintText:
                                          'Buscar hoja, origen, tipo, caja, fecha...',
                                      filled: true,
                                      fillColor: Colors.white,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                              vertical: 0, horizontal: 16),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        borderSide: BorderSide.none,
                                      ),
                                    ),
                                    onChanged: filterSheets,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 18),
                            Expanded(
                              child: filtered.isEmpty
                                  ? const Center(
                                      child: Text(
                                          'No hay hojas de ruta enviadas.',
                                          style: TextStyle(
                                              fontSize: 18,
                                              color: Colors.grey)),
                                    )
                                  : ListView.separated(
                                      separatorBuilder: (_, __) =>
                                          const SizedBox(height: 16),
                                      itemCount: filtered.length,
                                      itemBuilder: (context, idx) {
                                        final sheet = filtered[idx];
                                        return Card(
                                          elevation: 5,
                                          shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(14)),
                                          color: Colors.white,
                                          child: ListTile(
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                                    horizontal: 20,
                                                    vertical: 14),
                                            leading: CircleAvatar(
                                              backgroundColor:
                                                  const Color(0xFF2D6A4F),
                                              child: const Icon(
                                                  Icons.description,
                                                  color: Colors.white),
                                            ),
                                            title: Text(
                                              sheet['origen'] ?? '',
                                              style: const TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 17,
                                                color: Color(0xFF2D6A4F),
                                              ),
                                            ),
                                            subtitle: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  'Fecha:  ${sheet['fecha']}   •   No. Control: ${sheet['numeroControl']}',
                                                  style: const TextStyle(
                                                      fontSize: 14,
                                                      color: Colors.black87),
                                                ),
                                                Text(
                                                  'Tipo: ${sheet['tipo'] ?? ''}   •   Caja: ${sheet['caja'] ?? ''}',
                                                  style: const TextStyle(
                                                      fontSize: 13,
                                                      color: Colors.black54),
                                                ),
                                              ],
                                            ),
                                            trailing: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                IconButton(
                                                  icon: const Icon(
                                                      Icons.download_rounded,
                                                      color: Color(0xFF2D6A4F)),
                                                  tooltip: 'Descargar PDF',
                                                  onPressed: () async {
                                                    try {
                                                      await _downloadSheetPdf(
                                                          sheet);
                                                    } catch (e) {
                                                      ScaffoldMessenger.of(
                                                              context)
                                                          .showSnackBar(SnackBar(
                                                              content: Text(
                                                                  'Error al descargar PDF: $e')));
                                                    }
                                                  },
                                                ),
                                                IconButton(
                                                  icon: const Icon(Icons.print,
                                                      color: Color(0xFF2D6A4F)),
                                                  tooltip: 'Imprimir hoja',
                                                  onPressed: () async {
                                                    try {
                                                      await _printSheet(sheet);
                                                    } catch (e) {
                                                      ScaffoldMessenger.of(
                                                              context)
                                                          .showSnackBar(SnackBar(
                                                              content: Text(
                                                                  'Error al imprimir: $e')));
                                                    }
                                                  },
                                                ),
                                                IconButton(
                                                  icon: const Icon(
                                                      Icons.picture_as_pdf,
                                                      color: Color(0xFF2D6A4F)),
                                                  tooltip: 'Imprimir carátula',
                                                  onPressed: () async {
                                                    try {
                                                      await _printCaratulaFromSheet(
                                                          context, sheet);
                                                    } catch (e) {
                                                      ScaffoldMessenger.of(
                                                              context)
                                                          .showSnackBar(SnackBar(
                                                              content: Text(
                                                                  'Error al imprimir carátula: $e')));
                                                    }
                                                  },
                                                ),
                                                IconButton(
                                                  icon: const Icon(
                                                      Icons.visibility,
                                                      color: Colors.blueGrey),
                                                  tooltip: 'Ver detalle',
                                                  onPressed: () =>
                                                      _showSheetDetail(
                                                          context, sheet),
                                                ),
                                                if (HojaDeRutaExtraPage.isAdmin)
                                                  IconButton(
                                                    icon: const Icon(
                                                        Icons.delete,
                                                        color: Colors.red),
                                                    tooltip: 'Eliminar',
                                                    onPressed: () async {
                                                      final confirm =
                                                          await showDialog<
                                                              bool>(
                                                        context: context,
                                                        builder: (ctx) =>
                                                            AlertDialog(
                                                          title: const Text(
                                                              'Eliminar hoja de ruta'),
                                                          content: const Text(
                                                              '¿Estás seguro de eliminar esta hoja de ruta? Esta acción no se puede deshacer.'),
                                                          actions: [
                                                            TextButton(
                                                                onPressed: () =>
                                                                    Navigator.of(
                                                                            ctx)
                                                                        .pop(
                                                                            false),
                                                                child: const Text(
                                                                    'Cancelar')),
                                                            ElevatedButton(
                                                              style: ElevatedButton
                                                                  .styleFrom(
                                                                      backgroundColor:
                                                                          Colors
                                                                              .red),
                                                              onPressed: () =>
                                                                  Navigator.of(
                                                                          ctx)
                                                                      .pop(
                                                                          true),
                                                              child: const Text(
                                                                  'Eliminar'),
                                                            ),
                                                          ],
                                                        ),
                                                      );
                                                      if (confirm != true)
                                                        return;
                                                      await FirebaseFirestore
                                                          .instance
                                                          .collection(
                                                              'hoja_ruta')
                                                          .doc(sheet[
                                                              'numeroControl'])
                                                          .delete();
                                                    },
                                                  ),
                                              ],
                                            ),
                                            shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(14)),
                                            onTap: () => _showSheetDetail(
                                                context, sheet),
                                          ),
                                        );
                                      },
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
