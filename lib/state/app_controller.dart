import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_models.dart';
import '../services/app_lock_service.dart';
import '../services/cashu_service.dart';
import '../services/currency_service.dart';
import '../services/nostr_service.dart';
import '../services/notification_service.dart';
import '../services/vault_service.dart';

class AppController extends ChangeNotifier {
  static const String _profileKey = 'mandagrana.v1.profile';
  static const String _contactsKey = 'mandagrana.v1.contacts';
  static const String _txKey = 'mandagrana.v1.transactions';
  static const String _chatKey = 'mandagrana.v1.chatEntries';
  static const String _processedKey = 'mandagrana.v1.processedIds';
  static const String _lastSyncKey = 'mandagrana.v1.lastInboxSync';
  static const String _hideBalanceKey = 'mandagrana.v1.hideBalance';
  static const String _rateCacheKey = 'mandagrana.v1.rateCache';
  static const String _pixBridgeUrlKey = 'mandagrana.v1.pixBridgeUrl';
  static const String _incomingPixKey = 'mandagrana.v1.incomingPixRequests';

  final VaultService vault = VaultService();
  late final CashuService cashu = CashuService(vault: vault);
  late final NostrService nostr = NostrService(vault: vault);

  bool ready = false;
  bool locked = false;
  bool showFirstPinSetup = false;

  AccountIdentity? identity;
  UserProfile profile = const UserProfile(name: 'Minha Conta');
  AppLockConfig? lockConfig;
  bool online = false;
  bool syncingInbox = false;
  double brlRate = CurrencyService.fallbackBrlPerWhole;
  int balanceUnits = 0;
  bool hideBalance = false;
  String pixBridgeUrl = '';

  List<Contact> contacts = [];
  List<TransactionRecord> transactions = [];
  List<ChatEntry> chatEntries = [];
  List<PendingDeposit> pendingDeposits = [];
  List<PendingPixWithdrawal> pendingPixWithdrawals = [];
  List<IncomingPixRequest> pixRequests = [];
  List<AppNotificationItem> notifications = [];

  String toastMessage = '';
  Timer? _toastTimer;
  Timer? _inboxTimer;
  Timer? _depositTimer;
  Future<void> Function()? _stopLiveSub;
  bool _syncing = false;
  int _hiddenAtMs = 0;

  int get unreadNotifications => notifications.where((n) => !n.read).length;
  int get pendingPixCount =>
      pixRequests.where((r) => r.status == 'pending').length;

  Future<void> init() async {
    await NotificationService.init();
    await _loadPreferences();

    final hasAcc = await vault.hasPersistedAccount();
    lockConfig = await AppLockService.getConfig();

    if (hasAcc && lockConfig != null) {
      locked = true;
    } else if (hasAcc) {
      await vault.initAndUnlock();
      identity = nostr.loadSavedIdentity();
      await refreshWalletSnapshot();
    } else {
      await vault.initAndUnlock();
    }

    ready = true;
    notifyListeners();

    unawaited(_refreshRateAndHealth());
    if (identity != null && !locked) {
      _startBackgroundLoops();
    }
  }

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();

    final profRaw = prefs.getString(_profileKey);
    if (profRaw != null) {
      try {
        profile = UserProfile.fromJson(jsonDecode(profRaw) as Map<String, dynamic>);
      } catch (_) {}
    }

    hideBalance = prefs.getBool(_hideBalanceKey) ??
        (prefs.getString(_hideBalanceKey) == 'true');
    pixBridgeUrl = prefs.getString(_pixBridgeUrlKey) ?? '';

    final rateRaw = prefs.getString(_rateCacheKey);
    if (rateRaw != null) {
      try {
        final r = jsonDecode(rateRaw) as Map<String, dynamic>;
        final val = (r['brlPerWhole'] as num?)?.toDouble();
        if (val != null && val > 0) brlRate = val;
      } catch (_) {}
    }

