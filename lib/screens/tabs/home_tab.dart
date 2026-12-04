import 'package:flutter/material.dart';

import '../../models/app_models.dart';
import '../../services/currency_service.dart';
import '../../services/qr_router.dart';
import '../../state/app_controller.dart';
import '../../widgets/avatar_badge.dart';
import '../../widgets/deposit_sheet.dart';
import '../../widgets/pay_external_sheet.dart';
import '../../widgets/pix_requests_sheet.dart';
import '../../widgets/qr_scanner_screen.dart';
import '../../widgets/receipt_sheet.dart';
import '../../widgets/receive_sheet.dart';
import 'transfer_tab.dart';

class HomeTab extends StatefulWidget {
  const HomeTab({
    super.key,
    required this.controller,
    required this.onGoTransfer,
    required this.onPrefillTransfer,
  });

  final AppController controller;
  final VoidCallback onGoTransfer;
  final ValueChanged<TransferPrefill> onPrefillTransfer;

  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<HomeTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _filter = 'all'; // 'all' | 'in' | 'out'

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _scanUniversalQr() async {
    final raw = await openQrScanner(context, title: 'Ler qualquer QR Code');
    if (raw == null || !mounted) return;
    final parsed = classifyQrPayload(raw);
    switch (parsed.kind) {
      case QrPayloadKind.redeemCashu:
        await showReceiveSheet(
          context,
          widget.controller,
          initialTab: 'claim',
          initialClaimToken: parsed.raw,
        );
        break;
      case QrPayloadKind.pix:
        await showPayExternalSheet(
          context,
          widget.controller,
          initialTab: 'pix',
          initialPixKey: parsed.raw,
        );
        break;
      case QrPayloadKind.externalPaymentCode:
        await showPayExternalSheet(
          context,
          widget.controller,
          initialTab: 'qr',
          initialQrInput: parsed.raw,
        );
        break;
      case QrPayloadKind.recipientOrHandle:
        final r = parsed.recipient!;
        widget.onPrefillTransfer(
          TransferPrefill(
            recipientRaw: r.accountCode ?? r.externalHandle ?? parsed.raw,
            amountBrl: r.amountBrl,
            memo: r.memo,
          ),
        );
        break;
      case QrPayloadKind.unknown:
        widget.controller.showNotice('QR Code não reconhecido como cobrança ou conta.');
        break;
    }
  }

  Future<void> _confirmReclaimWithdrawal(PendingPixWithdrawal item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Recuperar saque Pix pendente?'),
        content: Text(
          'Se ${item.exchangerName} ainda não aceitou este pedido de ${CurrencyService.formatBrl(item.amountBrl)}, o valor volta para o seu saldo imediatamente.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Aguardar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Tentar recuperar'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await widget.controller.reclaimPendingPixWithdrawal(item);
    }
  }

  List<TransactionRecord> get _filteredTx {
    final q = _searchCtrl.text.trim().toLowerCase();
    return widget.controller.transactions.where((tx) {
      if (_filter == 'in' && !tx.isIncoming) return false;
      if (_filter == 'out' && tx.isIncoming) return false;
      if (q.isEmpty) return true;
      return (tx.counterpartyName?.toLowerCase().contains(q) ?? false) ||
          (tx.memo?.toLowerCase().contains(q) ?? false) ||
          (tx.destinationPixKey?.toLowerCase().contains(q) ?? false) ||
          (tx.txid?.toLowerCase().contains(q) ?? false);
    }).toList();
  }

