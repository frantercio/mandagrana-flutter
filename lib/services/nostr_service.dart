import 'dart:async';
import 'dart:convert';

import 'package:nostr/nostr.dart' hide Contact;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/app_models.dart';
import 'lnurl_service.dart';
import 'pix_service.dart';
import 'vault_service.dart';

class IncomingEnvelope {
  final String id;
  final String senderPk;
  final int createdAt;
  final Map<String, dynamic>? transfer;
  final Map<String, dynamic>? chat;
  final Map<String, dynamic>? pixDeposit;
  final Map<String, dynamic>? pixWithdraw;
  final Map<String, dynamic>? pixWithdrawDeclined;
  final String? plainText;

  const IncomingEnvelope({
    required this.id,
    required this.senderPk,
    required this.createdAt,
    this.transfer,
    this.chat,
    this.pixDeposit,
    this.pixWithdraw,
    this.pixWithdrawDeclined,
    this.plainText,
  });
}

class ParsedRecipientInput {
  final String? pk;
  final String? accountCode;
  final String? externalHandle;
  final double? amountBrl;
  final String? memo;

  const ParsedRecipientInput({
    this.pk,
    this.accountCode,
    this.externalHandle,
    this.amountBrl,
    this.memo,
  });
}

class NostrService {
  static const List<String> defaultRelays = [
    'wss://relay.damus.io',
    'wss://nos.lol',
    'wss://relay.primal.net',
    'wss://nostr.wine',
  ];

  static const String _relaysKey = 'mandagrana.v1.relays';
  static const Uuid _uuid = Uuid();

  final VaultService vault;
  final Map<String, Contact> _profileCache = {};

  NostrService({required this.vault});

  // ---- Identity Helpers ----

  Future<AccountIdentity> createNewIdentity() async {
    final keys = Keys.generate();
    await vault.setSkHex(keys.secret);
    return AccountIdentity(
      skHex: keys.secret,
      pk: keys.public,
      accountCode: keys.npub,
    );
  }

  AccountIdentity? loadSavedIdentity() {
    final skHex = vault.getSkHex();
    if (skHex == null || skHex.isEmpty) return null;
    try {
      final keys = Keys(skHex);
      return AccountIdentity(
        skHex: keys.secret,
        pk: keys.public,
        accountCode: keys.npub,
      );
    } catch (_) {
      return null;
    }
  }

  Future<AccountIdentity> restoreIdentityFromSecret(String secretInput) async {
    try {
      final keys = Keys(secretInput.trim());
      await vault.setSkHex(keys.secret);
      return AccountIdentity(
        skHex: keys.secret,
        pk: keys.public,
        accountCode: keys.npub,
      );
    } catch (_) {
      throw Exception(
        'Código de recuperação inválido. Confira se copiou tudo certinho.',
      );
    }
  }

  static String getRecoverySecret(AccountIdentity id) => Keys(id.skHex).nsec;

  static String encodeAccountCode(String pk) {
    try {
      return Bech32Entity.encode(prefix: Nip19Prefix.npub, data: pk);
    } catch (_) {
      return pk;
    }
  }

  static String shortAccountCode(String pkOrCode) {
    final code =
        pkOrCode.startsWith('npub1') ? pkOrCode : encodeAccountCode(pkOrCode);
    if (code.length < 18) return code;
    return '${code.substring(0, 11)}...${code.substring(code.length - 6)}';
  }

