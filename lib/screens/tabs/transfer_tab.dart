import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../../models/app_models.dart';
import '../../services/currency_service.dart';
import '../../services/lnurl_service.dart';
import '../../services/nostr_service.dart';
import '../../state/app_controller.dart';
import '../../widgets/auth_confirm_sheet.dart';
import '../../widgets/avatar_badge.dart';
import '../../widgets/qr_scanner_screen.dart';

class TransferPrefill {
  final Contact? contact;
  final String? recipientRaw;
  final double? amountBrl;
  final String? memo;
  final int nonce;

  const TransferPrefill({
    this.contact,
    this.recipientRaw,
    this.amountBrl,
    this.memo,
    this.nonce = 0,
  });
}

class TransferTab extends StatefulWidget {
  const TransferTab({
    super.key,
    required this.controller,
    this.initialPrefill,
  });

  final AppController controller;
  final TransferPrefill? initialPrefill;

  @override
  State<TransferTab> createState() => _TransferTabState();
}

class _TransferTabState extends State<TransferTab> {
  final TextEditingController _recipientCtrl = TextEditingController();
  final TextEditingController _amountCtrl = TextEditingController();
  final TextEditingController _memoCtrl = TextEditingController();
  final Uuid _uuid = const Uuid();

  Contact? _selectedContact;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.initialPrefill != null) {
      _applyPrefill(widget.initialPrefill!);
    }
  }

  @override
  void didUpdateWidget(covariant TransferTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialPrefill != null &&
        widget.initialPrefill?.nonce != oldWidget.initialPrefill?.nonce) {
      _applyPrefill(widget.initialPrefill!);
    }
  }

  @override
  void dispose() {
    _recipientCtrl.dispose();
    _amountCtrl.dispose();
    _memoCtrl.dispose();
    super.dispose();
  }

  void _applyContact(Contact contact) {
    _selectedContact = contact;
    _recipientCtrl.text = contact.accountCode;
    _error = null;
  }

  void _applyPrefill(TransferPrefill prefill) {
    if (prefill.contact != null) {
      _applyContact(prefill.contact!);
    } else if (prefill.recipientRaw != null && prefill.recipientRaw!.isNotEmpty) {
      _selectedContact = null;
      _recipientCtrl.text = prefill.recipientRaw!;
    }
    if (prefill.amountBrl != null && prefill.amountBrl! > 0) {
      _amountCtrl.text = prefill.amountBrl!.toStringAsFixed(2).replaceAll('.', ',');
    }
    if (prefill.memo != null && prefill.memo!.isNotEmpty) {
      _memoCtrl.text = prefill.memo!;
    }
    _error = null;
  }

  Future<void> _scanRecipient() async {
    final raw = await openQrScanner(context, title: 'Ler QR de destinatário');
    if (raw == null || !mounted) return;
    final parsed = NostrService.parseRecipientInput(raw);
    setState(() {
      _selectedContact = null;
      _recipientCtrl.text = parsed.accountCode ?? parsed.externalHandle ?? raw.trim();
      if (parsed.amountBrl != null && parsed.amountBrl! > 0) {
        _amountCtrl.text = parsed.amountBrl!.toStringAsFixed(2).replaceAll('.', ',');
      }
      if (parsed.memo != null && parsed.memo!.isNotEmpty) {
        _memoCtrl.text = parsed.memo!;
      }
      _error = null;
    });
  }

  Future<void> _sendTransfer() async {
    final id = widget.controller.identity;
    if (id == null) return;

    final brl = CurrencyService.parseBrlInput(_amountCtrl.text);
    if (brl <= 0) {
      setState(() => _error = 'Digite um valor em reais maior que zero.');
      return;
    }

    final rawTarget = _recipientCtrl.text.trim();
    if (rawTarget.isEmpty) {
      setState(() => _error = 'Informe um contato, código da conta ou endereço externo.');
      return;
    }

    final parsed = NostrService.parseRecipientInput(rawTarget);
    if (parsed.pk == null && parsed.externalHandle == null) {
      setState(
        () => _error = 'Destinatário inválido. Use um código npub1... ou usuario@dominio.',
      );
      return;
    }

    final units = CurrencyService.brlToUnits(brl, widget.controller.brlRate);
    final brlStr = CurrencyService.formatBrl(brl);
    final memo = _memoCtrl.text.trim();
    final targetName = _selectedContact?.name ??
        parsed.externalHandle ??
        NostrService.shortAccountCode(parsed.accountCode ?? rawTarget);

    final confirmed = await confirmSensitiveActionIfNeeded(
      context,
      widget.controller,
      reason: 'Confirmar envio de $brlStr para $targetName',
    );
    if (!confirmed || !mounted) return;

    setState(() {
      _sending = true;
      _error = null;
    });

    try {
      if (parsed.externalHandle != null) {
        final paymentCode = await LnurlService.requestPaymentCodeForHandle(
          parsed.externalHandle!,
          units,
          comment: memo.isNotEmpty ? memo : null,
        );
        final paid = await widget.controller.cashu.payExternalPaymentCode(
          paymentCode,
          expectedUnits: units,
        );
        final txId = 'ext-${_uuid.v4()}';
        await widget.controller.addTransaction(
          TransactionRecord(
            id: txId,
            type: TransactionType.sent,
            status: TransactionStatus.confirmed,
            amountUnits: paid.amountUnits,
            amountBrlSnapshot: brl,
            feeUnits: paid.feeUnits,
            counterpartyName: parsed.externalHandle!,
            memo: memo.isNotEmpty ? memo : null,
            createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
          ),
        );
        await widget.controller.refreshWalletSnapshot();
        await widget.controller.notifyAndToast(
          id: txId,
          kind: 'money',
          title: 'Envio realizado!',
          body: 'Você enviou $brlStr para ${parsed.externalHandle}.',
          privateBody: 'Seu envio externo foi concluído.',
          toastText: 'Enviado $brlStr para ${parsed.externalHandle}!',
        );
        if (mounted) {
          setState(() {
            _sending = false;
            _amountCtrl.clear();
            _memoCtrl.clear();
          });
        }
        return;
      }

      // Envio interno criptografado via Nostr (NIP-17)
      final recipientPk = parsed.pk!;
      if (recipientPk == id.pk) {
        throw Exception('Você não precisa enviar dinheiro para a própria conta.');
      }

      final prep = await widget.controller.cashu.prepareTransferToken(
        amountUnits: units,
        recipientPk: recipientPk,
        recipientName: targetName,
        memo: memo.isNotEmpty ? memo : null,
      );

      try {
        await widget.controller.nostr.sendEncryptedTransfer(
          skHex: id.skHex,
          recipientPk: recipientPk,
          transferId: prep.pendingId,
          amountUnits: prep.units,
          brlHint: brl,
          memo: memo.isNotEmpty ? memo : null,
          token: prep.token,
        );
        await widget.controller.cashu.clearPendingOutboundItem(prep.pendingId);
      } catch (_) {
        // Reverte para a carteira para o usuário não perder o saldo se a rede falhar
        try {
          await widget.controller.cashu.claimDigitalMoney(prep.token);
          await widget.controller.cashu.clearPendingOutboundItem(prep.pendingId);
        } catch (_) {}
        rethrow;
      }

      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      await widget.controller.addTransaction(
        TransactionRecord(
          id: prep.pendingId,
          type: TransactionType.sent,
          status: TransactionStatus.confirmed,
          amountUnits: prep.units,
          amountBrlSnapshot: brl,
          counterpartyPk: recipientPk,
          counterpartyName: targetName,
          memo: memo.isNotEmpty ? memo : null,
          createdAt: nowSec,
        ),
      );
      await widget.controller.addChatEntry(
        ChatEntry(
          id: prep.pendingId,
          peerPk: recipientPk,
          direction: 'out',
          text: memo,
          amountUnits: prep.units,
          amountBrl: brl,
          createdAt: nowSec,
        ),
      );
      await widget.controller.refreshWalletSnapshot();
      await widget.controller.notifyAndToast(
        id: prep.pendingId,
        kind: 'money',
        title: 'Dinheiro enviado!',
        body: 'Você enviou $brlStr para $targetName.',
        privateBody: 'Transferência concluída.',
        toastText: '$brlStr enviado para $targetName!',
      );
      if (mounted) {
        setState(() {
          _sending = false;
          _amountCtrl.clear();
          _memoCtrl.clear();
        });
      }
    } catch (err) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = err.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _shareTokenLink() async {
    final brl = CurrencyService.parseBrlInput(_amountCtrl.text);
    if (brl <= 0) {
      setState(() => _error = 'Digite um valor em reais para gerar um vale de envio.');
      return;
    }
    final brlStr = CurrencyService.formatBrl(brl);
    final units = CurrencyService.brlToUnits(brl, widget.controller.brlRate);
    final memo = _memoCtrl.text.trim();

    final confirmed = await confirmSensitiveActionIfNeeded(
      context,
      widget.controller,
      reason: 'Confirmar criação de vale de $brlStr para compartilhar',
    );
    if (!confirmed || !mounted) return;

    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final prep = await widget.controller.cashu.prepareTransferToken(
        amountUnits: units,
        recipientName: 'Vale compartilhado',
        memo: memo.isNotEmpty ? memo : null,
      );
      await widget.controller.cashu.clearPendingOutboundItem(prep.pendingId);
      await widget.controller.addTransaction(
        TransactionRecord(
          id: prep.pendingId,
          type: TransactionType.sent,
          status: TransactionStatus.confirmed,
          amountUnits: prep.units,
          amountBrlSnapshot: brl,
          counterpartyName: 'Vale compartilhado',
          memo: memo.isNotEmpty ? memo : null,
          createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ),
      );
      await widget.controller.refreshWalletSnapshot();
      await SharePlus.instance.share(
        ShareParams(
          text:
              'Estou te enviando $brlStr pelo MandaGrana! Abra Receber > Resgatar e cole este código:\n\n${prep.token}',
        ),
      );
      if (mounted) {
        setState(() {
          _sending = false;
          _amountCtrl.clear();
          _memoCtrl.clear();
        });
      }
    } catch (err) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = err.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Widget _quickAmount(double val) {
    return ActionChip(
      label: Text('R\$ ${val.toStringAsFixed(0)}'),
      onPressed: () {
        setState(() {
          _amountCtrl.text = val.toStringAsFixed(2).replaceAll('.', ',');
          _error = null;
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        const Text(
          'Enviar dinheiro',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Text(
          'Saldo disponível: ${CurrencyService.formatUnitsAsBrl(c.balanceUnits, c.brlRate)}',
          style: const TextStyle(color: Color(0xFF6B7280), fontSize: 13.5),
        ),
        if (c.contacts.isNotEmpty) ...[
          const SizedBox(height: 14),
          const Text(
            'Contatos recentes',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 82,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: c.contacts.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (_, idx) {
                final contact = c.contacts[idx];
                final selected = _selectedContact?.pk == contact.pk;
                return InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => setState(() => _applyContact(contact)),
                  child: Container(
                    width: 82,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                    decoration: BoxDecoration(
                      color: selected ? const Color(0xFFE6F7F0) : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: selected
                            ? const Color(0xFF00A86B)
                            : const Color(0xFFE5E7EB),
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AvatarBadge(name: contact.name, picture: contact.picture, size: 38),
                        const SizedBox(height: 4),
                        Text(
                          contact.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFE5E7EB)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _recipientCtrl,
                onChanged: (_) => setState(() {
                  _selectedContact = null;
                  _error = null;
                }),
                decoration: InputDecoration(
                  labelText: 'Para quem? (código da conta ou @domínio)',
                  hintText: 'npub1... ou maria@carteira.com',
                  suffixIcon: IconButton(
                    onPressed: _scanRecipient,
                    icon: const Icon(Icons.qr_code_scanner),
                    tooltip: 'Ler QR',
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _amountCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => setState(() => _error = null),
                decoration: const InputDecoration(
                  labelText: 'Valor em Reais (R\$)',
                  hintText: 'Ex: 20,00',
                  prefixText: 'R\$ ',
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [_quickAmount(10), _quickAmount(25), _quickAmount(50), _quickAmount(100)],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _memoCtrl,
                decoration: const InputDecoration(
                  labelText: 'Mensagem / motivo (opcional)',
                  hintText: 'Ex: Almoço de hoje',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: const TextStyle(color: Color(0xFFDC2626), fontSize: 13),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _sending ? null : _sendTransfer,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF00A86B),
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                icon: _sending
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.send_rounded, size: 18),
                label: Text(_sending ? 'Enviando...' : 'Enviar agora'),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _sending ? null : _shareTokenLink,
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                icon: const Icon(Icons.share_outlined, size: 18),
                label: const Text('Gerar vale para enviar por WhatsApp'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
