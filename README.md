# MandaGrana Flutter (Android Nativo)

Versão 100% nativa em Flutter/Dart do **MandaGrana** — carteira digital simples em Português do Brasil, sem jargões técnicos, construída com:

- **Interface nativa Material 3** (`#00a86b`) com saldo em R$, envio/recebimento P2P, histórico filtrável e comprovante compartilhável em PNG.
- **Cashu puro em Dart (NUT-00..05)**: BDHKE sobre `secp256k1` (`dostr_secp256k1`), tokens `cashuB` (CBOR v4) e `cashuA` (v3), suporte a múltiplos servidores de custódia com fallback automático.
- **Rede Nostr pura em Dart (`nostr` NIP-01/17/19/44/59)**: mensagens e transferências criptografadas, busca de pessoas/trocadores Pix, relays `wss://` editáveis com medidor de latência.
- **Pix P2P & Ponte Pix**: código Pix EMVCo BRCode com CRC16-CCITT, conferência de solicitações de depósito/saque para trocadores e integração opcional com Ponte Pix HTTPS.
- **Segurança nativa Android**: cofre em `FlutterSecureStorage`, biometria/impressão digital (`local_auth`), PIN de 4 números com proteção contra força bruta, bloqueio automático configurável e backup portátil criptografado (`PBKDF2-SHA256` + `AES-256-GCM`).
- **Leitor QR + Notificações nativas**: câmera e galeria (`mobile_scanner` + `image_picker`) e alertas locais (`flutter_local_notifications`).

## Como compilar o APK

Este projeto usa GitHub Actions (`.github/workflows/build-apk.yml`) para gerar automaticamente o projeto Android, validar com `flutter analyze` e `flutter test`, e publicar o `app-release.apk`.

Se quiser rodar localmente em um ambiente com Flutter SDK instalado:

```bash
flutter create --platforms android --org com.mandagrana --project-name mandagrana_flutter .
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```
