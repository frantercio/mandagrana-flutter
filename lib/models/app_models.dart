class UserProfile {
  final String name;
  final String? about;
  final String? picture;
  final String? externalHandle;
  final String? pixKey;
  final bool acceptsPixExchange;

  const UserProfile({
    required this.name,
    this.about,
    this.picture,
    this.externalHandle,
    this.pixKey,
    this.acceptsPixExchange = false,
  });

  UserProfile copyWith({
    String? name,
    String? about,
    String? picture,
    bool? acceptsPixExchange,
    String? externalHandle,
    String? pixKey,
    bool clearPicture = false,
    bool clearExternal = false,
    bool clearPixKey = false,
  }) {
    return UserProfile(
      name: name ?? this.name,
      about: about ?? this.about,
      picture: clearPicture ? null : (picture ?? this.picture),
      externalHandle: clearExternal ? null : (externalHandle ?? this.externalHandle),
      pixKey: clearPixKey ? null : (pixKey ?? this.pixKey),
      acceptsPixExchange: acceptsPixExchange ?? this.acceptsPixExchange,
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        if (about != null) 'about': about,
        if (picture != null) 'picture': picture,
        if (externalHandle != null) 'externalHandle': externalHandle,
        if (pixKey != null) 'pixKey': pixKey,
        'acceptsPixExchange': acceptsPixExchange,
      };

  factory UserProfile.fromJson(Map<String, dynamic> json) => UserProfile(
        name: (json['name'] as String?)?.trim().isNotEmpty == true
            ? (json['name'] as String).trim()
            : 'Minha Conta',
        about: json['about'] as String?,
        picture: json['picture'] as String?,
        externalHandle: json['externalHandle'] as String?,
        pixKey: json['pixKey'] as String?,
        acceptsPixExchange: json['acceptsPixExchange'] == true,
      );
}

class AccountIdentity {
  final String skHex;
  final String pk;
  final String accountCode;

  const AccountIdentity({
    required this.skHex,
    required this.pk,
    required this.accountCode,
  });
}

class Contact {
  final String pk;
  final String accountCode;
  final String name;
  final String? picture;
  final String? externalHandle;
  final String? pixKey;
  final bool acceptsPixExchange;
  final int addedAt;

  const Contact({
    required this.pk,
    required this.accountCode,
    required this.name,
    this.picture,
    this.externalHandle,
    this.pixKey,
    this.acceptsPixExchange = false,
    required this.addedAt,
  });

  Contact mergeWith(Contact other) => Contact(
        pk: pk,
        accountCode: other.accountCode.isNotEmpty ? other.accountCode : accountCode,
        name: other.name.isNotEmpty ? other.name : name,
        picture: other.picture ?? picture,
        externalHandle: other.externalHandle ?? externalHandle,
        pixKey: other.pixKey ?? pixKey,
        acceptsPixExchange: other.acceptsPixExchange || acceptsPixExchange,
        addedAt: addedAt,
      );

  Map<String, dynamic> toJson() => {
        'pk': pk,
        'accountCode': accountCode,
        'name': name,
        if (picture != null) 'picture': picture,
        if (externalHandle != null) 'externalHandle': externalHandle,
        if (pixKey != null) 'pixKey': pixKey,
        'acceptsPixExchange': acceptsPixExchange,
        'addedAt': addedAt,
      };

  factory Contact.fromJson(Map<String, dynamic> json) => Contact(
        pk: json['pk'] as String,
        accountCode: (json['accountCode'] as String?) ?? '',
        name: (json['name'] as String?) ?? 'Contato',
        picture: json['picture'] as String?,
        externalHandle: json['externalHandle'] as String?,
        pixKey: json['pixKey'] as String?,
        acceptsPixExchange: json['acceptsPixExchange'] == true,
        addedAt: (json['addedAt'] as num?)?.toInt() ?? 0,
      );
}

enum TransactionType { received, sent, deposit, withdrawal }

enum TransactionStatus { confirmed, pending, failed }

class TransactionRecord {
  final String id;
  final TransactionType type;
  final TransactionStatus status;
  final int amountUnits;
  final double amountBrlSnapshot;
  final String? counterpartyPk;
  final String? counterpartyName;
  final String? memo;
  final int createdAt;
  final int? feeUnits;
  final String? txid;
  final String? destinationPixKey;

  const TransactionRecord({
    required this.id,
    required this.type,
    required this.status,
    required this.amountUnits,
    required this.amountBrlSnapshot,
    this.counterpartyPk,
    this.counterpartyName,
    this.memo,
    required this.createdAt,
    this.feeUnits,
    this.txid,
    this.destinationPixKey,
  });

  bool get isIncoming =>
      type == TransactionType.received || type == TransactionType.deposit;

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'status': status.name,
        'amountUnits': amountUnits,
        'amountBrlSnapshot': amountBrlSnapshot,
        if (counterpartyPk != null) 'counterpartyPk': counterpartyPk,
        if (counterpartyName != null) 'counterpartyName': counterpartyName,
        if (memo != null) 'memo': memo,
        'createdAt': createdAt,
        if (feeUnits != null) 'feeUnits': feeUnits,
        if (txid != null) 'txid': txid,
        if (destinationPixKey != null) 'destinationPixKey': destinationPixKey,
      };

  factory TransactionRecord.fromJson(Map<String, dynamic> json) =>
      TransactionRecord(
        id: json['id'] as String,
        type: TransactionType.values.firstWhere(
          (e) => e.name == json['type'],
          orElse: () => TransactionType.received,
        ),
        status: TransactionStatus.values.firstWhere(
          (e) => e.name == json['status'],
          orElse: () => TransactionStatus.confirmed,
        ),
        amountUnits: (json['amountUnits'] as num?)?.toInt() ?? 0,
        amountBrlSnapshot: (json['amountBrlSnapshot'] as num?)?.toDouble() ?? 0,
        counterpartyPk: json['counterpartyPk'] as String?,
        counterpartyName: json['counterpartyName'] as String?,
        memo: json['memo'] as String?,
        createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
        feeUnits: (json['feeUnits'] as num?)?.toInt(),
        txid: json['txid'] as String?,
        destinationPixKey: json['destinationPixKey'] as String?,
      );
}

