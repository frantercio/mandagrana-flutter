import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../models/app_models.dart';
import '../services/currency_service.dart';
import '../services/lnurl_service.dart';
import '../services/pix_service.dart';
import '../state/app_controller.dart';
import 'auth_confirm_sheet.dart';
import 'avatar_badge.dart';
import 'qr_scanner_screen.dart';

Future<void> showPayExternalSheet(
  BuildContext context,
  AppController controller, {
  String initialTab = 'qr', // 'qr' | 'pix'
  String? initialQrInput,
  String? initialPixKey,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => PayExternalSheet(
      controller: controller,
      initialTab: initialTab,
      initialQrInput: initialQrInput,
      initialPixKey: initialPixKey,
    ),
  );
}

class PayExternalSheet extends StatefulWidget {
  const PayExternalSheet({
    super.key,
    required this.controller,
    this.initialTab = 'qr',
    this.initialQrInput,
    this.initialPixKey,
  });

  final AppController controller;
  final String initialTab;
  final String? initialQrInput;
  final String? initialPixKey;

  @override
  State<PayExternalSheet> createState() => _PayExternalSheetState();
}

class _PayExternalSheetState extends State<PayExternalSheet> {
  final TextEditingController _qrInputCtrl = TextEditingController();
  final TextEditingController _handleAmountCtrl = TextEditingController();
  final TextEditingController _pixKeyCtrl = TextEditingController();
  final TextEditingController _pixAmountCtrl = TextEditingController();
  final Uuid _uuid = const Uuid();

  late String _tab; // 'qr' | 'pix'
  String _pixMode = 'p2p'; // 'p2p' | 'bridge'
  bool _estimating = false;
  bool _paying = false;
  String? _error;

  int? _estimatedUnits;
  int? _estimatedFeeUnits;

