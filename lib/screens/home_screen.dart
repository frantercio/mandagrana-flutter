import 'package:flutter/material.dart';

import '../models/app_models.dart';
import '../state/app_controller.dart';
import '../widgets/guide_sheet.dart';
import '../widgets/notifications_sheet.dart';
import '../widgets/pin_setup_sheet.dart';
import '../widgets/pix_requests_sheet.dart';
import 'tabs/account_tab.dart';
import 'tabs/contacts_tab.dart';
import 'tabs/home_tab.dart';
import 'tabs/transfer_tab.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tabIndex = 0;
  TransferPrefill? _transferPrefill;
  int _prefillCounter = 0;
  bool _promptedFirstPin = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybePromptPinSetup());
  }

  void _maybePromptPinSetup() {
    if (!mounted || _promptedFirstPin) return;
    if (widget.controller.showFirstPinSetup) {
      _promptedFirstPin = true;
      showPinSetupSheet(context, widget.controller, firstSetup: true);
    }
  }

  void _goToTransfer([Contact? contact]) {
    setState(() {
      if (contact != null) {
        _prefillCounter += 1;
        _transferPrefill = TransferPrefill(contact: contact, nonce: _prefillCounter);
      }
      _tabIndex = 1;
    });
  }

  void _prefillAndGoTransfer(TransferPrefill prefill) {
    setState(() {
      _prefillCounter += 1;
      _transferPrefill = TransferPrefill(
        contact: prefill.contact,
        recipientRaw: prefill.recipientRaw,
        amountBrl: prefill.amountBrl,
        memo: prefill.memo,
        nonce: _prefillCounter,
      );
      _tabIndex = 1;
    });
  }

  Widget _badgeIcon(IconData icon, int count) {
    if (count <= 0) return Icon(icon);
    return Badge(
      label: Text(count > 99 ? '99+' : '$count'),
      backgroundColor: const Color(0xFFDC2626),
      child: Icon(icon),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;

    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final pages = [
          HomeTab(
            controller: c,
            onGoTransfer: () => _goToTransfer(),
            onPrefillTransfer: _prefillAndGoTransfer,
          ),
          TransferTab(controller: c, initialPrefill: _transferPrefill),
          ContactsTab(controller: c, onPayContact: _goToTransfer),
          AccountTab(controller: c),
        ];

        return Scaffold(
          appBar: AppBar(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.white,
            elevation: 0,
            title: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: const Color(0xFF00A86B),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Icon(
                    Icons.account_balance_wallet_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 8),
                const Text(
                  'MandaGrana',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: c.online ? const Color(0xFFE6F7F0) : const Color(0xFFF3F4F6),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.circle,
                        size: 7,
                        color: c.online ? const Color(0xFF00A86B) : const Color(0xFF9CA3AF),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        c.syncingInbox
                            ? 'Atualizando'
                            : (c.online ? 'Online' : 'Conectando'),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: c.online
                              ? const Color(0xFF008F5A)
                              : const Color(0xFF6B7280),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              if (c.pixRequests.isNotEmpty)
                IconButton(
                  onPressed: () => showPixRequestsSheet(context, c),
                  icon: _badgeIcon(Icons.pix_rounded, c.pendingPixCount),
                  tooltip: 'Pedidos Pix',
                ),
              IconButton(
                onPressed: () => showNotificationsSheet(context, c),
                icon: _badgeIcon(Icons.notifications_none_rounded, c.unreadNotifications),
                tooltip: 'Avisos',
              ),
              IconButton(
                onPressed: () => showGuideSheet(context),
                icon: const Icon(Icons.help_outline_rounded),
                tooltip: 'Como funciona',
              ),
            ],
          ),
          body: Stack(
            children: [
              IndexedStack(index: _tabIndex, children: pages),
              if (c.toastMessage.isNotEmpty)
                Positioned(
                  left: 16,
                  right: 16,
                  top: 10,
                  child: Material(
                    elevation: 6,
                    borderRadius: BorderRadius.circular(14),
                    color: const Color(0xFF111827),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.check_circle_outline,
                            color: Color(0xFF34D399),
                            size: 18,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              c.toastMessage,
                              style: const TextStyle(color: Colors.white, fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tabIndex,
            backgroundColor: Colors.white,
            indicatorColor: const Color(0xFFE6F7F0),
            onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home_rounded, color: Color(0xFF00A86B)),
                label: 'Início',
              ),
              NavigationDestination(
                icon: Icon(Icons.send_outlined),
                selectedIcon: Icon(Icons.send_rounded, color: Color(0xFF00A86B)),
                label: 'Enviar',
              ),
              NavigationDestination(
                icon: Icon(Icons.people_outline),
                selectedIcon: Icon(Icons.people_rounded, color: Color(0xFF00A86B)),
                label: 'Contatos',
              ),
              NavigationDestination(
                icon: Icon(Icons.person_outline),
                selectedIcon: Icon(Icons.person_rounded, color: Color(0xFF00A86B)),
                label: 'Conta',
              ),
            ],
          ),
        );
      },
    );
  }
}