class PendingDeposit {
  final String quoteId;
  final String mintUrl;
  final String paymentCode;
  final int amountUnits;
  final double amountBrl;
  final int createdAt;
  final int? expiresAt;

  const PendingDeposit({
    required this.quoteId,
    required this.mintUrl,
    required this.paymentCode,
    required this.amountUnits,
    required this.amountBrl,
    required this.createdAt,
    this.expiresAt,
  });

  Map<String, dynamic> toJson() => {
        'quoteId': quoteId,
        'mintUrl': mintUrl,
        'paymentCode': paymentCode,
        'amountUnits': amountUnits,
        'amountBrl': amountBrl,
        'createdAt': createdAt,
        'expiresAt': expiresAt,
      };

  factory PendingDeposit.fromJson(Map<String, dynamic> json) => PendingDeposit(
        quoteId: json['quoteId'] as String,
        mintUrl: json['mintUrl'] as String,
        paymentCode: json['paymentCode'] as String,
        amountUnits: (json['amountUnits'] as num).toInt(),
        amountBrl: (json['amountBrl'] as num).toDouble(),
        createdAt: (json['createdAt'] as num).toInt(),
        expiresAt: (json['expiresAt'] as num?)?.toInt(),
      );
}

class PendingOutboundTransfer {
  final String id;
  final String token;
  final int amountUnits;
  final String? recipientPk;
  final String recipientName;
  final int createdAt;

  const PendingOutboundTransfer({
    required this.id,
    required this.token,
    required this.amountUnits,
    this.recipientPk,
    required this.recipientName,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'token': token,
        'amountUnits': amountUnits,
        if (recipientPk != null) 'recipientPk': recipientPk,
        'recipientName': recipientName,
        'createdAt': createdAt,
      };

  factory PendingOutboundTransfer.fromJson(Map<String, dynamic> json) =>
      PendingOutboundTransfer(
        id: json['id'] as String,
        token: json['token'] as String,
        amountUnits: (json['amountUnits'] as num).toInt(),
        recipientPk: json['recipientPk'] as String?,
        recipientName: (json['recipientName'] as String?) ?? 'Contato',
        createdAt: (json['createdAt'] as num).toInt(),
      );
}

class PendingPixWithdrawal {
  final String requestId;
  final String txid;
  final String exchangerPk;
  final String exchangerName;
  final String destinationPixKey;
  final double amountBrl;
  final int amountUnits;
  final String token;
  final int createdAt;

