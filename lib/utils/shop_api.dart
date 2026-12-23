// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:http/http.dart' as http;

/// Shop-Backend-API für "Shop im Chat" (Stufe 1 + 2).
///
/// Datenquelle ist der WWFP-Commerce-Backend auf api.wwfp.global.
/// Die App braucht nur zwei Lese-Endpunkte:
///   * `GET /api/sellers/public`  → alle öffentlichen Händler (für Badge/Matching)
///   * `GET /api/products?shop=<slug>` → aktive Artikel eines Shops (für den Katalog-Bot)
class ShopApi {
  static const baseUrl = 'https://api.wwfp.global';
  static const shopWebBase = 'https://wwfp.global';
  static const defaultShopSlug = 'wwfp';
  static const trigger = 'katalog';

  static Future<List<ShopSeller>> getSellers() async {
    final res = await http.get(Uri.parse('$baseUrl/api/sellers/public'));
    if (res.statusCode != 200) return const [];
    final d = jsonDecode(res.body);
    if (d is! Map || d['sellers'] is! List) return const [];
    return (d['sellers'] as List)
        .whereType<Map<String, dynamic>>()
        .map(ShopSeller.fromJson)
        .toList();
  }

  static Future<List<ShopProduct>> getProducts(String slug) async {
    final res = await http.get(
      Uri.parse('$baseUrl/api/products?shop=$slug'),
    );
    if (res.statusCode != 200) return const [];
    final d = jsonDecode(res.body);
    if (d is! Map || d['products'] is! List) return const [];
    return (d['products'] as List)
        .whereType<Map<String, dynamic>>()
        .map(ShopProduct.fromJson)
        .toList()
        .where((p) => p.isActive && !p.isSoldOut)
        .toList();
  }

  /// Liefert den Shop-Link (Web) für ein Seller-Slug.
  static String shopWebUrl(String slug) =>
      '$shopWebBase/de/shop/$slug';

  /// Erkennt, ob ein (bereits normalisierter) Message-Body den Katalog
  /// triggert: "Katalog" oder "/katalog" (case-insensitiv, exakt, kein Lärm).
  static bool isCatalogTrigger(String body) {
    final b = body.trim().toLowerCase();
    return b == trigger || b == '/$trigger';
  }

  /// Stufe 2: eigene freigegebene Artikel (status approved) — das ist die
  /// Postbare-Menge für `/shop post` in Chats. Ungeprüfte Artikel werden
  /// nicht in Chats geboten.
  static Future<List<ShopProduct>> getMyProducts(String matrixToken) async =>
      (await getMyShop(matrixToken))
          .where((p) =>
              (p.status == 'approved' || p.status == null) &&
              p.isActive &&
              !p.isSoldOut)
          .toList();

