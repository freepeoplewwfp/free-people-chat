// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/new_private_chat/qr_scanner_modal.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// "Gerät verbinden" (Weg B): verbindet die Web-Sitzung mit dieser App.
///
/// Die Web-Anmeldeseite zeigt einen QR-Code, der `WWFP-PAIR:<token>` kodiert.
/// Die App scannt (oder nimmt manuell) den Code und bestätigt mit
/// `POST {base}/api/pair/confirm {pairToken, user_id, password}`. Das Backend
/// legt dafür ein eigenes Matrix-Gerät für das Web an; die Web-Seite holt die
/// Credentials danach EINMAL ab. Token ist 5 min gültig und einmalig.
///
/// Hinweis: Der sichtbare Text ist bewusst Deutsch hartkodiert (v1). Für
/// vollständige i18n später in die .arb-Dateien + `l10n`-Regeneration auslagern.
class DeviceConnect extends StatefulWidget {
  const DeviceConnect({super.key});

  @override
  State<DeviceConnect> createState() => _DeviceConnectState();
}

class _DeviceConnectState extends State<DeviceConnect> {
  static const _baseUrlPref = 'pairBaseUrl';
  static const _defaultBaseUrl = 'https://web.wwfp.global';
  static const _passwordKey = 'matrixPassword';
  static const _secureStorage = FlutterSecureStorage();

  final _codeController = TextEditingController();
  final _baseUrlController = TextEditingController();
  String? _status;
  String _statusKind = 'info'; // 'info' | 'ok' | 'error'
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    _baseUrlController.text = prefs.getString(_baseUrlPref) ?? _defaultBaseUrl;
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _saveBaseUrl() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_baseUrlPref, _baseUrlController.text.trim());
  }

  /// Akzeptiert `WWFP-PAIR:XXXX` (QR-Payload) oder einen bloßen Code `XXXX`.
  String? _extractToken(String? raw) {
    var t = raw?.trim() ?? '';
    if (t.isEmpty) return null;
    const prefix = 'WWFP-PAIR:';
    if (t.startsWith(prefix)) {
      t = t.substring(prefix.length).trim();
    }
    return t.isEmpty ? null : t;
  }

  Future<void> _scan() async {
    await _saveBaseUrl();
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) =>
            QrScannerModal(onScan: _onCodeObtained),
      ),
    );
  }

  void _onCodeObtained(String? data) {
    if (!mounted) return;
    final token = _extractToken(data);
    if (token == null) {
      setState(() {
        _status = 'Kein gültiger Code gelesen.';
        _statusKind = 'error';
      });
      return;
    }
    _confirm(token);
  }

  void _onManual() {
    final token = _extractToken(_codeController.text);
    if (token == null) {
      setState(() {
        _status = 'Bitte einen Code eingeben.';
        _statusKind = 'error';
      });
      return;
    }
    _confirm(token);
  }

  Future<void> _confirm(String token) async {
    final client = Matrix.of(context).client;
    final l10n = L10n.of(context);
    final consent = await showOkCancelAlertDialog(
      context: context,
      title: 'Free People Web verbinden?',
      message: 'User: ${client.userID}\nCode: $token\n\n'
          'Nach dem Verbinden die Web-Seite aktualisieren – sie läuft '
          'automatisch ein (5-Minuten-Fenster).',
      okLabel: l10n.ok,
      cancelLabel: l10n.cancel,
    );
    if (consent != OkCancelResult.ok) return;
    if (!mounted) return;
    await _post(token, client.userID);
  }

  Future<void> _post(String token, String? userId) async {
    var base = _baseUrlController.text.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty) base = _defaultBaseUrl;
    final password = await _secureStorage.read(key: _passwordKey);
    setState(() {
      _busy = true;
      _status = 'Verbinde…';
      _statusKind = 'info';
    });
    try {
      final res = await http.post(
        Uri.parse('$base/api/pair/confirm'),
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({
          'pairToken': token,
          'user_id': userId,
          'password': password ?? '',
        }),
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _applyStatus(res.statusCode, res.body);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = 'Netzwerkfehler: $e';
        _statusKind = 'error';
      });
    }
  }

  void _applyStatus(int code, String body) {
    if (code == 200) {
      var ok = true;
      try {
        final decoded = jsonDecode(body);
        if (decoded is Map) {
          ok = decoded['ok'] == true;
        }
      } catch (_) {
        ok = false;
      }
      _statusKind = ok ? 'ok' : 'error';
      _status = ok
          ? 'Web verbunden ✓ – jetzt die Web-Seite aktualisieren.'
          : 'Unerwartete Antwort: $body';
      return;
    }
    _statusKind = 'error';
    switch (code) {
      case 401:
        _status =
            'Passwort fehlt (401). Bitte einmal im App ab- und neu anmelden '
                '(Code eingegeben), dann hier erneut verbinden.';
      case 404:
        _status = 'Code abgelaufen (404) – neuen QR von der Web-Seite holen.';
      case 429:
        _status = 'Zu viele Versuche (429) – kurz warten.';
      default:
        _status = 'Fehler HTTP $code: $body';
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    _baseUrlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Gerät verbinden')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Verbinde deine Web-Sitzung mit der App. Scanne den QR-Code von '
            'der Web-Anmeldeseite oder gib den Code manuell ein. Die '
            'Web-Sitzung läuft danach automatisch in dein Konto ein.',
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            icon: const Icon(Icons.qr_code_scanner_outlined),
            label: const Text('QR scannen'),
            onPressed: _busy ? null : _scan,
          ),
          const SizedBox(height: 16),
          const Text('Oder Code eingeben:'),
          const SizedBox(height: 8),
          TextField(
            controller: _codeController,
            decoration: const InputDecoration(
              hintText: 'XXXX-XXXX-XXXX',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          ElevatedButton.icon(
            icon: const Icon(Icons.link_outlined),
            label: const Text('Verbinden'),
            onPressed: _busy ? null : _onManual,
          ),
          const SizedBox(height: 24),
          const Text('Backend-URL (Test/Produktiv):'),
          const SizedBox(height: 8),
          TextField(
            controller: _baseUrlController,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              hintText: 'https://web.wwfp.global',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 24),
          if (_status != null)
            Text(
              _status!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: _statusKind == 'ok'
                    ? Colors.green
                    : (_statusKind == 'error' ? Colors.red : null),
                fontWeight: FontWeight.w600,
              ),
            ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
        ],
      ),
    );
  }
}