  bool _loadingExchangers = false;
  List<Contact> _exchangers = [];
  Contact? _selectedExchanger;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
    if (widget.initialQrInput != null && widget.initialQrInput!.isNotEmpty) {
      _qrInputCtrl.text = widget.initialQrInput!;
    }
    if (widget.initialPixKey != null && widget.initialPixKey!.isNotEmpty) {
      _pixKeyCtrl.text = widget.initialPixKey!;
    }
    if (widget.controller.pixBridgeUrl.isNotEmpty) {
      _pixMode = 'bridge';
    }
    _loadExchangers();
    if (LnurlService.isPaymentCode(_qrInputCtrl.text)) {
      _estimateQr();
    }
  }

  @override
  void dispose() {
    _qrInputCtrl.dispose();
    _handleAmountCtrl.dispose();
    _pixKeyCtrl.dispose();
    _pixAmountCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadExchangers() async {
    setState(() => _loadingExchangers = true);
    try {
      final list = await widget.controller.nostr.searchPixExchangers(
        localContacts: widget.controller.contacts,
      );
      if (!mounted) return;
      setState(() {
        _exchangers = list;
        _selectedExchanger ??= list.isNotEmpty ? list.first : null;
        _loadingExchangers = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingExchangers = false);
    }
  }

  Future<void> _scanCode() async {
    final raw = await openQrScanner(context, title: 'Ler cobrança QR');
    if (raw == null || !mounted) return;
    setState(() {
      _qrInputCtrl.text = raw;
      _estimatedUnits = null;
      _estimatedFeeUnits = null;
      _error = null;
    });
    if (LnurlService.isPaymentCode(raw)) {
      await _estimateQr();
    }
  }

  Future<void> _estimateQr() async {
    final clean = _qrInputCtrl.text.trim();
    if (!LnurlService.isPaymentCode(clean)) return;
    setState(() {
      _estimating = true;
      _error = null;
    });
    try {
      final est = await widget.controller.cashu.estimateExternalPayment(clean);
      if (!mounted) return;
      setState(() {
        _estimating = false;
        _estimatedUnits = est.amountUnits;
        _estimatedFeeUnits = est.maxFeeUnits;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _estimating = false;
        _error = err.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _payQrOrHandle() async {
    final raw = _qrInputCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() => _error = 'Cole um código de cobrança ou endereço externo.');
      return;
    }

    if (PixService.looksLikePixCode(raw)) {
      setState(() {
        _tab = 'pix';
        _pixKeyCtrl.text = raw;
        _error = 'Código Pix detectado! Escolha o modo de saque abaixo e informe o valor.';
      });
      return;
    }

    setState(() {
      _paying = true;
      _error = null;
    });

    try {
      String paymentCode = raw;
      int? expectedUnits;
      String targetLabel = 'Pagamento externo';

      if (LnurlService.isExternalHandle(raw)) {
        final brl = CurrencyService.parseBrlInput(_handleAmountCtrl.text);
        if (brl <= 0) {
          throw Exception('Digite o valor em reais para pagar esse endereço.');
        }
        expectedUnits = CurrencyService.brlToUnits(brl, widget.controller.brlRate);
        paymentCode = await LnurlService.requestPaymentCodeForHandle(
          raw,
          expectedUnits,
        );
        targetLabel = raw;
      } else if (!LnurlService.isPaymentCode(raw)) {
        throw Exception('Código ou endereço de pagamento não reconhecido.');
      }

      if (!mounted) return;
      final previewUnits =
          expectedUnits ?? _estimatedUnits ?? LnurlService.decodePaymentCodeUnits(paymentCode);
      final previewBrl = previewUnits != null
          ? CurrencyService.formatUnitsAsBrl(previewUnits, widget.controller.brlRate)
          : 'valor informado';

      final confirmed = await confirmSensitiveActionIfNeeded(
        context,
        widget.controller,
        reason: 'Confirmar pagamento de $previewBrl para $targetLabel',
      );
      if (!confirmed || !mounted) {
        setState(() => _paying = false);
        return;
      }

      final paid = await widget.controller.cashu.payExternalPaymentCode(
        paymentCode,
        expectedUnits: expectedUnits,
      );
      final brl = CurrencyService.unitsToBrl(paid.amountUnits, widget.controller.brlRate);
      final brlStr = CurrencyService.formatBrl(brl);
      final txId = 'pay-${_uuid.v4()}';
      await widget.controller.addTransaction(
        TransactionRecord(
          id: txId,
          type: TransactionType.withdrawal,
          status: TransactionStatus.confirmed,
          amountUnits: paid.amountUnits,
          amountBrlSnapshot: brl,
          feeUnits: paid.feeUnits,
          counterpartyName: targetLabel,
          createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ),
      );
      await widget.controller.refreshWalletSnapshot();
      await widget.controller.notifyAndToast(
        id: txId,
        kind: 'money',
        title: 'Pagamento concluído!',
        body: 'Você pagou $brlStr para $targetLabel.',
        privateBody: 'Seu pagamento externo foi concluído.',
        toastText: 'Pagamento de $brlStr enviado!',
      );
      if (mounted) Navigator.of(context).pop();
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _paying = false;
        _error = err.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _withdrawPix() async {
    final pixKey = _pixKeyCtrl.text.trim();
    final brl = CurrencyService.parseBrlInput(_pixAmountCtrl.text);
    if (pixKey.isEmpty) {
      setState(() => _error = 'Informe a chave Pix de destino.');
      return;
    }
    if (brl <= 0) {
      setState(() => _error = 'Digite um valor em reais maior que zero.');
      return;
    }

    final cleanKey = PixService.normalizePixKey(pixKey);
    final units = CurrencyService.brlToUnits(brl, widget.controller.brlRate);
    final brlText = CurrencyService.formatBrl(brl);

    setState(() {
      _paying = true;
      _error = null;
    });

    try {
      if (_pixMode == 'bridge') {
        final bridge = widget.controller.pixBridgeUrl.trim();
        if (bridge.isEmpty) {
          throw Exception('Configure o link da ponte Pix na aba Conta.');
        }
        final confirmed = await confirmSensitiveActionIfNeeded(
          context,
          widget.controller,
          reason: 'Confirmar saque Pix de $brlText para $cleanKey',
        );
        if (!confirmed || !mounted) {
          setState(() => _paying = false);
          return;
        }
        final req = await PixService.requestPixBridgeWithdraw(
          bridge,
          pixKey: cleanKey,
          amountBrl: brl,
          amountUnits: units,
        );
        final paid = await widget.controller.cashu.payExternalPaymentCode(
          req.paymentCode,
          expectedUnits: req.quoteUnits,
        );
        final txId = 'pixbridge-${_uuid.v4()}';
        await widget.controller.addTransaction(
          TransactionRecord(
            id: txId,
            type: TransactionType.withdrawal,
            status: TransactionStatus.confirmed,
            amountUnits: paid.amountUnits,
            amountBrlSnapshot: brl,
            feeUnits: paid.feeUnits,
            counterpartyName: 'Saque Pix automático',
            destinationPixKey: cleanKey,
            createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
          ),
        );
        await widget.controller.refreshWalletSnapshot();
        await widget.controller.notifyAndToast(
          id: txId,
          kind: 'money',
          title: 'Pix enviado!',
          body: '$brlText enviado para a chave $cleanKey.',
          privateBody: 'Seu saque Pix foi concluído.',
          toastText: 'Pix de $brlText enviado!',
        );
        if (mounted) Navigator.of(context).pop();
        return;
      }

      // P2P via Trocador
      final exchanger = _selectedExchanger;
      final id = widget.controller.identity;
      if (exchanger == null || id == null) {
        throw Exception('Escolha um trocador da rede para fazer o Pix.');
      }

      final confirmed = await confirmSensitiveActionIfNeeded(
        context,
        widget.controller,
        reason: 'Confirmar pedido de saque Pix de $brlText via ${exchanger.name}',
      );
      if (!confirmed || !mounted) {
        setState(() => _paying = false);
        return;
      }

      final txid = PixService.generatePixTxid();
      final reqId = _uuid.v4();
      final prep = await widget.controller.cashu.prepareTransferToken(
        amountUnits: units,
        recipientPk: exchanger.pk,
        recipientName: exchanger.name,
        memo: 'Saque Pix para $cleanKey ($txid)',
      );

      try {
        await widget.controller.nostr.sendPixWithdrawRequest(
          skHex: id.skHex,
          recipientPk: exchanger.pk,
          requestId: reqId,
          txid: txid,
          amountBrl: brl,
          amountUnits: prep.units,
          destinationPixKey: cleanKey,
          token: prep.token,
        );
        await widget.controller.cashu.clearPendingOutboundItem(prep.pendingId);
      } catch (_) {
        // Reverte para a carteira caso o envio pela rede falhe
        try {
          await widget.controller.cashu.claimDigitalMoney(prep.token);
          await widget.controller.cashu.clearPendingOutboundItem(prep.pendingId);
        } catch (_) {}
        rethrow;
      }

      await widget.controller.cashu.savePendingPixWithdrawal(
        PendingPixWithdrawal(
          requestId: reqId,
          txid: txid,
          exchangerPk: exchanger.pk,
          exchangerName: exchanger.name,
          destinationPixKey: cleanKey,
          amountBrl: brl,
          amountUnits: prep.units,
          token: prep.token,
          createdAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      await widget.controller.saveContact(exchanger);
      await widget.controller.addTransaction(
        TransactionRecord(
          id: 'pixwd-$reqId',
          type: TransactionType.withdrawal,
          status: TransactionStatus.confirmed,
          amountUnits: prep.units,
          amountBrlSnapshot: brl,
          counterpartyPk: exchanger.pk,
          counterpartyName: exchanger.name,
          destinationPixKey: cleanKey,
          txid: txid,
          memo: 'Saque Pix via ${exchanger.name}',
          createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ),
      );
      await widget.controller.refreshWalletSnapshot();
      await widget.controller.notifyAndToast(
        id: 'pixwd-$reqId',
        kind: 'money',
        title: 'Saque Pix solicitado!',
        body: '${exchanger.name} recebeu seu pedido de $brlText para $cleanKey.',
        privateBody: 'Seu pedido de saque Pix foi enviado ao trocador.',
        toastText: 'Pedido de saque Pix enviado para ${exchanger.name}!',
      );
      if (mounted) Navigator.of(context).pop();
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _paying = false;
        _error = err.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final isExternalHandle = LnurlService.isExternalHandle(_qrInputCtrl.text);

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
            'Pagar QR ou Sacar Pix',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'qr', label: Text('Pagar QR / Link')),
              ButtonSegment(value: 'pix', label: Text('Sacar para Pix')),
            ],
            selected: {_tab},
            onSelectionChanged: (s) => setState(() {
              _tab = s.first;
              _error = null;
            }),
          ),
          const SizedBox(height: 14),
          if (_tab == 'qr') ...[
            TextField(
              controller: _qrInputCtrl,
              maxLines: 2,
              onChanged: (_) => setState(() {
                _estimatedUnits = null;
                _estimatedFeeUnits = null;
                _error = null;
              }),
              decoration: InputDecoration(
                labelText: 'Código de pagamento ou usuario@dominio',
                hintText: 'lnbc... ou maria@carteira.com',
                suffixIcon: IconButton(
                  onPressed: _scanCode,
                  icon: const Icon(Icons.qr_code_scanner),
                  tooltip: 'Ler com câmera',
                ),
              ),
            ),
            if (isExternalHandle) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _handleAmountCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Valor em Reais (R\$)',
                  prefixText: 'R\$ ',
                ),
              ),
            ] else if (LnurlService.isPaymentCode(_qrInputCtrl.text)) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _estimatedUnits != null
                        ? Text(
                            'Valor: ${CurrencyService.formatUnitsAsBrl(_estimatedUnits!, widget.controller.brlRate)}'
                            '${(_estimatedFeeUnits ?? 0) > 0 ? ' (+ taxa máx. ${CurrencyService.formatUnitsAsBrl(_estimatedFeeUnits!, widget.controller.brlRate)})' : ''}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF00A86B),
                            ),
                          )
                        : const Text(
                            'Confira o valor antes de pagar',
                            style: TextStyle(fontSize: 12.5, color: Color(0xFF6B7280)),
                          ),
                  ),
                  TextButton(
                    onPressed: _estimating ? null : _estimateQr,
                    child: Text(_estimating ? 'Calculando...' : 'Calcular'),
                  ),
                ],
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: Color(0xFFDC2626), fontSize: 13)),
            ],
            const SizedBox(height: 14),
            FilledButton(
              onPressed: _paying ? null : _payQrOrHandle,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF00A86B),
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              child: _paying
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Confirmar pagamento'),
            ),
          ] else ...[
            Row(
              children: [
                ChoiceChip(
                  label: const Text('Pessoa / Trocador'),
                  selected: _pixMode == 'p2p',
                  onSelected: (_) => setState(() => _pixMode = 'p2p'),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('Ponte Pix automática'),
                  selected: _pixMode == 'bridge',
                  onSelected: (_) => setState(() => _pixMode = 'bridge'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _pixKeyCtrl,
              decoration: const InputDecoration(
                labelText: 'Chave Pix de destino',
                hintText: 'CPF, telefone, e-mail ou chave aleatória',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _pixAmountCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Valor do saque em Reais (R\$)',
                hintText: 'Ex: 30,00',
                prefixText: 'R\$ ',
              ),
            ),
            const SizedBox(height: 12),
            if (_pixMode == 'p2p') ...[
              if (_loadingExchangers)
                const Padding(
                  padding: EdgeInsets.all(14),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_exchangers.isEmpty)
                const Text(
                  'Nenhum trocador Pix encontrado no momento.',
                  style: TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 165),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _exchangers.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (_, idx) {
                      final ex = _exchangers[idx];
                      final selected = _selectedExchanger?.pk == ex.pk;
                      return InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => setState(() => _selectedExchanger = ex),
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: selected ? const Color(0xFFE6F7F0) : const Color(0xFFF9FAFB),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: selected
                                  ? const Color(0xFF00A86B)
                                  : const Color(0xFFE5E7EB),
                            ),
                          ),
                          child: Row(
                            children: [
                              AvatarBadge(name: ex.name, picture: ex.picture, size: 34),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  ex.name,
                                  style: const TextStyle(fontWeight: FontWeight.w700),
                                ),
                              ),
                              if (selected)
                                const Icon(Icons.check_circle, color: Color(0xFF00A86B)),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ] else ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF9FAFB),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE5E7EB)),
                ),
                child: Text(
                  widget.controller.pixBridgeUrl.isEmpty
                      ? 'Configure sua ponte Pix na aba Conta para sacar automaticamente.'
                      : 'Ponte ativa: ${widget.controller.pixBridgeUrl}',
                  style: const TextStyle(fontSize: 12.5, color: Color(0xFF4B5563)),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: Color(0xFFDC2626), fontSize: 13)),
            ],
            const SizedBox(height: 14),
            FilledButton(
              onPressed: _paying ? null : _withdrawPix,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF00A86B),
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              child: _paying
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Enviar saque Pix'),
            ),
          ],
        ],
      ),
    );
  }
}
