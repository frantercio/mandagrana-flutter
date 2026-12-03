import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/app_models.dart';
import '../services/currency_service.dart';

Future<void> showReceiptSheet(
  BuildContext context, {
  required TransactionRecord tx,
  required String ownerName,
  required double brlRate,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => ReceiptSheet(tx: tx, ownerName: ownerName, brlRate: brlRate),
  );
}

class ReceiptSheet extends StatefulWidget {
  const ReceiptSheet({
    super.key,
    required this.tx,
    required this.ownerName,
    required this.brlRate,
  });

  final TransactionRecord tx;
  final String ownerName;
  final double brlRate;

  @override
  State<ReceiptSheet> createState() => _ReceiptSheetState();
}

class _ReceiptSheetState extends State<ReceiptSheet> {
  final GlobalKey _receiptKey = GlobalKey();
  bool _sharing = false;

  String get _typeLabel {
    switch (widget.tx.type) {
      case TransactionType.received:
        return 'Recebimento';
      case TransactionType.sent:
        return 'Envio';
      case TransactionType.deposit:
        return 'Depósito na conta';
      case TransactionType.withdrawal:
        return 'Saque / Pagamento';
    }
  }

  String get _statusLabel {
    switch (widget.tx.status) {
      case TransactionStatus.confirmed:
        return 'Confirmado';
      case TransactionStatus.pending:
        return 'Aguardando';
      case TransactionStatus.failed:
        return 'Cancelado';
    }
  }

  String get _amountFormatted {
    final brl = widget.tx.amountBrlSnapshot > 0
        ? widget.tx.amountBrlSnapshot
        : CurrencyService.unitsToBrl(widget.tx.amountUnits, widget.brlRate);
    return CurrencyService.formatBrl(brl);
  }

  String get _textSummary {
    final buf = StringBuffer()
      ..writeln('Comprovante MandaGrana')
      ..writeln('Tipo: $_typeLabel')
      ..writeln('Status: $_statusLabel')
      ..writeln('Valor: $_amountFormatted (${widget.tx.amountUnits} unid.)')
      ..writeln('Data: ${CurrencyService.formatDateTime(widget.tx.createdAt)}')
      ..writeln('Titular: ${widget.ownerName}');
    if (widget.tx.counterpartyName != null && widget.tx.counterpartyName!.isNotEmpty) {
      buf.writeln('Pessoa/Destino: ${widget.tx.counterpartyName}');
    }
    if (widget.tx.destinationPixKey != null && widget.tx.destinationPixKey!.isNotEmpty) {
      buf.writeln('Chave Pix: ${widget.tx.destinationPixKey}');
    }
    if (widget.tx.txid != null && widget.tx.txid!.isNotEmpty) {
      buf.writeln('Código da transação: ${widget.tx.txid}');
    }
    if (widget.tx.memo != null && widget.tx.memo!.isNotEmpty) {
      buf.writeln('Descrição: ${widget.tx.memo}');
    }
    buf.writeln('ID: ${widget.tx.id}');
    return buf.toString().trim();
  }

  Future<void> _copyText() async {
    await Clipboard.setData(ClipboardData(text: _textSummary));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Comprovante copiado!')),
    );
  }

  Future<void> _shareImage() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      final boundary =
          _receiptKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) {
        await SharePlus.instance.share(ShareParams(text: _textSummary));
        return;
      }
      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        await SharePlus.instance.share(ShareParams(text: _textSummary));
        return;
      }
      final bytes = byteData.buffer.asUint8List();
      final dir = await getTemporaryDirectory();
      final safeId = widget.tx.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
      final file = File('${dir.path}/comprovante-$safeId.png');
      await file.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          text: 'Comprovante MandaGrana • $_amountFormatted',
          files: [XFile(file.path)],
        ),
      );
    } catch (_) {
      await SharePlus.instance.share(ShareParams(text: _textSummary));
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: Text(
              label,
              style: const TextStyle(color: Color(0xFF6B7280), fontSize: 13),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: Color(0xFF111827),
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isIncoming = widget.tx.isIncoming;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: const Color(0xFFD1D5DB),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 16),
          RepaintBoundary(
            key: _receiptKey,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFE5E7EB)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: isIncoming
                              ? const Color(0xFFE6F7F0)
                              : const Color(0xFFF3F4F6),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          isIncoming ? Icons.south_west : Icons.north_east,
                          color: isIncoming
                              ? const Color(0xFF00A86B)
                              : const Color(0xFF374151),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'MandaGrana',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF00A86B),
                              ),
                            ),
                            Text(
                              'Comprovante de $_typeLabel',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Center(
                    child: Text(
                      '${isIncoming ? '+' : '-'} $_amountFormatted',
                      style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                        color: isIncoming
                            ? const Color(0xFF00A86B)
                            : const Color(0xFF111827),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Center(
                    child: Text(
                      '${widget.tx.amountUnits} unidades digitais',
                      style: const TextStyle(fontSize: 12.5, color: Color(0xFF6B7280)),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 14),
                    child: Divider(height: 1),
                  ),
                  _row('Status', _statusLabel),
                  _row('Data e hora', CurrencyService.formatDateTime(widget.tx.createdAt)),
                  _row('Conta', widget.ownerName),
                  if (widget.tx.counterpartyName != null &&
                      widget.tx.counterpartyName!.isNotEmpty)
                    _row(isIncoming ? 'Origem' : 'Destino', widget.tx.counterpartyName!),
                  if (widget.tx.destinationPixKey != null &&
                      widget.tx.destinationPixKey!.isNotEmpty)
                    _row('Chave Pix', widget.tx.destinationPixKey!),
                  if (widget.tx.txid != null && widget.tx.txid!.isNotEmpty)
                    _row('Código Pix', widget.tx.txid!),
                  if (widget.tx.feeUnits != null && widget.tx.feeUnits! > 0)
                    _row(
                      'Taxa de rede',
                      CurrencyService.formatUnitsAsBrl(widget.tx.feeUnits!, widget.brlRate),
                    ),
                  if (widget.tx.memo != null && widget.tx.memo!.isNotEmpty)
                    _row('Mensagem', widget.tx.memo!),
                  _row('Identificador', widget.tx.id),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _copyText,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.copy_all_outlined, size: 18),
                  label: const Text('Copiar texto'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _sharing ? null : _shareImage,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF00A86B),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: _sharing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.share_outlined, size: 18),
                  label: const Text('Compartilhar'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
