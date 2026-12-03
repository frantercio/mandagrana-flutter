import 'package:flutter/material.dart';

Future<void> showGuideSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => const GuideSheet(),
  );
}

class GuideSheet extends StatelessWidget {
  const GuideSheet({super.key});

  Widget _step(IconData icon, String title, String desc) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: const Color(0xFFE6F7F0),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: const Color(0xFF00A86B), size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                ),
                const SizedBox(height: 2),
                Text(
                  desc,
                  style: const TextStyle(color: Color(0xFF4B5563), fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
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
          const SizedBox(height: 16),
          const Text(
            'Como funciona o MandaGrana',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          const Text(
            'Envie e receba dinheiro sem conta em banco, com tudo salvo no seu celular.',
            style: TextStyle(fontSize: 13.5, color: Color(0xFF6B7280)),
          ),
          const SizedBox(height: 18),
          _step(
            Icons.add_circle_outline,
            '1. Coloque saldo na conta',
            'Use "Adicionar" para depositar via Pix (com um trocador da rede ou ponte Pix) ou de outro aplicativo compatível.',
          ),
          _step(
            Icons.send_outlined,
            '2. Mande para qualquer pessoa',
            'Na aba "Enviar", digite o valor em Reais e envie para um contato, código da conta ou endereço externo.',
          ),
          _step(
            Icons.qr_code_scanner,
            '3. Pague QR Codes e saque para Pix',
            'Use "Pagar QR / Pix" para ler cobranças ou enviar dinheiro direto para qualquer chave Pix.',
          ),
          _step(
            Icons.shield_outlined,
            '4. Proteja sua conta',
            'Ative o bloqueio por digital e PIN de 4 números, e guarde seu arquivo de backup criptografado em "Conta".',
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF00A86B),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            child: const Text('Entendi'),
          ),
        ],
      ),
    );
  }
}
