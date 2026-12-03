import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:uuid/uuid.dart';

import '../models/app_models.dart';
import '../services/currency_service.dart';
import '../services/pix_service.dart';
import '../state/app_controller.dart';
import 'avatar_badge.dart';

Future<void> showDepositSheet(BuildContext context, AppController controller) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => DepositSheet(controller: controller),
  );
}

class DepositSheet extends StatefulWidget {
  const DepositSheet({super.key, required this.controller});

  final AppController controller;

  @override
  State<DepositSheet> createState() => _DepositSheetState();
}

class _DepositSheetState extends State<DepositSheet> {
  final TextEditingController _amountCtrl = TextEditingController();
  final TextEditingController _exchangerSearchCtrl = TextEditingController();
  final Uuid _uuid = const Uuid();

  String _mode = 'pix'; // 'pix' | 'partner'
  String _pixMode = 'p2p'; // 'p2p' | 'bridge'
  bool _loadingExchangers = false;
  List<Contact> _exchangers = [];
  Contact? _selectedExchanger;

  bool _creating = false;
  bool _checking = false;
  String? _error;

  // Pix P2P gerado
  String? _p2pPixCode;
  String? _p2pTxid;
  double? _p2pAmountBrl;
  int? _p2pUnits;

  // Pix Bridge ou App Parceiro
  String? _bridgePixCode;
  PendingDeposit? _pendingDeposit;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    if (widget.controller.pixBridgeUrl.isNotEmpty) {
      _pixMode = 'bridge';
    }
    _loadExchangers();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _amountCtrl.dispose();
    _exchangerSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadExchangers([String query = '']) async {
    setState(() => _loadingExchangers = true);
    try {
      final list = await widget.controller.nostr.searchPixExchangers(
        query: query,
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

  Future<void> _generatePixP2P() async {
    final amountBrl = CurrencyService.parseBrlInput(_amountCtrl.text);
    if (amountBrl <= 0) {
      setState(() => _error = 'Digite um valor em reais maior que zero.');
      return;
    }
    final exchanger = _selectedExchanger;
    if (exchanger == null || (exchanger.pixKey ?? '').isEmpty) {
      setState(() => _error = 'Escolha um trocador com chave Pix cadastrada.');
      return;
    }
    final id = widget.controller.identity;
    if (id == null) return;

    setState(() {
      _creating = true;
      _error = null;
    });
    try {
      final units = CurrencyService.brlToUnits(amountBrl, widget.controller.brlRate);
      final txid = PixService.generatePixTxid();
      final payload = PixService.generatePixPayload(
        pixKey: exchanger.pixKey!,
        merchantName: exchanger.name,
        amountBrl: amountBrl,
        txid: txid,
      );
      final reqId = _uuid.v4();
      await widget.controller.nostr.sendPixDepositRequest(
        skHex: id.skHex,
        recipientPk: exchanger.pk,
        requestId: reqId,
        txid: txid,
        amountBrl: amountBrl,
        amountUnits: units,
        pixKeyUsed: exchanger.pixKey!,
      );
      await widget.controller.saveContact(exchanger);
      if (!mounted) return;
      setState(() {
        _creating = false;
        _p2pPixCode = payload;
        _p2pTxid = txid;
        _p2pAmountBrl = amountBrl;
        _p2pUnits = units;
      });
      widget.controller.showNotice('Pedido Pix enviado para ${exchanger.name}!');
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _creating = false;
        _error = err.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _generateBridgeDeposit() async {
    final amountBrl = CurrencyService.parseBrlInput(_amountCtrl.text);
    if (amountBrl <= 0) {
      setState(() => _error = 'Digite um valor em reais maior que zero.');
      return;
    }
    final bridge = widget.controller.pixBridgeUrl.trim();
    if (bridge.isEmpty) {
      setState(() => _error = 'Configure o link da ponte Pix na aba Conta.');
      return;
    }
    setState(() {
      _creating = true;
      _error = null;
    });
    try {
      final units = CurrencyService.brlToUnits(amountBrl, widget.controller.brlRate);
      final dep = await widget.controller.cashu.createDepositOrder(
        amountUnits: units,
        amountBrl: amountBrl,
        memo: 'Depósito Pix MandaGrana',
      );
      final res = await PixService.requestPixBridgeDeposit(
        bridge,
        amountBrl: amountBrl,
        amountUnits: units,
        paymentCode: dep.paymentCode,
      );
      await widget.controller.refreshWalletSnapshot();
      if (!mounted) return;
      setState(() {
        _creating = false;
        _pendingDeposit = dep;
        _bridgePixCode = res.pixCode;
      });
      _startDepositPolling(dep);
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _creating = false;
        _error = err.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _generatePartnerDeposit() async {
    final amountBrl = CurrencyService.parseBrlInput(_amountCtrl.text);
    if (amountBrl <= 0) {
      setState(() => _error = 'Digite um valor em reais maior que zero.');
      return;
    }
    setState(() {
      _creating = true;
      _error = null;
    });
    try {
      final units = CurrencyService.brlToUnits(amountBrl, widget.controller.brlRate);
      final dep = await widget.controller.cashu.createDepositOrder(
        amountUnits: units,
        amountBrl: amountBrl,
        memo: 'Depósito MandaGrana',
      );
      await widget.controller.refreshWalletSnapshot();
      if (!mounted) return;
      setState(() {
        _creating = false;
        _pendingDeposit = dep;
      });
      _startDepositPolling(dep);
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _creating = false;
        _error = err.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _startDepositPolling(PendingDeposit dep) {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      unawaited(_checkPendingNow(silent: true));
    });
  }

  Future<void> _checkPendingNow({bool silent = false}) async {
    final dep = _pendingDeposit;
    if (dep == null || _checking) return;
    if (!silent) setState(() => _checking = true);
    try {
      final res = await widget.controller.cashu.checkAndCreditDeposit(dep);
      if (res.status == 'paid') {
        _pollTimer?.cancel();
        final brlText = CurrencyService.formatBrl(dep.amountBrl);
        await widget.controller.addTransaction(
          TransactionRecord(
            id: 'dep-${dep.quoteId}',
            type: TransactionType.deposit,
            status: TransactionStatus.confirmed,
            amountUnits: res.unitsCredited,
            amountBrlSnapshot: dep.amountBrl,
            counterpartyName: 'Depósito na conta',
            createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
          ),
        );
        await widget.controller.refreshWalletSnapshot();
        await widget.controller.notifyAndToast(
          id: 'dep-${dep.quoteId}',
          kind: 'deposit',
          title: 'Depósito confirmado!',
          body: 'Entrou $brlText na sua carteira MandaGrana.',
          privateBody: 'Um depósito foi creditado na sua carteira.',
          toastText: 'Depósito de $brlText confirmado!',
        );
        if (mounted) Navigator.of(context).pop();
        return;
      }
      if (res.status == 'already_credited') {
        _pollTimer?.cancel();
        await widget.controller.refreshWalletSnapshot();
        if (mounted) Navigator.of(context).pop();
        return;
      }
      if (!silent && mounted) {
        widget.controller.showNotice('Pagamento ainda não confirmado. Tente em instantes.');
      }
    } catch (err) {
      if (!silent && mounted) {
        setState(() => _error = err.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (!silent && mounted) setState(() => _checking = false);
    }
  }

  void _copy(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    widget.controller.showNotice('$label copiado!');
  }

  Widget _quickAmount(double value) {
    return ActionChip(
      label: Text('R\$ ${value.toStringAsFixed(0)}'),
      onPressed: () {
        setState(() {
          _amountCtrl.text = value.toStringAsFixed(2).replaceAll('.', ',');
          _error = null;
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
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
            'Adicionar saldo',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'pix', label: Text('Via Pix')),
              ButtonSegment(value: 'partner', label: Text('App parceiro')),
            ],
            selected: {_mode},
            onSelectionChanged: (s) {
              _pollTimer?.cancel();
              setState(() {
                _mode = s.first;
                _error = null;
                _p2pPixCode = null;
                _bridgePixCode = null;
                _pendingDeposit = null;
              });
            },
          ),
          const SizedBox(height: 14),
          if (_p2pPixCode != null) ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFF9FAFB),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFE5E7EB)),
              ),
              child: Column(
                children: [
                  Text(
                    'Pague ${CurrencyService.formatBrl(_p2pAmountBrl ?? 0)} no app do seu banco',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Trocador: ${_selectedExchanger?.name ?? ''} • Código ${_p2pTxid ?? ''}',
                    style: const TextStyle(fontSize: 12.5, color: Color(0xFF6B7280)),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: QrImageView(
                      data: _p2pPixCode!,
                      size: 190,
                      backgroundColor: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () => _copy(_p2pPixCode!, 'Pix Copia e Cola'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF00A86B),
                    ),
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Copiar Pix Copia e Cola'),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Assim que ${_selectedExchanger?.name ?? 'o trocador'} conferir o pagamento (${_p2pUnits ?? 0} unid.), o saldo cai aqui automaticamente.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12.5, color: Color(0xFF4B5563)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => setState(() => _p2pPixCode = null),
              child: const Text('Gerar outro depósito'),
            ),
          ] else if (_pendingDeposit != null) ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFF9FAFB),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFE5E7EB)),
              ),
              child: Column(
                children: [
                  Text(
                    _bridgePixCode != null
                        ? 'Pague ${CurrencyService.formatBrl(_pendingDeposit!.amountBrl)} via Pix'
                        : 'Pague ${CurrencyService.formatBrl(_pendingDeposit!.amountBrl)} pelo app parceiro',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: QrImageView(
                      data: _bridgePixCode ?? _pendingDeposit!.paymentCode,
                      size: 190,
                      backgroundColor: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () => _copy(
                      _bridgePixCode ?? _pendingDeposit!.paymentCode,
                      _bridgePixCode != null ? 'Pix Copia e Cola' : 'Código de cobrança',
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF00A86B),
                    ),
                    icon: const Icon(Icons.copy, size: 18),
                    label: Text(
                      _bridgePixCode != null ? 'Copiar Pix Copia e Cola' : 'Copiar código',
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _checking ? null : () => _checkPendingNow(),
                    icon: _checking
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh, size: 18),
                    label: Text(_checking ? 'Verificando...' : 'Já paguei, conferir agora'),
                  ),
                ],
              ),
            ),
          ] else ...[
            TextField(
              controller: _amountCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Valor em Reais (R\$)',
                hintText: 'Ex: 25,00',
                prefixText: 'R\$ ',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [_quickAmount(10), _quickAmount(25), _quickAmount(50), _quickAmount(100)],
            ),
            const SizedBox(height: 14),
            if (_mode == 'pix') ...[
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
              if (_pixMode == 'p2p') ...[
                TextField(
                  controller: _exchangerSearchCtrl,
                  decoration: InputDecoration(
                    labelText: 'Buscar trocador ou chave Pix',
                    suffixIcon: IconButton(
                      onPressed: () => _loadExchangers(_exchangerSearchCtrl.text),
                      icon: const Icon(Icons.search),
                    ),
                  ),
                  onSubmitted: _loadExchangers,
                ),
                const SizedBox(height: 10),
                if (_loadingExchangers)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_exchangers.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF9FAFB),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE5E7EB)),
                    ),
                    child: const Text(
                      'Nenhum trocador Pix encontrado no momento. Você pode usar um amigo nos Contatos que tenha chave Pix ou configurar uma ponte Pix na aba Conta.',
                      style: TextStyle(fontSize: 13, color: Color(0xFF4B5563)),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 190),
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
                                AvatarBadge(name: ex.name, picture: ex.picture, size: 38),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        ex.name,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                      Text(
                                        ex.pixKey ?? '',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Color(0xFF6B7280),
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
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
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9FAFB),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE5E7EB)),
                  ),
                  child: Text(
                    widget.controller.pixBridgeUrl.isEmpty
                        ? 'Nenhuma ponte Pix configurada. Abra a aba Conta > Ponte Pix para informar o endereço.'
                        : 'Ponte ativa: ${widget.controller.pixBridgeUrl}',
                    style: const TextStyle(fontSize: 13, color: Color(0xFF4B5563)),
                  ),
                ),
              ],
            ] else ...[
              const Text(
                'Gera um código de cobrança compatível com carteiras externas (Lightning / Bolt11).',
                style: TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: const TextStyle(color: Color(0xFFDC2626), fontSize: 13),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _creating
                  ? null
                  : () {
                      if (_mode == 'pix') {
                        if (_pixMode == 'p2p') {
                          _generatePixP2P();
                        } else {
                          _generateBridgeDeposit();
                        }
                      } else {
                        _generatePartnerDeposit();
                      }
                    },
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF00A86B),
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              child: _creating
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : Text(
                      _mode == 'pix'
                          ? (_pixMode == 'p2p' ? 'Gerar QR Pix' : 'Gerar Pix pela Ponte')
                          : 'Gerar cobrança',
                    ),
            ),
          ],
        ],
      ),
    );
  }
}