  static ParsedRecipientInput parseRecipientInput(String raw) {
    var clean = raw.trim();
    if (clean.isEmpty) return const ParsedRecipientInput();

    if (clean.contains('para=') &&
        (clean.startsWith('http') || clean.startsWith('?'))) {
      try {
        final uri =
            Uri.parse(clean.startsWith('http') ? clean : 'https://app.local/$clean');
        final para = uri.queryParameters['para'] ?? '';
        final valorStr = uri.queryParameters['valor'];
        final valor = valorStr != null ? double.tryParse(valorStr) : null;
        final msg = uri.queryParameters['msg'];
        final base = parseRecipientInput(para);
        return ParsedRecipientInput(
          pk: base.pk,
          accountCode: base.accountCode,
          externalHandle: base.externalHandle,
          amountBrl: (valor != null && valor > 0) ? valor : null,
          memo: (msg != null && msg.isNotEmpty) ? msg : null,
        );
      } catch (_) {
        // fall through
      }
    }

    clean = clean.replaceFirst(RegExp(r'^nostr:', caseSensitive: false), '').trim();

    if (clean.startsWith('npub1') || clean.startsWith('nprofile1')) {
      try {
        final decoded = Bech32Entity.decodeAny(payload: clean);
        if (decoded.prefix == Nip19Prefix.npub ||
            decoded.prefix == Nip19Prefix.nprofile) {
          final pk = decoded.data.toLowerCase();
          return ParsedRecipientInput(
            pk: pk,
            accountCode: encodeAccountCode(pk),
          );
        }
      } catch (_) {
        return const ParsedRecipientInput();
      }
    }

    if (RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(clean)) {
      final pk = clean.toLowerCase();
      return ParsedRecipientInput(
        pk: pk,
        accountCode: encodeAccountCode(pk),
      );
    }

    if (RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(clean)) {
      return ParsedRecipientInput(externalHandle: clean.toLowerCase());
    }

    return const ParsedRecipientInput();
  }

  // ---- Relay Management ----

  static String normalizeRelayUrl(String raw) {
    final clean = raw.trim();
    Uri uri;
    try {
      uri = Uri.parse(clean);
    } catch (_) {
      throw Exception('Endereço de servidor inválido. Use wss://...');
    }
    if (uri.scheme.toLowerCase() != 'wss' || uri.host.isEmpty) {
      throw Exception('Por segurança, use apenas servidores com wss://');
    }
    if (LnurlService.isPrivateOrLocalHost(uri.host)) {
      throw Exception('Endereço de servidor local/privado não permitido.');
    }
    return uri.toString().replaceAll(RegExp(r'/+$'), '');
  }