  const PendingPixWithdrawal({
    required this.requestId,
    required this.txid,
    required this.exchangerPk,
    required this.exchangerName,
    required this.destinationPixKey,
    required this.amountBrl,
    required this.amountUnits,
    required this.token,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'requestId': requestId,
        'txid': txid,
        'exchangerPk': exchangerPk,
        'exchangerName': exchangerName,
        'destinationPixKey': destinationPixKey,
        'amountBrl': amountBrl,
        'amountUnits': amountUnits,
        'token': token,
        'createdAt': createdAt,
      };

  factory PendingPixWithdrawal.fromJson(Map<String, dynamic> json) =>
      PendingPixWithdrawal(
        requestId: json['requestId'] as String,
        txid: json['txid'] as String,
        exchangerPk: json['exchangerPk'] as String,
        exchangerName: (json['exchangerName'] as String?) ?? 'Trocador',
        destinationPixKey: json['destinationPixKey'] as String,
        amountBrl: (json['amountBrl'] as num).toDouble(),
        amountUnits: (json['amountUnits'] as num).toInt(),
        token: json['token'] as String,
        createdAt: (json['createdAt'] as num).toInt(),
      );
}

class ChatEntry {
  final String id;
  final String peerPk;
  final String direction; // 'in' | 'out'
  final String text;
  final int? amountUnits;
  final double? amountBrl;
  final int createdAt;

  const ChatEntry({
    required this.id,
    required this.peerPk,
    required this.direction,
    required this.text,
    this.amountUnits,
    this.amountBrl,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'peerPk': peerPk,
        'direction': direction,
        'text': text,
        if (amountUnits != null) 'amountUnits': amountUnits,
        if (amountBrl != null) 'amountBrl': amountBrl,
        'createdAt': createdAt,
      };

  factory ChatEntry.fromJson(Map<String, dynamic> json) => ChatEntry(
        id: json['id'] as String,
        peerPk: json['peerPk'] as String,
        direction: json['direction'] as String,
        text: (json['text'] as String?) ?? '',
        amountUnits: (json['amountUnits'] as num?)?.toInt(),
        amountBrl: (json['amountBrl'] as num?)?.toDouble(),
        createdAt: (json['createdAt'] as num).toInt(),
      );
}

class IncomingPixRequest {
  final String id;
  final String kind; // 'deposit' | 'withdraw'
  final String requestId;
  final String txid;
  final String senderPk;
  final String senderName;
  final double amountBrl;
  final int amountUnits;
  final String pixKeyUsed;
  final String? token;
  final int createdAt;
  final String status; // 'pending' | 'approved' | 'declined'

  const IncomingPixRequest({
    required this.id,
    this.kind = 'deposit',
    required this.requestId,
    required this.txid,
    required this.senderPk,
    required this.senderName,
    required this.amountBrl,
    required this.amountUnits,
    required this.pixKeyUsed,
    this.token,
    required this.createdAt,
    this.status = 'pending',
  });

  IncomingPixRequest copyWith({String? status}) => IncomingPixRequest(
        id: id,
        kind: kind,
        requestId: requestId,
        txid: txid,
        senderPk: senderPk,
        senderName: senderName,
        amountBrl: amountBrl,
        amountUnits: amountUnits,
        pixKeyUsed: pixKeyUsed,
        token: token,
        createdAt: createdAt,
        status: status ?? this.status,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'requestId': requestId,
        'txid': txid,
        'senderPk': senderPk,
        'senderName': senderName,
        'amountBrl': amountBrl,
        'amountUnits': amountUnits,
        'pixKeyUsed': pixKeyUsed,
        if (token != null) 'token': token,
        'createdAt': createdAt,
        'status': status,
      };

  factory IncomingPixRequest.fromJson(Map<String, dynamic> json) =>
      IncomingPixRequest(
        id: json['id'] as String,
        kind: (json['kind'] as String?) ?? 'deposit',
        requestId: json['requestId'] as String,
        txid: json['txid'] as String,
        senderPk: json['senderPk'] as String,
        senderName: (json['senderName'] as String?) ?? 'Amigo',
        amountBrl: (json['amountBrl'] as num).toDouble(),
        amountUnits: (json['amountUnits'] as num).toInt(),
        pixKeyUsed: json['pixKeyUsed'] as String,
        token: json['token'] as String?,
        createdAt: (json['createdAt'] as num).toInt(),
        status: (json['status'] as String?) ?? 'pending',
      );
}

class AppNotificationItem {
  final String id;
  final String kind; // 'money' | 'deposit' | 'chat' | 'info'
  final String title;
  final String body;
  final int createdAt;
  final bool read;

