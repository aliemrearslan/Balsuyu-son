import 'dart:io' show Platform;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';
import 'main.dart' show BildirimYoneticisi, normalizePlaka;

bool _fcmHazir = false;
String _sonFcmKonuImza = '';

String _plakaKonuTemizle(String plaka) {
  final norm = normalizePlaka(plaka).replaceAll(RegExp(r'[^A-Z0-9_-]'), '');
  return norm.isEmpty ? '' : 'balsuyu_plaka_$norm';
}

@pragma('vm:entry-point')
Future<void> balsuyuFcmArkaPlanHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
    // Notification payload varsa Android / Google Play Services bunu zaten
    // uygulama kapalıyken otomatik gösterir. Sadece data-only gelirse yerel göster.
    if (message.notification == null && message.data.isNotEmpty) {
      await BildirimYoneticisi.baslat(izinIste: false);
      final baslik =
          (message.data['baslik'] ?? '📢 Balsuyu MTAL Bildirim').toString();
      final icerik = (message.data['icerik'] ?? '').toString();
      final acil = message.data['acil'] == 'true';
      if (icerik.isNotEmpty) {
        await BildirimYoneticisi.anlikBildirimGoster(
          9100 + (DateTime.now().millisecondsSinceEpoch % 500),
          baslik,
          icerik,
          acil: acil,
        );
      }
    }
  } catch (_) {}
}

Future<void> fcmServisiniBaslat() async {
  if (kIsWeb) return;
  try {
    if (!Platform.isAndroid) return;
    if (!_fcmHazir) {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(balsuyuFcmArkaPlanHandler);
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      await messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );

      FirebaseMessaging.onMessage.listen((RemoteMessage message) async {
        try {
          final baslik = (message.notification?.title ??
                  message.data['baslik'] ??
                  '📢 Balsuyu MTAL')
              .toString();
          final icerik = (message.notification?.body ??
                  message.data['icerik'] ??
                  '')
              .toString();
          final acil = message.data['acil'] == 'true';
          if (message.data['tur'] == 'duyuru' &&
              (message.data['imza'] ?? '').toString().isNotEmpty) {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString(
              'balsuyu_son_duyuru_imza',
              message.data['imza'].toString(),
            );
          }
          if (icerik.isNotEmpty) {
            await BildirimYoneticisi.anlikBildirimGoster(
              9200 + (DateTime.now().millisecondsSinceEpoch % 500),
              baslik,
              icerik,
              acil: acil,
            );
          }
        } catch (_) {}
      });

      await messaging.subscribeToTopic('balsuyu_tum');
      _fcmHazir = true;

      // Daha önce giriş yapılmış rol/plaka varsa abonelikleri tazele
      final prefs = await SharedPreferences.getInstance();
      final kayitliRol = (prefs.getString('balsuyu_aktif_rol') ?? '').trim();
      final kayitliPlaka = (prefs.getString('balsuyu_ogr_plaka') ?? '').trim();
      if (kayitliRol.isNotEmpty) {
        await fcmKonulariniGuncelle(rol: kayitliRol, plaka: kayitliPlaka);
      }
    }
  } catch (_) {}
}

Future<void> fcmKonulariniGuncelle({
  required String rol,
  String plaka = '',
}) async {
  if (kIsWeb) return;
  try {
    if (!Platform.isAndroid) return;
    if (!_fcmHazir) {
      await fcmServisiniBaslat();
    }
    if (!_fcmHazir) return;

    final yeniPlakaKonu = _plakaKonuTemizle(plaka);
    final yeniImza = '$rol|$yeniPlakaKonu';
    if (_sonFcmKonuImza == yeniImza) return;

    final messaging = FirebaseMessaging.instance;
    final prefs = await SharedPreferences.getInstance();

    await messaging.subscribeToTopic('balsuyu_tum');

    const tumRoller = ['ogrenci', 'veli', 'sofor', 'ogretmen'];
    for (final r in tumRoller) {
      if (r == rol) {
        await messaging.subscribeToTopic('balsuyu_$r');
      } else {
        await messaging.unsubscribeFromTopic('balsuyu_$r');
      }
    }

    final eskiPlakaKonu =
        (prefs.getString('balsuyu_fcm_son_plaka_konu') ?? '').trim();
    if (eskiPlakaKonu.isNotEmpty && eskiPlakaKonu != yeniPlakaKonu) {
      await messaging.unsubscribeFromTopic(eskiPlakaKonu);
    }
    if (yeniPlakaKonu.isNotEmpty) {
      await messaging.subscribeToTopic(yeniPlakaKonu);
      await prefs.setString('balsuyu_fcm_son_plaka_konu', yeniPlakaKonu);
    }
    _sonFcmKonuImza = yeniImza;
  } catch (_) {}
}

Future<void> fcmCikisTemizle({String rol = ''}) async {
  _sonFcmKonuImza = '';
  if (kIsWeb || !_fcmHazir) return;
  try {
    if (!Platform.isAndroid) return;
    final messaging = FirebaseMessaging.instance;
    final prefs = await SharedPreferences.getInstance();
    if (rol.isNotEmpty) {
      await messaging.unsubscribeFromTopic('balsuyu_$rol');
    }
    final eskiPlakaKonu =
        (prefs.getString('balsuyu_fcm_son_plaka_konu') ?? '').trim();
    if (eskiPlakaKonu.isNotEmpty) {
      await messaging.unsubscribeFromTopic(eskiPlakaKonu);
      await prefs.remove('balsuyu_fcm_son_plaka_konu');
    }
  } catch (_) {}
}