  Future<List<String>> getNetworkRelays() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_relaysKey);
    final valid = <String>[];
    if (raw != null) {
      try {
        for (final item in (jsonDecode(raw) as List<dynamic>)) {
          if (item is! String) continue;
          try {
            final norm = normalizeRelayUrl(item);
            if (!valid.contains(norm)) valid.add(norm);
          } catch (_) {}
        }
      } catch (_) {}
    }
    return valid.isNotEmpty ? valid : List<String>.from(defaultRelays);
  }

  Future<List<String>> addNetworkRelay(String rawUrl) async {
    final norm = normalizeRelayUrl(rawUrl);
    final current = await getNetworkRelays();
    if (current.contains(norm)) return current;
    final next = [...current, norm];
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_relaysKey, jsonEncode(next));
    return next;
  }

  Future<List<String>> removeNetworkRelay(String url) async {
    final current = await getNetworkRelays();
    if (current.length <= 1) {
      throw Exception('Mantenha pelo menos 1 servidor de rede ativo.');
    }
    final next = current.where((r) => r != url).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_relaysKey, jsonEncode(next));
    return next;
  }

  Future<List<String>> resetNetworkRelays() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_relaysKey, jsonEncode(defaultRelays));
    return List<String>.from(defaultRelays);
  }

  Future<List<RelayStatus>> checkRelaysStatus() async {
    final relays = await getNetworkRelays();
    return Future.wait(
      relays.map((url) async {
        final started = DateTime.now().millisecondsSinceEpoch;
        WebSocketChannel? ch;
        try {
          ch = WebSocketChannel.connect(Uri.parse(url));
          await ch.ready.timeout(const Duration(milliseconds: 3500));
          final ms = DateTime.now().millisecondsSinceEpoch - started;
          await ch.sink.close();
          return RelayStatus(url: url, ok: true, latencyMs: ms);
        } catch (_) {
          try {
            await ch?.sink.close();
          } catch (_) {}
          return RelayStatus(url: url, ok: false);
        }
      }),
    );
  }

  Future<bool> checkNetworkHealth() async {
    final relays = await getNetworkRelays();
    for (final url in relays.take(2)) {
      WebSocketChannel? ch;
      try {
        ch = WebSocketChannel.connect(Uri.parse(url));
        await ch.ready.timeout(const Duration(seconds: 3));
        await ch.sink.close();
        return true;
      } catch (_) {
        try {
          await ch?.sink.close();
        } catch (_) {}
      }
    }
    return false;
  }

  // ---- Relay Pool Publish / Query / Subscribe ----

  Future<void> _publishEvent(Event event) async {
    final relays = await getNetworkRelays();
    final serialized = event.serialize();
    var okCount = 0;

    await Future.wait(
      relays.map((url) async {
        WebSocketChannel? ch;
        try {
          ch = WebSocketChannel.connect(Uri.parse(url));
          await ch.ready.timeout(const Duration(seconds: 4));
          final completer = Completer<bool>();
          final sub = ch.stream.listen(
            (raw) {
              try {
                final msg = Message.deserialize(raw.toString());
                if (msg.messageType == MessageType.ok &&
                    !completer.isCompleted) {
                  final okMsg = msg.message as Nip20;
                  completer.complete(okMsg.status);
                }
              } catch (_) {}
            },
            onError: (_) {
              if (!completer.isCompleted) completer.complete(false);
            },
            onDone: () {
              if (!completer.isCompleted) completer.complete(false);
            },
          );
          ch.sink.add(serialized);
          final accepted = await completer.future.timeout(
            const Duration(seconds: 4),
            onTimeout: () => false,
          );
          if (accepted) okCount++;
          await sub.cancel();
        } catch (_) {
          // try remaining relays
        } finally {
          try {
            await ch?.sink.close();
          } catch (_) {}
        }
      }),
    );

    if (okCount == 0) {
      throw Exception(
        'Sem conexão com a rede no momento. Verifique sua internet e tente de novo.',
      );
    }
  }

  Future<List<Event>> _querySync(
    Filter filter, {
    Duration maxWait = const Duration(milliseconds: 4500),
  }) async {
    final relays = await getNetworkRelays();
    final collected = <String, Event>{};

    await Future.wait(
      relays.map((url) async {
        WebSocketChannel? ch;
        StreamSubscription? sub;
        try {
          ch = WebSocketChannel.connect(Uri.parse(url));
          await ch.ready.timeout(const Duration(seconds: 3));
          final subId = _uuid.v4().substring(0, 12);
          final done = Completer<void>();

          sub = ch.stream.listen(
            (raw) {
              try {
                final msg = Message.deserialize(raw.toString());
                if (msg.messageType == MessageType.event) {
                  final ev = msg.message as Event;
                  collected[ev.id] = ev;
                } else if (msg.messageType == MessageType.eose) {
                  if (!done.isCompleted) done.complete();
                }
              } catch (_) {}
            },
            onError: (_) {
              if (!done.isCompleted) done.complete();
            },
            onDone: () {
              if (!done.isCompleted) done.complete();
            },
          );

          ch.sink.add(Request(subscriptionId: subId, filters: [filter]).serialize());
          await done.future.timeout(maxWait, onTimeout: () {});
          ch.sink.add(Close(subId).serialize());
          await sub.cancel();
        } catch (_) {
          // ignore unreachable relay
        } finally {
          try {
            await sub?.cancel();
          } catch (_) {}
          try {
            await ch?.sink.close();
          } catch (_) {}
        }
      }),
    );

    return collected.values.toList();
  }

  // ---- Profiles & Discovery ----

  static String? sanitizeProfileImage(dynamic raw) {
    if (raw is! String) return null;
    final clean = raw.trim();
    if (clean.isEmpty) return null;
    final dataMatch = RegExp(
      r'^data:image/(png|jpe?g|webp);base64,([A-Za-z0-9+/=]+)$',
      caseSensitive: false,
    ).firstMatch(clean);
    if (dataMatch != null) {
      return clean.length <= 96000 ? clean : null;
    }
    try {
      return LnurlService.assertSafeHttpsUrl(clean).toString();
    } catch (_) {
      return null;
    }
  }

  static String? _sanitizePixKey(dynamic raw) {
    if (raw is! String || raw.trim().isEmpty) return null;
    try {
      return PixService.normalizePixKey(raw);
    } catch (_) {
      return null;
    }
  }

  static Contact? _parseProfileEvent(Event ev) {
    if (ev.kind != 0) return null;
    try {
      final raw = jsonDecode(ev.content) as Map<String, dynamic>;
      final display = raw['display_name']?.toString().trim();
      final nameVal = raw['name']?.toString().trim();
      final name = (display != null && display.isNotEmpty)
          ? display
          : ((nameVal != null && nameVal.isNotEmpty) ? nameVal : 'Usuário da rede');
      final picture = sanitizeProfileImage(raw['picture']);
      final lud16 = raw['lud16']?.toString().trim();
      final pixKey = _sanitizePixKey(raw['mandagrana_pix']);
      final acceptsPix = pixKey != null && raw['mandagrana_pix_ok'] == true;
      return Contact(
        pk: ev.pubkey,
        accountCode: encodeAccountCode(ev.pubkey),
        name: name,
        picture: picture,
        externalHandle: (lud16 != null && lud16.isNotEmpty) ? lud16 : null,
        pixKey: pixKey,
        acceptsPixExchange: acceptsPix,
        addedAt: ev.createdAt * 1000,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> publishMyProfile(String skHex, UserProfile profile) async {
    final metadata = <String, dynamic>{
      'name': profile.name.trim(),
      'display_name': profile.name.trim(),
    };
    if (profile.about != null && profile.about!.trim().isNotEmpty) {
      metadata['about'] = profile.about!.trim();
    }
    if (profile.picture != null && profile.picture!.trim().isNotEmpty) {
      metadata['picture'] = profile.picture!.trim();
    }
    if (profile.externalHandle != null &&
        profile.externalHandle!.trim().isNotEmpty) {
      metadata['lud16'] = profile.externalHandle!.trim();
    }
    if (profile.pixKey != null && profile.pixKey!.trim().isNotEmpty) {
      metadata['mandagrana_pix'] = profile.pixKey!.trim();
      if (profile.acceptsPixExchange) {
        metadata['mandagrana_pix_ok'] = true;
      }
    }

    final ev = Event.from(
      kind: 0,
      content: jsonEncode(metadata),
      secretKey: skHex,
    );
    await _publishEvent(ev);
  }

  Future<Contact> fetchContactProfile(String pk) async {
    final cached = _profileCache[pk];
    if (cached != null) return cached;

    final events = await _querySync(
      Filter(kinds: const [0], authors: [pk], limit: 5),
    );
    events.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final parsed = events.isNotEmpty ? _parseProfileEvent(events.first) : null;
    final contact = parsed ??
        Contact(
          pk: pk,
          accountCode: encodeAccountCode(pk),
          name: 'Conta ${encodeAccountCode(pk).substring(0, 10)}',
          addedAt: DateTime.now().millisecondsSinceEpoch,
        );
    _profileCache[pk] = contact;
    return contact;
  }

  Future<Map<String, Contact>> fetchProfilesBatch(List<String> pks) async {
    final result = <String, Contact>{};
    final missing = <String>[];
    for (final pk in pks) {
      final cached = _profileCache[pk];
      if (cached != null) {
        result[pk] = cached;
      } else {
        missing.add(pk);
      }
    }
    if (missing.isNotEmpty) {
      try {
        final events = await _querySync(
          Filter(kinds: const [0], authors: missing, limit: missing.length * 2),
          maxWait: const Duration(seconds: 5),
        );
        final best = <String, Event>{};
        for (final ev in events) {
          final prev = best[ev.pubkey];
          if (prev == null || prev.createdAt < ev.createdAt) {
            best[ev.pubkey] = ev;
          }
        }
        for (final entry in best.entries) {
          final parsed = _parseProfileEvent(entry.value);
          if (parsed != null) {
            _profileCache[entry.key] = parsed;
            result[entry.key] = parsed;
          }
        }
      } catch (_) {}
    }
    return result;
  }

  Future<List<Contact>> searchPeopleOnNetwork(String query) async {
    final q = query.trim().toLowerCase();
    final events = await _querySync(const Filter(kinds: [0], limit: 80));
    final latest = <String, Event>{};
    for (final ev in events) {
      final prev = latest[ev.pubkey];
      if (prev == null || prev.createdAt < ev.createdAt) latest[ev.pubkey] = ev;
    }

    final contacts = <Contact>[];
    for (final ev in latest.values) {
      final parsed = _parseProfileEvent(ev);
      if (parsed == null) continue;
      _profileCache[parsed.pk] = parsed;
      if (q.isEmpty ||
          parsed.name.toLowerCase().contains(q) ||
          (parsed.externalHandle?.toLowerCase().contains(q) ?? false) ||
          parsed.accountCode.toLowerCase().contains(q)) {
        contacts.add(parsed);
      }
    }
    return contacts.take(20).toList();
  }

  Future<List<Contact>> searchPixExchangers({
    String query = '',
    List<Contact> localContacts = const [],
  }) async {
    final q = query.trim().toLowerCase();
    final merged = <String, Contact>{};
    for (final c in localContacts) {
      if (c.pixKey != null && c.pixKey!.isNotEmpty) {
        merged[c.pk] = c;
      }
    }

    final events = await _querySync(const Filter(kinds: [0], limit: 150));
    final latest = <String, Event>{};
    for (final ev in events) {
      final prev = latest[ev.pubkey];
      if (prev == null || prev.createdAt < ev.createdAt) latest[ev.pubkey] = ev;
    }

    final localPks = localContacts.map((c) => c.pk).toSet();
    for (final ev in latest.values) {
      final parsed = _parseProfileEvent(ev);
      if (parsed == null) continue;
      _profileCache[parsed.pk] = parsed;
      if (parsed.acceptsPixExchange && parsed.pixKey != null) {
        final existing = merged[parsed.pk];
        merged[parsed.pk] = existing != null ? existing.mergeWith(parsed) : parsed;
      }
    }

    final matches = merged.values.where((c) {
      if (q.isEmpty) return true;
      return c.name.toLowerCase().contains(q) ||
          (c.pixKey?.toLowerCase().contains(q) ?? false) ||
          c.accountCode.toLowerCase().contains(q);
    }).toList();

    matches.sort((a, b) {
      final aLocal = localPks.contains(a.pk) ? 1 : 0;
      final bLocal = localPks.contains(b.pk) ? 1 : 0;
      return bLocal.compareTo(aLocal);
    });
    return matches.take(25).toList();
  }

  // ---- Encrypted Direct Messages (NIP-17 / NIP-59) ----

  Future<void> _sendNip17Payload(
    String skHex,
    String recipientPk,
    Map<String, dynamic> payload,
  ) async {
    final wrap = await Nip17.create(
      message: jsonEncode(payload),
      authorSecretKey: skHex,
      recipientPubkey: recipientPk,
    );
    await _publishEvent(wrap);
  }

  Future<void> sendEncryptedTransfer({
    required String skHex,
    required String recipientPk,
    required String transferId,
    required int amountUnits,
    required double brlHint,
    String? memo,
    required String token,
  }) =>
      _sendNip17Payload(skHex, recipientPk, {
        'type': 'mandagrana.transfer.v1',
        'transferId': transferId,
        'amountUnits': amountUnits,
        'brlHint': brlHint,
        if (memo != null && memo.isNotEmpty) 'memo': memo,
        'token': token,
      });

  Future<void> sendEncryptedChat({
    required String skHex,
    required String recipientPk,
    required String msgId,
    required String text,
  }) =>
      _sendNip17Payload(skHex, recipientPk, {
        'type': 'mandagrana.chat.v1',
        'msgId': msgId,
        'text': text,
      });

  Future<void> sendPixDepositRequest({
    required String skHex,
    required String recipientPk,
    required String requestId,
    required String txid,
    required double amountBrl,
    required int amountUnits,
    required String pixKeyUsed,
  }) =>
      _sendNip17Payload(skHex, recipientPk, {
        'type': 'mandagrana.pix_deposit.v1',
        'requestId': requestId,
        'txid': txid,
        'amountBrl': amountBrl,
        'amountUnits': amountUnits,
        'pixKeyUsed': pixKeyUsed,
      });

  Future<void> sendPixWithdrawRequest({
    required String skHex,
    required String recipientPk,
    required String requestId,
    required String txid,
    required double amountBrl,
    required int amountUnits,
    required String destinationPixKey,
    required String token,
  }) =>
      _sendNip17Payload(skHex, recipientPk, {
        'type': 'mandagrana.pix_withdraw.v1',
        'requestId': requestId,
        'txid': txid,
        'amountBrl': amountBrl,
        'amountUnits': amountUnits,
        'destinationPixKey': destinationPixKey,
        'token': token,
      });

  Future<void> sendPixWithdrawDeclined({
    required String skHex,
    required String recipientPk,
    required String requestId,
    String? reason,
  }) =>
      _sendNip17Payload(skHex, recipientPk, {
        'type': 'mandagrana.pix_withdraw_declined.v1',
        'requestId': requestId,
        if (reason != null) 'reason': reason,
      });

  Future<IncomingEnvelope?> _unwrapEnvelope(Event ev, String skHex) async {
    try {
      final rumor = await Nip17.parse(
        giftWrap: ev,
        recipientSecretKey: skHex,
      );
      Map<String, dynamic>? transfer;
      Map<String, dynamic>? chat;
      Map<String, dynamic>? pixDeposit;
      Map<String, dynamic>? pixWithdraw;
      Map<String, dynamic>? pixWithdrawDeclined;
      String? plainText;

      try {
        final parsed = jsonDecode(rumor.content);
        if (parsed is Map<String, dynamic>) {
          final t = parsed['type'];
          if (t == 'mandagrana.transfer.v1' &&
              parsed['token'] is String &&
              parsed['transferId'] is String) {
            transfer = parsed;
          } else if (t == 'mandagrana.chat.v1' && parsed['text'] is String) {
            chat = parsed;
          } else if (t == 'mandagrana.pix_deposit.v1' &&
              parsed['requestId'] is String &&
              parsed['txid'] is String &&
              parsed['pixKeyUsed'] is String) {
            pixDeposit = parsed;
          } else if (t == 'mandagrana.pix_withdraw.v1' &&
              parsed['requestId'] is String &&
              parsed['txid'] is String &&
              parsed['destinationPixKey'] is String &&
              parsed['token'] is String) {
            pixWithdraw = parsed;
          } else if (t == 'mandagrana.pix_withdraw_declined.v1' &&
              parsed['requestId'] is String) {
            pixWithdrawDeclined = parsed;
          } else {
            plainText = rumor.content;
          }
        } else {
          plainText = rumor.content;
        }
      } catch (_) {
        plainText = rumor.content;
      }

      return IncomingEnvelope(
        id: rumor.id,
        senderPk: rumor.pubkey,
        createdAt: rumor.createdAt,
        transfer: transfer,
        chat: chat,
        pixDeposit: pixDeposit,
        pixWithdraw: pixWithdraw,
        pixWithdrawDeclined: pixWithdrawDeclined,
        plainText: plainText,
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<IncomingEnvelope>> fetchIncomingMessages({
    required String skHex,
    required String pk,
    int? sinceUnix,
  }) async {
    final events = await _querySync(
      Filter(
        kinds: const [1059],
        pTags: [pk],
        since: (sinceUnix != null && sinceUnix > 0) ? sinceUnix : null,
        limit: 250,
      ),
      maxWait: const Duration(seconds: 6),
    );

    final seen = <String>{};
    final out = <IncomingEnvelope>[];
    for (final ev in events) {
      final env = await _unwrapEnvelope(ev, skHex);
      if (env == null || !seen.add(env.id)) continue;
      out.add(env);
    }
    out.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return out;
  }

  Future<void> Function() subscribeIncomingMessages({
    required String skHex,
    required String pk,
    required void Function(IncomingEnvelope env) onEnvelope,
  }) {
    var closed = false;
    final seen = <String>{};
    final channels = <WebSocketChannel>[];
    final subs = <StreamSubscription>[];

    unawaited(() async {
      final relays = await getNetworkRelays();
      if (closed) return;
      final since =
          (DateTime.now().millisecondsSinceEpoch ~/ 1000) - 3 * 86400;

      for (final url in relays) {
        if (closed) break;
        try {
          final ch = WebSocketChannel.connect(Uri.parse(url));
          await ch.ready.timeout(const Duration(seconds: 4));
          if (closed) {
            await ch.sink.close();
            continue;
          }
          channels.add(ch);
          final subId = _uuid.v4().substring(0, 12);
          final streamSub = ch.stream.listen((raw) async {
            if (closed) return;
            try {
              final msg = Message.deserialize(raw.toString());
              if (msg.messageType == MessageType.event) {
                final env = await _unwrapEnvelope(msg.message as Event, skHex);
                if (env != null && seen.add(env.id)) {
                  onEnvelope(env);
                }
              }
            } catch (_) {}
          }, onError: (_) {});
          subs.add(streamSub);
          ch.sink.add(
            Request(
              subscriptionId: subId,
              filters: [
                Filter(kinds: const [1059], pTags: [pk], since: since),
              ],
            ).serialize(),
          );
        } catch (_) {}
      }
    }());

    return () async {
      closed = true;
      for (final s in subs) {
        try {
          await s.cancel();
        } catch (_) {}
      }
      for (final c in channels) {
        try {
          await c.sink.close();
        } catch (_) {}
      }
    };
  }
}