  const AppNotificationItem({
    required this.id,
    required this.kind,
    required this.title,
    required this.body,
    required this.createdAt,
    this.read = false,
  });

  AppNotificationItem copyWith({bool? read}) => AppNotificationItem(
        id: id,
        kind: kind,
        title: title,
        body: body,
        createdAt: createdAt,
        read: read ?? this.read,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'title': title,
        'body': body,
        'createdAt': createdAt,
        'read': read,
      };

  factory AppNotificationItem.fromJson(Map<String, dynamic> json) =>
      AppNotificationItem(
        id: json['id'] as String,
        kind: (json['kind'] as String?) ?? 'info',
        title: json['title'] as String,
        body: json['body'] as String,
        createdAt: (json['createdAt'] as num).toInt(),
        read: json['read'] == true,
      );
}

class NotificationSettings {
  final bool enabled;
  final bool notifyMoney;
  final bool notifyChat;
  final bool showAmountInAlert;

  const NotificationSettings({
    this.enabled = true,
    this.notifyMoney = true,
    this.notifyChat = true,
    this.showAmountInAlert = true,
  });

  NotificationSettings copyWith({
    bool? enabled,
    bool? notifyMoney,
    bool? notifyChat,
    bool? showAmountInAlert,
  }) =>
      NotificationSettings(
        enabled: enabled ?? this.enabled,
        notifyMoney: notifyMoney ?? this.notifyMoney,
        notifyChat: notifyChat ?? this.notifyChat,
        showAmountInAlert: showAmountInAlert ?? this.showAmountInAlert,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'notifyMoney': notifyMoney,
        'notifyChat': notifyChat,
        'showAmountInAlert': showAmountInAlert,
      };

  factory NotificationSettings.fromJson(Map<String, dynamic> json) =>
      NotificationSettings(
        enabled: json['enabled'] != false,
        notifyMoney: json['notifyMoney'] != false,
        notifyChat: json['notifyChat'] != false,
        showAmountInAlert: json['showAmountInAlert'] != false,
      );
}

class RelayStatus {
  final String url;
  final bool ok;
  final int? latencyMs;

  const RelayStatus({
    required this.url,
    required this.ok,
    this.latencyMs,
  });
}

class MintBalanceInfo {
  final String mintUrl;
  final int units;
  final bool isPreferred;
  final bool isDefault;

  const MintBalanceInfo({
    required this.mintUrl,
    required this.units,
    required this.isPreferred,
    required this.isDefault,
  });
}

class AppLockConfig {
  final bool enabled;
  final String pinSalt;
  final String pinHash;
  final bool biometryEnabled;
  final int autoLockSeconds;
  final bool requireAuthForActions;

  const AppLockConfig({
    required this.enabled,
    required this.pinSalt,
    required this.pinHash,
    required this.biometryEnabled,
    this.autoLockSeconds = 45,
    this.requireAuthForActions = true,
  });

  AppLockConfig copyWith({
    bool? enabled,
    String? pinSalt,
    String? pinHash,
    bool? biometryEnabled,
    int? autoLockSeconds,
    bool? requireAuthForActions,
  }) =>
      AppLockConfig(
        enabled: enabled ?? this.enabled,
        pinSalt: pinSalt ?? this.pinSalt,
        pinHash: pinHash ?? this.pinHash,
        biometryEnabled: biometryEnabled ?? this.biometryEnabled,
        autoLockSeconds: autoLockSeconds ?? this.autoLockSeconds,
        requireAuthForActions:
            requireAuthForActions ?? this.requireAuthForActions,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'pinSalt': pinSalt,
        'pinHash': pinHash,
        'biometryEnabled': biometryEnabled,
        'autoLockSeconds': autoLockSeconds,
        'requireAuthForActions': requireAuthForActions,
      };

  factory AppLockConfig.fromJson(Map<String, dynamic> json) => AppLockConfig(
        enabled: json['enabled'] == true,
        pinSalt: (json['pinSalt'] as String?) ?? '',
        pinHash: (json['pinHash'] as String?) ?? '',
        biometryEnabled: json['biometryEnabled'] == true,
        autoLockSeconds: (json['autoLockSeconds'] as num?)?.toInt() ?? 45,
        requireAuthForActions: json['requireAuthForActions'] != false,
      );
}