    contacts = _decodeList(prefs.getString(_contactsKey), Contact.fromJson);
    transactions =
        _decodeList(prefs.getString(_txKey), TransactionRecord.fromJson);
    chatEntries = _decodeList(prefs.getString(_chatKey), ChatEntry.fromJson);
    pixRequests =
        _decodeList(prefs.getString(_incomingPixKey), IncomingPixRequest.fromJson);
    notifications = await NotificationService.getHistory();
  }

  List<T> _decodeList<T>(
    String? raw,
    T Function(Map<String, dynamic>) fromJson,
  ) {
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map>()
          .map((e) => fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _refreshRateAndHealth() async {
    try {
      final fetched = await CurrencyService.fetchMedianBrlRate();
      brlRate = fetched;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _rateCacheKey,
        jsonEncode({
          'brlPerWhole': fetched,
          'updatedAt': DateTime.now().millisecondsSinceEpoch,
        }),
      );
      notifyListeners();
    } catch (_) {}

    online = await nostr.checkNetworkHealth();
    notifyListeners();
  }

  void showNotice(String msg) {
    toastMessage = msg;
    notifyListeners();
    _toastTimer?.cancel();
    _toastTimer = Timer(const Duration(milliseconds: 4500), () {
      if (toastMessage == msg) {
        toastMessage = '';
        notifyListeners();
      }
    });
  }

  Future<void> refreshWalletSnapshot() async {
    balanceUnits = await cashu.getTotalBalanceUnits();
    pendingDeposits = await cashu.getPendingDeposits();
    pendingPixWithdrawals = await cashu.getPendingPixWithdrawals();
    notifyListeners();
  }

  Future<void> refreshLockConfig() async {
    lockConfig = await AppLockService.getConfig();
    notifyListeners();
  }

  Future<bool> shouldConfirmSensitiveAction() async {
    final cfg = await AppLockService.getConfig();
    lockConfig = cfg;
    if (cfg == null) return false;
    return cfg.requireAuthForActions;
  }

  Future<void> completeOnboarding(AccountIdentity newId, UserProfile newProf) async {
    identity = newId;
    profile = newProf;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_profileKey, jsonEncode(newProf.toJson()));
    await refreshWalletSnapshot();
    unawaited(NotificationService.requestPermission());
    lockConfig = await AppLockService.getConfig();
    if (lockConfig == null) {
      showFirstPinSetup = true;
    }
    notifyListeners();
    _startBackgroundLoops();
  }

  void dismissFirstPinSetup() {
    showFirstPinSetup = false;
    notifyListeners();
  }

  Future<void> unlockApp() async {
    await vault.initAndUnlock();
    identity = nostr.loadSavedIdentity();
    lockConfig = await AppLockService.getConfig();
    await refreshWalletSnapshot();
    locked = false;
    notifyListeners();
    if (identity != null) {
      _startBackgroundLoops();
    }
  }

  Future<void> handleLifecycleChange(AppLifecycleState state) async {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      if (_hiddenAtMs == 0) {
        _hiddenAtMs = DateTime.now().millisecondsSinceEpoch;
      }
      return;
    }
    if (state == AppLifecycleState.resumed) {
      final elapsed = _hiddenAtMs > 0
          ? DateTime.now().millisecondsSinceEpoch - _hiddenAtMs
          : 0;
      _hiddenAtMs = 0;

      final cfg = await AppLockService.getConfig();
      lockConfig = cfg;
      if (cfg != null &&
          cfg.autoLockSeconds >= 0 &&
          elapsed >= cfg.autoLockSeconds * 1000 &&
          (identity != null || await vault.hasPersistedAccount())) {
        await _stopBackgroundLoops();
        vault.lockInMemory();
        identity = null;
        locked = true;
        notifyListeners();
        return;
      }

      if (identity != null && !locked) {
        unawaited(syncInbox());
      }
    }
  }

  Future<void> resetAllAppState() async {
    await _stopBackgroundLoops();
    await vault.clearAll();
    await AppLockService.disableLock();
    final prefs = await SharedPreferences.getInstance();
    for (final k
        in prefs.getKeys().where((k) => k.startsWith('mandagrana.v1.')).toList()) {
      await prefs.remove(k);
    }

    identity = null;
    locked = false;
    showFirstPinSetup = false;
    lockConfig = null;
    profile = const UserProfile(name: 'Minha Conta');
    contacts = [];
    transactions = [];
    chatEntries = [];
    pendingDeposits = [];
    pendingPixWithdrawals = [];
    notifications = [];
    pixRequests = [];
    balanceUnits = 0;
    pixBridgeUrl = '';
    notifyListeners();
  }

  Future<void> reloadAfterBackupRestore() async {
    await _stopBackgroundLoops();
    await vault.initAndUnlock();
    await _loadPreferences();
    identity = nostr.loadSavedIdentity();
    lockConfig = await AppLockService.getConfig();
    await refreshWalletSnapshot();
    notifyListeners();
    if (identity != null && !locked) {
      _startBackgroundLoops();
    }
  }

  Future<void> toggleHideBalance() async {
    hideBalance = !hideBalance;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_hideBalanceKey, hideBalance);
    notifyListeners();
  }

  Future<void> updateProfile(UserProfile updated, {String? newBridgeUrl}) async {
    profile = updated;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_profileKey, jsonEncode(updated.toJson()));
    if (newBridgeUrl != null) {
      pixBridgeUrl = newBridgeUrl.trim();
      await prefs.setString(_pixBridgeUrlKey, pixBridgeUrl);
    }
    notifyListeners();
  }

  Future<void> saveContact(Contact contact) async {
    final idx = contacts.indexWhere((c) => c.pk == contact.pk);
    if (idx >= 0) {
      contacts[idx] = contacts[idx].mergeWith(contact);
    } else {
      contacts = [contact, ...contacts];
    }
    await _persistContacts();
    notifyListeners();
  }

  Future<void> updateContactNickname(String pk, String newName) async {
    final clean = newName.trim();
    if (clean.isEmpty) return;
    contacts = contacts
        .map(
          (c) => c.pk == pk
              ? Contact(
                  pk: c.pk,
                  accountCode: c.accountCode,
                  name: clean,
                  picture: c.picture,
                  externalHandle: c.externalHandle,
                  pixKey: c.pixKey,
                  acceptsPixExchange: c.acceptsPixExchange,
                  addedAt: c.addedAt,
                )
              : c,
        )
        .toList();
    await _persistContacts();
    notifyListeners();
  }

  Future<void> removeContact(String pk) async {
    contacts = contacts.where((c) => c.pk != pk).toList();
    await _persistContacts();
    notifyListeners();
  }

  Future<void> _persistContacts() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _contactsKey,
      jsonEncode(contacts.map((c) => c.toJson()).toList()),
    );
  }

  Future<({bool reclaimed, int units, String message})>
      reclaimPendingPixWithdrawal(PendingPixWithdrawal item) async {
    try {
      final res = await cashu.claimDigitalMoney(item.token);
      await cashu.removePendingPixWithdrawal(item.requestId);
      await refreshWalletSnapshot();
      final brlStr = CurrencyService.formatUnitsAsBrl(res.units, brlRate);
      await notifyAndToast(
        id: 'reclaim-${item.requestId}',
        kind: 'info',
        title: 'Saque Pix cancelado e devolvido',
        body: '$brlStr voltou para o seu saldo disponível.',
        privateBody: 'O valor do saque Pix pendente voltou para seu saldo.',
        toastText: '$brlStr devolvido ao seu saldo!',
      );
      return (reclaimed: true, units: res.units, message: '$brlStr devolvido!');
    } catch (_) {
      await cashu.removePendingPixWithdrawal(item.requestId);
      await refreshWalletSnapshot();
      showNotice(
        'O trocador ${item.exchangerName} já recebeu este valor. Confira o Pix no seu banco.',
      );
      return (
        reclaimed: false,
        units: 0,
        message: 'Já foi resgatado pelo trocador Pix.',
      );
    }
  }

  Future<({int movedUnits, int feeUnits, int skippedSmall, int failures})>
      consolidateMints() async {
    final res = await cashu.consolidateMintsToPreferred(brlRate: brlRate);
    await refreshWalletSnapshot();
    return res;
  }

  Future<void> addTransaction(TransactionRecord tx) async {
    if (transactions.any((t) => t.id == tx.id)) return;
    transactions = [tx, ...transactions]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _txKey,
      jsonEncode(transactions.map((t) => t.toJson()).toList()),
    );
    notifyListeners();
  }

  Future<void> addChatEntry(ChatEntry entry) async {
    if (chatEntries.any((m) => m.id == entry.id)) return;
    chatEntries = [...chatEntries, entry];
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _chatKey,
      jsonEncode(chatEntries.map((c) => c.toJson()).toList()),
    );
    notifyListeners();
  }

  Future<void> notifyAndToast({
    String? id,
    required String kind,
    required String title,
    required String body,
    String? privateBody,
    String? toastText,
  }) async {
    if (toastText != null && toastText.isNotEmpty) {
      showNotice(toastText);
    }
    notifications = await NotificationService.dispatchAutoNotification(
      id: id,
      kind: kind,
      title: title,
      body: body,
      privateBody: privateBody,
    );
    notifyListeners();
  }

  Future<void> markAllNotificationsRead() async {
    notifications = await NotificationService.markAllRead();
    notifyListeners();
  }

  Future<void> clearNotificationHistory() async {
    notifications = await NotificationService.clearHistory();
    notifyListeners();
  }

  Future<void> updatePixRequestStatus(String requestId, String status) async {
    pixRequests = pixRequests
        .map((r) => r.requestId == requestId ? r.copyWith(status: status) : r)
        .toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _incomingPixKey,
      jsonEncode(pixRequests.map((r) => r.toJson()).toList()),
    );
    notifyListeners();
  }

  // ---- Background Sync & Live Inbox ----

  void _startBackgroundLoops() {
    unawaited(_stopBackgroundLoops());
    final id = identity;
    if (id == null || locked) return;

    unawaited(syncInbox());
    unawaited(_recoverOutbound());
    unawaited(checkPendingDepositsNow());

    _stopLiveSub = nostr.subscribeIncomingMessages(
      skHex: id.skHex,
      pk: id.pk,
      onEnvelope: (env) {
        online = true;
        unawaited(_processEnvelopes([env]));
      },
    );

    _inboxTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      unawaited(syncInbox());
    });

    _depositTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (pendingDeposits.isNotEmpty) {
        unawaited(checkPendingDepositsNow());
      }
    });
  }

  Future<void> _stopBackgroundLoops() async {
    _inboxTimer?.cancel();
    _inboxTimer = null;
    _depositTimer?.cancel();
    _depositTimer = null;
    final stop = _stopLiveSub;
    _stopLiveSub = null;
    if (stop != null) {
      await stop();
    }
  }

  void restartRelays() {
    showNotice('Lista de servidores atualizada!');
    unawaited(_refreshRateAndHealth());
    if (identity != null && !locked) {
      _startBackgroundLoops();
    }
  }

  Future<void> _recoverOutbound() async {
    final recovered = await cashu.recoverPendingOutboundTransfers();
    if (recovered > 0) {
      final brlStr = CurrencyService.formatUnitsAsBrl(recovered, brlRate);
      await refreshWalletSnapshot();
      await notifyAndToast(
        kind: 'info',
        title: 'Valor devolvido ao saldo',
        body: '$brlStr de uma transferência não enviada voltou para a sua conta.',
        privateBody: 'Um valor não enviado voltou para o seu saldo.',
        toastText: 'Transferência interrompida recuperada: $brlStr voltou ao saldo.',
      );
    }
  }

  Future<void> checkPendingDepositsNow() async {
    final pending = await cashu.getPendingDeposits();
    for (final dep in pending) {
      try {
        final res = await cashu.checkAndCreditDeposit(dep);
        if (res.status == 'paid') {
          final brl = CurrencyService.unitsToBrl(res.unitsCredited, brlRate);
          final brlStr = CurrencyService.formatBrl(brl);
          await addTransaction(
            TransactionRecord(
              id: 'dep-${dep.quoteId}',
              type: TransactionType.deposit,
              status: TransactionStatus.confirmed,
              amountUnits: res.unitsCredited,
              amountBrlSnapshot: brl,
              createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
            ),
          );
          await refreshWalletSnapshot();
          await notifyAndToast(
            id: 'dep-${dep.quoteId}',
            kind: 'deposit',
            title: 'Depósito confirmado!',
            body: '$brlStr já está disponível no seu saldo.',
            privateBody: 'Seu depósito foi confirmado e já está disponível.',
            toastText: 'Depósito de $brlStr confirmado!',
          );
        } else if (res.status == 'already_credited') {
          await refreshWalletSnapshot();
        }
      } catch (_) {}
    }
  }

  Future<void> syncInbox() async {
    final id = identity;
    if (id == null || _syncing || locked) return;
    _syncing = true;
    syncingInbox = true;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      final lastSync = prefs.getInt(_lastSyncKey) ?? 0;
      final sinceUnix = lastSync > 0 ? (lastSync - 3 * 86400).clamp(0, 1 << 31) : null;
      final envelopes = await nostr.fetchIncomingMessages(
        skHex: id.skHex,
        pk: id.pk,
        sinceUnix: sinceUnix,
      );
      online = true;
      await prefs.setInt(_lastSyncKey, DateTime.now().millisecondsSinceEpoch ~/ 1000);
      await _processEnvelopes(envelopes);
    } catch (_) {
      // ignore transient network failure
    } finally {
      _syncing = false;
      syncingInbox = false;
      notifyListeners();
    }
  }

  Future<void> _processEnvelopes(List<IncomingEnvelope> envelopes) async {
    if (envelopes.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final rawProcessed = prefs.getString(_processedKey);
    final processed = <String>{};
    if (rawProcessed != null) {
      try {
        processed.addAll((jsonDecode(rawProcessed) as List<dynamic>).cast<String>());
      } catch (_) {}
    }

    final newEnvs = envelopes.where((e) => !processed.contains(e.id)).toList();
    if (newEnvs.isEmpty) return;

    final senderPks = newEnvs.map((e) => e.senderPk).toSet().toList();
    final profiles = await nostr.fetchProfilesBatch(senderPks);

    for (final env in newEnvs) {
      final sender = profiles[env.senderPk];
      if (sender != null) {
        await saveContact(sender);
      }
      final senderName = sender?.name ?? 'Amigo da rede';

      if (env.transfer != null) {
        final t = env.transfer!;
        try {
          final claimed = await cashu.claimDigitalMoney(t['token'].toString());
          final brl = CurrencyService.unitsToBrl(claimed.units, brlRate);
          final brlStr = CurrencyService.formatBrl(brl);
          final memo = t['memo']?.toString();
          await addTransaction(
            TransactionRecord(
              id: t['transferId']?.toString() ?? env.id,
              type: TransactionType.received,
              status: TransactionStatus.confirmed,
              amountUnits: claimed.units,
              amountBrlSnapshot: brl,
              counterpartyPk: env.senderPk,
              counterpartyName: senderName,
              memo: memo,
              createdAt: env.createdAt,
            ),
          );
          await addChatEntry(
            ChatEntry(
              id: env.id,
              peerPk: env.senderPk,
              direction: 'in',
              text: memo ?? '',
              amountUnits: claimed.units,
              amountBrl: brl,
              createdAt: env.createdAt,
            ),
          );
          await notifyAndToast(
            id: 'rx-${env.id}',
            kind: 'money',
            title: 'Você recebeu $brlStr!',
            body: '$senderName te mandou $brlStr${(memo != null && memo.isNotEmpty) ? ' — "$memo"' : ''}',
            privateBody: 'Você recebeu uma nova transferência de $senderName.',
            toastText: 'Você recebeu $brlStr de $senderName!',
          );
        } catch (_) {}
      } else if (env.chat != null) {
        final c = env.chat!;
        final text = c['text']?.toString() ?? '';
        await addChatEntry(
          ChatEntry(
            id: c['msgId']?.toString() ?? env.id,
            peerPk: env.senderPk,
            direction: 'in',
            text: text,
            createdAt: env.createdAt,
          ),
        );
        await notifyAndToast(
          id: 'chat-${env.id}',
          kind: 'chat',
          title: 'Recado de $senderName',
          body: text.length > 110 ? text.substring(0, 110) : text,
          privateBody: 'Você recebeu uma nova mensagem privada.',
        );
      } else if (env.pixDeposit != null) {
        final p = env.pixDeposit!;
        final reqItem = IncomingPixRequest(
          id: env.id,
          kind: 'deposit',
          requestId: p['requestId'].toString(),
          txid: p['txid'].toString(),
          senderPk: env.senderPk,
          senderName: senderName,
          amountBrl: (p['amountBrl'] as num).toDouble(),
          amountUnits: (p['amountUnits'] as num).toInt(),
          pixKeyUsed: p['pixKeyUsed'].toString(),
          createdAt: env.createdAt,
        );
        if (!pixRequests.any((x) => x.requestId == reqItem.requestId)) {
          pixRequests = [reqItem, ...pixRequests];
          await prefs.setString(
            _incomingPixKey,
            jsonEncode(pixRequests.map((r) => r.toJson()).toList()),
          );
        }
        await notifyAndToast(
          id: 'pixreq-${env.id}',
          kind: 'money',
          title: 'Pedido de Pix: ${CurrencyService.formatBrl(reqItem.amountBrl)}',
          body: '$senderName avisou um Pix (${reqItem.txid}). Confira no seu banco antes de liberar.',
          privateBody: '$senderName enviou um pedido de recarga via Pix para você conferir.',
          toastText: '$senderName avisou um Pix de ${CurrencyService.formatBrl(reqItem.amountBrl)} — confira!',
        );
      } else if (env.pixWithdraw != null) {
        final w = env.pixWithdraw!;
        final reqItem = IncomingPixRequest(
          id: env.id,
          kind: 'withdraw',
          requestId: w['requestId'].toString(),
          txid: w['txid'].toString(),
          senderPk: env.senderPk,
          senderName: senderName,
          amountBrl: (w['amountBrl'] as num).toDouble(),
          amountUnits: (w['amountUnits'] as num).toInt(),
          pixKeyUsed: w['destinationPixKey'].toString(),
          token: w['token'].toString(),
          createdAt: env.createdAt,
        );
        if (!pixRequests.any((x) => x.requestId == reqItem.requestId)) {
          pixRequests = [reqItem, ...pixRequests];
          await prefs.setString(
            _incomingPixKey,
            jsonEncode(pixRequests.map((r) => r.toJson()).toList()),
          );
        }
        await notifyAndToast(
          id: 'pixwd-${env.id}',
          kind: 'money',
          title: 'Pedido de saque Pix: ${CurrencyService.formatBrl(reqItem.amountBrl)}',
          body: '$senderName pediu um Pix para ${reqItem.pixKeyUsed}. Confira antes de enviar.',
          privateBody: '$senderName enviou um pedido de saque Pix para você conferir.',
          toastText: '$senderName pediu saque Pix de ${CurrencyService.formatBrl(reqItem.amountBrl)}!',
        );
      } else if (env.pixWithdrawDeclined != null) {
        final reqId = env.pixWithdrawDeclined!['requestId']?.toString();
        final match = (await cashu.getPendingPixWithdrawals())
            .where((w) => w.requestId == reqId)
            .firstOrNull;
        if (match != null) {
          try {
            final reclaimed = await cashu.claimDigitalMoney(match.token);
            await cashu.removePendingPixWithdrawal(match.requestId);
            final brlStr =
                CurrencyService.formatUnitsAsBrl(reclaimed.units, brlRate);
            await notifyAndToast(
              id: 'pixwd-ref-${env.id}',
              kind: 'info',
              title: 'Saque Pix devolvido ao saldo',
              body: '$senderName recusou o pedido de saque e $brlStr voltou para sua conta.',
              privateBody: 'Um pedido de saque Pix foi recusado e o valor voltou ao seu saldo.',
              toastText: 'Saque recusado por $senderName: $brlStr voltou ao saldo!',
            );
          } catch (_) {
            await cashu.removePendingPixWithdrawal(match.requestId);
          }
        }
      } else if (env.plainText != null) {
        await addChatEntry(
          ChatEntry(
            id: env.id,
            peerPk: env.senderPk,
            direction: 'in',
            text: env.plainText!,
            createdAt: env.createdAt,
          ),
        );
        await notifyAndToast(
          id: 'msg-${env.id}',
          kind: 'chat',
          title: 'Mensagem de $senderName',
          body: env.plainText!.length > 110
              ? env.plainText!.substring(0, 110)
              : env.plainText!,
          privateBody: 'Você recebeu uma nova mensagem privada.',
        );
      }

      processed.add(env.id);
    }

    final trimmed = processed.length > 5000
        ? processed.skip(processed.length - 5000).toList()
        : processed.toList();
    await prefs.setString(_processedKey, jsonEncode(trimmed));
    await refreshWalletSnapshot();
  }

  @override
  void dispose() {
    _toastTimer?.cancel();
    unawaited(_stopBackgroundLoops());
    super.dispose();
  }
}