  Widget _quickBtn({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      width: 72,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Column(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE5E7EB)),
              ),
              child: Icon(icon, color: const Color(0xFF00A86B)),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFF1F2937),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _txTitle(TransactionRecord tx) {
    if (tx.counterpartyName != null && tx.counterpartyName!.isNotEmpty) {
      return tx.counterpartyName!;
    }
    switch (tx.type) {
      case TransactionType.received:
        return 'Recebido';
      case TransactionType.sent:
        return 'Enviado';
      case TransactionType.deposit:
        return 'Depósito na conta';
      case TransactionType.withdrawal:
        return 'Pagamento / Saque';
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final brlBalance = CurrencyService.formatUnitsAsBrl(c.balanceUnits, c.brlRate);
    final filtered = _filteredTx;

    return RefreshIndicator(
      color: const Color(0xFF00A86B),
      onRefresh: () async {
        await c.syncInbox();
        await c.checkPendingDepositsNow();
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          // Cartão de Saldo
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF00A86B), Color(0xFF008755)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(22),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF00A86B).withValues(alpha: 0.25),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    AvatarBadge(
                      name: c.profile.name,
                      picture: c.profile.picture,
                      size: 34,
                      backgroundColor: Colors.white.withValues(alpha: 0.2),
                      foregroundColor: Colors.white,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Olá, ${c.profile.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.94),
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: c.toggleHideBalance,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      icon: Icon(
                        c.hideBalance
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        color: Colors.white,
                        size: 22,
                      ),
                      tooltip: c.hideBalance ? 'Mostrar saldo' : 'Esconder saldo',
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Text(
                  'Saldo disponível',
                  style: TextStyle(color: Colors.white70, fontSize: 12.5),
                ),
                const SizedBox(height: 4),
                Text(
                  c.hideBalance ? 'R\$ •••••' : brlBalance,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 32,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  c.hideBalance ? '•••• unidades digitais' : '${c.balanceUnits} unidades digitais',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Ações rápidas
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _quickBtn(
                  icon: Icons.add_rounded,
                  label: 'Adicionar',
                  onTap: () => showDepositSheet(context, c),
                ),
                const SizedBox(width: 8),
                _quickBtn(
                  icon: Icons.send_rounded,
                  label: 'Enviar',
                  onTap: widget.onGoTransfer,
                ),
                const SizedBox(width: 8),
                _quickBtn(
                  icon: Icons.qr_code_rounded,
                  label: 'Receber',
                  onTap: () => showReceiveSheet(context, c),
                ),
                const SizedBox(width: 8),
                _quickBtn(
                  icon: Icons.center_focus_strong_rounded,
                  label: 'Ler QR',
                  onTap: _scanUniversalQr,
                ),
                const SizedBox(width: 8),
                _quickBtn(
                  icon: Icons.qr_code_scanner_rounded,
                  label: 'Pagar QR',
                  onTap: () => showPayExternalSheet(context, c, initialTab: 'qr'),
                ),
                const SizedBox(width: 8),
                _quickBtn(
                  icon: Icons.pix_rounded,
                  label: 'Sacar Pix',
                  onTap: () => showPayExternalSheet(context, c, initialTab: 'pix'),
                ),
              ],
            ),
          ),

          if (c.pendingPixCount > 0) ...[
            const SizedBox(height: 16),
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => showPixRequestsSheet(context, c),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFFCD34D)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.pending_actions, color: Color(0xFFD97706)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '${c.pendingPixCount} pedido(s) de troca Pix aguardando sua conferência',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                          color: Color(0xFF92400E),
                        ),
                      ),
                    ),
                    const Icon(Icons.chevron_right, color: Color(0xFFD97706)),
                  ],
                ),
              ),
            ),
          ],

          if (c.pendingPixWithdrawals.isNotEmpty) ...[
            const SizedBox(height: 12),
            ...c.pendingPixWithdrawals.map(
              (w) => Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFFBBF24)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.schedule_send_outlined, color: Color(0xFFB45309)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Saque Pix ${CurrencyService.formatBrl(w.amountBrl)} pendente',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                              color: Color(0xFF92400E),
                            ),
                          ),
                          Text(
                            'Trocador: ${w.exchangerName} • Chave ${w.destinationPixKey}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: Color(0xFF92400E)),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () => _confirmReclaimWithdrawal(w),
                      child: const Text('Recuperar'),
                    ),
                  ],
                ),
              ),
            ),
          ],

          if (c.pendingDeposits.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFBFDBFE)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.hourglass_top, color: Color(0xFF2563EB)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '${c.pendingDeposits.length} depósito(s) aguardando pagamento',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                        color: Color(0xFF1E3A8A),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: c.checkPendingDepositsNow,
                    child: const Text('Conferir'),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 22),
          const Text(
            'Movimentações',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _searchCtrl,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Buscar por nome, chave Pix ou descrição...',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _searchCtrl.text.isNotEmpty
                  ? IconButton(
                      onPressed: () => setState(() => _searchCtrl.clear()),
                      icon: const Icon(Icons.clear),
                    )
                  : null,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              ChoiceChip(
                label: const Text('Todas'),
                selected: _filter == 'all',
                onSelected: (_) => setState(() => _filter = 'all'),
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                label: const Text('Entradas'),
                selected: _filter == 'in',
                onSelected: (_) => setState(() => _filter = 'in'),
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                label: const Text('Saídas'),
                selected: _filter == 'out',
                onSelected: (_) => setState(() => _filter = 'out'),
              ),
            ],
          ),
          const SizedBox(height: 12),

          if (filtered.isEmpty)
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFE5E7EB)),
              ),
              child: const Column(
                children: [
                  Icon(Icons.receipt_long_outlined, size: 40, color: Color(0xFF9CA3AF)),
                  SizedBox(height: 10),
                  Text(
                    'Nenhuma movimentação encontrada',
                    style: TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF6B7280)),
                  ),
                ],
              ),
            )
          else
            ...filtered.map((tx) {
              final incoming = tx.isIncoming;
              final brlVal = tx.amountBrlSnapshot > 0
                  ? tx.amountBrlSnapshot
                  : CurrencyService.unitsToBrl(tx.amountUnits, c.brlRate);
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: Color(0xFFE5E7EB)),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    onTap: () => showReceiptSheet(
                      context,
                      tx: tx,
                      ownerName: c.profile.name,
                      brlRate: c.brlRate,
                    ),
                    leading: CircleAvatar(
                      backgroundColor:
                          incoming ? const Color(0xFFE6F7F0) : const Color(0xFFF3F4F6),
                      child: Icon(
                        incoming ? Icons.south_west : Icons.north_east,
                        color: incoming ? const Color(0xFF00A86B) : const Color(0xFF374151),
                        size: 20,
                      ),
                    ),
                    title: Text(
                      _txTitle(tx),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        CurrencyService.formatDateTime(tx.createdAt),
                        if (tx.memo != null && tx.memo!.isNotEmpty) tx.memo!,
                      ].join(' • '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, color: Color(0xFF6B7280)),
                    ),
                    trailing: Text(
                      '${incoming ? '+' : '-'} ${CurrencyService.formatBrl(brlVal)}',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                        color: incoming ? const Color(0xFF00A86B) : const Color(0xFF111827),
                      ),
                    ),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}
