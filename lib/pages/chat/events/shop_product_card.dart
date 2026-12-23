// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:fluffychat/utils/shop_api.dart';
import 'package:flutter/material.dart';
import 'package:matrix/matrix.dart';

/// Stufe 2 „Produktkarten im Chat": rendert eine Nachricht, die im Content
/// unter `m.com.wwfp.shop_product` ein Artikel-Payload trägt, als Karte —
/// Bild, Titel, Preis + Button „Anfragen" (Öffnet Anfrage-Dialog: Nachricht
/// an den Verkäufer + order-Eintrag via /api/shop/order).
///
/// Das Plain-Text-Fallback (msgtype m.text bleibt im body) sehen alle
/// Clients ohne Karten-Support — dieses Widget ist die Rich-Ansicht dazu.
class ShopProductCard extends StatelessWidget {
  final Event event;
  final void Function(Event) onSelect;

  const ShopProductCard({
    super.key,
    required this.event,
    required this.onSelect,
  });

  Map<String, Object?> get payload =>
      event.content.tryGetMap<String, Object?>('m.com.wwfp.shop_product') ??
      const {};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = payload['title']?.toString() ?? '';
    final description = payload['description']?.toString() ?? '';
    final priceCents = (payload['price_cents'] as num?)?.toInt() ?? 0;
    final currency = payload['currency']?.toString() ?? 'EUR';
    final image = payload['image']?.toString();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: InkWell(
        onTap: () => onSelect(event),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 300),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: theme.colorScheme.primary.withValues(alpha: 0.4),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (image != null && image.isNotEmpty)
                ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(11),
                  ),
                  child: Image.network(
                    image,
                    height: 160,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      height: 60,
                      color: theme.colorScheme.surfaceContainer,
                      alignment: Alignment.center,
                      child: Icon(Icons.storefront,
                          color: theme.colorScheme.primary),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.storefront,
                            size: 16, color: theme.colorScheme.primary),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            title.isEmpty ? '(Produkt)' : title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                    if (description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      ShopApi.formatPrice(priceCents, currency),
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: event.room.membership == Membership.leave
                            ? null
                            : () => _askSeller(context, title, priceCents, currency),
                        icon: const Icon(Icons.chat_outlined, size: 18),
                        label: const Text('Anfragen'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// „Anfragen": Dialog mit vorausgefüllter Nachricht → user kann anpassen →
  /// sendet die Nachricht in den Raum UND legt die Anfrage via /api/shop/order
  /// als Bestellung in der Shop-DB an (Käufer = eigene Matrix-Identität).
  Future<void> _askSeller(
    BuildContext context,
    String title,
    int priceCents,
    String currency,
  ) async {
    if (title.isEmpty) return;
    final price = ShopApi.formatPrice(priceCents, currency);
    final controller = TextEditingController(
      text: 'Ich interessiere mich für "$title" — Preis $price.',
    );
    final client = event.room.client;
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Beim Verkäufer anfragen'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Deine Anfrage wird im Chat gesendet und in der WWFP-Kasse als Bestellung angelegt.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              maxLines: 3,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: 'Nachricht',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Senden'),
          ),
        ],
      ),
    );
    if (result != true || controller.text.trim().isEmpty) return;
    final text = controller.text.trim();
    // 1) sichtbare Chat-Nachricht (der soziale Teil)
    // ignore: unawaited_futures
    event.room.sendTextEvent(text, parseCommands: false, parseMarkdown: false);
    // 2) Bestellung in der Shop-DB (Stufe 3-Reifen: Zahlungsfluss)
    if (client.accessToken?.isNotEmpty ?? false) {
      // ignore: unawaited_futures
      ShopApi.placeOrder(
        client.accessToken!,
        payload['product_id']?.toString() ?? '',
        note: text,
      ).then((ok) {
        if (!ok) {
          debugPrint('ShopApi.placeOrder failed for ${payload['product_id']}');
        }
      });
    }
  }
}