  /// Alle Artikel des eigenen Shops (auch pending/rejected) — für die
  /// Verkäufer-Verwaltungsansicht. Ohne Aktivitätsfilter: pending-Artikel
  /// sind im Backend inactive, müssen in der Verwaltung aber sichtbar sein.
  static Future<List<ShopProduct>> getMyShop(String matrixToken) async {
    if (matrixToken.isEmpty) return const [];
    try {
      final res = await http.get(
        Uri.parse('$baseUrl/api/shop/me'),
        headers: {'Authorization': 'Bearer $matrixToken'},
      );
      if (res.statusCode != 200) return const [];
      final d = jsonDecode(res.body);
      if (d is! Map || d['seller'] is! Map) return const [];
      final products = (d['seller']['products'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ShopProduct.fromJson)
          .toList();
      return products;
    } catch (_) {
      return const [];
    }
  }

  /// Neue Artikel einreichen (Status startet pending; max. 5 Bilder à 2 MB
  /// enforced das Backend). dataURL-Strings in `images` erwartet.
  static Future<bool> createProduct(
    String matrixToken,
    Map<String, dynamic> body,
  ) async {
    if (matrixToken.isEmpty) return false;
    try {
      final res = await http.post(
        Uri.parse('$baseUrl/api/shop/me/products'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $matrixToken',
        },
        body: jsonEncode(body),
      );
      return res.statusCode == 201;
    } catch (_) {
      return false;
    }
  }

  /// Artikel bearbeiten — Inhalts-Änderungen setzt das Backend wieder auf
  /// pending (Review-Zwang).
  static Future<bool> updateProduct(
    String matrixToken,
    String productId,
    Map<String, dynamic> body,
  ) async {
    if (matrixToken.isEmpty || productId.isEmpty) return false;
    try {
      final res = await http.patch(
        Uri.parse('$baseUrl/api/shop/me/products/$productId'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $matrixToken',
        },
        body: jsonEncode(body),
      );
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Legt eine Anfrage/Bestellung in der Shop-DB an (Käufer = Matrix-Identität).
  static Future<bool> placeOrder(
    String matrixToken,
    String productId, {
    String? note,
  }) async {
    if (matrixToken.isEmpty || productId.isEmpty) return false;
    try {
      final res = await http.post(
        Uri.parse('$baseUrl/api/shop/order'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $matrixToken',
        },
        body: jsonEncode({
          'product_id': productId,
          'note': ?note,
        }),
      );
      return res.statusCode == 201;
    } catch (_) {
      return false;
    }
  }

  /// Erkennt den Shop eines Users über seine **Matrix-Identität** — das
  /// Backend matcht `sellers.matrix_user_id` (Weg über den Seller-
  /// Onboarding-Link „Shop mit Identität verbinden"). Null = kein
  /// registrierter Händler (oder Slug nicht auflösbar).
  static Future<ShopSeller?> resolveUserShop(String matrixUserId) async {
    if (matrixUserId.isEmpty || !matrixUserId.startsWith('@')) return null;
    try {
      final res = await http.get(
        Uri.parse(
          '$baseUrl/api/shop-resolve?m=${Uri.encodeComponent(matrixUserId)}',
        ),
      );
      if (res.statusCode != 200) return null;
      final d = jsonDecode(res.body);
      if (d is! Map || d['isSeller'] != true) return null;
      final slug = d['slug']?.toString() ?? '';
      if (slug.isEmpty) return null;
      return ShopSeller(
        slug: slug,
        shopName: d['shop_name']?.toString() ?? 'WWFP',
        city: d['city']?.toString(),
        productCount: (d['productCount'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }

  /// Ermittelt, welcher Shop zum Raum gehört: Kandidaten (aktueller User +
  /// Room-Creator) werden primär über ihre **Matrix-Identität** gegen das
  /// Backend gematcht (`/api/shop-resolve`); ohne Treffer gilt der Default
  /// (WWFP-Hauptshop).
  static Future<ShopSeller> resolveRoomShop({
    required List<String> candidateUserIds,
  }) async {
    for (final id in candidateUserIds) {
      if (id.isEmpty) continue;
      final seller = await resolveUserShop(id);
      if (seller != null && seller.productCount > 0) return seller;
    }
    final sellers = await getSellers();
    for (final id in candidateUserIds) {
      final localpart = _localpart(id);
      for (final s in sellers) {
        if (s.slug == localpart && s.productCount > 0) return s;
      }
    }
    return sellers.firstWhere(
      (s) => s.slug == defaultShopSlug,
      orElse: () => const ShopSeller(
        slug: defaultShopSlug,
        shopName: 'WWFP',
        productCount: 0,
      ),
    );
  }

  /// Baut die Markdown-Nachricht für den Katalog.
  static String buildCatalogMarkdown({
    required String slug,
    required String shopName,
    required List<ShopProduct> products,
  }) {
    final buffer = StringBuffer();
    buffer.writeln('🛍️ **$shopName — Katalog**');
    buffer.writeln();
    if (products.isEmpty) {
      buffer.writeln('Aktuell keine verfügbaren Artikel.');
      buffer.writeln();
    } else {
      for (final p in products) {
        buffer.writeln('**${p.title}** — ${formatPrice(p.priceCents, p.currency)}');
        if (p.description.trim().isNotEmpty) {
          buffer.writeln(_clip(p.description));
        }
        buffer.writeln(shopWebUrl(slug));
        buffer.writeln();
      }
    }
    return buffer.toString().trim();
  }

  static String formatPrice(int cents, String currency) {
    final value = (cents / 100).toStringAsFixed(2).replaceAll('.', ',');
    final symbol = currency == 'EUR' ? '€' : ' $currency';
    return '$value$symbol';
  }

  static String _clip(String s) {
    final t = s.trim();
    if (t.length <= 160) return t;
    return '${t.substring(0, 157)}…';
  }

  static String _localpart(String userId) {
    if (!userId.startsWith('@')) return userId;
    final colon = userId.indexOf(':');
    if (colon < 1) return userId;
    return userId.substring(1, colon);
  }
}

class ShopSeller {
  final String slug;
  final String shopName;
  final String? city;
  final int productCount;

  const ShopSeller({
    required this.slug,
    required this.shopName,
    required this.productCount,
    this.city,
  });

  factory ShopSeller.fromJson(Map<String, dynamic> j) => ShopSeller(
        slug: j['slug']?.toString() ?? '',
        shopName: j['shop_name']?.toString() ?? '',
        city: j['city']?.toString(),
        productCount: (j['product_count'] as num?)?.toInt() ?? 0,
      );
}

class ShopProduct {
  final String id;
  final String title;
  final String description;
  final int priceCents;
  final String currency;
  final bool isActive;
  final bool isSoldOut;
  final String? image;
  final String? category;
  final String? status;

  const ShopProduct({
    required this.id,
    required this.title,
    required this.description,
    required this.priceCents,
    required this.currency,
    required this.isActive,
    required this.isSoldOut,
    this.image,
    this.category,
    this.status,
  });

  factory ShopProduct.fromJson(Map<String, dynamic> j) => ShopProduct(
        id: j['id']?.toString() ?? '',
        title: j['title']?.toString() ?? '',
        description: j['description']?.toString() ?? '',
        priceCents: (j['price_cents'] as num?)?.toInt() ?? 0,
        currency: j['currency']?.toString() ?? 'EUR',
        isActive: j['active'] != false && j['isActive'] != false,
        isSoldOut: j['sold_out'] == true,
        image: _firstImageUrl(j),
        category: j['category']?.toString(),
        status: j['status']?.toString(),
      );

  /// Nimmt das erste Bild (Liste oder Einzel-URL) und macht daraus eine
  /// absolute URL (Backend liefert oft relative `/uploads/<seller>/<file>`-Pfade).
  static String? _firstImageUrl(Map<String, dynamic> j) {
    String? f;
    final list = j['images'];
    if (list is List && list.isNotEmpty) f = list.first?.toString();
    f ??= j['image']?.toString();
    if (f == null || f.isEmpty) return null;
    if (f.startsWith('http')) return f;
    return f.startsWith('/')
        ? '${ShopApi.baseUrl}$f'
        : '${ShopApi.baseUrl}/uploads/$f';
  }

  Map<String, dynamic> toEventPayload() => {
        'product_id': id,
        'title': title,
        'description': description,
        'price_cents': priceCents,
        'currency': currency,
        if (image != null) 'image': image,
        if (category != null) 'category': category,
      };
}

/// Stufe 2 „Produktkarten im Chat“: ein Verkäufer kann einen Artikel als
/// Karte in den Raum posten (Custom-Event-Feld **plus** m.text-Fallback,
/// damit andere Clients immer etwas Sinnvolles sehen). „Anfragen“ öffnet
/// eine Nachricht an den Verkäufer + legt eine order in der Shop-DB an.
class ProductCard {
  /// Custom-Event-Schlüssel im Message-Content (m.text bleibt msgtype).
  static const eventKey = 'm.com.wwfp.shop_product';

  static Map<String, dynamic> contentFor(
    ShopProduct p, {
    required String shopName,
    required String senderMxid,
  }) {
    final cardUrl = 'https://chat.wwfp.global/shop-card/'
        '${Uri.encodeComponent(senderMxid)}';
    return {
      'msgtype': 'm.text',
      'body':
          '🛍️ $shopName — ${p.title} — ${ShopApi.formatPrice(p.priceCents, p.currency)}\n'
          'Im Chat anfragen oder laden besuchen: $cardUrl',
      ProductCard.eventKey: p.toEventPayload(),
      'shop_name': shopName,
      'card_url': cardUrl,
    };
  }

  static String? dataFromEvent(dynamic content) {
    if (content is! Map) return null;
    final d = content[eventKey];
    return d is Map && d['title'] != null ? d['title'].toString() : null;
  }
}
