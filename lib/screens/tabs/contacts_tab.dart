import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../models/app_models.dart';
import '../../services/currency_service.dart';
import '../../services/nostr_service.dart';
import '../../state/app_controller.dart';
import '../../widgets/avatar_badge.dart';
import '../../widgets/qr_scanner_screen.dart';

class ContactsTab extends StatefulWidget {
  const ContactsTab({
    super.key,
    required this.controller,
    required this.onPayContact,
  });

  final AppController controller;
  final ValueChanged<Contact> onPayContact;

  @override
  State<ContactsTab> createState() => _ContactsTabState();
}

class _ContactsTabState extends State<ContactsTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  bool _searchingNetwork = false;
  List<Contact> _networkResults = [];

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _searchNetwork() async {
    final q = _searchCtrl.text.trim();
    if (q.length < 2) {
      widget.controller.showNotice('Digite pelo menos 2 letras para buscar na rede.');
      return;
    }
    setState(() => _searchingNetwork = true);
    try {
      final res = await widget.controller.nostr.searchPeopleOnNetwork(q);
      if (!mounted) return;
      setState(() {
        _networkResults = res;
        _searchingNetwork = false;
      });
    } catch (_) {
      if (mounted) setState(() => _searchingNetwork = false);
    }
  }

  Future<void> _openAddDialog([String? prefillCode]) async {
    final codeCtrl = TextEditingController(text: prefillCode ?? '');
    final nameCtrl = TextEditingController();
    final pixCtrl = TextEditingController();
    String? errText;
    bool saving = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            14,
            20,
            24 + MediaQuery.of(ctx).viewInsets.bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Adicionar contato',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: codeCtrl,
                decoration: InputDecoration(
                  labelText: 'Código da conta (npub1...)',
                  suffixIcon: IconButton(
                    onPressed: () async {
                      final scanned =
                          await openQrScanner(ctx, title: 'Ler QR do contato');
                      if (scanned != null) {
                        final parsed = NostrService.parseRecipientInput(scanned);
                        setModalState(() {
                          codeCtrl.text = parsed.accountCode ?? scanned.trim();
                        });
                      }
                    },
                    icon: const Icon(Icons.qr_code_scanner),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: nameCtrl,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Nome / apelido (opcional)',
                  hintText: 'Busca automático se deixado vazio',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: pixCtrl,
                decoration: const InputDecoration(
                  labelText: 'Chave Pix dele (opcional)',
                ),
              ),
              if (errText != null) ...[
                const SizedBox(height: 8),
                Text(errText!, style: const TextStyle(color: Color(0xFFDC2626), fontSize: 13)),
              ],
              const SizedBox(height: 14),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        final parsed = NostrService.parseRecipientInput(codeCtrl.text);
                        if (parsed.pk == null) {
                          setModalState(() => errText = 'Código de conta inválido.');
                          return;
                        }
                        setModalState(() {
                          saving = true;
                          errText = null;
                        });
                        try {
                          final fetched = await widget.controller.nostr
                              .fetchContactProfile(parsed.pk!);
                          final customName = nameCtrl.text.trim();
                          final customPix = pixCtrl.text.trim();
                          final saved = Contact(
                            pk: parsed.pk!,
                            accountCode: fetched.accountCode,
                            name: customName.isNotEmpty ? customName : fetched.name,
                            picture: fetched.picture,
                            externalHandle: fetched.externalHandle,
                            pixKey: customPix.isNotEmpty ? customPix : fetched.pixKey,
                            acceptsPixExchange:
                                fetched.acceptsPixExchange || customPix.isNotEmpty,
                            addedAt: DateTime.now().millisecondsSinceEpoch,
                          );
                          await widget.controller.saveContact(saved);
                          widget.controller.showNotice('Contato salvo: ${saved.name}');
                          if (ctx.mounted) Navigator.of(ctx).pop();
                        } catch (e) {
                          setModalState(() {
                            saving = false;
                            errText = e.toString().replaceFirst('Exception: ', '');
                          });
                        }
                      },
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF00A86B),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('Salvar contato'),
              ),
            ],
          ),
        ),
      ),
    );
    codeCtrl.dispose();
    nameCtrl.dispose();
    pixCtrl.dispose();
  }

  Future<void> _openChatSheet(Contact contact) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _ContactChatSheet(
        controller: widget.controller,
        contact: contact,
        onPay: () {
          Navigator.of(context).pop();
          widget.onPayContact(contact);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final q = _searchCtrl.text.trim().toLowerCase();
    final localFiltered = c.contacts.where((ct) {
      if (q.isEmpty) return true;
      return ct.name.toLowerCase().contains(q) ||
          ct.accountCode.toLowerCase().contains(q) ||
          (ct.pixKey?.toLowerCase().contains(q) ?? false);
    }).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Contatos',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
              ),
            ),
            IconButton(
              onPressed: () async {
                final scanned = await openQrScanner(context, title: 'Ler QR do amigo');
                if (scanned != null && mounted) {
                  await _openAddDialog(scanned);
                }
              },
              icon: const Icon(Icons.qr_code_scanner),
              tooltip: 'Ler QR de contato',
            ),
            FilledButton.icon(
              onPressed: () => _openAddDialog(),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF00A86B),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: const Icon(Icons.person_add_alt_1, size: 18),
              label: const Text('Novo'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _searchCtrl,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _searchNetwork(),
          decoration: InputDecoration(
            hintText: 'Buscar por nome ou código npub1...',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: TextButton(
              onPressed: _searchingNetwork ? null : _searchNetwork,
              child: Text(_searchingNetwork ? '...' : 'Na rede'),
            ),
          ),
        ),
        if (_networkResults.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text(
            'Encontrados na rede',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
          ),
          const SizedBox(height: 8),
          ..._networkResults.map((ct) {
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
                  leading: AvatarBadge(name: ct.name, picture: ct.picture),
                  title: Text(ct.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    NostrService.shortAccountCode(ct.accountCode),
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: TextButton(
                    onPressed: () async {
                      await c.saveContact(ct);
                      c.showNotice('${ct.name} salvo nos contatos!');
                    },
                    child: const Text('Salvar'),
                  ),
                ),
              ),
            );
          }),
        ],
        const SizedBox(height: 16),
        const Text(
          'Meus contatos',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
        ),
        const SizedBox(height: 8),
        if (localFiltered.isEmpty)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0xFFE5E7EB)),
            ),
            child: const Column(
              children: [
                Icon(Icons.people_outline, size: 40, color: Color(0xFF9CA3AF)),
                SizedBox(height: 8),
                Text(
                  'Nenhum contato salvo ainda',
                  style: TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF6B7280)),
                ),
              ],
            ),
          )
        else
          ...localFiltered.map((ct) {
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
                onTap: () => _openChatSheet(ct),
                leading: AvatarBadge(name: ct.name, picture: ct.picture),
                title: Row(
                  children: [
                    Flexible(
                      child: Text(
                        ct.name,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (ct.acceptsPixExchange && (ct.pixKey ?? '').isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE6F7F0),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text(
                          'Pix',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF008F5A),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                subtitle: Text(
                  NostrService.shortAccountCode(ct.accountCode),
                  style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      onPressed: () => widget.onPayContact(ct),
                      icon: const Icon(Icons.send_rounded, color: Color(0xFF00A86B)),
                      tooltip: 'Enviar dinheiro',
                    ),
                    PopupMenuButton<String>(
                      onSelected: (action) async {
                        if (action == 'rename') {
                          final ctrl = TextEditingController(text: ct.name);
                          final newName = await showDialog<String>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Editar apelido'),
                              content: TextField(
                                controller: ctrl,
                                textCapitalization: TextCapitalization.words,
                                decoration: const InputDecoration(labelText: 'Nome do contato'),
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.of(ctx).pop(),
                                  child: const Text('Cancelar'),
                                ),
                                FilledButton(
                                  onPressed: () => Navigator.of(ctx).pop(ctrl.text),
                                  child: const Text('Salvar'),
                                ),
                              ],
                            ),
                          );
                          ctrl.dispose();
                          if (newName != null && newName.trim().isNotEmpty) {
                            await c.updateContactNickname(ct.pk, newName);
                            c.showNotice('Contato atualizado!');
                          }
                        } else if (action == 'delete') {
                          final sure = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Remover contato?'),
                              content: Text(
                                'Remover ${ct.name} da sua agenda? O histórico de mensagens continua salvo.',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.of(ctx).pop(false),
                                  child: const Text('Cancelar'),
                                ),
                                FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFFDC2626),
                                  ),
                                  onPressed: () => Navigator.of(ctx).pop(true),
                                  child: const Text('Remover'),
                                ),
                              ],
                            ),
                          );
                          if (sure == true) {
                            await c.removeContact(ct.pk);
                            c.showNotice('Contato removido.');
                          }
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'rename', child: Text('Editar apelido')),
                        PopupMenuItem(
                          value: 'delete',
                          child: Text('Remover contato', style: TextStyle(color: Color(0xFFDC2626))),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              ),
            );
          }),
      ],
    );
  }
}

