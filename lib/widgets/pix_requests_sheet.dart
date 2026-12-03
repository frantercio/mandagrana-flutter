import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/app_models.dart';
import '../services/currency_service.dart';
import '../state/app_controller.dart';
import 'auth_confirm_sheet.dart';

Future<void> showPixRequestsSheet(
  BuildContext context,
  AppController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => PixRequestsSheet(controller: controller),
  );
}

class PixRequestsSheet extends StatefulWidget {
  const PixRequestsSheet({super.key, required this.controller});

  final AppController controller;

  @override
  State<PixRequestsSheet> createState() => _PixRequestsSheetState();
}

class _PixRequestsSheetState extends State<PixRequestsSheet> {
  String? _busyId;

  Future<void> _approveDeposit(IncomingPixRequest req) async {
    final id = widget.controller.identity;
    if (id == null) return;
    final confirmed = await confirmSensitiveActionIfNeeded(
      context,
      widget.controller,
      reason: 'Confirmar liberação de ${CurrencyService.formatBrl(req.amountBrl)} para ${req.senderName}',
    );
    if (!confirmed || !mounted) return;

    setState(() => _busyId = req.requestId);
    try {
      final prep = await widget.controller.cashu.prepareTransferToken(
        amountUnits: req.amountUnits,
        recipientPk: req.senderPk,
        recipientName: req.senderName,
        memo: 'Depósito Pix confirmado (${req.txid})',
      );
      await widget.controller.nostr.sendEncryptedTransfer(
        skHex: id.skHex,
        recipientPk: req.senderPk,
        transferId: prep.pendingId,
        amountUnits: prep.units,
        brlHint: req.amountBrl,
        memo: 'Depósito Pix confirmado (${req.txid})',
        token: prep.token,
      );
      await widget.controller.cashu.clearPendingOutboundItem(prep.pendingId);
      await widget.controller.updatePixRequestStatus(req.requestId, 'approved');
      await widget.controller.addTransaction(
        TransactionRecord(
          id: 'pixdep-${req.requestId}',
          type: TransactionType.sent,
          status: TransactionStatus.confirmed,
          amountUnits: prep.units,
          amountBrlSnapshot: req.amountBrl,
          counterpartyPk: req.senderPk,
          counterpartyName: req.senderName,
          txid: req.txid,
          memo: 'Troca Pix liberada para ${req.senderName}',
          createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ),
      );
      await widget.controller.refreshWalletSnapshot();
      widget.controller.showNotice('Saldo liberado para ${req.senderName}!');
    } catch (err) {
      widget.controller.showNotice(err.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _approveWithdraw(IncomingPixRequest req) async {
    final token = req.token;
    if (token == null || token.isEmpty) {
      widget.controller.showNotice('Pedido sem saldo anexado.');
      return;
    }
    final confirmed = await confirmSensitiveActionIfNeeded(
      context,
      widget.controller,
      reason: 'Confirmar que você já fez o Pix de ${CurrencyService.formatBrl(req.amountBrl)} para ${req.pixKeyUsed}',
    );
    if (!confirmed || !mounted) return;

    setState(() => _busyId = req.requestId);
    try {
      final res = await widget.controller.cashu.claimDigitalMoney(token);
      final brl = CurrencyService.unitsToBrl(res.units, widget.controller.brlRate);
      await widget.controller.updatePixRequestStatus(req.requestId, 'approved');
      await widget.controller.addTransaction(
        TransactionRecord(
          id: 'pixwd-${req.requestId}',
          type: TransactionType.received,
          status: TransactionStatus.confirmed,
          amountUnits: res.units,
          amountBrlSnapshot: brl,
          counterpartyPk: req.senderPk,
          counterpartyName: req.senderName,
          destinationPixKey: req.pixKeyUsed,
          txid: req.txid,
          memo: 'Troca saque Pix para ${req.pixKeyUsed}',
          createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ),
      );
      await widget.controller.refreshWalletSnapshot();
      widget.controller.showNotice(
        '${CurrencyService.formatBrl(brl)} creditado na sua carteira!',
      );
    } catch (err) {
      widget.controller.showNotice(err.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _declineRequest(IncomingPixRequest req) async {
    final id = widget.controller.identity;
    setState(() => _busyId = req.requestId);
    try {
      if (req.kind == 'withdraw' && id != null) {
        await widget.controller.nostr.sendPixWithdrawDeclined(
          skHex: id.skHex,
          recipientPk: req.senderPk,
          requestId: req.requestId,
          reason: 'Não foi possível atender este saque agora.',
        );
      }
      await widget.controller.updatePixRequestStatus(req.requestId, 'declined');
      widget.controller.showNotice('Pedido recusado.');
    } catch (err) {
      widget.controller.showNotice(err.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final requests = widget.controller.pixRequests;
        return DraggableScrollableSheet(
          initialChildSize: 0.72,
          minChildSize: 0.45,
          maxChildSize: 0.92,
          expand: false,
          builder: (context, scrollController) => Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFD1D5DB),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Conferência Pix (Trocador)',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Confira no app do seu banco antes de aprovar qualquer solicitação.',
                  style: TextStyle(fontSize: 12.5, color: Color(0xFF6B7280)),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: requests.isEmpty
                      ? const Center(
                          child: Text(
                            'Nenhum pedido de troca Pix recebido.',
                            style: TextStyle(color: Color(0xFF6B7280)),
                          ),
                        )
                      : ListView.separated(
                          controller: scrollController,
                          itemCount: requests.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, idx) {
                            final req = requests[idx];
                            final isPending = req.status == 'pending';
                            final isWithdraw = req.kind == 'withdraw';
                            final busy = _busyId == req.requestId;

                            return Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF9FAFB),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: isPending
                                      ? const Color(0xFF00A86B).withValues(alpha: 0.4)
                                      : const Color(0xFFE5E7EB),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          isWithdraw
                                              ? 'Saque Pix • ${req.senderName}'
                                              : 'Depósito Pix • ${req.senderName}',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 14,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        CurrencyService.formatBrl(req.amountBrl),
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 15,
                                          color: Color(0xFF00A86B),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    isWithdraw
                                        ? 'Enviar Pix para: ${req.pixKeyUsed}'
                                        : 'Sua chave: ${req.pixKeyUsed}',
                                    style: const TextStyle(fontSize: 12.5, color: Color(0xFF374151)),
                                  ),
                                  Text(
                                    'Código ${req.txid} • ${CurrencyService.formatDateTime(req.createdAt)}',
                                    style: const TextStyle(fontSize: 11.5, color: Color(0xFF6B7280)),
                                  ),
                                  if (isWithdraw && isPending) ...[
                                    const SizedBox(height: 6),
                                    TextButton.icon(
                                      style: TextButton.styleFrom(
                                        padding: EdgeInsets.zero,
                                        minimumSize: const Size(0, 32),
                                      ),
                                      onPressed: () {
                                        Clipboard.setData(ClipboardData(text: req.pixKeyUsed));
                                        widget.controller.showNotice('Chave Pix copiada!');
                                      },
                                      icon: const Icon(Icons.copy, size: 16),
                                      label: const Text('Copiar chave Pix de destino'),
                                    ),
                                  ],
                                  const SizedBox(height: 8),
                                  if (isPending)
                                    Row(
                                      children: [
                                        Expanded(
                                          child: OutlinedButton(
                                            onPressed: busy ? null : () => _declineRequest(req),
                                            child: const Text('Recusar'),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: FilledButton(
                                            onPressed: busy
                                                ? null
                                                : () => isWithdraw
                                                    ? _approveWithdraw(req)
                                                    : _approveDeposit(req),
                                            style: FilledButton.styleFrom(
                                              backgroundColor: const Color(0xFF00A86B),
                                            ),
                                            child: busy
                                                ? const SizedBox(
                                                    width: 16,
                                                    height: 16,
                                                    child: CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                      color: Colors.white,
                                                    ),
                                                  )
                                                : Text(
                                                    isWithdraw ? 'Já paguei o Pix' : 'Liberar saldo',
                                                  ),
                                          ),
                                        ),
                                      ],
                                    )
                                  else
                                    Text(
                                      req.status == 'approved' ? 'Aprovado' : 'Recusado',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12.5,
                                        color: req.status == 'approved'
                                            ? const Color(0xFF00A86B)
                                            : const Color(0xFFDC2626),
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
