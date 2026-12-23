// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/utils/shop_api.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

/// Stufe 2 „Shop im Chat": Verkäufer-Verwaltungsansicht — eigene Artikel mit
/// Status, „Neuer Artikel" mit Kamera/Galerie-Upload (max. 5 Bilder à 2 MB,
/// Backend prüft und hält alles pending bis zur Freigabe).
class MyShopPage extends StatefulWidget {
  const MyShopPage({super.key});

  @override
  State<MyShopPage> createState() => _MyShopPageState();
}

class _MyShopPageState extends State<MyShopPage> {
  bool _loading = true;
  String? _error;
  String? _shopName;
  List<ShopProduct> _products = const [];

  @override
  void initState() {
    super.initState();
    // ignore: discarded_futures
    _reload();
  }

  String? get _token => Matrix.of(context).client.accessToken;

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final token = _token ?? '';
    final shopName = (await ShopApi.resolveUserShop(
      Matrix.of(context).client.userID ?? '',
    ))
        ?.shopName;
    final products = await ShopApi.getMyShop(token);
    if (!mounted) return;
    setState(() {
      _shopName = shopName;
      _products = products;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_shopName == null ? 'Mein Shop' : 'Mein Shop · $_shopName'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newProduct,
        icon: const Icon(Icons.add_a_photo_outlined),
        label: const Text('Neuer Artikel'),
      ),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : (_error != null)
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'Shop konnte nicht geladen werden:\n$_error',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : (_products.isEmpty)
                    ? ListView(
                        children: const [
                          Padding(
                            padding: EdgeInsets.all(32),
                            child: Text(
                              'Noch keine Artikel.\n\nTippe unten auf „Neuer Artikel" — mach ein Foto, gib Name und Preis ein. Der Artikel wird von WWFP geprüft und dann freigegeben.',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      )
                    : ListView.separated(
                        itemCount: _products.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, i) =>
                            _productRow(context, _products[i]),
                      ),
      ),
    );
  }

  Widget _productRow(BuildContext context, ShopProduct p) {
    final theme = Theme.of(context);
    final status = p.status ?? 'approved';
    var chipColor = theme.colorScheme.primaryContainer;
    var chipText = 'freigegeben';
    var chipFg = theme.colorScheme.onPrimaryContainer;
    if (status == 'pending') {
      chipColor = Colors.orange.shade100;
      chipText = 'wartet auf Freigabe';
      chipFg = Colors.orange.shade900;
    } else if (status == 'rejected') {
      chipColor = Colors.red.shade100;
      chipText = 'abgelehnt';
      chipFg = Colors.red.shade900;
    }
    return ListTile(
      leading: p.image != null
          ? ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.network(
                p.image!,
                width: 48,
                height: 48,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const Icon(Icons.storefront),
              ),
            )
          : const Icon(Icons.storefront, size: 40),
      title: Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Row(
        children: [
          Text(ShopApi.formatPrice(p.priceCents, p.currency)),
          const SizedBox(width: 8),
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: chipColor,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                chipText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: chipFg),
              ),
            ),
          ),
        ],
      ),
      onTap: () async {
        final changed = await _productForm(p);
        if (changed) await _reload();
      },
    );
  }

  Future<void> _newProduct() async {
    final created = await _productForm(null);
    if (created) await _reload();
  }

  /// Formular für Neu/Edit — Upload via POST/PATCH; Inhalte-Edit setzt den
  /// Artikel zurück auf pending (Review-Zwang des Backends).
  Future<bool> _productForm(ShopProduct? existing) async {
    final theme = Theme.of(context);
    final title = TextEditingController(text: existing?.title ?? '');
    final price = TextEditingController(
      text: existing == null
          ? ''
          : (existing.priceCents / 100).toString().replaceAll('.', ','),
    );
    final description =
        TextEditingController(text: existing?.description ?? '');
    final picked = <XFile>[];
    final ok = await showDialog<bool>(
          context: context,
          builder: (context) => StatefulBuilder(
            builder: (context, setSheetState) => AlertDialog(
              title:
                  Text(existing == null ? 'Neuer Artikel' : 'Artikel bearbeiten'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: .start,
                  children: [
                    TextField(
                      controller: title,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        labelText: 'Name',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: price,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        labelText: 'Preis in €',
                        hintText: 'z. B. 7,50',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: description,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        labelText: 'Beschreibung',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () async {
                            final f = await ImagePicker().pickImage(
                              source: ImageSource.camera,
                              imageQuality: 80,
                              maxWidth: 1200,
                            );
                            if (f != null) setSheetState(() => picked.add(f));
                          },
                          icon: const Icon(Icons.photo_camera_outlined),
                          label: const Text('Foto'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final f = await ImagePicker().pickImage(
                              source: ImageSource.gallery,
                              imageQuality: 80,
                              maxWidth: 1200,
                            );
                            if (f != null) setSheetState(() => picked.add(f));
                          },
                          icon: const Icon(Icons.photo_outlined),
                          label: const Text('Galerie'),
                        ),
                      ],
                    ),
                    if (picked.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          '${picked.length} Bild(er) dabei',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    if (existing != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          'Achtung: Änderungen am Inhalt bringen den Artikel zurück in die Prüfschlange (pending).',
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: theme.colorScheme.primary),
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Abbrechen'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child:
                      Text(existing == null ? 'Einreichen' : 'Speichern'),
                ),
              ],
            ),
          ),
        ) ??
        false;
    if (!ok) return false;
    final name = title.text.trim();
    final priceCents =
        (double.tryParse(price.text.replaceAll(',', '.')) ?? 0) * 100;
    if (name.length < 2) {
      if (!mounted) return false;
      // ignore: unawaited_futures
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Bitte einen Namen (min. 2 Zeichen) angeben.')),
      );
      return false;
    }
    if (priceCents < 50) {
      if (!mounted) return false;
      // ignore: unawaited_futures
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Preis muss mindestens 0,50 € sein.')),
      );
      return false;
    }
    final images = <String>[];
    for (final f in picked.take(5)) {
      final file = File(f.path);
      if (await file.length() > 2 * 1024 * 1024) continue;
      final ext = (f.name.split('.').last.toLowerCase());
      final mime = switch (ext) {
        'png' => 'image/png',
        'webp' => 'image/webp',
        'gif' => 'image/gif',
        _ => 'image/jpeg',
      };
      images.add('data:$mime;base64,${base64Encode(await file.readAsBytes())}');
    }
    final token = _token ?? '';
    final body = {
      'title': name,
      'description': description.text.trim(),
      'price_cents': priceCents.round(),
      if (existing == null) 'category': 'Sonstiges',
    };
    if (existing == null) {
      // create: Bilder im Selben Ruf mitschicken (Status startet pending).
      final created =
          await ShopApi.createProduct(token, {...body, 'images': images});
      if (!mounted) return false;
      // ignore: unawaited_futures
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            created
                ? 'Artikel eingereicht — wartet auf die WWFP-Freigabe ✓'
                : 'Einreichen fehlgeschlagen. Ist dein Shop schon freigegeben?',
          ),
        ),
      );
      return created;
    }
    final upd = await ShopApi.updateProduct(token, existing.id, {
      ...body,
      if (images.isNotEmpty) 'images': images,
    });
    if (!mounted) return false;
    // ignore: unawaited_futures
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(upd
            ? 'Gespeichert — Artikel ist wieder in der Prüfschlange.'
            : 'Speichern fehlgeschlagen.'),
      ),
    );
    return upd;
  }
}