class _ContactChatSheet extends StatefulWidget {
  const _ContactChatSheet({
    required this.controller,
    required this.contact,
    required this.onPay,
  });

  final AppController controller;
  final Contact contact;
  final VoidCallback onPay;

  @override
  State<_ContactChatSheet> createState() => _ContactChatSheetState();
}

class _ContactChatSheetState extends State<_ContactChatSheet> {
  final TextEditingController _msgCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final Uuid _uuid = const Uuid();
  bool _sending = false;
  int _lastCount = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
  }

  @override
  void dispose() {
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    if (_scrollCtrl.hasClients) {
      _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
    }
  }

  Future<void> _sendPaymentRequest() async {
    final id = widget.controller.identity;
    if (id == null || _sending) return;
    final amountCtrl = TextEditingController();
    final memoCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Cobrar ${widget.contact.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: amountCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Valor em Reais (R\$)',
                hintText: 'Ex: 25,00',
                prefixText: 'R\$ ',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: memoCtrl,
              decoration: const InputDecoration(labelText: 'Motivo (opcional)'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Enviar pedido'),
          ),
        ],
      ),
    );
    final brl = CurrencyService.parseBrlInput(amountCtrl.text);
    final memo = memoCtrl.text.trim();
    amountCtrl.dispose();
    memoCtrl.dispose();
    if (ok != true || brl <= 0) return;

    final link = Uri.https('mandagrana.app', '/', {
      'para': id.accountCode,
      'valor': brl.toStringAsFixed(2),
      if (memo.isNotEmpty) 'msg': memo,
    }).toString();
    final text =
        'Pedido de pagamento de ${CurrencyService.formatBrl(brl)}${memo.isNotEmpty ? ' ($memo)' : ''}:\n$link';
    setState(() => _sending = true);
    try {
      final msgId = _uuid.v4();
      await widget.controller.nostr.sendEncryptedChat(
        skHex: id.skHex,
        recipientPk: widget.contact.pk,
        msgId: msgId,
        text: text,
      );
      await widget.controller.addChatEntry(
        ChatEntry(
          id: msgId,
          peerPk: widget.contact.pk,
          direction: 'out',
          text: text,
          createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    } catch (err) {
      widget.controller.showNotice(err.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendMsg() async {
    final text = _msgCtrl.text.trim();
    final id = widget.controller.identity;
    if (text.isEmpty || id == null || _sending) return;

    setState(() => _sending = true);
    try {
      final msgId = _uuid.v4();
      await widget.controller.nostr.sendEncryptedChat(
        skHex: id.skHex,
        recipientPk: widget.contact.pk,
        msgId: msgId,
        text: text,
      );
      await widget.controller.addChatEntry(
        ChatEntry(
          id: msgId,
          peerPk: widget.contact.pk,
          direction: 'out',
          text: text,
          createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ),
      );
      _msgCtrl.clear();
    } catch (err) {
      widget.controller.showNotice(err.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final msgs = widget.controller.chatEntries
            .where((m) => m.peerPk == widget.contact.pk)
            .toList();
        return SizedBox(
          height: MediaQuery.of(context).size.height * 0.72,
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + bottomInset),
            child: Column(
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFD1D5DB),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    AvatarBadge(
                      name: widget.contact.name,
                      picture: widget.contact.picture,
                      size: 40,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.contact.name,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                          ),
                          Text(
                            NostrService.shortAccountCode(widget.contact.accountCode),
                            style: const TextStyle(fontSize: 11.5, color: Color(0xFF6B7280)),
                          ),
                        ],
                      ),
                    ),
                    OutlinedButton(
                      onPressed: _sending ? null : _sendPaymentRequest,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      child: const Text('Cobrar'),
                    ),
                    const SizedBox(width: 6),
                    FilledButton.icon(
                      onPressed: widget.onPay,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF00A86B),
                      ),
                      icon: const Icon(Icons.send_rounded, size: 16),
                      label: const Text('Enviar'),
                    ),
                  ],
                ),
                const Divider(height: 20),
                Expanded(
                  child: Builder(
                    builder: (context) {
                      if (msgs.length != _lastCount) {
                        _lastCount = msgs.length;
                        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
                      }
                      if (msgs.isEmpty) {
                        return const Center(
                          child: Text(
                            'Envie um recado ou pagamento privado para iniciar a conversa.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Color(0xFF6B7280), fontSize: 13),
                          ),
                        );
                      }
                      return ListView.builder(
                        controller: _scrollCtrl,
                        itemCount: msgs.length,
                        itemBuilder: (_, idx) {
                          final m = msgs[idx];
                          final isOut = m.direction == 'out';
                          return Align(
                            alignment: isOut ? Alignment.centerRight : Alignment.centerLeft,
                            child: Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
                              constraints: const BoxConstraints(maxWidth: 280),
                              decoration: BoxDecoration(
                                color: isOut
                                    ? const Color(0xFF00A86B)
                                    : const Color(0xFFF3F4F6),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (m.amountBrl != null && m.amountBrl! > 0)
                                    Text(
                                      '${isOut ? 'Enviou' : 'Recebeu'} ${CurrencyService.formatBrl(m.amountBrl!)}',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13,
                                        color: isOut ? Colors.white : const Color(0xFF008F5A),
                                      ),
                                    ),
                                  if (m.text.isNotEmpty)
                                    SelectableText(
                                      m.text,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        color: isOut ? Colors.white : const Color(0xFF111827),
                                      ),
                                    ),
                                  const SizedBox(height: 3),
                                  Text(
                                    CurrencyService.formatDateTime(m.createdAt),
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: isOut
                                          ? Colors.white.withValues(alpha: 0.78)
                                          : const Color(0xFF6B7280),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _msgCtrl,
                        decoration: const InputDecoration(
                          hintText: 'Escrever recado privado...',
                        ),
                        onSubmitted: (_) => _sendMsg(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      onPressed: _sending ? null : _sendMsg,
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0xFF00A86B),
                      ),
                      icon: const Icon(Icons.send_rounded),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
