import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:uuid/uuid.dart';

import '../models/app_models.dart';
import '../services/currency_service.dart';
import '../state/app_controller.dart';
import 'qr_scanner_screen.dart';

Future<void> showReceiveSheet(BuildContext context, AppController controller) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => ReceiveSheet(controller: controller),
  );
}

class ReceiveSheet extends StatefulWidget {
  const ReceiveSheet({super.key, required this.controller});

  final AppController controller;

  @override
  State<ReceiveSheet> createState() => _ReceiveSheetState();
}

class _ReceiveSheetState extends State<ReceiveSheet> {
  final TextEditingController _claimCtrl = TextEditingController();
  final TextEditingController _extAmountCtrl = TextEditingController();
  final Uuid _uuid = const Uuid();

  String _tab = 'account'; // 'account' | 'external' | 'claim'
  bool _claiming = false;
  bool _creatingInvoice = false;
  String? _externalPaymentCode;
  String? _error;

  @override
  void dispose() {
    _claimCtrl.dispose();
    _extAmountCtrl.dispose();
    super.dispose();
  }

  void _copy(String value, String label) {
    Clipboard.setData(ClipboardData(text: value));
    widget.controller.showNotice('$label copiado!');
  }

  Future<void> _scanToken() async {
    final scanned = await openQrScanner(context, title: 'Ler código de pagamento');
    if (scanned == null || !mounted) return;
    setState(() {
      _claimCtrl.text = scanned;
      _error = null;
    });
  }

  Future<void> _claimToken() async {
    final raw = _claimCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() => _error = 'Cole ou escaneie um código recebido.');
      return;
    }
    setState(() {
      _claiming = true;
      _error = null;
    });
    try {
      final res = await widget.controller.cashu.claimDigitalMoney(raw);
      final brl = CurrencyService.unitsToBrl(res.units, widget.controller.brlRate);
      final brlText = CurrencyService.formatBrl(brl);
      final txId = 'claim-${_uuid.v4()}';
      await widget.controller.addTransaction(
        TransactionRecord(
          id: txId,
          type: TransactionType.received,
          status: TransactionStatus.confirmed,
          amountUnits: res.units,
          amountBrlSnapshot: brl,
          counterpartyName: 'Código resgatado',
          createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ),
      );
      await widget.controller.refreshWalletSnapshot();
      await widget.controller.notifyAndToast(
        id: txId,
        kind: 'money',
        title: 'Você resgatou $brlText!',
        body: 'O valor foi adicionado ao seu saldo com sucesso.',
        privateBody: 'Um pagamento por código foi adicionado ao seu saldo.',
        toastText: 'Recebido $brlText na sua carteira!',
      );
      if (mounted) Navigator.of(context).pop();
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _claiming = false;
        _error = err.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _createExternalInvoice() async {
    final brl = CurrencyService.parseBrlInput(_extAmountCtrl.text);
    if (brl <= 0) {
      setState(() => _error = 'Digite um valor em reais maior que zero.');
      return;
    }
    setState(() {
      _creatingInvoice = true;
      _error = null;
    });
    try {
      final units = CurrencyService.brlToUnits(brl, widget.controller.brlRate);
      final dep = await widget.controller.cashu.createDepositOrder(
        amountUnits: units,
        amountBrl: brl,
        memo: 'Recebimento MandaGrana (${widget.controller.profile.name})',
      );
      await widget.controller.refreshWalletSnapshot();
      if (!mounted) return;
      setState(() {
        _creatingInvoice = false;
        _externalPaymentCode = dep.paymentCode;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _creatingInvoice = false;
        _error = err.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final accountCode = widget.controller.identity?.accountCode ?? '';
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 12, 20, 24 + bottomInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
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
            'Receber dinheiro',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'account', label: Text('Meu QR')),
              ButtonSegment(value: 'external', label: Text('App externo')),
              ButtonSegment(value: 'claim', label: Text('Resgatar')),
            ],
            selected: {_tab},
            onSelectionChanged: (s) => setState(() {
              _tab = s.first;
              _error = null;
            }),
          ),
          const SizedBox(height: 16),
          if (_tab == 'account') ...[
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0xFFF9FAFB),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFE5E7EB)),
              ),
              child: Column(
                children: [
                  Text(
                    widget.controller.profile.name,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Peça para outro usuário MandaGrana ler este QR Code ou informar o código da conta.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12.5, color: Color(0xFF6B7280)),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: QrImageView(
                      data: accountCode,
                      size: 190,
                      backgroundColor: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SelectableText(
                    accountCode,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      color: Color(0xFF374151),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () => _copy(accountCode, 'Código da conta'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF00A86B),
                    ),
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Copiar código da conta'),
                  ),
                ],
              ),
            ),
          ] else if (_tab == 'external') ...[
            if (_externalPaymentCode == null) ...[
              const Text(
                'Gere uma cobrança para receber de outros apps compatíveis (Lightning / Bolt11).',
                style: TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _extAmountCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Valor em Reais (R\$)',
                  hintText: 'Ex: 20,00',
                  prefixText: 'R\$ ',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!, style: const TextStyle(color: Color(0xFFDC2626), fontSize: 13)),
              ],
              const SizedBox(height: 14),
              FilledButton(
                onPressed: _creatingInvoice ? null : _createExternalInvoice,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF00A86B),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: _creatingInvoice
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('Gerar QR de recebimento'),
              ),
            ] else ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFF9FAFB),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0xFFE5E7EB)),
                ),
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: QrImageView(
                        data: _externalPaymentCode!,
                        size: 190,
                        backgroundColor: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () => _copy(_externalPaymentCode!, 'Código de recebimento'),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF00A86B),
                      ),
                      icon: const Icon(Icons.copy, size: 18),
                      label: const Text('Copiar código'),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Assim que for pago, o saldo entra automaticamente na sua carteira.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12.5, color: Color(0xFF6B7280)),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _externalPaymentCode = null),
                      child: const Text('Gerar outro valor'),
                    ),
                  ],
                ),
              ),
            ],
          ] else ...[
            const Text(
              'Recebeu um código de vale digital (cashuA / cashuB)? Cole abaixo ou leia com a câmera para creditar na sua carteira.',
              style: TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _claimCtrl,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: 'Código de pagamento',
                hintText: 'cashuB...',
                suffixIcon: IconButton(
                  onPressed: _scanToken,
                  icon: const Icon(Icons.qr_code_scanner),
                  tooltip: 'Ler QR Code',
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: const TextStyle(color: Color(0xFFDC2626), fontSize: 13)),
            ],
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _claiming ? null : _claimToken,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF00A86B),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              icon: _claiming
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.download_done),
              label: Text(_claiming ? 'Resgatando...' : 'Resgatar para meu saldo'),
            ),
          ],
        ],
      ),
    );
  }
}
