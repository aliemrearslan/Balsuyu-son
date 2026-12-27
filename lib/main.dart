import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;
import 'package:url_launcher/url_launcher.dart';
import 'arka_plan_servis.dart';
import 'fcm_servis.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await BildirimYoneticisi.baslat();
  await fcmServisiniBaslat();
  await arkaPlanBildirimServisiniBaslat();
  runApp(const BalsuyuServisApp());
}

class BildirimYoneticisi {
  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static bool _hazir = false;

  static Future<void> baslat({bool izinIste = true}) async {
    if (kIsWeb) return;
    try {
      final androidImpl = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (!_hazir) {
        tz_data.initializeTimeZones();
        tz.setLocalLocation(tz.getLocation('Europe/Istanbul'));
        const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
        const initSettings = InitializationSettings(android: androidInit);
        await _plugin.initialize(initSettings);
        await androidImpl?.createNotificationChannel(
          const AndroidNotificationChannel(
            'balsuyu_duyuru',
            'Balsuyu Duyuru ve Bildirimler',
            description: 'Balsuyu MTAL anlık duyuru ve servis bildirimleri',
            importance: Importance.max,
            playSound: true,
            enableVibration: true,
          ),
        );
        await androidImpl?.createNotificationChannel(
          const AndroidNotificationChannel(
            'balsuyu_acil',
            'Balsuyu Acil Duyurular',
            description: 'Balsuyu MTAL acil durum ve hareket onay bildirimleri',
            importance: Importance.max,
            playSound: true,
            enableVibration: true,
          ),
        );
        await androidImpl?.createNotificationChannel(
          const AndroidNotificationChannel(
            'balsuyu_hatirlatma',
            'Servis Saat Hatırlatmaları',
            description: 'Sabah ve akşam servis biniş/iniş hatırlatmaları',
            importance: Importance.max,
            playSound: true,
            enableVibration: true,
          ),
        );
        _hazir = true;
      }
      if (izinIste) {
        await androidImpl?.requestNotificationsPermission();
        await androidImpl?.requestExactAlarmsPermission();
      }
    } catch (_) {}
  }

  static Future<int> bekleyenBildirimSayisi() async {
    if (kIsWeb || !_hazir) return 0;
    try {
      final list = await _plugin.pendingNotificationRequests();
      return list.length;
    } catch (_) {
      return 0;
    }
  }

  static Future<void> anlikBildirimGoster(
    int id,
    String baslik,
    String icerik, {
    bool acil = false,
  }) async {
    if (kIsWeb || !_hazir) return;
    try {
      final androidDetay = AndroidNotificationDetails(
        acil ? 'balsuyu_acil' : 'balsuyu_duyuru',
        acil ? 'Balsuyu Acil Duyurular' : 'Balsuyu Duyuru ve Bildirimler',
        channelDescription: 'Balsuyu MTAL servis duyuru ve hatırlatmaları',
        importance: Importance.max,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
      );
      await _plugin.show(
        id,
        baslik,
        icerik,
        NotificationDetails(android: androidDetay),
      );
    } catch (_) {}
  }

  static Future<void> duyuruKontrolEtVeBildir(
    Map<String, dynamic>? duyuru,
  ) async {
    if (kIsWeb || !_hazir || duyuru == null) return;
    final metin = (duyuru['metin'] ?? '').toString().trim();
    if (metin.isEmpty) return;
    final dId = (duyuru['id'] ?? '').toString().trim();
    final imza =
        '${dId.isNotEmpty ? '$dId|' : ''}${duyuru['tarih'] ?? ''}|${duyuru['saat'] ?? ''}|$metin';
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString('balsuyu_son_duyuru_imza') == imza) return;
    await prefs.setString('balsuyu_son_duyuru_imza', imza);
    final acilMi = duyuru['onem'] == 'acil';
    final hedef = (duyuru['hedef'] ?? 'TUM').toString().trim();
    final tumMu = hedef.isEmpty || hedef.toUpperCase() == 'TUM';
    final baslik = tumMu
        ? (acilMi ? '🚨 ACİL DUYURU — Balsuyu MTAL' : '📢 Balsuyu MTAL Duyuru')
        : (acilMi
            ? '🚨 ACİL DUYURU ($hedef)'
            : '📢 Servis Duyurusu ($hedef)');
    await anlikBildirimGoster(
      9001,
      baslik,
      metin,
      acil: acilMi,
    );
  }

  static Future<void> soforUyariKontrolEtVeBildir(
    String plaka,
    Map<String, String> srvDurum,
  ) async {
    if (kIsWeb || !_hazir) return;
    final uyari = (srvDurum['soforUyarisi'] ?? '').trim();
    if (uyari.isEmpty) return;
    final saat = (srvDurum['soforUyariSaati'] ?? '').trim();
    final imza = '$plaka|$saat|$uyari';
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString('balsuyu_son_sofor_uyari_imza') == imza) return;
    await prefs.setString('balsuyu_son_sofor_uyari_imza', imza);
    final arizaMi = (srvDurum['soforUyariTuru'] ?? '') == 'ARIZA';
    await anlikBildirimGoster(
      9002,
      arizaMi ? '🔧 Servis Arıza ($plaka)' : '⚠️ Servis Gecikme ($plaka)',
      uyari,
      acil: arizaMi,
    );
  }

  static Future<void> hareketOnayiKontrolEtVeBildir(
    String plaka,
    Map<String, String> srvDurum,
  ) async {
    if (kIsWeb || !_hazir) return;
    final onay = (srvDurum['aksamHareket'] ?? '').trim();
    if (onay.isEmpty) return;
    final tr = DateTime.now().toUtc().add(const Duration(hours: 3));
    final gunKey = '${tr.year}-${tr.month}-${tr.day}';
    final imza = '$gunKey|$plaka|$onay';
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString('balsuyu_son_hareket_onay_imza') == imza) return;
    await prefs.setString('balsuyu_son_hareket_onay_imza', imza);
    await anlikBildirimGoster(
      9003,
      '✅ HAREKET ONAYI VERİLDİ ($plaka)',
      'Nöbetçi öğretmen QR okutarak hareket onayını verdi ($onay). Güvenle hareket edebilirsiniz.',
      acil: true,
    );
  }

  static Future<void> soforSayimKontrolEtVeBildir(
    Map<String, Map<String, String>> servisDurumlari,
  ) async {
    if (kIsWeb || !_hazir) return;
    final tr = DateTime.now().toUtc().add(const Duration(hours: 3));
    final gunKey = '${tr.year}-${tr.month}-${tr.day}';
    final prefs = await SharedPreferences.getInstance();
    for (final entry in servisDurumlari.entries) {
      final plaka = entry.key;
      final sd = entry.value;
      final sayimSaat = (sd['soforSayimSaat'] ?? '').trim();
      final hareket = (sd['aksamHareket'] ?? '').trim();
      if (sayimSaat.isEmpty || hareket.isNotEmpty) continue;
      final notStr = (sd['soforSayimNot'] ?? '').trim();
      final imza = '$gunKey|$plaka|$sayimSaat';
      final key = 'balsuyu_sayim_bildirim_$plaka';
      if (prefs.getString(key) == imza) continue;
      await prefs.setString(key, imza);
      await anlikBildirimGoster(
        9010 + (plaka.hashCode.abs() % 50),
        '✋ Şoför Sayımı Tamamladı ($plaka)',
        '${notStr.isNotEmpty ? notStr : 'Fiziksel sayım tamamlandı'} ($sayimSaat) — QR okutup hareket onayı bekleniyor.',
        acil: true,
      );
    }
  }

  static tz.TZDateTime _siradakiHaftaGunu(int weekday, int saat, int dakika) {
    final simdi = tz.TZDateTime.now(tz.local);
    var hedef = tz.TZDateTime(
      tz.local,
      simdi.year,
      simdi.month,
      simdi.day,
      saat,
      dakika,
    );
    while (hedef.weekday != weekday || !hedef.isAfter(simdi)) {
      hedef = hedef.add(const Duration(days: 1));
    }
    return hedef;
  }

  static Future<void> _haftalikPlanla(
    int id,
    int weekday,
    String saatStr,
    int varsayilanSaat,
    int varsayilanDak,
    String baslik,
    String icerik,
  ) async {
    final topDak =
        saatMetniDakikaya(saatStr, varsayilanSaat * 60 + varsayilanDak);
    final h = topDak ~/ 60;
    final m = topDak % 60;
    final hedef = _siradakiHaftaGunu(weekday, h, m);
    const detay = NotificationDetails(
      android: AndroidNotificationDetails(
        'balsuyu_hatirlatma',
        'Servis Saat Hatırlatmaları',
        channelDescription: 'Sabah ve akşam servis biniş/iniş hatırlatmaları',
        importance: Importance.max,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
        visibility: NotificationVisibility.public,
        category: AndroidNotificationCategory.alarm,
      ),
    );
    final modlar = <AndroidScheduleMode>[
      AndroidScheduleMode.alarmClock,
      AndroidScheduleMode.exactAllowWhileIdle,
      AndroidScheduleMode.inexactAllowWhileIdle,
    ];
    for (final mod in modlar) {
      try {
        await _plugin.zonedSchedule(
          id,
          baslik,
          icerik,
          hedef,
          detay,
          androidScheduleMode: mod,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
          matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
        );
        return;
      } catch (_) {}
    }
  }

  static Future<void> ogrenciBildirimleriniPlanla(
    Map<String, dynamic> saatAyarlari, {
    bool zorla = false,
  }) async {
    if (kIsWeb || !_hazir) return;
    final bSabah = (saatAyarlari['bildirimSabah'] ?? '07:00').toString();
    final bPzt = (saatAyarlari['bildirimPztAksam'] ?? '17:00').toString();
    final bSali = (saatAyarlari['bildirimSaliAksam'] ?? '16:00').toString();
    final bDiger = (saatAyarlari['bildirimDigerAksam'] ?? '15:20').toString();
    final bInis = (saatAyarlari['bildirimAksamInis'] ?? '18:00').toString();

    final imza = 'v2|$bSabah|$bPzt|$bSali|$bDiger|$bInis';
    final prefs = await SharedPreferences.getInstance();
    if (!zorla && prefs.getString('balsuyu_ogr_bildirim_imza') == imza) {
      final mevcut = await _plugin.pendingNotificationRequests();
      final ogrAlarmSayisi =
          mevcut.where((r) => r.id >= 101 && r.id <= 125).length;
      if (ogrAlarmSayisi >= 15) return;
    }

    await ogrenciBildirimIptal(temizleImza: false);

    // 1. Sabah 07:00 — Pazartesi..Cuma
    for (int gun = DateTime.monday; gun <= DateTime.friday; gun++) {
      await _haftalikPlanla(
        100 + gun,
        gun,
        bSabah,
        7,
        0,
        '🚌 Sabah Servis Doğrulaması',
        'Serviste olduğunuzu doğrulamanız gerekmektedir. Lütfen uygulamadan Bindim butonuna basınız.',
      );
    }

    // 2. Akşam Biniş — Pzt 17:00, Salı 16:00, Çar-Per-Cum 15:20
    await _haftalikPlanla(
      111,
      DateTime.monday,
      bPzt,
      17,
      0,
      '🚌 Akşam Servis Doğrulaması',
      'Akşam servisinde olduğunuzu doğrulamanız gerekmektedir. Lütfen Bindim butonuna basınız.',
    );
    await _haftalikPlanla(
      112,
      DateTime.tuesday,
      bSali,
      16,
      0,
      '🚌 Akşam Servis Doğrulaması',
      'Akşam servisinde olduğunuzu doğrulamanız gerekmektedir. Lütfen Bindim butonuna basınız.',
    );
    for (int gun = DateTime.wednesday; gun <= DateTime.friday; gun++) {
      await _haftalikPlanla(
        110 + gun,
        gun,
        bDiger,
        15,
        20,
        '🚌 Akşam Servis Doğrulaması',
        'Akşam servisinde olduğunuzu doğrulamanız gerekmektedir. Lütfen Bindim butonuna basınız.',
      );
    }

    // 3. Akşam İniş — 18:00 Pazartesi..Cuma
    for (int gun = DateTime.monday; gun <= DateTime.friday; gun++) {
      await _haftalikPlanla(
        120 + gun,
        gun,
        bInis,
        18,
        0,
        '🏠 Servisten İndiniz mi?',
        'Servisten indiniz mi? Köy durağınızda indiyseniz lütfen İndim butonuna basarak onaylayınız.',
      );
    }

    await prefs.setString('balsuyu_ogr_bildirim_imza', imza);
  }

  static Future<void> ogrenciBildirimIptal({bool temizleImza = true}) async {
    if (kIsWeb || !_hazir) return;
    for (int gun = 1; gun <= 5; gun++) {
      try {
        await _plugin.cancel(100 + gun);
        await _plugin.cancel(110 + gun);
        await _plugin.cancel(120 + gun);
      } catch (_) {}
    }
    if (temizleImza) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('balsuyu_ogr_bildirim_imza');
    }
  }

  static Future<void> nobetciBildiriminiPlanla(
    String nobetGunu,
    Map<String, dynamic> saatAyarlari,
  ) async {
    if (kIsWeb || !_hazir) return;
    final bNobet = (saatAyarlari['bildirimNobetci'] ?? '07:00').toString();
    final okulSaat = (saatAyarlari['sabahInisBas'] ?? '07:30').toString();
    final gunKucuk = nobetGunu.toLowerCase();

    final List<int> gunler = [];
    if (gunKucuk.contains('pazartesi')) gunler.add(DateTime.monday);
    if (gunKucuk.contains('salı') || gunKucuk.contains('sali')) {
      gunler.add(DateTime.tuesday);
    }
    if (gunKucuk.contains('çarşamba') || gunKucuk.contains('carsamba')) {
      gunler.add(DateTime.wednesday);
    }
    if (gunKucuk.contains('perşembe') || gunKucuk.contains('persembe')) {
      gunler.add(DateTime.thursday);
    }
    if (gunKucuk.contains('cuma')) gunler.add(DateTime.friday);
    if (gunler.isEmpty) return;

    final imza = 'v2|${gunler.join(",")}|$bNobet|$okulSaat';
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString('balsuyu_nobet_bildirim_imza') == imza) {
      final mevcut = await _plugin.pendingNotificationRequests();
      final nobetAlarmSayisi =
          mevcut.where((r) => r.id >= 201 && r.id <= 205).length;
      if (nobetAlarmSayisi >= gunler.length) return;
    }

    await nobetciBildirimIptal(temizleImza: false);
    for (final g in gunler) {
      await _haftalikPlanla(
        200 + g,
        g,
        bNobet,
        7,
        0,
        '🏫 Bugün Nöbet Gününüz!',
        'Bugün nöbet gününüz, sabah $okulSaat\'da okulda olmanız gerekmektedir.',
      );
    }
    await prefs.setString('balsuyu_nobet_bildirim_imza', imza);
  }

  static Future<void> nobetciBildirimIptal({bool temizleImza = true}) async {
    if (kIsWeb || !_hazir) return;
    for (int gun = 1; gun <= 5; gun++) {
      try {
        await _plugin.cancel(200 + gun);
      } catch (_) {}
    }
    if (temizleImza) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('balsuyu_nobet_bildirim_imza');
    }
  }
}

const String googleTabloWebhookUrl = String.fromEnvironment(
  'WEBHOOK_URL',
  defaultValue:
      'https://script.google.com/macros/s/AKfycbxW2SBjMD8KZ3NnjyMr_SdgHd1FEQyvsPMUBg4umDE51qRBAiiisa4lS2QURl3K86Y0/exec',
);

Future<Map<String, dynamic>> apiPost(Map<String, dynamic> paket) async {
  try {
    var res = await http
        .post(
          Uri.parse(googleTabloWebhookUrl),
          body: jsonEncode(paket),
        )
        .timeout(const Duration(seconds: 15));

    if (res.statusCode == 301 ||
        res.statusCode == 302 ||
        res.statusCode == 303 ||
        res.statusCode == 307 ||
        res.statusCode == 308) {
      final loc = res.headers['location'];
      if (loc != null && loc.isNotEmpty) {
        res = await http
            .get(Uri.parse(loc))
            .timeout(const Duration(seconds: 15));
      }
    }

    if (res.statusCode == 200) {
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) return decoded;
      } catch (_) {
        return {
          'basarili': false,
          'hata': 'Sunucu gecersiz yanit dondu. Web App dagitimini kontrol ediniz.',
        };
      }
    }
    return {'basarili': false, 'hata': 'Sunucu hatasi (${res.statusCode})'};
  } catch (_) {
    return {
      'basarili': false,
      'agHatasi': true,
      'hata': 'Baglanti hatasi. Internetinizi kontrol ediniz.',
    };
  }
}

Future<Map<String, dynamic>> apiGet(Map<String, String> params) async {
  try {
    final uri =
        Uri.parse(googleTabloWebhookUrl).replace(queryParameters: params);
    final res = await http.get(uri).timeout(const Duration(seconds: 15));
    if (res.statusCode == 200) {
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) return decoded;
      } catch (_) {
        return {
          'basarili': false,
          'hata': 'Sunucu gecersiz yanit dondu. Web App dagitimini kontrol ediniz.',
        };
      }
    }
    return {'basarili': false, 'hata': 'Sunucu hatasi (${res.statusCode})'};
  } catch (_) {
    return {
      'basarili': false,
      'agHatasi': true,
      'hata': 'Baglanti hatasi. Internetinizi kontrol ediniz.',
    };
  }
}

class OfflineKuyruk {
  static const String _key = 'balsuyu_offline_kuyruk';

  static Future<List<Map<String, dynamic>>> _oku() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  static Future<void> _yaz(List<Map<String, dynamic>> liste) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(liste));
  }

  static Future<int> sayi() async => (await _oku()).length;

  static Future<int> ekle(Map<String, dynamic> paket, String etiket) async {
    return topluEkle([
      {'paket': paket, 'etiket': etiket}
    ]);
  }

  static Future<int> topluEkle(List<Map<String, dynamic>> girdiler) async {
    if (girdiler.isEmpty) return sayi();
    final trNow = DateTime.now().toUtc().add(const Duration(hours: 3));
    final saatStr =
        '${trNow.hour.toString().padLeft(2, '0')}:${trNow.minute.toString().padLeft(2, '0')}';
    final liste = await _oku();
    for (final g in girdiler) {
      final hamPaket = g['paket'];
      if (hamPaket is! Map) continue;
      final kopya = Map<String, dynamic>.from(hamPaket);
      kopya['cevirimdisiSaat'] = kopya['cevirimdisiSaat'] ?? saatStr;
      liste.add({
        'paket': kopya,
        'etiket': (g['etiket'] ?? '').toString(),
        'saat': saatStr,
      });
    }
    await _yaz(liste);
    return liste.length;
  }

  static Future<Map<String, int>> gonder() async {
    final liste = await _oku();
    if (liste.isEmpty) return {'gonderilen': 0, 'kalan': 0};
    int gonderilen = 0;
    final List<Map<String, dynamic>> kalanlar = [];
    bool agKesildi = false;
    for (final item in liste) {
      if (agKesildi) {
        kalanlar.add(item);
        continue;
      }
      final paket = item['paket'];
      if (paket is! Map) continue;
      final res = await apiPost(Map<String, dynamic>.from(paket));
      if (res['agHatasi'] == true) {
        agKesildi = true;
        kalanlar.add(item);
      } else {
        if (res['basarili'] == true) gonderilen++;
      }
    }
    await _yaz(kalanlar);
    return {'gonderilen': gonderilen, 'kalan': kalanlar.length};
  }
}

int saatMetniDakikaya(dynamic saatStr, int varsayilan) {
  final s = (saatStr ?? '').toString().trim();
  final parcalar = s.split(':');
  if (parcalar.length == 2) {
    final h = int.tryParse(parcalar[0]);
    final d = int.tryParse(parcalar[1]);
    if (h != null && d != null && h >= 0 && h <= 23 && d >= 0 && d <= 59) {
      return h * 60 + d;
    }
  }
  return varsayilan;
}

List<Map<String, dynamic>> duyurulariCoz(Map<String, dynamic> veri) {
  final rawList = veri['duyurular'];
  final List<Map<String, dynamic>> sonuc = [];
  if (rawList is List) {
    for (final item in rawList) {
      if (item is Map && (item['metin'] ?? '').toString().trim().isNotEmpty) {
        sonuc.add(Map<String, dynamic>.from(item));
      }
    }
  }
  if (sonuc.isEmpty && veri['duyuru'] is Map) {
    final tek = Map<String, dynamic>.from(veri['duyuru'] as Map);
    if ((tek['metin'] ?? '').toString().trim().isNotEmpty) {
      sonuc.add(tek);
    }
  }
  return sonuc;
}

Widget duyuruBandiWidget(Map<String, dynamic>? duyuru) {
  if (duyuru == null || (duyuru['metin'] ?? '').toString().trim().isEmpty) {
    return const SizedBox.shrink();
  }
  final acilMi = duyuru['onem'] == 'acil';
  final saat = (duyuru['saat'] ?? '').toString();
  final hedef = (duyuru['hedef'] ?? 'TUM').toString().trim();
  final tumMu = hedef.isEmpty || hedef.toUpperCase() == 'TUM';
  final hedefEtiket = tumMu ? 'TÜM OKUL' : '🚌 $hedef';
  return Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 6),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: acilMi
          ? Colors.red.shade900.withAlpha(220)
          : (tumMu
              ? Colors.blue.shade900.withAlpha(210)
              : Colors.teal.shade900.withAlpha(220)),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(
        color: acilMi
            ? Colors.redAccent
            : (tumMu ? Colors.lightBlueAccent : Colors.tealAccent),
      ),
    ),
    child: Row(
      children: [
        Icon(
          acilMi
              ? Icons.campaign_rounded
              : (tumMu
                  ? Icons.notifications_active_rounded
                  : Icons.directions_bus_rounded),
          color: acilMi
              ? Colors.amberAccent
              : (tumMu ? Colors.lightBlueAccent : Colors.tealAccent),
          size: 18,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '[$hedefEtiket]${saat.isNotEmpty ? ' ($saat)' : ''}: ${duyuru['metin']}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
    ),
  );
}

Widget duyurularBandiWidget(List<Map<String, dynamic>> duyurular) {
  if (duyurular.isEmpty) return const SizedBox.shrink();
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: duyurular.map((d) => duyuruBandiWidget(d)).toList(),
  );
}

Widget soforUyariBandiWidget(Map<String, String> srvDurum) {
  final uyari = (srvDurum['soforUyarisi'] ?? '').trim();
  if (uyari.isEmpty) return const SizedBox.shrink();
  final arizaMi = (srvDurum['soforUyariTuru'] ?? '') == 'ARIZA';
  final saat = (srvDurum['soforUyariSaati'] ?? '').trim();
  return Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 6),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: arizaMi ? Colors.red.shade900.withAlpha(210) : Colors.amber.shade900.withAlpha(210),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: arizaMi ? Colors.redAccent : Colors.amberAccent),
    ),
    child: Row(
      children: [
        Icon(
          arizaMi ? Icons.build_circle_rounded : Icons.schedule_rounded,
          color: Colors.white,
          size: 18,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '${arizaMi ? 'SERVİS ARIZA' : 'SERVİS GECİKME'}${saat.isNotEmpty ? ' ($saat)' : ''}: $uyari',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
    ),
  );
}

Widget kuyrukBandiWidget(int sayi, VoidCallback onGonder) {
  if (sayi <= 0) return const SizedBox.shrink();
  return Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 6),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: Colors.orange.shade900.withAlpha(220),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: Colors.amberAccent),
    ),
    child: Row(
      children: [
        const Icon(Icons.cloud_off_rounded, color: Colors.amberAccent, size: 17),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'Çevrimdışı Kuyruk: $sayi kayıt bağlantı gelince otomatik gönderilecek.',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        TextButton(
          onPressed: onGonder,
          style: TextButton.styleFrom(
            foregroundColor: Colors.amberAccent,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            minimumSize: const Size(50, 24),
          ),
          child: const Text('Dene', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
        ),
      ],
    ),
  );
}

String getBugununGunu() {
  const gunler = [
    'Pazartesi',
    'Salı',
    'Çarşamba',
    'Perşembe',
    'Cuma',
    'Cumartesi',
    'Pazar',
  ];
  return gunler[DateTime.now().weekday - 1];
}

String normalizePlaka(String s) => s.replaceAll(' ', '').toUpperCase().trim();

String maskeleSoyad(String adSoyad) {
  final parcalar =
      adSoyad.trim().split(' ').where((e) => e.isNotEmpty).toList();
  if (parcalar.length <= 1) return adSoyad;
  final soyad = parcalar.last;
  final adlar = parcalar.sublist(0, parcalar.length - 1).join(' ');
  final ilk = soyad.isNotEmpty ? soyad[0].toUpperCase() : '';
  return '$adlar $ilk.';
}

Future<void> linkAc(BuildContext context, String url) async {
  final uri = Uri.tryParse(url.trim());
  if (uri == null) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Gecersiz baglanti.')),
      );
    }
    return;
  }
  try {
    final acildi = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!acildi && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Baglanti acilamadi.')),
      );
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Baglanti acilamadi.')),
      );
    }
  }
}

Future<void> telefonlaAra(BuildContext context, String tel) async {
  final cleanTel = tel.replaceAll(RegExp(r'[^0-9+]'), '');
  if (cleanTel.isEmpty || cleanTel == '-') {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Telefon numarası kayıtlı değil.')),
      );
    }
    return;
  }
  final uri = Uri.parse('tel:$cleanTel');
  try {
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Arama başlatılamadı: $tel')),
      );
    }
  }
}

void akilliAramaPenceresi(
  BuildContext context,
  String adSoyad,
  String veliTel,
  String ogrenciTel,
) {
  final temizOgrTel = ogrenciTel.trim();
  if (temizOgrTel.isEmpty || temizOgrTel == '-' || temizOgrTel == 'null') {
    telefonlaAra(context, veliTel);
    return;
  }
  showModalBottomSheet(
    context: context,
    backgroundColor: const Color(0xFF1E293B),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.grey.shade400,
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            '$adSoyad İletişim',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Kimi aramak istiyorsunuz?',
            style: TextStyle(color: Colors.grey, fontSize: 12),
          ),
          const SizedBox(height: 18),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.teal.shade700,
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            icon: const Icon(Icons.phone_android_rounded),
            label: Text(
              'Öğrenciyi Ara ($temizOgrTel)',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
            ),
            onPressed: () {
              Navigator.pop(ctx);
              telefonlaAra(context, temizOgrTel);
            },
          ),
          const SizedBox(height: 10),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.green.shade700,
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            icon: const Icon(Icons.family_restroom_rounded),
            label: Text(
              'Veliyi Ara ($veliTel)',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
            ),
            onPressed: () {
              Navigator.pop(ctx);
              telefonlaAra(context, veliTel);
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

class NobetciOgretmen {
  final String gun;
  final String adSoyad;

  NobetciOgretmen({required this.gun, required this.adSoyad});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is NobetciOgretmen &&
          other.gun == gun &&
          other.adSoyad == adSoyad);

  @override
  int get hashCode => gun.hashCode ^ adSoyad.hashCode;
}

class Ogrenci {
  final String id;
  final String adSoyad;
  final String sinif;
  final String koyDurak;
  final String plaka;
  final String veliTel;
  final String ogrenciTel;
  String durum;
  int adim;
  String saat;
  String izinli;

  Ogrenci({
    required this.id,
    required this.adSoyad,
    required this.sinif,
    required this.koyDurak,
    required this.plaka,
    required this.veliTel,
    this.ogrenciTel = '',
    this.durum = 'binmedi',
    this.adim = 0,
    this.saat = '',
    this.izinli = '',
  });

  factory Ogrenci.fromJson(Map<String, dynamic> item) {
    return Ogrenci(
      id: (item['okulNo'] ?? '').toString().trim(),
      adSoyad: (item['adSoyad'] ?? '').toString().trim(),
      sinif: (item['sinif'] ?? '').toString().trim(),
      koyDurak: (item['koyDurak'] ?? '').toString().trim(),
      plaka: (item['plaka'] ?? '').toString().trim(),
      veliTel: item['veliTel'] != null ? item['veliTel'].toString().trim() : '-',
      ogrenciTel:
          item['ogrenciTel'] != null ? item['ogrenciTel'].toString().trim() : '',
      durum: (item['durum'] != null && item['durum'].toString().isNotEmpty)
          ? item['durum'].toString().trim()
          : 'binmedi',
      adim: item['adim'] != null ? int.tryParse(item['adim'].toString()) ?? 0 : 0,
      saat: item['saat'] != null ? item['saat'].toString().trim() : '',
      izinli: item['izinli'] != null ? item['izinli'].toString().trim() : '',
    );
  }
}

class ServisHatti {
  final String plaka;
  final String hatAdi;
  final String guzergah;
  final String soforAdi;
  final String soforTel;
  final List<Ogrenci> ogrenciler;

  ServisHatti({
    required this.plaka,
    required this.hatAdi,
    required this.guzergah,
    required this.soforAdi,
    required this.soforTel,
    required this.ogrenciler,
  });
}

List<Ogrenci> ogrencileriCoz(dynamic ham) {
  final List<Ogrenci> liste = [];
  if (ham is List) {
    for (final item in ham) {
      if (item is Map<String, dynamic>) {
        liste.add(Ogrenci.fromJson(item));
      }
    }
  }
  return liste;
}

List<ServisHatti> servisleriCoz(dynamic ham, List<Ogrenci> tumOgrenciler) {
  final List<ServisHatti> liste = [];
  if (ham is List) {
    for (final item in ham) {
      if (item is Map<String, dynamic>) {
        final plaka = (item['plaka'] ?? '').toString().trim();
        final ogrList = tumOgrenciler
            .where((o) => normalizePlaka(o.plaka) == normalizePlaka(plaka))
            .toList();
        liste.add(
          ServisHatti(
            plaka: plaka,
            hatAdi: (item['hatAdi'] ?? '').toString().trim(),
            guzergah: (item['guzergah'] ?? '').toString().trim(),
            soforAdi: (item['soforAdi'] ?? '').toString().trim(),
            soforTel: (item['soforTel'] ?? '').toString().trim(),
            ogrenciler: ogrList,
          ),
        );
      }
    }
  }
  return liste;
}

List<NobetciOgretmen> nobetcileriCoz(dynamic ham) {
  final List<NobetciOgretmen> liste = [];
  if (ham is List) {
    for (final item in ham) {
      if (item is Map<String, dynamic>) {
        liste.add(
          NobetciOgretmen(
            gun: (item['gun'] ?? '').toString().trim(),
            adSoyad: (item['ogretmen'] ?? '').toString().trim(),
          ),
        );
      }
    }
  }
  return liste;
}

String aktifNobetciAdiniCoz(Map<String, dynamic> veri) {
  final n = veri['aktifNobetci'];
  if (n is Map &&
      n['ogretmen'] != null &&
      n['ogretmen'].toString().trim().isNotEmpty) {
    return n['ogretmen'].toString().trim();
  }
  return 'Öğretmen';
}

String adimKisaEtiket(Ogrenci ogr) {
  if (ogr.izinli == 'TUM_GUN') return '📋 İZİNLİ (Tüm Gün)';
  if (ogr.izinli == 'SABAH' && ogr.adim < 2) return '📋 İZİNLİ (Sabah)';
  if (ogr.izinli == 'AKSAM' && ogr.adim >= 2 && ogr.adim < 4) {
    return '📋 İZİNLİ (Akşam)';
  }
  final s = ogr.saat.isNotEmpty ? ' (${ogr.saat})' : '';
  if (ogr.adim == 1) return '1. Sabah Bindi$s';
  if (ogr.adim == 2) return '2. Okulda İndi$s';
  if (ogr.adim == 3) return '3. Akşam Bindi$s';
  if (ogr.adim >= 4) return '4. Köyde İndi$s';
  return 'Henüz Binmedi';
}

class BalsuyuServisApp extends StatelessWidget {
  const BalsuyuServisApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Arslanoğlu Yazılım & Yönetim — Akıllı Servis Sistemi',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0A2E26)),
        useMaterial3: true,
      ),
      home: const ArslanogluAcilisKapsayici(),
    );
  }
}

// ===========================================================================
// SEÇENEK 1 — KÜKREYEN ASLAN ŞOK DALGASI AÇILIŞ EKRANI (ARSLANOĞLU YAZILIM)
// ===========================================================================
class ArslanogluAcilisKapsayici extends StatefulWidget {
  const ArslanogluAcilisKapsayici({super.key});

  @override
  State<ArslanogluAcilisKapsayici> createState() =>
      _ArslanogluAcilisKapsayiciState();
}

class _ArslanogluAcilisKapsayiciState extends State<ArslanogluAcilisKapsayici>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  bool _acilisBitti = false;
  bool _hapticCaldi = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2350),
    );
    _ctrl.addListener(() {
      if (!_hapticCaldi && _ctrl.value >= 0.36 && !kIsWeb) {
        _hapticCaldi = true;
        HapticFeedback.heavyImpact();
      }
    });
    _ctrl.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() => _acilisBitti = true);
      }
    });
    _ctrl.forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Widget _sokDalgasi(double t, double basla, Color renk, double kalinlik) {
    if (t < basla) return const SizedBox.shrink();
    final p = ((t - basla) / 0.52).clamp(0.0, 1.0);
    final eased = Curves.easeOutCubic.transform(p);
    final olcek = 0.72 + eased * 1.48;
    final op = (p < 0.18 ? (p / 0.18) : (1.0 - (p - 0.18) / 0.82))
        .clamp(0.0, 1.0);
    return Transform.scale(
      scale: olcek,
      child: Opacity(
        opacity: op,
        child: Container(
          width: 150,
          height: 150,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: renk,
              width: kalinlik * (1.0 - eased * 0.6),
            ),
          ),
        ),
      ),
    );
  }

  Widget _gozPariltisi(double t, double leftFactor) {
    double op = 0.0;
    double sc = 0.4;
    if (t >= 0.30 && t <= 0.78) {
      final p = (t - 0.30) / 0.48;
      op = p < 0.28 ? (p / 0.28) : (1.0 - (p - 0.28) / 0.72);
      sc = 0.5 + op * 1.0;
    }
    if (op <= 0.01) return const SizedBox.shrink();
    return Positioned(
      top: 146 * 0.34,
      left: 146 * leftFactor,
      child: Transform.scale(
        scale: sc,
        child: Opacity(
          opacity: op.clamp(0.0, 1.0),
          child: Container(
            width: 12,
            height: 12,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  Color(0xFFFFFBEB),
                  Color(0xFFFACC15),
                  Color(0x00F59E0B),
                ],
                stops: [0.0, 0.48, 1.0],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const AnaGecisEkrani(),
        if (!_acilisBitti)
          AnimatedBuilder(
            animation: _ctrl,
            builder: (context, _) {
              final t = _ctrl.value;

              // Çıkışta yumuşak geçiş (0.86 -> 1.0)
              final genelOp =
                  t < 0.86 ? 1.0 : (1.0 - ((t - 0.86) / 0.14)).clamp(0.0, 1.0);

              // Logo ölçek + kükreme anı güç patlaması & hafif titreşim
              double logoScale;
              double logoRot = 0.0;
              double glowAlpha = 0.28;
              double logoOp = 1.0;

              if (t < 0.30) {
                final p = Curves.easeOutCubic.transform(t / 0.30);
                logoScale = 0.72 + p * 0.28;
                logoOp = p;
              } else if (t < 0.62) {
                final p = (t - 0.30) / 0.32;
                final surge = math.sin(p * math.pi);
                logoScale = 1.0 + surge * 0.095;
                logoRot = math.sin(p * math.pi * 6.0) * 0.022 * surge;
                glowAlpha = 0.28 + surge * 0.62;
              } else {
                logoScale = 1.0;
                glowAlpha = 0.34;
              }

              // Altın parlama şeridi (0.44 -> 0.78)
              final shimP = ((t - 0.44) / 0.34).clamp(0.0, 1.0);
              final shimVisible = t >= 0.44 && t <= 0.78;

              // Başlık & alt başlık görünürlüğü
              final titleP = Curves.easeOutCubic
                  .transform(((t - 0.36) / 0.26).clamp(0.0, 1.0));
              final subP = Curves.easeOutCubic
                  .transform(((t - 0.50) / 0.24).clamp(0.0, 1.0));
              final barP = Curves.easeInOut
                  .transform(((t - 0.05) / 0.82).clamp(0.0, 1.0));

              return IgnorePointer(
                ignoring: t > 0.88,
                child: Opacity(
                  opacity: genelOp,
                  child: Container(
                    width: double.infinity,
                    height: double.infinity,
                    decoration: const BoxDecoration(
                      gradient: RadialGradient(
                        center: Alignment(0, -0.18),
                        radius: 0.95,
                        colors: [
                          Color(0xFF1C1917),
                          Color(0xFF0C0A09),
                          Color(0xFF000000),
                        ],
                        stops: [0.0, 0.62, 1.0],
                      ),
                    ),
                    child: SafeArea(
                      child: Column(
                        children: [
                          const Spacer(flex: 3),
                          SizedBox(
                            width: 240,
                            height: 190,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                _sokDalgasi(
                                  t,
                                  0.34,
                                  const Color(0xCCFACC15),
                                  3.0,
                                ),
                                _sokDalgasi(
                                  t,
                                  0.42,
                                  const Color(0xAAD97706),
                                  2.2,
                                ),
                                _sokDalgasi(
                                  t,
                                  0.50,
                                  const Color(0x80FDE68A),
                                  1.6,
                                ),
                                Transform.rotate(
                                  angle: logoRot,
                                  child: Transform.scale(
                                    scale: logoScale,
                                    child: Opacity(
                                      opacity: logoOp,
                                      child: Container(
                                        width: 146,
                                        height: 146,
                                        decoration: BoxDecoration(
                                          borderRadius:
                                              BorderRadius.circular(30),
                                          border: Border.all(
                                            color: const Color(0xFFD4AF37),
                                            width: 2.2,
                                          ),
                                          boxShadow: [
                                            BoxShadow(
                                              color: const Color(0xFFF5C346)
                                                  .withAlpha((glowAlpha * 255)
                                                      .round()
                                                      .clamp(0, 255)),
                                              blurRadius: 28,
                                              spreadRadius: 2,
                                            ),
                                          ],
                                        ),
                                        child: ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(28),
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              Image.asset(
                                                'assets/arslanoglu_logo.jpg',
                                                fit: BoxFit.cover,
                                              ),
                                              _gozPariltisi(t, 0.39),
                                              _gozPariltisi(t, 0.53),
                                              if (shimVisible)
                                                Positioned(
                                                  left: -70 + shimP * 280,
                                                  top: -20,
                                                  bottom: -20,
                                                  width: 48,
                                                  child: Transform.rotate(
                                                    angle: -0.38,
                                                    child: Container(
                                                      decoration:
                                                          const BoxDecoration(
                                                        gradient:
                                                            LinearGradient(
                                                          colors: [
                                                            Color(0x00FEF08A),
                                                            Color(0x99FEF08A),
                                                            Color(0x00FEF08A),
                                                          ],
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 18),
                          Transform.translate(
                            offset: Offset(0, 10 * (1.0 - titleP)),
                            child: Opacity(
                              opacity: titleP,
                              child: Text(
                                'ARSLANOĞLU',
                                style: TextStyle(
                                  color: const Color(0xFFFDE68A),
                                  fontSize: 20,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 6.5 - (titleP * 2.5),
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Transform.translate(
                            offset: Offset(0, 10 * (1.0 - subP)),
                            child: Opacity(
                              opacity: subP,
                              child: const Column(
                                children: [
                                  Text(
                                    'YAZILIM & YÖNETİM',
                                    style: TextStyle(
                                      color: Color(0xFFF8FAFC),
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 2.4,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                  SizedBox(height: 5),
                                  Text(
                                    'Akıllı Servis Takip Sistemi',
                                    style: TextStyle(
                                      color: Color(0xFFA8A29E),
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w500,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const Spacer(flex: 3),
                          SizedBox(
                            width: 176,
                            height: 4,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(99),
                              child: Stack(
                                children: [
                                  Container(
                                    color: Colors.white.withAlpha(31),
                                  ),
                                  FractionallySizedBox(
                                    widthFactor: barP,
                                    child: Container(
                                      decoration: const BoxDecoration(
                                        gradient: LinearGradient(
                                          colors: [
                                            Color(0xFFB45309),
                                            Color(0xFFFACC15),
                                            Color(0xFFFEF08A),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'ARSLANOĞLU GROUP',
                            style: TextStyle(
                              color:
                                  const Color(0xFFFDE68A).withAlpha(140),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 2.0,
                              decoration: TextDecoration.none,
                            ),
                          ),
                          const SizedBox(height: 18),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

class _SiyahDeriDokusuPainter extends CustomPainter {
  const _SiyahDeriDokusuPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final pLight = Paint()..color = const Color(0x0BFFFFFF);
    final pGold = Paint()..color = const Color(0x0CD4AF37);
    for (double y = 2; y < size.height; y += 6) {
      for (double x = 2; x < size.width; x += 7) {
        final offset = ((y ~/ 6) % 2 == 0) ? 0.0 : 3.5;
        canvas.drawCircle(Offset(x + offset, y), 0.75, pLight);
      }
    }
    for (double y = 5; y < size.height; y += 11) {
      for (double x = 5; x < size.width; x += 13) {
        canvas.drawCircle(Offset(x, y), 0.7, pGold);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

BoxDecoration siyahDeriDekorasyon({
  BorderRadius? borderRadius,
  Border? border,
  List<BoxShadow>? boxShadow,
}) {
  return BoxDecoration(
    borderRadius: borderRadius,
    border: border,
    boxShadow: boxShadow,
    gradient: const LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Color(0xFF1B1714),
        Color(0xFF0C0A09),
        Color(0xFF060504),
      ],
      stops: [0.0, 0.58, 1.0],
    ),
  );
}

class AnaGecisEkrani extends StatefulWidget {
  const AnaGecisEkrani({super.key});

  @override
  State<AnaGecisEkrani> createState() => _AnaGecisEkraniState();
}

class _AnaGecisEkraniState extends State<AnaGecisEkrani> {
  int aktifSayfa = 0;

  final List<Widget> sayfalar = const [
    OgrenciNfcEkrani(),
    VeliPaneli(),
    SoforPaneli(),
    OgretmenPaneli(),
  ];

  static const List<Map<String, dynamic>> _sekmeler = [
    {'ikon': Icons.nfc_rounded, 'etiket': 'Öğrenci'},
    {'ikon': Icons.family_restroom_rounded, 'etiket': 'Veli'},
    {'ikon': Icons.directions_bus_rounded, 'etiket': 'Şoför'},
    {'ikon': Icons.admin_panel_settings_rounded, 'etiket': 'Öğretmen'},
  ];

  @override
  Widget build(BuildContext context) {
    final bool koyuArkaPlan = aktifSayfa != 3;
    final Color zeminRenk =
        koyuArkaPlan ? const Color(0xFF0C0A09) : const Color(0xFFF1F5F9);
    return Scaffold(
      backgroundColor: zeminRenk,
      body: IndexedStack(index: aktifSayfa, children: sayfalar),
      bottomNavigationBar: Container(
        color: zeminRenk,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Container(
                height: 48,
                decoration: siyahDeriDekorasyon(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: const Color(0x99D4AF37),
                    width: 1.3,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withAlpha(110),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: CustomPaint(
                  painter: const _SiyahDeriDokusuPainter(),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Row(
                      children: List.generate(_sekmeler.length, (i) {
                        final secili = aktifSayfa == i;
                        final item = _sekmeler[i];
                        return Expanded(
                          flex: secili ? 17 : 10,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              if (aktifSayfa != i) {
                                HapticFeedback.selectionClick();
                                setState(() => aktifSayfa = i);
                              }
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeOutCubic,
                              height: double.infinity,
                              decoration: secili
                                  ? BoxDecoration(
                                      borderRadius: BorderRadius.circular(13),
                                      gradient: const LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: [
                                          Color(0xFFD4AF37),
                                          Color(0xFFB8922A),
                                        ],
                                      ),
                                    )
                                  : null,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    item['ikon'] as IconData,
                                    size: secili ? 18 : 19,
                                    color: secili
                                        ? const Color(0xFF0C0A09)
                                        : const Color(0xFFA89B84),
                                  ),
                                  if (secili) ...[
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        item['etiket'] as String,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Color(0xFF0C0A09),
                                          fontSize: 11,
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: 0.2,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ===========================================================================
// 1. ÖĞRENCİ NFC EKRANI
// ===========================================================================
class OgrenciNfcEkrani extends StatefulWidget {
  const OgrenciNfcEkrani({super.key});

  @override
  State<OgrenciNfcEkrani> createState() => _OgrenciNfcEkraniState();
}

class _OgrenciNfcEkraniState extends State<OgrenciNfcEkrani> {
  String? token;
  Ogrenci? girisYapanOgrenci;
  ServisHatti? ogrenciServisi;
  Map<String, String> servisDurumu = {};
  Map<String, dynamic> saatAyarlari = {};
  Map<String, dynamic>? duyuru;
  List<Map<String, dynamic>> duyurular = [];
  int kuyrukSayisi = 0;
  String aktifNobetciAd = 'Öğretmen';
  bool yukleniyor = false;
  bool islemYapiliyor = false;
  String sonIslemDurumu = 'bekliyor';
  String islemSaati = '';
  Timer? otoYenileyici;

  final TextEditingController noController = TextEditingController();
  final TextEditingController sifreController = TextEditingController();

  @override
  void initState() {
    super.initState();
    kayitliOturumuYukle();
    _kuyruguKontrolEt(sessiz: true);
    otoYenileyici = Timer.periodic(const Duration(seconds: 6), (_) {
      if (!mounted) return;
      if (girisYapanOgrenci != null) {
        setState(() {});
      }
      if (token != null &&
          girisYapanOgrenci != null &&
          !yukleniyor &&
          !islemYapiliyor) {
        _kuyruguKontrolEt(sessiz: true);
        veriyiYenile(sessiz: true);
      }
    });
  }

  Future<void> _kuyruguKontrolEt({bool sessiz = false}) async {
    final s = await OfflineKuyruk.sayi();
    if (mounted && s != kuyrukSayisi) setState(() => kuyrukSayisi = s);
    if (s <= 0) return;
    final sonuc = await OfflineKuyruk.gonder();
    if (!mounted) return;
    setState(() => kuyrukSayisi = sonuc['kalan'] ?? 0);
    if ((sonuc['gonderilen'] ?? 0) > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.teal.shade800,
          content: Text(
            '✅ Bekleyen ${sonuc['gonderilen']} çevrimdışı kayıt buluta gönderildi!',
          ),
        ),
      );
      veriyiYenile(sessiz: true);
    } else if (!sessiz && (sonuc['kalan'] ?? 0) > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Colors.orange,
          content: Text('İnternet henüz yok, kayıtlar cihazda güvende bekliyor.'),
        ),
      );
    }
  }

  @override
  void dispose() {
    otoYenileyici?.cancel();
    noController.dispose();
    sifreController.dispose();
    super.dispose();
  }

  void veriyiUygula(Map<String, dynamic> veri) {
    final ogrList = ogrencileriCoz(veri['ogrenciler']);
    final srvList = servisleriCoz(veri['servisler'], ogrList);
    final rawSrvDurum = veri['servisDurumu'];
    final Map<String, String> yeniSrvDurum = {};
    if (rawSrvDurum is Map) {
      rawSrvDurum.forEach((k, v) {
        yeniSrvDurum[k.toString()] = (v ?? '').toString();
      });
    }
    final rawSaat = veri['saatAyarlari'];
    final rawDuyuru = veri['duyuru'];
    final yeniSaatMap =
        rawSaat is Map ? Map<String, dynamic>.from(rawSaat) : saatAyarlari;
    final yeniDuyurular = duyurulariCoz(veri);
    final yeniDuyuruMap = yeniDuyurular.isNotEmpty ? yeniDuyurular.first : null;
    setState(() {
      girisYapanOgrenci = ogrList.isNotEmpty ? ogrList.first : null;
      ogrenciServisi = srvList.isNotEmpty ? srvList.first : null;
      servisDurumu = yeniSrvDurum;
      saatAyarlari = yeniSaatMap;
      duyuru = yeniDuyuruMap;
      duyurular = yeniDuyurular;
      aktifNobetciAd = aktifNobetciAdiniCoz(veri);
    });
    BildirimYoneticisi.duyuruKontrolEtVeBildir(yeniDuyuruMap);
    if (girisYapanOgrenci != null) {
      SharedPreferences.getInstance().then((prefs) {
        prefs.setString('balsuyu_aktif_rol', 'ogrenci');
        prefs.setString('balsuyu_ogr_plaka', girisYapanOgrenci!.plaka);
      });
      fcmKonulariniGuncelle(
        rol: 'ogrenci',
        plaka: girisYapanOgrenci!.plaka,
      );
      BildirimYoneticisi.soforUyariKontrolEtVeBildir(
        girisYapanOgrenci!.plaka,
        yeniSrvDurum,
      );
      BildirimYoneticisi.ogrenciBildirimleriniPlanla(yeniSaatMap);
    }
  }

  Future<void> kayitliOturumuYukle() async {
    final prefs = await SharedPreferences.getInstance();
    final kayitliNo = prefs.getString('balsuyu_ogr_no');
    if (kayitliNo != null && mounted) noController.text = kayitliNo;
    final kayitliTok = prefs.getString('balsuyu_ogr_token');
    if (kayitliTok == null || kayitliTok.isEmpty) return;

    if (mounted) setState(() => yukleniyor = true);
    final res = await apiGet({'islem': 'durum_getir', 'token': kayitliTok});
    if (!mounted) return;
    if (res['basarili'] == true) {
      token = kayitliTok;
      veriyiUygula(res);
    } else if (res['yetkisiz'] == true) {
      await prefs.remove('balsuyu_ogr_token');
    }
    if (mounted) setState(() => yukleniyor = false);
  }

  Future<void> veriyiYenile({bool sessiz = false}) async {
    if (token == null) return;
    if (!sessiz && mounted) setState(() => yukleniyor = true);
    final res = await apiGet({'islem': 'durum_getir', 'token': token!});
    if (!mounted) return;
    if (res['basarili'] == true) {
      veriyiUygula(res);
    } else if (res['yetkisiz'] == true) {
      await ogrenciCikisYap();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Colors.orange,
            content: Text('Oturum süresi doldu, lütfen tekrar giriş yapınız.'),
          ),
        );
      }
    } else if (!sessiz) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade900,
          content: Text((res['hata'] ?? 'Veriler yenilenemedi.').toString()),
        ),
      );
    }
    if (!sessiz && mounted) setState(() => yukleniyor = false);
  }

  Future<void> ogrenciGirisYap() async {
    final girilenNo = noController.text.trim();
    final girilenSifre = sifreController.text.trim();
    if (girilenNo.isEmpty || girilenSifre.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Colors.red,
          content: Text('Okul numarası ve şifre boş bırakılamaz.'),
        ),
      );
      return;
    }

    setState(() => yukleniyor = true);
    final res = await apiPost({
      'islem': 'GIRIS_YAP',
      'rol': 'ogrenci',
      'okulNo': girilenNo,
      'sifre': girilenSifre,
    });
    if (!mounted) return;
    setState(() => yukleniyor = false);

    if (res['basarili'] == true &&
        res['token'] != null &&
        res['veri'] is Map<String, dynamic>) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('balsuyu_ogr_token', res['token'].toString());
      await prefs.setString('balsuyu_ogr_no', girilenNo);
      token = res['token'].toString();
      sifreController.clear();
      veriyiUygula(res['veri'] as Map<String, dynamic>);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red,
          content: Text((res['hata'] ?? 'Giriş başarısız.').toString()),
        ),
      );
    }
  }

  Future<void> ogrenciCikisYap() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('balsuyu_ogr_token');
    await prefs.remove('balsuyu_ogr_plaka');
    if (prefs.getString('balsuyu_aktif_rol') == 'ogrenci') {
      await prefs.remove('balsuyu_aktif_rol');
    }
    await fcmCikisTemizle(rol: 'ogrenci');
    await BildirimYoneticisi.ogrenciBildirimIptal();
    if (!mounted) return;
    setState(() {
      token = null;
      girisYapanOgrenci = null;
      ogrenciServisi = null;
      servisDurumu = {};
    });
  }

  void acilDurumPenceresiAc() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E293B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.red.shade400,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            const SizedBox(height: 16),
            const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.warning_amber_rounded,
                    color: Colors.redAccent, size: 28),
                SizedBox(width: 8),
                Text(
                  'ACİL DURUM MERKEZİ',
                  style: TextStyle(
                    color: Colors.redAccent,
                    fontWeight: FontWeight.bold,
                    fontSize: 17,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'Lütfen durumunuza uygun butona basınız.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade800,
                foregroundColor: Colors.white,
                minimumSize: const Size(double.infinity, 50),
              ),
              icon: const Icon(Icons.phone_in_talk, size: 22),
              label: const Text(
                '112 ACİL ÇAĞRI MERKEZİNİ ARA (Polis / Ambulans)',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
              ),
              onPressed: () {
                Navigator.pop(ctx);
                telefonlaAra(context, '112');
              },
            ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.amber.shade800,
                foregroundColor: Colors.white,
                minimumSize: const Size(double.infinity, 50),
              ),
              icon: const Icon(Icons.notifications_active_rounded, size: 22),
              label: const Text(
                'OKUL YÖNETİMİNE ACİL DURUM BİLDİR',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
              ),
              onPressed: () {
                Navigator.pop(ctx);
                yonetimeAcilBildir();
              },
            ),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }

  Future<void> yonetimeAcilBildir() async {
    if (girisYapanOgrenci == null || token == null) return;
    final res = await apiPost({
      'token': token,
      'okulNo': girisYapanOgrenci!.id,
      'plaka': girisYapanOgrenci!.plaka,
      'koy': girisYapanOgrenci!.koyDurak,
      'adSoyad': girisYapanOgrenci!.adSoyad,
      'sinif': girisYapanOgrenci!.sinif,
      'islem': 'ACİL_DURUM',
      'yontem': 'Öğrenci SOS',
      'ogretmen': aktifNobetciAd,
    });
    if (!mounted) return;
    if (res['basarili'] == true) {
      showDialog(
        context: context,
        builder: (c) => AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text(
            'İhbar İletildi',
            style: TextStyle(color: Colors.greenAccent, fontSize: 16),
          ),
          content: const Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Acil durum çağrınız Okul Yönetimine iletildi.',
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
              SizedBox(height: 10),
              Text(
                'Lütfen sakin olun, araçtan ayrılmayın. Yönetim sizinle derhal iletişime geçecektir.',
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text(
                'ANLADIM',
                style: TextStyle(color: Colors.tealAccent),
              ),
            ),
          ],
        ),
      );
    } else if (res['yetkisiz'] == true) {
      await ogrenciCikisYap();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Colors.orange,
            content: Text(
              'Oturum süresi doldu, tekrar giriş yapınız veya acilse 112 arayınız!',
            ),
          ),
        );
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade900,
          content: Text(
            'İhbar gönderilemedi: ${(res['hata'] ?? 'İnternet yok').toString()} - Acilse 112 arayınız!',
          ),
        ),
      );
    }
  }

  Map<String, dynamic> _zamanDurumu(int adim) {
    final trSimdi = DateTime.now().toUtc().add(const Duration(hours: 3));
    final gun = trSimdi.weekday;
    final topDak = trSimdi.hour * 60 + trSimdi.minute;

    final sbBasStr = (saatAyarlari['sabahBinisBas'] ?? '06:30').toString();
    final sbBitStr = (saatAyarlari['sabahBinisBit'] ?? '07:30').toString();
    final siBasStr = (saatAyarlari['sabahInisBas'] ?? '07:30').toString();
    final siBitStr = (saatAyarlari['sabahInisBit'] ?? '08:00').toString();
    final pztAkStr = (saatAyarlari['pztAksamBas'] ?? '17:00').toString();
    final digAkStr = (saatAyarlari['digerAksamBas'] ?? '15:00').toString();
    final akBitStr = (saatAyarlari['aksamBit'] ?? '18:00').toString();
    final haftaSonuKapali = saatAyarlari['haftaSonuKapali'] != false;

    final sbBas = saatMetniDakikaya(sbBasStr, 390);
    final sbBit = saatMetniDakikaya(sbBitStr, 450);
    final siBas = saatMetniDakikaya(siBasStr, 450);
    final siBit = saatMetniDakikaya(siBitStr, 480);
    final aksamBasStr = gun == DateTime.monday ? pztAkStr : digAkStr;
    final aksamBas = saatMetniDakikaya(
      aksamBasStr,
      gun == DateTime.monday ? 17 * 60 : 15 * 60,
    );
    final akBit = saatMetniDakikaya(akBitStr, 1080);

    final izinli = girisYapanOgrenci?.izinli ?? '';
    if (izinli == 'TUM_GUN') {
      return {
        'binisAcik': false,
        'inisAcik': false,
        'kapaliMi': true,
        'baslik': 'Bugün İzinlisiniz',
        'aciklama':
            'Okul idaresi tarafından bugün için izinli (servise binmeyecek) olarak işaretlendiniz.',
      };
    }

    if (adim >= 4) {
      return {
        'binisAcik': false,
        'inisAcik': false,
        'kapaliMi': false,
        'baslik': 'Günlük İşlemler Tamam',
        'aciklama': 'Bugünkü tüm servis adımları tamamlandı.',
      };
    }

    if (haftaSonuKapali &&
        (gun == DateTime.saturday || gun == DateTime.sunday)) {
      return {
        'binisAcik': false,
        'inisAcik': false,
        'kapaliMi': true,
        'baslik': 'Hafta Sonu Kapalı',
        'aciklama':
            'Cumartesi ve Pazar günleri sistem kapalıdır. Pazartesi $sbBasStr\'da açılacaktır.',
      };
    }

    if (topDak < sbBas) {
      return {
        'binisAcik': false,
        'inisAcik': false,
        'kapaliMi': true,
        'baslik': 'Sistem Kapalı',
        'aciklama':
            'Sabah Biniş $sbBasStr - $sbBitStr saatleri arasında açılacaktır.',
      };
    }

    if (topDak >= sbBas && topDak < sbBit) {
      if (izinli == 'SABAH') {
        return {
          'binisAcik': false,
          'inisAcik': false,
          'kapaliMi': true,
          'baslik': 'Sabah İzinlisiniz',
          'aciklama':
              'Sabah servisi için idare tarafından izinli işaretlendiniz. Akşam $aksamBasStr\'da açılacaktır.',
        };
      }
      if (adim == 0) {
        return {
          'binisAcik': true,
          'inisAcik': false,
          'kapaliMi': false,
          'baslik': 'Sabah Biniş Aktif',
          'aciklama': '1. Sabah Köyden Biniş ($sbBasStr - $sbBitStr)',
          'binisMesaj': 'SABAH BİNDİ',
          'binisYeniAdim': 1,
        };
      }
      if (adim == 1) {
        return {
          'binisAcik': false,
          'inisAcik': false,
          'kapaliMi': true,
          'baslik': 'Sabah İniş Bekleniyor',
          'aciklama':
              'Sabah İndim butonu $siBasStr\'da açılacaktır ($siBasStr - $siBitStr).',
        };
      }
      return {
        'binisAcik': false,
        'inisAcik': false,
        'kapaliMi': true,
        'baslik': 'Akşam Bekleniyor',
        'aciklama': 'Akşam Biniş bugün $aksamBasStr\'da açılacaktır.',
      };
    }

    if (topDak >= siBas && topDak < siBit) {
      if (izinli == 'SABAH') {
        return {
          'binisAcik': false,
          'inisAcik': false,
          'kapaliMi': true,
          'baslik': 'Sabah İzinlisiniz',
          'aciklama':
              'Sabah servisi için izinlisiniz. Akşam Biniş bugün $aksamBasStr\'da açılacaktır.',
        };
      }
      final sabahTamamSaat = (servisDurumu['sabahTamam'] ?? '').trim();
      final bool sabahIndirmeBitti = sabahTamamSaat.isNotEmpty;
      if (adim <= 1 && !sabahIndirmeBitti) {
        return {
          'binisAcik': false,
          'inisAcik': true,
          'kapaliMi': false,
          'baslik': 'Sabah İniş Aktif',
          'aciklama': '2. Sabah Okula İniş ($siBasStr - $siBitStr)',
          'inisMesaj': 'SABAH İNDİ',
          'inisYeniAdim': 2,
        };
      }
      final saatBilgi = (girisYapanOgrenci?.saat.isNotEmpty == true)
          ? ' (${girisYapanOgrenci!.saat})'
          : (sabahIndirmeBitti ? ' ($sabahTamamSaat)' : '');
      return {
        'binisAcik': false,
        'inisAcik': false,
        'kapaliMi': true,
        'baslik': 'Okula İniş Onaylandı',
        'aciklama':
            'Sabah okula inişiniz kaydedildi$saatBilgi. Akşam Biniş bugün $aksamBasStr\'da açılacaktır.',
      };
    }

    if (topDak >= siBit && topDak < aksamBas) {
      return {
        'binisAcik': false,
        'inisAcik': false,
        'kapaliMi': true,
        'baslik': 'Sistem Kapalı',
        'aciklama':
            'Sistem $siBitStr\'da kapandı. Akşam Biniş bugün $aksamBasStr\'da açılacaktır.',
      };
    }

    if (topDak >= aksamBas && topDak < akBit) {
      if (izinli == 'AKSAM') {
        return {
          'binisAcik': false,
          'inisAcik': false,
          'kapaliMi': true,
          'baslik': 'Akşam İzinlisiniz',
          'aciklama':
              'Akşam servisi için okul idaresi tarafından izinli işaretlendiniz.',
        };
      }
      if (adim <= 2) {
        return {
          'binisAcik': true,
          'inisAcik': false,
          'kapaliMi': false,
          'baslik': 'Akşam Biniş Aktif',
          'aciklama': '3. Akşam Okuldan Biniş ($aksamBasStr - $akBitStr)',
          'binisMesaj': 'AKŞAM BİNDİ',
          'binisYeniAdim': 3,
        };
      }
      return {
        'binisAcik': false,
        'inisAcik': true,
        'kapaliMi': false,
        'baslik': 'Akşam İniş Aktif',
        'aciklama': '4. Akşam Köyde İniş ($akBitStr\'a kadar)',
        'inisMesaj': 'AKŞAM İNDİ',
        'inisYeniAdim': 4,
      };
    }

    return {
      'binisAcik': false,
      'inisAcik': false,
      'kapaliMi': true,
      'baslik': 'Sistem Kapandı',
      'aciklama':
          'Sistem $akBitStr itibarıyla tamamen kapandı. Bir sonraki okul günü $sbBasStr\'da açılacaktır.',
    };
  }

  Future<void> nfcIslemYap(String islemTuru) async {
    if (girisYapanOgrenci == null || token == null || islemYapiliyor) return;
    final adim = girisYapanOgrenci!.adim;
    if (adim >= 4) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Colors.teal,
          content: Text('Bugünkü tüm servis işlemleriniz tamamlandı.'),
        ),
      );
      return;
    }

    final zaman = _zamanDurumu(adim);
    String tabloyaGidecekMesaj = '';
    String yeniDurum = '';
    int hedefAdim = adim + 1;

    if (islemTuru == 'bindi') {
      if (zaman['binisAcik'] == true) {
        tabloyaGidecekMesaj = (zaman['binisMesaj'] ?? 'SABAH BİNDİ').toString();
        yeniDurum = 'serviste';
        hedefAdim = (zaman['binisYeniAdim'] as int?) ?? (adim + 1);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.orange.shade900,
            content: Text((zaman['aciklama'] ?? 'Biniş şu an kapalıdır.').toString()),
          ),
        );
        return;
      }
    } else {
      if (zaman['inisAcik'] == true) {
        tabloyaGidecekMesaj = (zaman['inisMesaj'] ?? 'SABAH İNDİ').toString();
        yeniDurum = 'indi';
        hedefAdim = (zaman['inisYeniAdim'] as int?) ?? (adim + 1);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.orange.shade900,
            content: Text((zaman['aciklama'] ?? 'İniş şu an kapalıdır.').toString()),
          ),
        );
        return;
      }
    }

    final paket = {
      'token': token,
      'okulNo': girisYapanOgrenci!.id,
      'plaka': girisYapanOgrenci!.plaka,
      'koy': girisYapanOgrenci!.koyDurak,
      'adSoyad': girisYapanOgrenci!.adSoyad,
      'sinif': girisYapanOgrenci!.sinif,
      'islem': tabloyaGidecekMesaj,
      'yontem': 'NFC (Öğrenci)',
      'ogretmen': aktifNobetciAd,
    };

    setState(() => islemYapiliyor = true);
    final res = await apiPost(paket);
    if (!mounted) return;
    setState(() => islemYapiliyor = false);

    if (res['basarili'] == true) {
      final now = DateTime.now().toUtc().add(const Duration(hours: 3));
      final saatFormat =
          (res['saat'] != null && res['saat'].toString().isNotEmpty)
              ? res['saat'].toString()
              : '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
      setState(() {
        girisYapanOgrenci!.adim = hedefAdim;
        girisYapanOgrenci!.durum = yeniDurum;
        girisYapanOgrenci!.saat = saatFormat;
        sonIslemDurumu = islemTuru;
        islemSaati = saatFormat;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.teal.shade800,
          content: Text('$tabloyaGidecekMesaj kaydedildi!'),
        ),
      );
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) setState(() => sonIslemDurumu = 'bekliyor');
      });
    } else if (res['agHatasi'] == true) {
      final yeniSayi = await OfflineKuyruk.ekle(paket, tabloyaGidecekMesaj);
      final trNow = DateTime.now().toUtc().add(const Duration(hours: 3));
      final saatFormat =
          '${trNow.hour.toString().padLeft(2, '0')}:${trNow.minute.toString().padLeft(2, '0')}';
      if (!mounted) return;
      setState(() {
        kuyrukSayisi = yeniSayi;
        girisYapanOgrenci!.adim = hedefAdim;
        girisYapanOgrenci!.durum = yeniDurum;
        girisYapanOgrenci!.saat = saatFormat;
        sonIslemDurumu = islemTuru;
        islemSaati = saatFormat;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.orange.shade900,
          content: Text(
            '📡 İnternet yok! $tabloyaGidecekMesaj ($saatFormat) cihazda saklandı, bağlantı gelince otomatik gönderilecek.',
          ),
        ),
      );
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) setState(() => sonIslemDurumu = 'bekliyor');
      });
    } else if (res['yetkisiz'] == true) {
      await ogrenciCikisYap();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Colors.orange,
            content: Text('Oturum süresi doldu, lütfen tekrar giriş yapınız.'),
          ),
        );
      }
    } else {
      if (res['yenile'] == true) {
        veriyiYenile(sessiz: true);
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade900,
          content: Text((res['hata'] ?? 'Kayıt gönderilemedi.').toString()),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (girisYapanOgrenci == null) {
      return Scaffold(
        backgroundColor: const Color(0xFF0F172A),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  mebLogoRozeti(),
                  const SizedBox(height: 16),
                  const Text(
                    'BALSUYU MESLEKİ VE TEKNİK ANADOLU LİSESİ',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      letterSpacing: 0.3,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Öğrenci Güvenli Girişi',
                    style: TextStyle(
                      color: Colors.tealAccent,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 28),
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.teal.withAlpha(77)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Okul Numaranız:',
                          style: TextStyle(color: Colors.grey, fontSize: 12),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: noController,
                          keyboardType: TextInputType.number,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Örn: 482',
                            hintStyle: const TextStyle(color: Colors.white24),
                            filled: true,
                            fillColor: const Color(0xFF0F172A),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Giriş Şifreniz (T.C. Son 4 Hanesi):',
                          style: TextStyle(color: Colors.grey, fontSize: 12),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: sifreController,
                          keyboardType: TextInputType.number,
                          obscureText: true,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                          decoration: InputDecoration(
                            hintText: '••••',
                            hintStyle: const TextStyle(color: Colors.white24),
                            filled: true,
                            fillColor: const Color(0xFF0F172A),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.teal.shade700,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(double.infinity, 46),
                          ),
                          icon: yukleniyor
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.login_rounded),
                          label: Text(
                            yukleniyor
                                ? 'Doğrulanıyor...'
                                : 'Cihazı Eşleştir ve Giriş Yap',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          onPressed: yukleniyor ? null : ogrenciGirisYap,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 30),
                  arslanogluGroupFooter(),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final soforAdi = ogrenciServisi?.soforAdi ?? 'Bilinmiyor';
    final soforTel = ogrenciServisi?.soforTel ?? '-';
    final adim = girisYapanOgrenci!.adim;
    final zaman = _zamanDurumu(adim);
    final bool kapaliMi = zaman['kapaliMi'] == true;
    final bool binisAktif = !islemYapiliyor && zaman['binisAcik'] == true;
    final bool inisAktif = !islemYapiliyor && zaman['inisAcik'] == true;

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14.0, vertical: 6.0),
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.teal.shade900.withAlpha(90),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.teal.withAlpha(77)),
                      ),
                      child: Row(
                        children: [
                          mebLogoRozeti(),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'BALSUYU MESLEKİ VE TEKNİK ANADOLU LİSESİ',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                    letterSpacing: 0.3,
                                  ),
                                ),
                                Text(
                                  'Nöbetçi: $aktifNobetciAd',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: Colors.tealAccent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.notifications_active_outlined,
                              color: Colors.amberAccent,
                              size: 18,
                            ),
                            tooltip: 'Bildirimleri Kontrol Et / Test',
                            onPressed: () async {
                              await BildirimYoneticisi.baslat(izinIste: true);
                              await fcmServisiniBaslat();
                              if (girisYapanOgrenci != null) {
                                await fcmKonulariniGuncelle(
                                  rol: 'ogrenci',
                                  plaka: girisYapanOgrenci!.plaka,
                                );
                              }
                              await BildirimYoneticisi
                                  .ogrenciBildirimleriniPlanla(
                                saatAyarlari,
                                zorla: true,
                              );
                              await arkaPlanBildirimServisiniBaslat();
                              final sayi = await BildirimYoneticisi
                                  .bekleyenBildirimSayisi();
                              await BildirimYoneticisi.anlikBildirimGoster(
                                9099,
                                '🔔 Bildirimler Aktif (Balsuyu MTAL)',
                                'Sabah ve akşam servis hatırlatmaları ($sayi alarm) ve kapalıyken arka plan duyuru kontrolü hazır!',
                              );
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  backgroundColor: Colors.teal.shade800,
                                  duration: const Duration(seconds: 4),
                                  content: Text(
                                    '🔔 $sayi sabah/akşam alarmı kuruldu ve test bildirimi gönderildi! (Kapalıyken düşmesi için telefon Pil ayarından uygulamayı "Kısıtlama Yok" yapabilirsiniz.)',
                                  ),
                                ),
                              );
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.refresh,
                                color: Colors.tealAccent, size: 18),
                            tooltip: 'Yenile',
                            onPressed: yukleniyor ? null : () => veriyiYenile(),
                          ),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.red.shade700,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                              minimumSize: const Size(48, 30),
                            ),
                            onPressed: acilDurumPenceresiAc,
                            child: const Text(
                              'SOS',
                              style: TextStyle(
                                  fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.logout,
                                color: Colors.white60, size: 18),
                            tooltip: 'Çıkış Yap',
                            onPressed: ogrenciCikisYap,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    duyurularBandiWidget(duyurular),
                    soforUyariBandiWidget(servisDurumu),
                    kuyrukBandiWidget(kuyrukSayisi, () => _kuyruguKontrolEt()),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.teal.withAlpha(55)),
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 20,
                            backgroundColor: Colors.teal.shade700,
                            child: const Icon(Icons.person,
                                color: Colors.white, size: 22),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  girisYapanOgrenci!.adSoyad,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                  ),
                                ),
                                Text(
                                  'No: ${girisYapanOgrenci!.id} | Sınıf: ${girisYapanOgrenci!.sinif} | Durak: ${girisYapanOgrenci!.koyDurak}',
                                  style: const TextStyle(
                                      fontSize: 11, color: Colors.grey),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    // BELİRGİN SERVİS PLAKA KARTI & GÜVENLİK UYARISI
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: Colors.amberAccent.withAlpha(180),
                          width: 1.5,
                        ),
                      ),
                      child: Column(
                        children: [
                          const Text(
                            'KAYITLI SERVİS PLAKANIZ',
                            style: TextStyle(
                              color: Colors.amberAccent,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.0,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border:
                                  Border.all(color: Colors.black87, width: 2),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 8),
                                  decoration: const BoxDecoration(
                                    color: Color(0xFF003399),
                                    borderRadius: BorderRadius.horizontal(
                                      left: Radius.circular(6),
                                    ),
                                  ),
                                  child: const Text(
                                    'TR',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 18, vertical: 6),
                                  child: Text(
                                    girisYapanOgrenci!.plaka,
                                    style: const TextStyle(
                                      color: Colors.black,
                                      fontSize: 21,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 1.8,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 7),
                            decoration: BoxDecoration(
                              color: Colors.red.shade900.withAlpha(110),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                  color: Colors.redAccent.withAlpha(160)),
                            ),
                            child: const Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(Icons.warning_amber_rounded,
                                        color: Colors.amberAccent, size: 15),
                                    SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        'Kesinlikle başka plakalı bir servise binmeyiniz! Farklı servise binmeniz halinde okul yoklamasında hata oluşacaktır.',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                SizedBox(height: 4),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(Icons.location_off_rounded,
                                        color: Colors.redAccent, size: 15),
                                    SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        'Sabah okul haricinde başka bir yerde kesinlikle inmeyiniz! (Akşam yalnızca kendi köy durağınızda ininiz.)',
                                        style: TextStyle(
                                          color: Color(0xFFFDE68A),
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFF162032),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white10),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.phone_in_talk_rounded,
                              color: Colors.tealAccent, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Şoför: $soforAdi',
                              style: const TextStyle(
                                  fontSize: 11, color: Colors.white70),
                            ),
                          ),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.green.shade700,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                            ),
                            icon: const Icon(Icons.call, size: 12),
                            label: const Text(
                              'Şoförü Ara',
                              style: TextStyle(
                                  fontSize: 10, fontWeight: FontWeight.bold),
                            ),
                            onPressed: () => telefonlaAra(context, soforTel),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (sonIslemDurumu == 'bekliyor') ...[
                      Container(
                        width: 118,
                        height: 118,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: (kapaliMi ? Colors.orange : Colors.teal)
                              .withAlpha(24),
                          border: Border.all(
                            color: (kapaliMi ? Colors.orange : Colors.teal)
                                .withAlpha(110),
                            width: 3,
                          ),
                        ),
                        child: Center(
                          child: islemYapiliyor
                              ? const CircularProgressIndicator(
                                  color: Colors.tealAccent)
                              : Icon(
                                  adim >= 4
                                      ? Icons.verified_rounded
                                      : (kapaliMi
                                          ? Icons.lock_clock_rounded
                                          : Icons.nfc_rounded),
                                  size: 58,
                                  color: kapaliMi
                                      ? Colors.orangeAccent
                                      : Colors.tealAccent,
                                ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        (zaman['baslik'] ?? 'NFC Okuyucu').toString(),
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                          color: kapaliMi ? Colors.orangeAccent : Colors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12.0),
                        child: Text(
                          (zaman['aciklama'] ?? '').toString(),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: kapaliMi
                                ? Colors.amber.shade200
                                : Colors.tealAccent,
                          ),
                        ),
                      ),
                    ] else ...[
                      Icon(
                        Icons.check_circle,
                        size: 68,
                        color: sonIslemDurumu == 'bindi'
                            ? Colors.greenAccent
                            : Colors.blueAccent,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        sonIslemDurumu == 'bindi'
                            ? 'Biniş Kaydedildi!'
                            : 'İniş Kaydedildi!',
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      Text(
                        'Saat: $islemSaati',
                        style: const TextStyle(
                            fontSize: 12, color: Colors.white70),
                      ),
                    ],
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14.0),
              child: Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: binisAktif
                            ? Colors.green.shade800
                            : Colors.grey.shade700,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                      ),
                      icon: const Icon(Icons.touch_app, size: 16),
                      label: const Text('Bindim (NFC)'),
                      onPressed:
                          binisAktif ? () => nfcIslemYap('bindi') : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: inisAktif
                            ? Colors.blue.shade800
                            : Colors.grey.shade700,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                      ),
                      icon: const Icon(Icons.touch_app, size: 16),
                      label: const Text('İndim (NFC)'),
                      onPressed: inisAktif ? () => nfcIslemYap('indi') : null,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            arslanogluGroupFooter(),
          ],
        ),
      ),
    );
  }
}

// ===========================================================================
// 2. VELİ TAKİP PANELİ
// ===========================================================================
class VeliPaneli extends StatefulWidget {
  const VeliPaneli({super.key});

  @override
  State<VeliPaneli> createState() => _VeliPaneliState();
}

class _VeliPaneliState extends State<VeliPaneli> {
  String? token;
  Ogrenci? veliOgrencisi;
  ServisHatti? ogrenciServisi;
  Map<String, String> servisDurumu = {};
  Map<String, dynamic>? duyuru;
  List<Map<String, dynamic>> duyurular = [];
  String aktifNobetciAd = 'Öğretmen';
  bool yukleniyor = false;
  Timer? otoYenileyici;

  final TextEditingController noController = TextEditingController();
  final TextEditingController telController = TextEditingController();

  @override
  void initState() {
    super.initState();
    kayitliVeliyiYukle();
    otoYenileyici = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted && token != null && veliOgrencisi != null && !yukleniyor) {
        veriyiYenile(sessiz: true);
      }
    });
  }

  @override
  void dispose() {
    otoYenileyici?.cancel();
    noController.dispose();
    telController.dispose();
    super.dispose();
  }

  void veriyiUygula(Map<String, dynamic> veri) {
    final ogrList = ogrencileriCoz(veri['ogrenciler']);
    final srvList = servisleriCoz(veri['servisler'], ogrList);
    final rawSrvDurum = veri['servisDurumu'];
    final Map<String, String> yeniSrvDurum = {};
    if (rawSrvDurum is Map) {
      rawSrvDurum.forEach((k, v) {
        yeniSrvDurum[k.toString()] = (v ?? '').toString();
      });
    }
    final rawDuyuru = veri['duyuru'];
    final yeniDuyurular = duyurulariCoz(veri);
    final yeniDuyuruMap = yeniDuyurular.isNotEmpty ? yeniDuyurular.first : null;
    setState(() {
      veliOgrencisi = ogrList.isNotEmpty ? ogrList.first : null;
      ogrenciServisi = srvList.isNotEmpty ? srvList.first : null;
      servisDurumu = yeniSrvDurum;
      duyuru = yeniDuyuruMap;
      duyurular = yeniDuyurular;
      aktifNobetciAd = aktifNobetciAdiniCoz(veri);
    });
    BildirimYoneticisi.duyuruKontrolEtVeBildir(yeniDuyuruMap);
    if (veliOgrencisi != null) {
      SharedPreferences.getInstance().then((prefs) {
        prefs.setString('balsuyu_aktif_rol', 'veli');
        prefs.setString('balsuyu_ogr_plaka', veliOgrencisi!.plaka);
      });
      fcmKonulariniGuncelle(
        rol: 'veli',
        plaka: veliOgrencisi!.plaka,
      );
      BildirimYoneticisi.soforUyariKontrolEtVeBildir(
        veliOgrencisi!.plaka,
        yeniSrvDurum,
      );
    }
  }

  Future<void> kayitliVeliyiYukle() async {
    final prefs = await SharedPreferences.getInstance();
    final kayitliNo = prefs.getString('balsuyu_veli_ogr_no');
    if (kayitliNo != null && mounted) noController.text = kayitliNo;
    final kayitliTok = prefs.getString('balsuyu_veli_token');
    if (kayitliTok == null || kayitliTok.isEmpty) return;

    if (mounted) setState(() => yukleniyor = true);
    final res = await apiGet({'islem': 'durum_getir', 'token': kayitliTok});
    if (!mounted) return;
    if (res['basarili'] == true) {
      token = kayitliTok;
      veriyiUygula(res);
    } else if (res['yetkisiz'] == true) {
      await prefs.remove('balsuyu_veli_token');
    }
    if (mounted) setState(() => yukleniyor = false);
  }

  Future<void> veriyiYenile({bool sessiz = false}) async {
    if (token == null) return;
    if (!sessiz && mounted) setState(() => yukleniyor = true);
    final res = await apiGet({'islem': 'durum_getir', 'token': token!});
    if (!mounted) return;
    if (res['basarili'] == true) {
      veriyiUygula(res);
    } else if (res['yetkisiz'] == true) {
      await veliCikisYap();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Colors.orange,
            content: Text('Oturum süresi doldu, lütfen tekrar giriş yapınız.'),
          ),
        );
      }
    } else if (!sessiz) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade900,
          content: Text((res['hata'] ?? 'Veriler yenilenemedi.').toString()),
        ),
      );
    }
    if (!sessiz && mounted) setState(() => yukleniyor = false);
  }

  Future<void> veliGirisYap() async {
    final girilenNo = noController.text.trim();
    final girilenTel = telController.text.trim();
    if (girilenNo.isEmpty || girilenTel.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Colors.red,
          content: Text('Okul numarası ve telefon boş bırakılamaz.'),
        ),
      );
      return;
    }

    setState(() => yukleniyor = true);
    final res = await apiPost({
      'islem': 'GIRIS_YAP',
      'rol': 'veli',
      'okulNo': girilenNo,
      'veliTel': girilenTel,
    });
    if (!mounted) return;
    setState(() => yukleniyor = false);

    if (res['basarili'] == true &&
        res['token'] != null &&
        res['veri'] is Map<String, dynamic>) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('balsuyu_veli_token', res['token'].toString());
      await prefs.setString('balsuyu_veli_ogr_no', girilenNo);
      token = res['token'].toString();
      telController.clear();
      veriyiUygula(res['veri'] as Map<String, dynamic>);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red,
          content: Text((res['hata'] ?? 'Giriş başarısız.').toString()),
        ),
      );
    }
  }

  Future<void> veliCikisYap() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('balsuyu_veli_token');
    if (!mounted) return;
    setState(() {
      token = null;
      veliOgrencisi = null;
      ogrenciServisi = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (veliOgrencisi == null) {
      return Scaffold(
        backgroundColor: const Color(0xFF0F172A),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  mebLogoRozeti(),
                  const SizedBox(height: 16),
                  const Text(
                    'BALSUYU MESLEKİ VE TEKNİK ANADOLU LİSESİ',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      letterSpacing: 0.3,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Veli Bilgilendirme ve Canlı Takip Girişi',
                    style: TextStyle(
                      color: Colors.tealAccent,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 28),
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.teal.withAlpha(77)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Öğrencinin Okul Numarası:',
                          style: TextStyle(color: Colors.grey, fontSize: 12),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: noController,
                          keyboardType: TextInputType.number,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Örn: 101',
                            hintStyle: const TextStyle(color: Colors.white24),
                            filled: true,
                            fillColor: const Color(0xFF0F172A),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Kayıtlı Telefon Numaranız:',
                          style: TextStyle(color: Colors.grey, fontSize: 12),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: telController,
                          keyboardType: TextInputType.phone,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Örn: 05551112233',
                            hintStyle: const TextStyle(color: Colors.white24),
                            filled: true,
                            fillColor: const Color(0xFF0F172A),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.teal.shade700,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(double.infinity, 46),
                          ),
                          icon: yukleniyor
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.family_restroom),
                          label: Text(
                            yukleniyor
                                ? 'Kontrol Ediliyor...'
                                : 'Öğrencimi Görüntüle',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          onPressed: yukleniyor ? null : veliGirisYap,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 30),
                  arslanogluGroupFooter(),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final soforAdi = ogrenciServisi?.soforAdi ?? 'Bilinmiyor';
    final soforTel = ogrenciServisi?.soforTel ?? '-';
    final adim = veliOgrencisi!.adim;
    final sonSaat = veliOgrencisi!.saat;

    return Scaffold(
      backgroundColor: const Color(0xFF0C0A09),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0D0B0A),
        foregroundColor: Colors.white,
        elevation: 2,
        shape: const Border(
          bottom: BorderSide(color: Color(0x8CD4AF37), width: 1.2),
        ),
        title: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFFD4AF37), width: 1.3),
              ),
              child: ClipOval(
                child: Image.asset('assets/arslanoglu_logo.jpg',
                    fit: BoxFit.cover),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'ARSLANOĞLU — VELİ TAKİP',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 11,
                      color: Color(0xFFFDE68A),
                      letterSpacing: 0.4,
                    ),
                  ),
                  Text(
                    'Nöbetçi: $aktifNobetciAd',
                    style:
                        const TextStyle(fontSize: 10, color: Color(0xFFA8A29E)),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon:
                const Icon(Icons.refresh, color: Colors.tealAccent, size: 20),
            tooltip: 'Canlı Yenile',
            onPressed: yukleniyor ? null : () => veriyiYenile(),
          ),
          IconButton(
            icon: const Icon(Icons.logout, color: Colors.white70, size: 20),
            tooltip: 'Çıkış Yap',
            onPressed: veliCikisYap,
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(14.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              duyurularBandiWidget(duyurular),
              soforUyariBandiWidget(servisDurumu),
              if (veliOgrencisi!.izinli.isNotEmpty)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.deepPurple.shade900.withAlpha(180),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.purpleAccent),
                  ),
                  child: Text(
                    '📋 İdare Bilgisi: Öğrenciniz bugün (${veliOgrencisi!.izinli == 'SABAH' ? 'Sabah' : (veliOgrencisi!.izinli == 'AKSAM' ? 'Akşam' : 'Tüm Gün')}) okul yönetimi tarafından İZİNLİ işaretlenmiştir.',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.teal.withAlpha(77)),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 24,
                      backgroundColor: Colors.teal.shade700,
                      child: const Icon(Icons.face_rounded,
                          color: Colors.white, size: 28),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            veliOgrencisi!.adSoyad,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'No: ${veliOgrencisi!.id} | Sınıf: ${veliOgrencisi!.sinif}',
                            style: TextStyle(
                                fontSize: 12, color: Colors.grey.shade400),
                          ),
                          Text(
                            'Bindiği Durak: ${veliOgrencisi!.koyDurak}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.tealAccent,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          if (sonSaat.isNotEmpty)
                            Text(
                              'Son Hareket Saati: $sonSaat',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.amberAccent,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              _zamanCizelgesiSatiri(
                '1. Sabah Köyden Biniş',
                'Öğrenci köy durağından servise bindi.',
                adim >= 1,
                adim == 1 ? sonSaat : '',
              ),
              _zamanCizelgesiSatiri(
                '2. Sabah Okula Varış',
                'Öğrenci okula ulaştı, derste.',
                adim >= 2,
                adim == 2 ? sonSaat : '',
              ),
              _zamanCizelgesiSatiri(
                '3. Akşam Okuldan Çıkış',
                'Öğrenci okul çıkışı servise bindi, köye geliyor.',
                adim >= 3,
                adim == 3 ? sonSaat : '',
              ),
              _zamanCizelgesiSatiri(
                '4. Akşam Köye Varış',
                'Öğrenci köy durağında indi, eve ulaştı.',
                adim >= 4,
                adim == 4 ? sonSaat : '',
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white10),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Plaka: ${veliOgrencisi!.plaka} | Şoför: $soforAdi',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            'Şoför Tel: $soforTel',
                            style: TextStyle(
                                color: Colors.grey.shade400, fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green.shade700,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                      ),
                      icon: const Icon(Icons.phone, size: 14),
                      label: const Text(
                        'Şoförü Ara',
                        style: TextStyle(
                            fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                      onPressed: () => telefonlaAra(context, soforTel),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              arslanogluGroupFooter(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _zamanCizelgesiSatiri(
    String baslik,
    String aciklama,
    bool tamamlandi,
    String saatEtiket,
  ) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: tamamlandi
            ? Colors.teal.shade900.withAlpha(80)
            : const Color(0xFF1E293B).withAlpha(130),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: tamamlandi ? Colors.tealAccent.withAlpha(130) : Colors.white10,
        ),
      ),
      child: Row(
        children: [
          Icon(
            tamamlandi
                ? Icons.check_circle_rounded
                : Icons.radio_button_unchecked_rounded,
            color: tamamlandi ? Colors.tealAccent : Colors.grey.shade600,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  baslik,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: tamamlandi ? Colors.white : Colors.grey,
                  ),
                ),
                Text(
                  aciklama,
                  style: TextStyle(
                    fontSize: 10,
                    color: tamamlandi ? Colors.white70 : Colors.grey.shade600,
                  ),
                ),
              ],
            ),
          ),
          if (saatEtiket.isNotEmpty)
            Text(
              saatEtiket,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: Colors.tealAccent,
              ),
            ),
        ],
      ),
    );
  }
}

// ===========================================================================
// 3. ŞOFÖR PANELİ
// ===========================================================================
class SoforPaneli extends StatefulWidget {
  const SoforPaneli({super.key});

  @override
  State<SoforPaneli> createState() => _SoforPaneliState();
}

class _SoforPaneliState extends State<SoforPaneli> {
  String? token;
  ServisHatti? soforServisi;
  Map<String, String> servisDurumu = {};
  Map<String, dynamic>? aktifNobetci;
  Map<String, dynamic>? duyuru;
  List<Map<String, dynamic>> duyurular = [];
  String seciliFiltre = 'tumu';
  bool yukleniyor = false;
  bool islemYapiliyor = false;
  Timer? otoYenileyici;

  final TextEditingController telController = TextEditingController();

  @override
  void initState() {
    super.initState();
    kayitliSoforuYukle();
    otoYenileyici = Timer.periodic(const Duration(seconds: 6), (_) {
      if (mounted &&
          token != null &&
          soforServisi != null &&
          !yukleniyor &&
          !islemYapiliyor) {
        veriyiYenile(sessiz: true);
      }
    });
  }

  @override
  void dispose() {
    otoYenileyici?.cancel();
    telController.dispose();
    super.dispose();
  }

  void veriyiUygula(Map<String, dynamic> veri) {
    final ogrList = ogrencileriCoz(veri['ogrenciler']);
    final srvList = servisleriCoz(veri['servisler'], ogrList);
    final rawSrvDurum = veri['servisDurumu'];
    final Map<String, String> yeniSrvDurum = {};
    if (rawSrvDurum is Map) {
      rawSrvDurum.forEach((k, v) {
        yeniSrvDurum[k.toString()] = (v ?? '').toString();
      });
    }
    final rawDuyuru = veri['duyuru'];
    final yeniDuyurular = duyurulariCoz(veri);
    final yeniDuyuruMap = yeniDuyurular.isNotEmpty ? yeniDuyurular.first : null;
    final rawNobet = veri['aktifNobetci'];
    final yeniNobetMap =
        rawNobet is Map ? Map<String, dynamic>.from(rawNobet) : null;
    final yeniServis = srvList.isNotEmpty ? srvList.first : null;
    setState(() {
      soforServisi = yeniServis;
      servisDurumu = yeniSrvDurum;
      aktifNobetci = yeniNobetMap;
      duyuru = yeniDuyuruMap;
      duyurular = yeniDuyurular;
    });
    BildirimYoneticisi.duyuruKontrolEtVeBildir(yeniDuyuruMap);
    if (yeniServis != null) {
      SharedPreferences.getInstance().then((prefs) {
        prefs.setString('balsuyu_aktif_rol', 'sofor');
        prefs.setString('balsuyu_ogr_plaka', yeniServis.plaka);
      });
      fcmKonulariniGuncelle(
        rol: 'sofor',
        plaka: yeniServis.plaka,
      );
      BildirimYoneticisi.hareketOnayiKontrolEtVeBildir(
        yeniServis.plaka,
        yeniSrvDurum,
      );
    }
  }

  bool _aksamModuMu(List<Ogrenci> ogrenciler) {
    final tr = DateTime.now().toUtc().add(const Duration(hours: 3));
    if (tr.hour >= 12) return true;
    if ((servisDurumu['aksamHareket'] ?? '').isNotEmpty) return true;
    if ((servisDurumu['sabahTamam'] ?? '').isNotEmpty) return true;
    return ogrenciler.any((o) => o.adim >= 2);
  }

  String _ogrenciKategori(Ogrenci ogr, bool aksamModu) {
    if (aksamModu) {
      if (ogr.izinli == 'TUM_GUN' || ogr.izinli == 'AKSAM') return 'izinli';
      if (ogr.adim >= 4) return 'indi';
      if (ogr.adim == 3) return 'aracta';
      return 'eksik';
    } else {
      if (ogr.izinli == 'TUM_GUN' || ogr.izinli == 'SABAH') return 'izinli';
      if (ogr.adim >= 2) return 'indi';
      if (ogr.adim == 1) return 'aracta';
      return 'eksik';
    }
  }

  int _kategoriOncelik(String kat) {
    switch (kat) {
      case 'eksik':
        return 0;
      case 'aracta':
        return 1;
      case 'indi':
        return 2;
      default:
        return 3;
    }
  }

  Future<void> _sayimTamamGonder({
    required int aracta,
    required int eksik,
    required int izinli,
    required bool aksamModu,
  }) async {
    if (token == null || soforServisi == null || islemYapiliyor) return;
    setState(() => islemYapiliyor = true);
    final ozetMesaj =
        '${aksamModu ? 'Akşam' : 'Sabah'} sayımı tamam: $aracta araçta, $eksik eksik, $izinli izinli';
    final res = await apiPost({
      'token': token,
      'islem': 'SOFOR_SAYIM_TAMAM',
      'mesaj': ozetMesaj,
      'plaka': soforServisi!.plaka,
      'koy': soforServisi!.guzergah,
      'adSoyad': 'Şoför: ${soforServisi!.soforAdi}',
      'yontem': 'Şoför Sayım Onayı',
      'ogretmen': soforServisi!.soforAdi,
    });
    if (!mounted) return;
    setState(() => islemYapiliyor = false);
    if (res['basarili'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.teal.shade800,
          content: const Text(
            '✅ Sayım bildiriminiz nöbetçi öğretmene ve müdüre iletildi! Öğretmen QR okutarak hareket onayı verecektir.',
          ),
        ),
      );
      veriyiYenile(sessiz: true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade900,
          content: Text((res['hata'] ?? 'Bildirim gönderilemedi.').toString()),
        ),
      );
    }
  }

  Future<void> _soforDurumGonder(String durumTuru, String mesaj) async {
    if (token == null || soforServisi == null) return;
    final res = await apiPost({
      'token': token,
      'islem': 'SOFOR_DURUM_BILDIR',
      'durumTuru': durumTuru,
      'mesaj': mesaj,
      'plaka': soforServisi!.plaka,
      'koy': soforServisi!.guzergah,
      'adSoyad': 'Şoför: ${soforServisi!.soforAdi}',
      'yontem': 'Şoför Bildirimi',
      'ogretmen': soforServisi!.soforAdi,
    });
    if (!mounted) return;
    if (res['basarili'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor:
              durumTuru == 'ARIZA' ? Colors.red.shade900 : Colors.teal.shade800,
          content: Text(
            durumTuru == 'NORMAL'
                ? '✅ Normal sefere dönüldüğü bildirildi.'
                : '✅ Bildiriminiz idareye, öğretmenlere ve velilere iletildi!',
          ),
        ),
      );
      veriyiYenile(sessiz: true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade900,
          content: Text((res['hata'] ?? 'Bildirim gönderilemedi.').toString()),
        ),
      );
    }
  }

  void soforDurumPenceresiAc() {
    final notController = TextEditingController();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1E293B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 20,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.amberAccent,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              '⚠️ GECİKME / ARIZA BİLDİRİMİ',
              style: TextStyle(
                color: Colors.amberAccent,
                fontWeight: FontWeight.bold,
                fontSize: 15,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Bildiriminiz anında okul müdürüne, nöbetçi öğretmene ve velilere görünür.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70, fontSize: 11),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: notController,
              style: const TextStyle(color: Colors.white, fontSize: 12),
              decoration: InputDecoration(
                hintText: 'İsteğe bağlı kısa açıklama (örn: 15 dk gecikme)...',
                hintStyle: const TextStyle(color: Colors.white38, fontSize: 11),
                filled: true,
                fillColor: const Color(0xFF0F172A),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.amber.shade800,
                foregroundColor: Colors.white,
                minimumSize: const Size(double.infinity, 44),
              ),
              icon: const Icon(Icons.schedule_rounded, size: 18),
              label: const Text(
                'Trafik / Yol Nedeniyle Gecikme (10-15 dk)',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
              ),
              onPressed: () {
                final not = notController.text.trim();
                Navigator.pop(ctx);
                _soforDurumGonder(
                  'GECIKME',
                  not.isNotEmpty ? not : 'Trafik / yol nedeniyle 10-15 dk gecikme',
                );
              },
            ),
            const SizedBox(height: 8),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade800,
                foregroundColor: Colors.white,
                minimumSize: const Size(double.infinity, 44),
              ),
              icon: const Icon(Icons.build_circle_rounded, size: 18),
              label: const Text(
                'Araç Arızası Bildir (İdareye Acil E-Posta)',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
              ),
              onPressed: () {
                final not = notController.text.trim();
                Navigator.pop(ctx);
                _soforDurumGonder(
                  'ARIZA',
                  not.isNotEmpty ? not : 'Araç arızası oluştu, yedek araç/destek gerekebilir',
                );
              },
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.greenAccent,
                side: const BorderSide(color: Colors.greenAccent),
                minimumSize: const Size(double.infinity, 40),
              ),
              icon: const Icon(Icons.check_circle_outline, size: 18),
              label: const Text(
                'Sorun Giderildi — Normal Sefere Dönüldü',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
              ),
              onPressed: () {
                Navigator.pop(ctx);
                _soforDurumGonder('NORMAL', 'Normal seferde');
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> kayitliSoforuYukle() async {
    final prefs = await SharedPreferences.getInstance();
    final kayitliTok = prefs.getString('balsuyu_sofor_token');
    if (kayitliTok == null || kayitliTok.isEmpty) return;

    if (mounted) setState(() => yukleniyor = true);
    final res = await apiGet({'islem': 'durum_getir', 'token': kayitliTok});
    if (!mounted) return;
    if (res['basarili'] == true) {
      token = kayitliTok;
      veriyiUygula(res);
    } else if (res['yetkisiz'] == true) {
      await prefs.remove('balsuyu_sofor_token');
    }
    if (mounted) setState(() => yukleniyor = false);
  }

  Future<void> veriyiYenile({bool sessiz = false}) async {
    if (token == null) return;
    if (!sessiz && mounted) setState(() => yukleniyor = true);
    final res = await apiGet({'islem': 'durum_getir', 'token': token!});
    if (!mounted) return;
    if (res['basarili'] == true) {
      veriyiUygula(res);
    } else if (res['yetkisiz'] == true) {
      await soforCikisYap();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Colors.orange,
            content: Text('Oturum süresi doldu, lütfen tekrar giriş yapınız.'),
          ),
        );
      }
    } else if (!sessiz) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade900,
          content: Text((res['hata'] ?? 'Veriler yenilenemedi.').toString()),
        ),
      );
    }
    if (!sessiz && mounted) setState(() => yukleniyor = false);
  }

  Future<void> soforGirisYap() async {
    final girilenTel = telController.text.trim();
    if (girilenTel.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Colors.red,
          content: Text('Lütfen telefon numaranızı giriniz.'),
        ),
      );
      return;
    }

    setState(() => yukleniyor = true);
    final res = await apiPost({
      'islem': 'GIRIS_YAP',
      'rol': 'sofor',
      'soforTel': girilenTel,
    });
    if (!mounted) return;
    setState(() => yukleniyor = false);

    if (res['basarili'] == true &&
        res['token'] != null &&
        res['veri'] is Map<String, dynamic>) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('balsuyu_sofor_token', res['token'].toString());
      token = res['token'].toString();
      telController.clear();
      veriyiUygula(res['veri'] as Map<String, dynamic>);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red,
          content: Text((res['hata'] ?? 'Giriş başarısız.').toString()),
        ),
      );
    }
  }

  Future<void> soforCikisYap() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('balsuyu_sofor_token');
    if (!mounted) return;
    setState(() {
      token = null;
      soforServisi = null;
    });
  }

  void yedekQrPenceresiAc() {
    if (soforServisi == null) return;
    final plaka = soforServisi!.plaka;
    final normPlaka = normalizePlaka(plaka);
    final qrKodVerisi = 'BALSUYU_SERVIS_$normPlaka';

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E293B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.amber,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'SERVİS YEDEK QR KODU',
              style: TextStyle(
                color: Colors.amberAccent,
                fontWeight: FontWeight.w900,
                fontSize: 16,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.black87, width: 1.5),
              ),
              child: Text(
                plaka,
                style: const TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.w900,
                  fontSize: 17,
                  letterSpacing: 1.4,
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Araçtaki QR kod zarar gördüyse veya okunamıyorsa bu ekranı nöbetçi öğretmenin telefonuna tutunuz.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70, fontSize: 11.5),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
              ),
              child: QrImageView(
                data: qrKodVerisi,
                version: QrVersions.auto,
                size: 230,
                backgroundColor: Colors.white,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              qrKodVerisi,
              style: const TextStyle(
                color: Colors.tealAccent,
                fontWeight: FontWeight.bold,
                fontSize: 12,
                letterSpacing: 1,
              ),
            ),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (soforServisi == null) {
      return Scaffold(
        backgroundColor: const Color(0xFF0F172A),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  mebLogoRozeti(),
                  const SizedBox(height: 16),
                  const Text(
                    'BALSUYU MESLEKİ VE TEKNİK ANADOLU LİSESİ',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Servis Kaptanı / Şoför Girişi',
                    style: TextStyle(
                      color: Colors.amberAccent,
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 28),
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.amber.withAlpha(77)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Sistemde Kayıtlı Telefon Numaranız:',
                          style: TextStyle(color: Colors.grey, fontSize: 12),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: telController,
                          keyboardType: TextInputType.phone,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Örn: 05551234567',
                            hintStyle: const TextStyle(color: Colors.white24),
                            filled: true,
                            fillColor: const Color(0xFF0F172A),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.amber.shade700,
                            foregroundColor: Colors.black87,
                            minimumSize: const Size(double.infinity, 46),
                          ),
                          icon: yukleniyor
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.black87,
                                  ),
                                )
                              : const Icon(Icons.directions_bus_rounded),
                          label: Text(
                            yukleniyor
                                ? 'Kontrol Ediliyor...'
                                : 'Servisimi Aç ve Başla',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          onPressed: yukleniyor ? null : soforGirisYap,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 30),
                  arslanogluGroupFooter(),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final ogrenciler = soforServisi!.ogrenciler;
    final bool aksamModu = _aksamModuMu(ogrenciler);
    final String sabahGeldiSaat = servisDurumu['sabahGeldi'] ?? '';
    final String sabahTamamSaat = servisDurumu['sabahTamam'] ?? '';
    final String aksamHareketSaat = servisDurumu['aksamHareket'] ?? '';
    final String soforSayimSaat = servisDurumu['soforSayimSaat'] ?? '';
    final bool aksamOnayli = aksamHareketSaat.isNotEmpty;

    int aractaSay = 0;
    int eksikSay = 0;
    int indiSay = 0;
    int izinliSay = 0;
    for (final o in ogrenciler) {
      switch (_ogrenciKategori(o, aksamModu)) {
        case 'aracta':
          aractaSay++;
          break;
        case 'eksik':
          eksikSay++;
          break;
        case 'indi':
          indiSay++;
          break;
        case 'izinli':
          izinliSay++;
          break;
      }
    }

    final int beklenenToplam = ogrenciler.length - izinliSay;
    final bool aksamSeferBitti =
        aksamModu && aksamOnayli && aractaSay == 0 && indiSay > 0;

    final List<Ogrenci> siraliOgrenciler = List<Ogrenci>.from(ogrenciler)
      ..sort((a, b) {
        final pa = _kategoriOncelik(_ogrenciKategori(a, aksamModu));
        final pb = _kategoriOncelik(_ogrenciKategori(b, aksamModu));
        if (pa != pb) return pa.compareTo(pb);
        return a.adSoyad.compareTo(b.adSoyad);
      });

    final List<Ogrenci> gosterilecekler = siraliOgrenciler.where((o) {
      final kat = _ogrenciKategori(o, aksamModu);
      if (seciliFiltre == 'eksik') return kat == 'eksik';
      if (seciliFiltre == 'aracta') return kat == 'aracta';
      if (seciliFiltre == 'indi_izinli') {
        return kat == 'indi' || kat == 'izinli';
      }
      return true;
    }).toList();

    final String nobetciAdi =
        (aktifNobetci?['ogretmen'] ?? 'Nöbetçi Öğretmen').toString();
    final String nobetciTel = (aktifNobetci?['telefon'] ?? '').toString();

    Widget miniSayacKutusu(
      String etiket,
      int sayi,
      Color renk,
      String filtreAnahtar,
    ) {
      final secili = seciliFiltre == filtreAnahtar;
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => setState(
            () => seciliFiltre = secili ? 'tumu' : filtreAnahtar,
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
            decoration: BoxDecoration(
              color: secili ? renk.withAlpha(65) : const Color(0xFF0F172A),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: secili ? renk : renk.withAlpha(110),
                width: secili ? 1.8 : 1,
              ),
            ),
            child: Column(
              children: [
                Text(
                  '$sayi',
                  style: TextStyle(
                    color: renk,
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                Text(
                  etiket,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 9.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget filtreCipi(String anahtar, String etiket, Color renk) {
      final secili = seciliFiltre == anahtar;
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ChoiceChip(
          selected: secili,
          selectedColor: renk.withAlpha(200),
          backgroundColor: const Color(0xFF1E293B),
          side: BorderSide(color: secili ? renk : Colors.white24),
          label: Text(
            etiket,
            style: TextStyle(
              color: secili ? Colors.white : Colors.white70,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
          onSelected: (_) => setState(() => seciliFiltre = anahtar),
        ),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFF0C0A09),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0D0B0A),
        foregroundColor: Colors.white,
        elevation: 2,
        shape: const Border(
          bottom: BorderSide(color: Color(0x8CD4AF37), width: 1.2),
        ),
        title: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFFD4AF37), width: 1.3),
              ),
              child: ClipOval(
                child: Image.asset('assets/arslanoglu_logo.jpg',
                    fit: BoxFit.cover),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${soforServisi!.plaka} — Kaptan Paneli',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 12.5,
                      color: Color(0xFFFDE68A),
                    ),
                  ),
                  Text(
                    '${soforServisi!.soforAdi} • ${aksamModu ? '🌇 Akşam Seferi' : '🌅 Sabah Seferi'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(fontSize: 10, color: Color(0xFFA8A29E)),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.warning_amber_rounded,
                color: Colors.orangeAccent, size: 24),
            tooltip: 'Gecikme / Arıza Bildir',
            onPressed: soforDurumPenceresiAc,
          ),
          IconButton(
            icon:
                const Icon(Icons.refresh, color: Colors.tealAccent, size: 22),
            tooltip: 'Yenile',
            onPressed: yukleniyor ? null : () => veriyiYenile(),
          ),
          IconButton(
            icon: const Icon(Icons.qr_code_2_rounded,
                color: Colors.amberAccent, size: 26),
            tooltip: 'Yedek QR Kodumu Göster',
            onPressed: yedekQrPenceresiAc,
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'Çıkış',
            onPressed: soforCikisYap,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Column(
                children: [
                  duyurularBandiWidget(duyurular),
                  soforUyariBandiWidget(servisDurumu),

                  // 1. ÖĞRETMEN QR HAREKET ONAYI DURUM BANDI
                  if (aksamModu)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: aksamOnayli
                            ? Colors.green.shade900.withAlpha(220)
                            : const Color(0xFF7C2D12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: aksamOnayli
                              ? Colors.greenAccent
                              : Colors.amberAccent,
                          width: 1.5,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            aksamOnayli
                                ? Icons.verified_rounded
                                : Icons.qr_code_scanner_rounded,
                            color: aksamOnayli
                                ? Colors.greenAccent
                                : Colors.amberAccent,
                            size: 26,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  aksamOnayli
                                      ? '✅ ÖĞRETMEN QR ONAYI VERİLDİ ($aksamHareketSaat)'
                                      : '⏳ ÖĞRETMEN QR HAREKET ONAYI BEKLENİYOR',
                                  style: TextStyle(
                                    color: aksamOnayli
                                        ? Colors.greenAccent
                                        : Colors.amberAccent,
                                    fontWeight: FontWeight.w900,
                                    fontSize: 11.5,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  aksamOnayli
                                      ? 'Güvenle hareket edebilirsiniz. Köy inişleri canlı takip edilir.'
                                      : 'Hareket etmeyiniz! Nöbetçi öğretmen araçtaki veya "QR Oluştur" ekranındaki kodu okutarak onay verecektir.',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (!aksamOnayli) ...[
                            const SizedBox(width: 6),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.amber.shade700,
                                foregroundColor: Colors.black87,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 6,
                                ),
                                minimumSize: const Size(0, 32),
                              ),
                              onPressed: yedekQrPenceresiAc,
                              child: const Text(
                                'QR Göster',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 10,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    )
                  else
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.teal.shade700),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            sabahGeldiSaat.isNotEmpty
                                ? '🏫 Okula Giriş: ✅ $sabahGeldiSaat'
                                : '🌅 Sabah Seferi — Okula Gidiş',
                            style: TextStyle(
                              color: sabahGeldiSaat.isNotEmpty
                                  ? Colors.greenAccent
                                  : Colors.tealAccent,
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                            ),
                          ),
                          Text(
                            sabahTamamSaat.isNotEmpty
                                ? '🏁 İndirme: $sabahTamamSaat'
                                : 'İndirme: Bekliyor',
                            style: TextStyle(
                              color: sabahTamamSaat.isNotEmpty
                                  ? Colors.lightBlueAccent
                                  : Colors.white60,
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),

                  // 2. BÜYÜK "ARKANI DÖN & SAY" CANLI SAYAÇ PANELİ
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: aksamSeferBitti
                          ? Colors.green.shade900.withAlpha(180)
                          : const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: aksamSeferBitti
                            ? Colors.greenAccent
                            : (eksikSay > 0
                                ? Colors.redAccent.withAlpha(180)
                                : Colors.tealAccent.withAlpha(150)),
                        width: 1.4,
                      ),
                    ),
                    child: Column(
                      children: [
                        if (aksamSeferBitti)
                          const Column(
                            children: [
                              Icon(Icons.check_circle_rounded,
                                  color: Colors.greenAccent, size: 32),
                              SizedBox(height: 4),
                              Text(
                                '🏁 ARAÇ BOŞ — SEFER TAMAMLANDI',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.greenAccent,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 14,
                                ),
                              ),
                              Text(
                                'Tüm öğrenciler köy duraklarında indi. Hayırlı akşamlar!',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 10.5,
                                ),
                              ),
                            ],
                          )
                        else
                          Row(
                            children: [
                              Container(
                                width: 64,
                                height: 64,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0F172A),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: Colors.greenAccent,
                                    width: 2,
                                  ),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      '$aractaSay',
                                      style: const TextStyle(
                                        color: Colors.greenAccent,
                                        fontSize: 28,
                                        fontWeight: FontWeight.w900,
                                        height: 1.0,
                                      ),
                                    ),
                                    const Text(
                                      'KİŞİ',
                                      style: TextStyle(
                                        color: Colors.white70,
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      (aksamModu && aksamOnayli)
                                          ? 'ARAÇTA KALAN ÖĞRENCİ'
                                          : 'ŞU AN ARAÇTA OLMASI GEREKEN',
                                      style: const TextStyle(
                                        color: Colors.amberAccent,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 0.4,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      (aksamModu && aksamOnayli)
                                          ? 'Duraklarda inenler otomatik düşer. Son durakta 0 olmalı.'
                                          : 'Arkanıza dönüp sayınız • Beklenen: $beklenenToplam (İzinli: $izinliSay)',
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            miniSayacKutusu(
                                'Araçta', aractaSay, Colors.greenAccent, 'aracta'),
                            const SizedBox(width: 6),
                            miniSayacKutusu(
                                'Eksik', eksikSay, Colors.redAccent, 'eksik'),
                            const SizedBox(width: 6),
                            miniSayacKutusu('İndi', indiSay,
                                Colors.lightBlueAccent, 'indi_izinli'),
                            const SizedBox(width: 6),
                            miniSayacKutusu('İzinli', izinliSay,
                                Colors.purpleAccent, 'indi_izinli'),
                          ],
                        ),
                      ],
                    ),
                  ),

                  // 3. ŞOFÖR SAYIM TAMAM, SERVİS QR OLUŞTUR & NÖBETÇİ ARA BUTONLARI
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: aksamOnayli
                                ? Colors.green.shade800
                                : (soforSayimSaat.isNotEmpty
                                    ? Colors.teal.shade800
                                    : Colors.amber.shade700),
                            foregroundColor: (aksamOnayli ||
                                    soforSayimSaat.isNotEmpty)
                                ? Colors.white
                                : Colors.black87,
                            padding: const EdgeInsets.symmetric(
                              vertical: 10,
                              horizontal: 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          icon: Icon(
                            aksamOnayli
                                ? Icons.check_circle
                                : Icons.front_hand_rounded,
                            size: 16,
                          ),
                          label: Text(
                            aksamOnayli
                                ? 'Sefer Onaylı ($aksamHareketSaat)'
                                : (soforSayimSaat.isNotEmpty
                                    ? 'Sayım Bildirildi ($soforSayimSaat)'
                                    : 'Sayım Tamam — Onay İste'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 11,
                            ),
                          ),
                          onPressed: (aksamOnayli || islemYapiliyor)
                              ? null
                              : () => _sayimTamamGonder(
                                    aracta: aractaSay,
                                    eksik: eksikSay,
                                    izinli: izinliSay,
                                    aksamModu: aksamModu,
                                  ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0F766E),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              vertical: 10,
                              horizontal: 6,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          icon: const Icon(Icons.qr_code_2_rounded, size: 16),
                          label: const Text(
                            'QR Oluştur',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                            ),
                          ),
                          onPressed: yedekQrPenceresiAc,
                        ),
                      ),
                      const SizedBox(width: 6),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0369A1),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            vertical: 10,
                            horizontal: 10,
                          ),
                          minimumSize: const Size(0, 40),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: () {
                          if (nobetciTel.trim().isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                backgroundColor: Colors.orange.shade900,
                                content: Text(
                                  '$nobetciAdi için sistemde telefon kayıtlı değil.',
                                ),
                              ),
                            );
                          } else {
                            telefonlaAra(context, nobetciTel);
                          }
                        },
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.call_rounded, size: 15),
                            SizedBox(width: 4),
                            Text(
                              'Nöbetçi',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 10.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),

                  // 4. AKILLI FİLTRE SEKMELERİ
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        filtreCipi(
                            'tumu', 'Tümü (${ogrenciler.length})', Colors.teal),
                        filtreCipi(
                            'eksik', '🔴 Eksik ($eksikSay)', Colors.red.shade700),
                        filtreCipi('aracta', '🟢 Araçta ($aractaSay)',
                            Colors.green.shade700),
                        filtreCipi(
                            'indi_izinli',
                            '🔵 İndi / 🟣 İzinli (${indiSay + izinliSay})',
                            Colors.blue.shade700),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // 5. GELİŞMİŞ ÖĞRENCİ KARTLARI (KVKK MASKELİ + EKSİKLER EN ÜSTTE)
            Expanded(
              child: gosterilecekler.isEmpty
                  ? Center(
                      child: Text(
                        seciliFiltre == 'eksik'
                            ? '🎉 Eksik öğrenci yok!'
                            : 'Bu filtrede öğrenci bulunmamaktadır.',
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                      itemCount: gosterilecekler.length,
                      itemBuilder: (context, index) {
                        final ogr = gosterilecekler[index];
                        final kat = _ogrenciKategori(ogr, aksamModu);
                        final bool izinliMi = kat == 'izinli';
                        final bool eksikMi = kat == 'eksik';
                        final bool aractaMi = kat == 'aracta';

                        late final Color rozetRenk;
                        late final Color kartBg;
                        late final String durumMetin;
                        if (izinliMi) {
                          rozetRenk = Colors.purpleAccent;
                          kartBg = const Color(0xFF2E1065);
                          durumMetin = ogr.izinli == 'SABAH'
                              ? '🟣 İZİNLİ (Sabah)'
                              : (ogr.izinli == 'AKSAM'
                                  ? '🟣 İZİNLİ (Akşam)'
                                  : '🟣 İZİNLİ (Tüm Gün)');
                        } else if (eksikMi) {
                          rozetRenk = Colors.redAccent;
                          kartBg = const Color(0xFF2B1217);
                          durumMetin = aksamModu
                              ? (ogr.adim == 2
                                  ? '🔴 AKŞAM BİNMESİ BEKLENİYOR'
                                  : '🔴 BİNMEDİ (EKSİK)')
                              : '🔴 BİNMEDİ (EKSİK)';
                        } else if (aractaMi) {
                          rozetRenk = Colors.greenAccent;
                          kartBg = const Color(0xFF0F2922);
                          durumMetin =
                              '🟢 ARAÇTA${ogr.saat.isNotEmpty ? ' (${ogr.saat})' : ''}';
                        } else {
                          rozetRenk = Colors.lightBlueAccent;
                          kartBg = const Color(0xFF172536);
                          durumMetin = ogr.adim >= 4
                              ? '🏠 KÖYDE İNDİ${ogr.saat.isNotEmpty ? ' (${ogr.saat})' : ''}'
                              : '🔵 OKULDA İNDİ${ogr.saat.isNotEmpty ? ' (${ogr.saat})' : ''}';
                        }

                        return Card(
                          color: kartBg,
                          margin: const EdgeInsets.only(bottom: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(
                              color: rozetRenk.withAlpha(110),
                              width: eksikMi ? 1.4 : 1,
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              maskeleSoyad(ogr.adSoyad),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.w900,
                                                fontSize: 14,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: Colors.white12,
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              '${ogr.sinif} • No:${ogr.id}',
                                              style: const TextStyle(
                                                color: Colors.amberAccent,
                                                fontSize: 10,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        '📍 Durak: ${ogr.koyDurak}',
                                        style: const TextStyle(
                                          color: Colors.white70,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                      const SizedBox(height: 5),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: rozetRenk.withAlpha(35),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          border: Border.all(
                                            color: rozetRenk.withAlpha(140),
                                          ),
                                        ),
                                        child: Text(
                                          durumMetin,
                                          style: TextStyle(
                                            color: rozetRenk,
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: Colors.teal.shade800,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 10,
                                    ),
                                    minimumSize: const Size(0, 38),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                  icon: const Icon(Icons.phone, size: 15),
                                  label: const Text(
                                    'Ara',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                    ),
                                  ),
                                  onPressed: () => akilliAramaPenceresi(
                                    context,
                                    maskeleSoyad(ogr.adSoyad),
                                    ogr.veliTel,
                                    ogr.ogrenciTel,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// ===========================================================================
// 4. ÖĞRETMEN (NÖBETÇİ) PANELİ
// ===========================================================================
class OgretmenPaneli extends StatefulWidget {
  const OgretmenPaneli({super.key});

  @override
  State<OgretmenPaneli> createState() => _OgretmenPaneliState();
}

class _OgretmenPaneliState extends State<OgretmenPaneli> {
  String? token;
  bool girisYapildi = false;
  bool yukleniyor = false;
  bool islemYapiliyor = false;
  String bugunGun = getBugununGunu();
  List<NobetciOgretmen> nobetciler = [];
  NobetciOgretmen? seciliOgretmen;
  List<ServisHatti> servisler = [];
  List<Ogrenci> tumOgrenciler = [];
  int seciliServisIndex = 0;
  Timer? otoYenileyici;

  final TextEditingController pinController = TextEditingController();
  final TextEditingController genelAramaController = TextEditingController();
  final ScrollController _listeScrollController = ScrollController();
  String aramaKelimesi = '';

  bool gorevBasladi = false;
  String gorevSaati = '';
  Map<String, Map<String, String>> servisDurumlari = {};
  Map<String, dynamic>? duyuru;
  List<Map<String, dynamic>> duyurular = [];
  List<Map<String, dynamic>> guvenlikUyarilari = [];
  int kuyrukSayisi = 0;
  bool sunucuTopluDestekli = true;
  bool _sessizYenileniyor = false;
  final List<Map<String, dynamic>> _bekleyenTopluKayitlar = [];
  final Map<String, Map<String, dynamic>> _yerelAdimOnbellek = {};
  final Map<String, Set<String>> _servisteYokSecilenler = {};
  final Map<String, DateTime> _sonOgrenciDokunus = {};
  Timer? _topluGonderTimer;
  Timer? _senkronRozetTimer;
  bool _topluGonderiliyor = false;
  bool _senkronBasariliRozet = false;
  DateTime? _sonHizliDokunus;

  Set<String> _yokSeti(String normP) =>
      _servisteYokSecilenler.putIfAbsent(normP, () => <String>{});

  void _servisteYokDegistir(String normP, Ogrenci ogr) {
    setState(() {
      final set = _yokSeti(normP);
      if (set.contains(ogr.id)) {
        set.remove(ogr.id);
      } else {
        set.add(ogr.id);
      }
      _sonHizliDokunus = DateTime.now();
    });
  }

  bool get _hizliIslemAktif {
    if (_bekleyenTopluKayitlar.isNotEmpty || _topluGonderiliyor) return true;
    if (_sonHizliDokunus != null &&
        DateTime.now().difference(_sonHizliDokunus!) <
            const Duration(seconds: 6)) {
      return true;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    baslat();
    _kuyruguKontrolEt(sessiz: true);
    otoYenileyici = Timer.periodic(const Duration(seconds: 8), (_) {
      if (mounted &&
          girisYapildi &&
          token != null &&
          !yukleniyor &&
          !islemYapiliyor &&
          !_hizliIslemAktif) {
        _kuyruguKontrolEt(sessiz: true);
        verileriYenile(sessiz: true);
      }
    });
  }

  Future<void> _kuyruguKontrolEt({bool sessiz = false}) async {
    final s = await OfflineKuyruk.sayi();
    if (mounted && s != kuyrukSayisi) setState(() => kuyrukSayisi = s);
    if (s <= 0) return;
    final sonuc = await OfflineKuyruk.gonder();
    if (!mounted) return;
    setState(() => kuyrukSayisi = sonuc['kalan'] ?? 0);
    if ((sonuc['gonderilen'] ?? 0) > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.teal.shade800,
          content: Text(
            '✅ Bekleyen ${sonuc['gonderilen']} çevrimdışı kayıt buluta aktarıldı!',
          ),
        ),
      );
      verileriYenile(sessiz: true);
    } else if (!sessiz && (sonuc['kalan'] ?? 0) > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Colors.orange,
          content: Text('İnternet henüz yok, kayıtlar cihazda güvende bekliyor.'),
        ),
      );
    }
  }

  @override
  void dispose() {
    otoYenileyici?.cancel();
    _topluGonderTimer?.cancel();
    _senkronRozetTimer?.cancel();
    if (_bekleyenTopluKayitlar.isNotEmpty && !_topluGonderiliyor) {
      _topluKayitlariGonder(ekranKapali: true);
    }
    pinController.dispose();
    genelAramaController.dispose();
    _listeScrollController.dispose();
    super.dispose();
  }

  Future<void> baslat() async {
    setState(() => yukleniyor = true);
    final listeRes = await apiGet({'islem': 'nobetci_listesi'});
    if (mounted && listeRes['basarili'] == true) {
      final yuklenen = nobetcileriCoz(listeRes['nobetciler']);
      final gunStr = (listeRes['bugunGun'] ?? getBugununGunu()).toString();
      NobetciOgretmen? varsayilan;
      for (final n in yuklenen) {
        if (n.gun.toLowerCase() == gunStr.toLowerCase()) {
          varsayilan = n;
          break;
        }
      }
      varsayilan ??= yuklenen.isNotEmpty ? yuklenen.first : null;
      setState(() {
        nobetciler = yuklenen;
        bugunGun = gunStr;
        seciliOgretmen = varsayilan;
      });
    }

    final prefs = await SharedPreferences.getInstance();
    final kayitliTok = prefs.getString('balsuyu_ogretmen_token');
    final kayitliAd = prefs.getString('balsuyu_ogretmen_ad');
    if (kayitliTok != null && kayitliTok.isNotEmpty) {
      final res = await apiGet({'islem': 'durum_getir', 'token': kayitliTok});
      if (mounted) {
        if (res['basarili'] == true) {
          token = kayitliTok;
          if (kayitliAd != null) {
            for (final n in nobetciler) {
              if (n.adSoyad == kayitliAd) {
                seciliOgretmen = n;
                break;
              }
            }
          }
          veriyiUygula(res);
          setState(() => girisYapildi = true);
        } else if (res['yetkisiz'] == true) {
          await prefs.remove('balsuyu_ogretmen_token');
        }
      }
    }
    if (mounted) setState(() => yukleniyor = false);
  }

  void veriyiUygula(Map<String, dynamic> veri) {
    final oncekiPlaka =
        (servisler.isNotEmpty && seciliServisIndex < servisler.length)
            ? normalizePlaka(servisler[seciliServisIndex].plaka)
            : '';

    final ogrList = ogrencileriCoz(veri['ogrenciler']);
    final simdiUtc = DateTime.now();
    _yerelAdimOnbellek.removeWhere(
      (_, v) =>
          simdiUtc.difference(v['ts'] as DateTime) >
          const Duration(seconds: 45),
    );
    if (_yerelAdimOnbellek.isNotEmpty) {
      for (final o in ogrList) {
        final yerel = _yerelAdimOnbellek[o.id];
        if (yerel != null) {
          final yerelAdim = yerel['adim'] as int;
          if (yerelAdim > o.adim) {
            o.adim = yerelAdim;
            o.durum = yerel['durum'].toString();
            o.saat = yerel['saat'].toString();
          }
        }
      }
    }
    final srvList = servisleriCoz(veri['servisler'], ogrList);
    final nbList = nobetcileriCoz(veri['nobetciler']);
    final gd = veri['gunlukDurum'];

    bool gBasladi = false;
    String gSaati = '';
    final Map<String, Map<String, String>> yeniDurumlar = {};

    if (gd is Map) {
      gBasladi = gd['ogretmenGorevde'] == true;
      gSaati = (gd['ogretmenGorevSaati'] ?? '').toString();
      final rawSd = gd['servisDurumlari'];
      if (rawSd is Map) {
        rawSd.forEach((k, v) {
          if (v is Map) {
            yeniDurumlar[normalizePlaka(k.toString())] = {
              'sabahGeldi': (v['sabahGeldi'] ?? '').toString(),
              'sabahTamam': (v['sabahTamam'] ?? '').toString(),
              'aksamHareket': (v['aksamHareket'] ?? '').toString(),
              'soforUyarisi': (v['soforUyarisi'] ?? '').toString(),
              'soforUyariTuru': (v['soforUyariTuru'] ?? '').toString(),
              'soforUyariSaati': (v['soforUyariSaati'] ?? '').toString(),
              'soforSayimSaat': (v['soforSayimSaat'] ?? '').toString(),
              'soforSayimNot': (v['soforSayimNot'] ?? '').toString(),
            };
          }
        });
      }
    }

    int yeniIndex = 0;
    if (oncekiPlaka.isNotEmpty) {
      final bulunan =
          srvList.indexWhere((s) => normalizePlaka(s.plaka) == oncekiPlaka);
      if (bulunan != -1) yeniIndex = bulunan;
    } else if (seciliServisIndex < srvList.length) {
      yeniIndex = seciliServisIndex;
    }

    final rawDuyuru = veri['duyuru'];
    final rawSaat = veri['saatAyarlari'];
    final yeniDuyurular = duyurulariCoz(veri);
    final yeniDuyuruMap = yeniDuyurular.isNotEmpty ? yeniDuyurular.first : null;
    final yeniSaatMap =
        rawSaat is Map ? Map<String, dynamic>.from(rawSaat) : <String, dynamic>{};
    final rawGuvenlik = veri['guvenlikUyarilari'];
    final List<Map<String, dynamic>> yeniGuvenlik = [];
    if (rawGuvenlik is List) {
      for (final g in rawGuvenlik) {
        if (g is Map) yeniGuvenlik.add(Map<String, dynamic>.from(g));
      }
    }

    setState(() {
      tumOgrenciler = ogrList;
      servisler = srvList;
      if (nbList.isNotEmpty) nobetciler = nbList;
      seciliServisIndex = yeniIndex;
      gorevBasladi = gBasladi;
      gorevSaati = gSaati;
      servisDurumlari = yeniDurumlar;
      duyuru = yeniDuyuruMap;
      duyurular = yeniDuyurular;
      guvenlikUyarilari = yeniGuvenlik;
      if (veri['topluDestekli'] == true) {
        sunucuTopluDestekli = true;
      }
    });

    BildirimYoneticisi.duyuruKontrolEtVeBildir(yeniDuyuruMap);
    BildirimYoneticisi.soforSayimKontrolEtVeBildir(yeniDurumlar);
    if (seciliOgretmen != null) {
      SharedPreferences.getInstance().then((prefs) {
        prefs.setString('balsuyu_aktif_rol', 'ogretmen');
        prefs.setString('balsuyu_nobet_gunu', seciliOgretmen!.gun);
      });
      fcmKonulariniGuncelle(rol: 'ogretmen');
      BildirimYoneticisi.nobetciBildiriminiPlanla(
        seciliOgretmen!.gun,
        yeniSaatMap,
      );
    }
  }

  Future<void> _yetkisizKontrol(Map<String, dynamic> res) async {
    if (res['yetkisiz'] == true) {
      await ogretmenCikisYap();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Colors.orange,
            content: Text('Oturum süresi doldu, lütfen tekrar giriş yapınız.'),
          ),
        );
      }
    }
  }

  Future<void> verileriYenile({bool sessiz = false}) async {
    if (token == null) return;
    if (sessiz && (_sessizYenileniyor || _hizliIslemAktif)) return;
    if (!sessiz && _bekleyenTopluKayitlar.isNotEmpty) {
      await _topluKayitlariGonder();
    }
    if (sessiz) _sessizYenileniyor = true;
    if (!sessiz && mounted) setState(() => yukleniyor = true);
    try {
      final res = await apiGet({'islem': 'durum_getir', 'token': token!});
      if (!mounted) return;
      // Arka planda veri gelirken öğretmen yeni dokunuş yaptıysa eski yanıtla ekranı ezme
      if (sessiz && _hizliIslemAktif) return;
      if (res['basarili'] == true) {
        veriyiUygula(res);
      } else if (res['yetkisiz'] == true) {
        await _yetkisizKontrol(res);
      } else if (!sessiz) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.red.shade900,
            content: Text((res['hata'] ?? 'Veriler yenilenemedi.').toString()),
          ),
        );
      }
    } finally {
      if (sessiz) _sessizYenileniyor = false;
      if (!sessiz && mounted) setState(() => yukleniyor = false);
    }
  }

  Future<void> pinKontrolEt() async {
    if (seciliOgretmen == null) return;
    final pin = pinController.text.trim();
    if (pin.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Colors.red,
          content: Text('Lütfen PIN kodunu giriniz.'),
        ),
      );
      return;
    }

    setState(() => yukleniyor = true);
    final res = await apiPost({
      'islem': 'GIRIS_YAP',
      'rol': 'ogretmen',
      'ogretmenAdi': seciliOgretmen!.adSoyad,
      'pin': pin,
    });
    if (!mounted) return;
    setState(() => yukleniyor = false);

    if (res['basarili'] == true &&
        res['token'] != null &&
        res['veri'] is Map<String, dynamic>) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('balsuyu_ogretmen_token', res['token'].toString());
      await prefs.setString('balsuyu_ogretmen_ad', seciliOgretmen!.adSoyad);
      token = res['token'].toString();
      pinController.clear();
      veriyiUygula(res['veri'] as Map<String, dynamic>);
      setState(() => girisYapildi = true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade900,
          duration: const Duration(seconds: 4),
          content: Text((res['hata'] ?? 'Giriş başarısız.').toString()),
        ),
      );
    }
  }

  Future<void> ogretmenCikisYap() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('balsuyu_ogretmen_token');
    await prefs.remove('balsuyu_nobet_gunu');
    if (prefs.getString('balsuyu_aktif_rol') == 'ogretmen') {
      await prefs.remove('balsuyu_aktif_rol');
    }
    await fcmCikisTemizle(rol: 'ogretmen');
    await BildirimYoneticisi.nobetciBildirimIptal();
    if (!mounted) return;
    setState(() {
      token = null;
      girisYapildi = false;
      pinController.clear();
    });
  }

  Future<void> _qrKameraAc({
    required bool sabahMi,
    required ServisHatti aktifServis,
    List<String> gelmeyenler = const [],
    bool kalanlarBindi = false,
  }) async {
    final sonuc = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => ServisQrTarayiciEkrani(
          sabahMi: sabahMi,
          beklenenPlaka: aktifServis.plaka,
          tumServisler: servisler,
        ),
      ),
    );
    if (!mounted || sonuc == null || sonuc['onay'] != true) return;

    ServisHatti hedefServis = aktifServis;
    if (sonuc['servis'] is ServisHatti) {
      hedefServis = sonuc['servis'] as ServisHatti;
      final idx = servisler.indexWhere(
        (s) => normalizePlaka(s.plaka) == normalizePlaka(hedefServis.plaka),
      );
      if (idx != -1 && idx != seciliServisIndex) {
        setState(() => seciliServisIndex = idx);
      }
    }

    await _servisKaydet(
      sabahMi: sabahMi,
      aktifServis: hedefServis,
      qrIleMi: sonuc['qr'] == true,
      gelmeyenler: gelmeyenler,
      kalanlarBindi: kalanlarBindi,
    );
  }

  void servisQrPenceresiAc({
    required bool sabahMi,
    required ServisHatti aktifServis,
    List<String> gelmeyenler = const [],
    bool kalanlarBindi = false,
  }) {
    final plaka = aktifServis.plaka;
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E293B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.teal,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            const SizedBox(height: 14),
            const Icon(Icons.qr_code_scanner,
                color: Colors.tealAccent, size: 40),
            const SizedBox(height: 8),
            Text(
              sabahMi
                  ? 'Sabah Servis Girişi ($plaka)'
                  : 'Akşam Hareket Onayı ($plaka)',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 15,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              sabahMi
                  ? 'Servis camındaki veya şoför ekranındaki QR kodu kamera ile okutunuz.'
                  : 'Öncelikle servis camındaki veya şoförün "QR Oluştur" ekranındaki kodu okutunuz. Okutulamıyorsa manuel onay verebilirsiniz.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 11.5),
            ),
            const SizedBox(height: 18),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.teal.shade700,
                foregroundColor: Colors.white,
                minimumSize: const Size(double.infinity, 46),
              ),
              icon: const Icon(Icons.qr_code_scanner, size: 18),
              label: const Text(
                '1. Kamera ile Servis QR Kodunu Okut',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
              ),
              onPressed: () {
                Navigator.pop(ctx);
                _qrKameraAc(
                  sabahMi: sabahMi,
                  aktifServis: aktifServis,
                  gelmeyenler: gelmeyenler,
                  kalanlarBindi: kalanlarBindi,
                );
              },
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.amberAccent,
                side: const BorderSide(color: Colors.amberAccent),
                minimumSize: const Size(double.infinity, 44),
              ),
              icon: const Icon(Icons.touch_app_rounded, size: 18),
              label: const Text(
                '2. QR Okutulamadı (Manuel Onayla)',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5),
              ),
              onPressed: () {
                Navigator.pop(ctx);
                _servisKaydet(
                  sabahMi: sabahMi,
                  aktifServis: aktifServis,
                  qrIleMi: false,
                  gelmeyenler: gelmeyenler,
                  kalanlarBindi: kalanlarBindi,
                );
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _servisKaydet({
    required bool sabahMi,
    required ServisHatti aktifServis,
    required bool qrIleMi,
    List<String> gelmeyenler = const [],
    bool kalanlarBindi = false,
  }) async {
    if (token == null || islemYapiliyor) return;
    if (_bekleyenTopluKayitlar.isNotEmpty) {
      await _topluKayitlariGonder();
    }
    if (!mounted) return;
    setState(() => islemYapiliyor = true);

    final plaka = aktifServis.plaka;
    final normP = normalizePlaka(plaka);
    final yontemStr = qrIleMi ? 'QR Okutuldu' : 'Manuel (Öğretmen)';

    final paket = <String, dynamic>{
      'token': token,
      'plaka': plaka,
      'koy': aktifServis.guzergah,
      'adSoyad': 'Şoför: ${aktifServis.soforAdi}',
      'sinif': '-',
      'islem': sabahMi ? 'SERVIS_SABAH_GELDI' : 'SERVIS_AKSAM_HAREKET',
      'yontem': yontemStr,
      'ogretmen': seciliOgretmen?.adSoyad ?? 'Nöbetçi',
    };
    if (!sabahMi && (gelmeyenler.isNotEmpty || kalanlarBindi)) {
      paket['gelmeyenler'] = gelmeyenler;
      paket['kalanlarBindi'] = kalanlarBindi;
    }

    final res = await apiPost(paket);
    if (!mounted) return;
    setState(() => islemYapiliyor = false);

    if (res['basarili'] == true) {
      final now = DateTime.now();
      final saat = (res['saat'] != null && res['saat'].toString().isNotEmpty)
          ? res['saat'].toString()
          : '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
      setState(() {
        servisDurumlari.putIfAbsent(
          normP,
          () => {'sabahGeldi': '', 'sabahTamam': '', 'aksamHareket': ''},
        );
        if (sabahMi) {
          servisDurumlari[normP]!['sabahGeldi'] =
              '$saat (${qrIleMi ? 'QR' : 'MANUEL'})';
        } else {
          servisDurumlari[normP]!['aksamHareket'] =
              '$saat (${qrIleMi ? 'QR' : 'MANUEL'})';
          _servisteYokSecilenler.remove(normP);
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor:
              qrIleMi ? Colors.teal.shade900 : Colors.amber.shade900,
          content: Text(
            qrIleMi
                ? '$plaka QR ile Doğrulandı! ($saat)'
                : '$plaka MANUEL ONAYLANDI! ($saat)',
          ),
        ),
      );
      if (!sabahMi && (gelmeyenler.isNotEmpty || kalanlarBindi)) {
        verileriYenile(sessiz: true);
      }
    } else if (res['yetkisiz'] == true) {
      await _yetkisizKontrol(res);
    } else {
      if (res['yenile'] == true) {
        verileriYenile(sessiz: true);
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade900,
          content: Text((res['hata'] ?? 'Kayıt gönderilemedi.').toString()),
        ),
      );
    }
  }

  void _sabahYoklamaBitirOnayAc(ServisHatti aktifServis) {
    final normP = normalizePlaka(aktifServis.plaka);
    final yokSet = _yokSeti(normP);
    final izinliOlmayan = aktifServis.ogrenciler
        .where((o) => o.izinli != 'TUM_GUN' && o.izinli != 'SABAH')
        .toList();
    final gelmeyenler =
        izinliOlmayan.where((o) => yokSet.contains(o.id)).toList();
    final geldiOlacaklar = izinliOlmayan
        .where((o) => !yokSet.contains(o.id) && o.adim < 2)
        .toList();
    final zatenInenler = izinliOlmayan
        .where((o) => !yokSet.contains(o.id) && o.adim >= 2)
        .toList();
    final toplamGeldi = geldiOlacaklar.length + zatenInenler.length;

    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.fact_check_rounded,
                color: Colors.tealAccent, size: 24),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Sabah Yoklamasını Bitir (${aktifServis.plaka})',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.green.shade900.withAlpha(90),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.greenAccent.withAlpha(120)),
                ),
                child: Text(
                  '✅ Okula Geldi / İndi Onaylanacak: $toplamGeldi öğrenci'
                  '${geldiOlacaklar.isNotEmpty ? ' (${geldiOlacaklar.length} öğrenci şimdi otomatik GELDİ yapılacak)' : ''}',
                  style: const TextStyle(
                    color: Colors.greenAccent,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (gelmeyenler.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.blueGrey.shade800,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'Eksik (❌) işaretlenen öğrenci yok — listedeki diğer tüm öğrenciler GELDİ olarak onaylanacak.',
                    style: TextStyle(color: Colors.white70, fontSize: 11.5),
                  ),
                )
              else ...[
                Text(
                  '❌ Serviste Yok / Gelmeyenler (${gelmeyenler.length} öğrenci):',
                  style: const TextStyle(
                    color: Colors.redAccent,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                ...gelmeyenler.map(
                  (ogr) => Container(
                    margin: const EdgeInsets.only(bottom: 5),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.red.shade900.withAlpha(95),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.cancel_rounded,
                            color: Colors.redAccent, size: 16),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '${ogr.adSoyad} (${ogr.sinif})',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 11.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('İptal', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.teal.shade700,
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.check_circle, size: 16),
            label: const Text('Onayla ve Bitir'),
            onPressed: () {
              Navigator.pop(c);
              _sabahTamamGonder(
                aktifServis,
                gelmeyenler: gelmeyenler.map((o) => o.id).toList(),
                kalanlarGeldi: true,
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _sabahTamamGonder(
    ServisHatti aktifServis, {
    required List<String> gelmeyenler,
    required bool kalanlarGeldi,
  }) async {
    if (token == null) return;
    if (_bekleyenTopluKayitlar.isNotEmpty) {
      await _topluKayitlariGonder();
    }
    if (!mounted) return;
    final normP = normalizePlaka(aktifServis.plaka);
    setState(() => islemYapiliyor = true);
    final res = await apiPost({
      'token': token,
      'plaka': aktifServis.plaka,
      'koy': aktifServis.guzergah,
      'adSoyad': 'Şoför: ${aktifServis.soforAdi}',
      'sinif': '-',
      'islem': 'SERVIS_SABAH_TAMAM',
      'yontem': 'Öğretmen Onayı',
      'ogretmen': seciliOgretmen?.adSoyad ?? 'Nöbetçi',
      'gelmeyenler': gelmeyenler,
      'kalanlarGeldi': kalanlarGeldi,
    });
    if (!mounted) return;
    setState(() => islemYapiliyor = false);
    if (res['basarili'] == true) {
      final now = DateTime.now();
      final s = (res['saat'] != null && res['saat'].toString().isNotEmpty)
          ? res['saat'].toString()
          : '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
      final yokSet = gelmeyenler.toSet();
      setState(() {
        servisDurumlari.putIfAbsent(
          normP,
          () => {'sabahGeldi': '', 'sabahTamam': '', 'aksamHareket': ''},
        );
        servisDurumlari[normP]!['sabahTamam'] = s;
        for (final o in aktifServis.ogrenciler) {
          if (o.izinli == 'TUM_GUN' || o.izinli == 'SABAH') continue;
          if (yokSet.contains(o.id)) {
            o.adim = 0;
            o.durum = 'gelmedi';
            o.saat = s;
          } else if (o.adim < 2 && kalanlarGeldi) {
            o.adim = 2;
            o.durum = 'indi';
            o.saat = s;
          }
        }
        _servisteYokSecilenler.remove(normP);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.blue.shade900,
          content: Text(
            gelmeyenler.isEmpty
                ? '✅ ${aktifServis.plaka} Sabah Yoklaması Bitti! Tüm öğrenciler geldi onaylandı ($s).'
                : '✅ ${aktifServis.plaka} Bitti! ${gelmeyenler.length} eksik işaretlendi, kalanlar geldi onaylandı ($s).',
          ),
        ),
      );
      verileriYenile(sessiz: true);
    } else if (res['yetkisiz'] == true) {
      await _yetkisizKontrol(res);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade900,
          content: Text((res['hata'] ?? 'Kayıt gönderilemedi.').toString()),
        ),
      );
    }
  }

  void aksamCikisKontrolEt(ServisHatti aktifServis) {
    final normP = normalizePlaka(aktifServis.plaka);
    final yokSet = _yokSeti(normP);
    final sabahGelenler = aktifServis.ogrenciler
        .where((o) => o.adim >= 2 && o.izinli != 'TUM_GUN' && o.izinli != 'AKSAM')
        .toList();
    final yokSecilenler =
        sabahGelenler.where((o) => yokSet.contains(o.id)).toList();
    final otomatikBinecekler = sabahGelenler
        .where((o) => !yokSet.contains(o.id) && o.adim < 3)
        .toList();

    if (yokSecilenler.isNotEmpty || otomatikBinecekler.isNotEmpty) {
      final listeGoster =
          yokSecilenler.isNotEmpty ? yokSecilenler : otomatikBinecekler;
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (c) => AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(
                yokSecilenler.isNotEmpty
                    ? Icons.fact_check_rounded
                    : Icons.warning_amber_rounded,
                color: yokSecilenler.isNotEmpty
                    ? Colors.amberAccent
                    : Colors.redAccent,
                size: 26,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  yokSecilenler.isNotEmpty
                      ? 'AKŞAM YOKLAMA ÖZETİ (${aktifServis.plaka})'
                      : 'EKSİK ÖĞRENCİ UYARISI!',
                  style: TextStyle(
                    color: yokSecilenler.isNotEmpty
                        ? Colors.amberAccent
                        : Colors.redAccent,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (yokSecilenler.isNotEmpty) ...[
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: Colors.green.shade900.withAlpha(90),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '✅ Kalan ${sabahGelenler.length - yokSecilenler.length} öğrenci AKŞAM BİNDİ (Serviste) olarak onaylanacak.',
                      style: const TextStyle(
                        color: Colors.greenAccent,
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Text(
                    '❌ Serviste Yok İşaretlenenler (${yokSecilenler.length}):',
                    style: const TextStyle(
                      color: Colors.redAccent,
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ] else
                  Text(
                    'Sabah ${aktifServis.plaka} servisiyle okula gelen ancak henüz "Akşam Bindi" görünmeyen öğrenciler (${otomatikBinecekler.length}):',
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                const SizedBox(height: 8),
                ...listeGoster.map(
                  (ogr) => Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.red.shade900.withAlpha(80),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            '${ogr.adSoyad} (${ogr.sinif})',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.phone,
                              color: Colors.greenAccent, size: 18),
                          tooltip: 'Ara',
                          onPressed: () => akilliAramaPenceresi(
                            context,
                            ogr.adSoyad,
                            ogr.veliTel,
                            ogr.ogrenciTel,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  yokSecilenler.isNotEmpty
                      ? 'Yukarıdaki öğrenciler binmedi olarak kaydedilip diğerleri akşam bindi onaylansın mı?'
                      : 'Tüm bu öğrenciler aslında servisteyse "Hepsi Bindi - Onayla" butonuna basabilirsiniz.',
                  style: const TextStyle(
                    color: Colors.amberAccent,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('İptal', style: TextStyle(color: Colors.grey)),
            ),
            if (yokSecilenler.isEmpty)
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.amberAccent,
                  side: const BorderSide(color: Colors.amberAccent),
                ),
                onPressed: () {
                  Navigator.pop(c);
                  servisQrPenceresiAc(
                    sabahMi: false,
                    aktifServis: aktifServis,
                  );
                },
                child: const Text('Sadece Hareket Onayla'),
              ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.teal.shade700,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                Navigator.pop(c);
                servisQrPenceresiAc(
                  sabahMi: false,
                  aktifServis: aktifServis,
                  gelmeyenler: yokSecilenler.map((o) => o.id).toList(),
                  kalanlarBindi: true,
                );
              },
              child: Text(
                yokSecilenler.isNotEmpty
                    ? 'Onayla + Hareket (QR)'
                    : 'Hepsi Bindi + Hareket (QR)',
              ),
            ),
          ],
        ),
      );
    } else {
      servisQrPenceresiAc(sabahMi: false, aktifServis: aktifServis);
    }
  }

  Future<void> adimiIlerlet(Ogrenci ogr, String plaka) async {
    if (token == null || ogr.adim >= 4 || islemYapiliyor) return;
    final simdi = DateTime.now();
    final oncekiDokunus = _sonOgrenciDokunus[ogr.id];
    if (oncekiDokunus != null &&
        simdi.difference(oncekiDokunus) < const Duration(milliseconds: 350)) {
      return;
    }
    _sonOgrenciDokunus[ogr.id] = simdi;

    final normP = normalizePlaka(plaka);
    final bool sabahGeldiMi =
        (servisDurumlari[normP]?['sabahGeldi'] ?? '').isNotEmpty;
    if (ogr.adim == 1 && !sabahGeldiMi) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.orange.shade900,
          duration: const Duration(seconds: 2),
          content: const Text(
            '🔒 Önce yukarıdan "1. Servis Geldi" butonuna basınız!',
          ),
        ),
      );
      return;
    }

    String islemMetni = '';
    String yeniDurum = '';
    final int yeniAdim = ogr.adim + 1;
    if (ogr.adim == 0) {
      islemMetni = 'SABAH BİNDİ';
      yeniDurum = 'serviste';
    } else if (ogr.adim == 1) {
      islemMetni = 'SABAH İNDİ';
      yeniDurum = 'indi';
    } else if (ogr.adim == 2) {
      islemMetni = 'AKŞAM BİNDİ';
      yeniDurum = 'serviste';
    } else if (ogr.adim == 3) {
      islemMetni = 'AKŞAM İNDİ';
      yeniDurum = 'indi';
    } else {
      return;
    }

    final trNow = DateTime.now().toUtc().add(const Duration(hours: 3));
    final saatStr =
        '${trNow.hour.toString().padLeft(2, '0')}:${trNow.minute.toString().padLeft(2, '0')}';

    final paket = {
      'token': token,
      'okulNo': ogr.id,
      'plaka': plaka,
      'koy': ogr.koyDurak,
      'adSoyad': ogr.adSoyad,
      'sinif': ogr.sinif,
      'islem': islemMetni,
      'yontem': 'Manuel (Öğretmen)',
      'ogretmen': seciliOgretmen?.adSoyad ?? 'Nöbetçi',
      'cevirimdisiSaat': saatStr,
    };

    // Anında (0 ms) görsel güncelleme — liste kaymadan arka arkaya tıklanabilir!
    setState(() {
      ogr.adim = yeniAdim;
      ogr.durum = yeniDurum;
      ogr.saat = saatStr;
      _senkronBasariliRozet = false;
      _sonHizliDokunus = simdi;
      _yerelAdimOnbellek[ogr.id] = {
        'adim': yeniAdim,
        'durum': yeniDurum,
        'saat': saatStr,
        'ts': simdi,
      };
      _bekleyenTopluKayitlar.add(paket);
    });

    _topluGonderTimer?.cancel();
    if (_bekleyenTopluKayitlar.length >= 25) {
      _topluKayitlariGonder();
    } else {
      _topluGonderTimer = Timer(const Duration(milliseconds: 1500), () {
        _topluKayitlariGonder();
      });
    }
  }

  Future<void> _topluKayitlariGonder({bool ekranKapali = false}) async {
    if (_topluGonderiliyor || _bekleyenTopluKayitlar.isEmpty || token == null) {
      return;
    }
    _topluGonderTimer?.cancel();
    _topluGonderiliyor = true;
    if (!ekranKapali && mounted) setState(() {});

    int toplamGonderilen = 0;
    bool agHatasiOldu = false;
    bool yetkisizOldu = false;
    String? sunucuHata;

    try {
      while (_bekleyenTopluKayitlar.isNotEmpty) {
        final parti = List<Map<String, dynamic>>.from(_bekleyenTopluKayitlar);
        _bekleyenTopluKayitlar.clear();
        if (!ekranKapali && mounted) setState(() {});

        bool tekliGonderGerekli = !(sunucuTopluDestekli && parti.length > 1);
        if (!tekliGonderGerekli) {
          final res = await apiPost({
            'token': token,
            'islem': 'TOPLU_HAREKET',
            'ogretmen': seciliOgretmen?.adSoyad ?? 'Nöbetçi',
            'kayitlar': parti,
          });
          if (res['basarili'] == true) {
            toplamGonderilen += (res['kaydedilen'] is int)
                ? (res['kaydedilen'] as int)
                : parti.length;
            final red = res['reddedilen'];
            if (red is List && red.isNotEmpty) {
              sunucuHata =
                  (red.first is Map ? red.first['hata'] : 'Bazı kayıtlar reddedildi')
                      .toString();
            }
          } else if (res['agHatasi'] == true) {
            agHatasiOldu = true;
            kuyrukSayisi = await OfflineKuyruk.topluEkle(
              parti
                  .map((p) => {
                        'paket': p,
                        'etiket': '${p['adSoyad']} (${p['islem']})',
                      })
                  .toList(),
            );
          } else if (res['yetkisiz'] == true) {
            yetkisizOldu = true;
            break;
          } else {
            final errStr = (res['hata'] ?? '').toString();
            if (errStr.toLowerCase().contains('geçersiz') ||
                errStr.toLowerCase().contains('gecersiz')) {
              sunucuTopluDestekli = false;
              tekliGonderGerekli = true;
            } else {
              sunucuHata = errStr.isNotEmpty ? errStr : 'Kayıt gönderilemedi.';
            }
          }
        }

        if (tekliGonderGerekli) {
          for (int i = 0; i < parti.length; i++) {
            final p = parti[i];
            final res = await apiPost(p);
            if (res['basarili'] == true) {
              toplamGonderilen++;
            } else if (res['agHatasi'] == true) {
              agHatasiOldu = true;
              kuyrukSayisi = await OfflineKuyruk.topluEkle(
                parti
                    .sublist(i)
                    .map((kalan) => {
                          'paket': kalan,
                          'etiket': '${kalan['adSoyad']} (${kalan['islem']})',
                        })
                    .toList(),
              );
              break;
            } else if (res['yetkisiz'] == true) {
              yetkisizOldu = true;
              break;
            } else {
              sunucuHata = (res['hata'] ?? 'Kayıt gönderilemedi.').toString();
            }
          }
          if (yetkisizOldu) break;
        }
      }
    } finally {
      _topluGonderiliyor = false;
      _sonHizliDokunus = DateTime.now();
    }

    if (ekranKapali || !mounted) return;

    if (yetkisizOldu) {
      setState(() {});
      await _yetkisizKontrol({'yetkisiz': true});
      return;
    }
    if (sunucuHata != null) {
      setState(() {});
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade900,
          content: Text(sunucuHata),
        ),
      );
    } else if (agHatasiOldu) {
      setState(() {});
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.orange.shade900,
          content: const Text(
            '📡 İnternet yok! Kayıtlar cihazda güvende saklandı, bağlantı gelince gönderilecek.',
          ),
        ),
      );
    } else if (toplamGonderilen > 0) {
      _senkronRozetTimer?.cancel();
      setState(() => _senkronBasariliRozet = true);
      _senkronRozetTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) setState(() => _senkronBasariliRozet = false);
      });
    } else {
      setState(() {});
    }
  }

  void izinliPenceresiAc(Ogrenci ogr, String plaka) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E293B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.purpleAccent,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '📋 ${ogr.adSoyad} — İzinli Durumu',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 15,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Sadece okul idaresi ve nöbetçi öğretmen izinli işaretleyebilir.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70, fontSize: 11),
            ),
            const SizedBox(height: 14),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.deepPurple.shade700,
                foregroundColor: Colors.white,
                minimumSize: const Size(double.infinity, 42),
              ),
              icon: const Icon(Icons.event_busy_rounded, size: 18),
              label: const Text('Tüm Gün İzinli (Binmeyecek)'),
              onPressed: () {
                Navigator.pop(ctx);
                _izinKaydet(ogr, plaka, 'OGRENCI_IZINLI', izinTuru: 'TUM_GUN');
              },
            ),
            const SizedBox(height: 8),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.indigo.shade700,
                foregroundColor: Colors.white,
                minimumSize: const Size(double.infinity, 42),
              ),
              icon: const Icon(Icons.wb_sunny_outlined, size: 18),
              label: const Text('Sadece Sabah İzinli'),
              onPressed: () {
                Navigator.pop(ctx);
                _izinKaydet(ogr, plaka, 'OGRENCI_IZINLI', izinTuru: 'SABAH');
              },
            ),
            const SizedBox(height: 8),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blueGrey.shade700,
                foregroundColor: Colors.white,
                minimumSize: const Size(double.infinity, 42),
              ),
              icon: const Icon(Icons.nights_stay_outlined, size: 18),
              label: const Text('Sadece Akşam İzinli (Velisi Alacak)'),
              onPressed: () {
                Navigator.pop(ctx);
                _izinKaydet(ogr, plaka, 'OGRENCI_IZINLI', izinTuru: 'AKSAM');
              },
            ),
            if (ogr.izinli.isNotEmpty) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.amberAccent,
                  side: const BorderSide(color: Colors.amberAccent),
                  minimumSize: const Size(double.infinity, 40),
                ),
                icon: const Icon(Icons.undo_rounded, size: 18),
                label: const Text('İzni Kaldır'),
                onPressed: () {
                  Navigator.pop(ctx);
                  _izinKaydet(ogr, plaka, 'OGRENCI_IZIN_KALDIR');
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _izinKaydet(
    Ogrenci ogr,
    String plaka,
    String islem, {
    String izinTuru = '',
  }) async {
    if (token == null || islemYapiliyor) return;
    setState(() => islemYapiliyor = true);
    final paket = <String, dynamic>{
      'token': token,
      'okulNo': ogr.id,
      'plaka': plaka,
      'koy': ogr.koyDurak,
      'adSoyad': ogr.adSoyad,
      'sinif': ogr.sinif,
      'islem': islem,
      'yontem': 'Öğretmen Onayı',
      'ogretmen': seciliOgretmen?.adSoyad ?? 'Nöbetçi',
    };
    if (izinTuru.isNotEmpty) paket['izinTuru'] = izinTuru;

    final res = await apiPost(paket);
    if (!mounted) return;
    setState(() => islemYapiliyor = false);

    if (res['basarili'] == true) {
      setState(() {
        ogr.izinli = islem == 'OGRENCI_IZIN_KALDIR' ? '' : izinTuru;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.deepPurple.shade700,
          content: Text(
            islem == 'OGRENCI_IZIN_KALDIR'
                ? '${ogr.adSoyad} izni kaldırıldı.'
                : '${ogr.adSoyad} izinli olarak kaydedildi.',
          ),
        ),
      );
    } else if (res['yetkisiz'] == true) {
      await _yetkisizKontrol(res);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade900,
          content: Text((res['hata'] ?? 'İzin kaydedilemedi.').toString()),
        ),
      );
    }
  }

  Future<void> adimiSifirla(Ogrenci ogr, String plaka) async {
    if (token == null || islemYapiliyor) return;
    _bekleyenTopluKayitlar.removeWhere((p) => p['okulNo'] == ogr.id);
    _yerelAdimOnbellek.remove(ogr.id);
    if (_bekleyenTopluKayitlar.isNotEmpty) {
      await _topluKayitlariGonder();
    }
    if (!mounted) return;
    setState(() => islemYapiliyor = true);

    final res = await apiPost({
      'token': token,
      'okulNo': ogr.id,
      'plaka': plaka,
      'koy': ogr.koyDurak,
      'adSoyad': ogr.adSoyad,
      'sinif': ogr.sinif,
      'islem': 'ADIM_SIFIRLA',
      'yontem': 'Manuel (Öğretmen)',
      'ogretmen': seciliOgretmen?.adSoyad ?? 'Nöbetçi',
    });
    if (!mounted) return;
    setState(() => islemYapiliyor = false);

    if (res['basarili'] == true) {
      setState(() {
        ogr.adim = 0;
        ogr.durum = 'binmedi';
        ogr.saat = '';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.blueGrey,
          content: Text('${ogr.adSoyad} adımı sıfırlandı.'),
        ),
      );
    } else if (res['yetkisiz'] == true) {
      await _yetkisizKontrol(res);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade900,
          content: Text((res['hata'] ?? 'Sıfırlanamadı.').toString()),
        ),
      );
    }
  }

  Color _kartRengi(Ogrenci ogr, {bool yokSecili = false}) {
    if (yokSecili || ogr.durum == 'gelmedi' || ogr.durum == 'aksam_gelmedi') {
      return const Color(0xFFFEE2E2);
    }
    if (ogr.adim == 1) return const Color(0xFFE0F2FE);
    if (ogr.adim == 2) return const Color(0xFFFFEDD5);
    if (ogr.adim == 3) return const Color(0xFFDCFCE7);
    if (ogr.adim >= 4) return const Color(0xFFCCFBF1);
    return Colors.white;
  }

  Color _kartKenarlikRengi(Ogrenci ogr, {bool yokSecili = false}) {
    if (yokSecili || ogr.durum == 'gelmedi' || ogr.durum == 'aksam_gelmedi') {
      return Colors.red.shade600;
    }
    if (ogr.adim == 1) return Colors.lightBlueAccent;
    if (ogr.adim == 2) return Colors.orangeAccent;
    if (ogr.adim == 3) return Colors.greenAccent;
    if (ogr.adim >= 4) return Colors.teal;
    return Colors.grey.shade300;
  }

  Widget _ogretmenDurumRozeti(Ogrenci ogr, {bool yokSecili = false}) {
    if (yokSecili) {
      return const Text(
        '❌ SERVİSTE YOK SEÇİLDİ',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: Color(0xFFB91C1C),
        ),
      );
    }
    if (ogr.durum == 'gelmedi') {
      return Text(
        '❌ Gelmedi (Sabah Yok)${ogr.saat.isNotEmpty ? ' • ${ogr.saat}' : ''}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: Color(0xFFB91C1C),
        ),
      );
    }
    if (ogr.durum == 'aksam_gelmedi') {
      return Text(
        '❌ Akşam Binmedi${ogr.saat.isNotEmpty ? ' • ${ogr.saat}' : ''}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: Color(0xFFB91C1C),
        ),
      );
    }
    if (ogr.adim == 1) {
      return Text(
        '1. Sabah Bindi: ${ogr.saat}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
            fontSize: 10, fontWeight: FontWeight.bold, color: Colors.blue),
      );
    }
    if (ogr.adim == 2) {
      return Text(
        '2. Okulda İndi: ${ogr.saat}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            color: Colors.deepOrange),
      );
    }
    if (ogr.adim == 3) {
      return Text(
        '3. Akşam Bindi: ${ogr.saat}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
            fontSize: 10, fontWeight: FontWeight.bold, color: Colors.green),
      );
    }
    if (ogr.adim >= 4) {
      return Text(
        '4. Köyde İndi (Bitti): ${ogr.saat}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
            fontSize: 10, fontWeight: FontWeight.bold, color: Colors.teal),
      );
    }
    return const Text(
      'Henüz Binmedi',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 10, color: Colors.grey),
    );
  }

  String _siradakiButonMetni(int adim) {
    if (adim == 0) return '1. Sabah Bindi';
    if (adim == 1) return '2. Okula İndi';
    if (adim == 2) return '3. Akşam Bindi';
    if (adim == 3) return '4. Köyde İndi';
    return 'TAMAM';
  }

  @override
  Widget build(BuildContext context) {
    if (!girisYapildi) {
      return Scaffold(
        backgroundColor: const Color(0xFF0F172A),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  mebLogoRozeti(),
                  const SizedBox(height: 16),
                  const Text(
                    'BALSUYU MESLEKİ VE TEKNİK ANADOLU LİSESİ',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.teal.shade900,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Bugün: $bugunGun Nöbeti',
                      style: const TextStyle(
                        color: Colors.tealAccent,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.teal.withAlpha(77)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Nöbetçi Öğretmen / İdareci Seçimi:',
                              style:
                                  TextStyle(color: Colors.grey, fontSize: 12),
                            ),
                            IconButton(
                              icon: const Icon(Icons.refresh,
                                  color: Colors.tealAccent, size: 18),
                              onPressed: yukleniyor ? null : baslat,
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        DropdownButtonFormField<NobetciOgretmen>(
                          value: nobetciler.contains(seciliOgretmen)
                              ? seciliOgretmen
                              : null,
                          dropdownColor: const Color(0xFF1E293B),
                          isExpanded: true,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: const Color(0xFF0F172A),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide.none,
                            ),
                          ),
                          items: nobetciler
                              .map(
                                (n) => DropdownMenuItem(
                                  value: n,
                                  child: Text(
                                    '${n.adSoyad} (${n.gun})',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (val) =>
                              setState(() => seciliOgretmen = val),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Giriş PIN Kodu:',
                          style: TextStyle(color: Colors.grey, fontSize: 12),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: pinController,
                          keyboardType: TextInputType.number,
                          obscureText: true,
                          maxLength: 4,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            letterSpacing: 6,
                            fontWeight: FontWeight.bold,
                          ),
                          textAlign: TextAlign.center,
                          decoration: InputDecoration(
                            counterText: '',
                            filled: true,
                            fillColor: const Color(0xFF0F172A),
                            hintText: '••••',
                            hintStyle: const TextStyle(
                              color: Colors.white24,
                              letterSpacing: 6,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.teal.shade700,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(double.infinity, 46),
                          ),
                          icon: yukleniyor
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.lock_open_rounded),
                          label: Text(
                            yukleniyor ? 'Doğrulanıyor...' : 'Paneli Aç',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          onPressed: yukleniyor ? null : pinKontrolEt,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 30),
                  arslanogluGroupFooter(),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final aktifServis =
        (servisler.isNotEmpty && seciliServisIndex < servisler.length)
            ? servisler[seciliServisIndex]
            : null;
    final binenSayisi =
        aktifServis?.ogrenciler.where((o) => o.durum == 'serviste').length ?? 0;
    final inenSayisi =
        aktifServis?.ogrenciler.where((o) => o.adim == 2).length ?? 0;
    final eveUlasanSayisi =
        aktifServis?.ogrenciler.where((o) => o.adim >= 4).length ?? 0;
    final beklenenSayisi =
        aktifServis?.ogrenciler.where((o) => o.adim == 0).length ?? 0;

    final plaka = aktifServis?.plaka ?? '';
    final normPlaka = normalizePlaka(plaka);
    final durumMap = servisDurumlari[normPlaka] ?? {};
    final String sabahGeldiSaat = durumMap['sabahGeldi'] ?? '';
    final bool sabahGeldi = sabahGeldiSaat.isNotEmpty;
    final String sabahTamamSaat = durumMap['sabahTamam'] ?? '';
    final bool sabahTamam = sabahTamamSaat.isNotEmpty;
    final String aksamHareketSaat = durumMap['aksamHareket'] ?? '';
    final bool aksamHareket = aksamHareketSaat.isNotEmpty;
    final String soforSayimSaat = durumMap['soforSayimSaat'] ?? '';
    final String soforSayimNot = durumMap['soforSayimNot'] ?? '';

    final arananOgrenciler = aramaKelimesi.isEmpty
        ? (aktifServis?.ogrenciler ?? [])
        : tumOgrenciler.where((o) {
            final kelime = aramaKelimesi.toLowerCase();
            return o.id.contains(kelime) ||
                o.adSoyad.toLowerCase().contains(kelime);
          }).toList();

    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: aktifServis == null
          ? Column(
              children: [
                _ustDeriPanel(
                  aktifServis: null,
                  binenSayisi: 0,
                  inenSayisi: 0,
                  eveUlasanSayisi: 0,
                  beklenenSayisi: 0,
                ),
                const Expanded(
                  child: Center(child: Text('Kayıtlı servis bulunamadı.')),
                ),
              ],
            )
          : Column(
              children: [
                // ÜST ÖNERİ B: Birleşik Siyah Deri Üst Gösterge + Plaka Seçici + Modern Küçük Sayaç Şeridi
                _ustDeriPanel(
                  aktifServis: aktifServis,
                  binenSayisi: binenSayisi,
                  inenSayisi: inenSayisi,
                  eveUlasanSayisi: eveUlasanSayisi,
                  beklenenSayisi: beklenenSayisi,
                ),
                if (duyuru != null ||
                    (durumMap['soforUyarisi'] ?? '').isNotEmpty ||
                    (soforSayimSaat.isNotEmpty && !aksamHareket) ||
                    kuyrukSayisi > 0 ||
                    guvenlikUyarilari.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                    child: Column(
                      children: [
                        duyurularBandiWidget(duyurular),
                        soforUyariBandiWidget(durumMap),
                        if (soforSayimSaat.isNotEmpty && !aksamHareket)
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 4),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.amber.shade100,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: Colors.amber.shade800,
                                width: 1.3,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.front_hand_rounded,
                                    color: Colors.amber.shade900, size: 17),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    '✋ ŞOFÖR SAYIMI TAMAMLADI ($soforSayimSaat): ${soforSayimNot.isNotEmpty ? soforSayimNot : 'QR hareket onayı bekleniyor'}',
                                    style: TextStyle(
                                      color: Colors.amber.shade900,
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: Colors.teal.shade800,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    minimumSize: const Size(0, 26),
                                  ),
                                  onPressed: islemYapiliyor
                                      ? null
                                      : () => aksamCikisKontrolEt(aktifServis),
                                  child: const Text(
                                    'QR Onayla',
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        kuyrukBandiWidget(
                            kuyrukSayisi, () => _kuyruguKontrolEt()),
                        if (guvenlikUyarilari.isNotEmpty)
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 4),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.red.shade900,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '⚠️ SERVİSTEN İNMEYEN ÖĞRENCİ (${guvenlikUyarilari.length}): ${guvenlikUyarilari.map((u) => '${u['adSoyad']} (${u['plaka']})').take(3).join(', ')}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                // 3 Servis Aksiyon Butonu
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 3),
                  child: Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: sabahGeldi
                                ? Colors.teal.shade900
                                : Colors.teal.shade700,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 6),
                            minimumSize: const Size(0, 32),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(9),
                            ),
                          ),
                          icon: Icon(
                            sabahGeldi
                                ? Icons.check_circle
                                : Icons.qr_code_scanner,
                            size: 13,
                          ),
                          label: Text(
                            sabahGeldi
                                ? '1. Geldi ($sabahGeldiSaat)'
                                : '1. Servis Geldi',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 9, fontWeight: FontWeight.bold),
                          ),
                          onPressed: (sabahGeldi || islemYapiliyor)
                              ? null
                              : () => servisQrPenceresiAc(
                                    sabahMi: true,
                                    aktifServis: aktifServis,
                                  ),
                        ),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: sabahTamam
                                ? Colors.blue.shade900
                                : (sabahGeldi
                                    ? Colors.blue.shade700
                                    : Colors.grey.shade400),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 6),
                            minimumSize: const Size(0, 32),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(9),
                            ),
                          ),
                          icon: Icon(
                            sabahTamam
                                ? Icons.verified
                                : Icons.check_circle_outline,
                            size: 13,
                          ),
                          label: Text(
                            sabahTamam
                                ? '2. Bitti ($sabahTamamSaat)'
                                : (_yokSeti(normPlaka).isNotEmpty
                                    ? '2. Bitir (${_yokSeti(normPlaka).length} Yok)'
                                    : '2. Sabah Bitti'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 9, fontWeight: FontWeight.bold),
                          ),
                          onPressed: (!sabahGeldi ||
                                  sabahTamam ||
                                  islemYapiliyor)
                              ? null
                              : () => _sabahYoklamaBitirOnayAc(aktifServis),
                        ),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: aksamHareket
                                ? Colors.amber.shade900
                                : Colors.amber.shade800,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 6),
                            minimumSize: const Size(0, 32),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(9),
                            ),
                          ),
                          icon: Icon(
                            aksamHareket
                                ? Icons.done_all
                                : Icons.directions_bus,
                            size: 13,
                          ),
                          label: Text(
                            aksamHareket
                                ? '3. Yolda ($aksamHareketSaat)'
                                : '3. Hareket (QR)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 9, fontWeight: FontWeight.bold),
                          ),
                          onPressed: (aksamHareket || islemYapiliyor)
                              ? null
                              : () => aksamCikisKontrolEt(aktifServis),
                        ),
                      ),
                    ],
                  ),
                ),
                // Kompakt Arama Çubuğu
                Container(
                  margin: const EdgeInsets.fromLTRB(12, 2, 12, 4),
                  height: 34,
                  child: TextField(
                    controller: genelAramaController,
                    onChanged: (val) =>
                        setState(() => aramaKelimesi = val.trim()),
                    style: const TextStyle(fontSize: 12),
                    decoration: InputDecoration(
                      hintText: 'Öğrenci No veya İsimle Ara (Tüm Okul)...',
                      hintStyle:
                          const TextStyle(fontSize: 11, color: Colors.grey),
                      prefixIcon: const Icon(Icons.search,
                          size: 17, color: Color(0xFF94A3B8)),
                      suffixIcon: aramaKelimesi.isNotEmpty
                          ? IconButton(
                              padding: EdgeInsets.zero,
                              icon: const Icon(Icons.clear, size: 15),
                              onPressed: () {
                                genelAramaController.clear();
                                setState(() => aramaKelimesi = '');
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: Colors.white,
                      contentPadding: const EdgeInsets.symmetric(vertical: 0),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: const BorderSide(
                            color: Color(0xFFD4AF37), width: 1.3),
                      ),
                    ),
                  ),
                ),
                if (!sabahGeldi && !sabahTamam)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.amber.shade700),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.lock_outline_rounded,
                            size: 15, color: Colors.amber.shade900),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Öğrenci "2. Okula İndi" butonlarını açmak için önce yukarıdan "1. Servis Geldi" butonuna basınız.',
                            style: TextStyle(
                              fontSize: 9.8,
                              fontWeight: FontWeight.bold,
                              color: Colors.amber.shade900,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_yokSeti(normPlaka).isNotEmpty)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEE2E2),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.red.shade600, width: 1.2),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.cancel_rounded,
                            size: 15, color: Colors.red.shade800),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '❌ Serviste Yok (${_yokSeti(normPlaka).length}): '
                            '${aktifServis.ogrenciler.where((o) => _yokSeti(normPlaka).contains(o.id)).map((o) => o.adSoyad).join(', ')} '
                            '• "${sabahTamam ? '3. Hareket' : '2. Sabah Bitti'}" dediğinizde kalanlar otomatik onaylanır.',
                            style: TextStyle(
                              fontSize: 9.8,
                              fontWeight: FontWeight.bold,
                              color: Colors.red.shade900,
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: () => setState(() {
                            _servisteYokSecilenler.remove(normPlaka);
                          }),
                          child: Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: Text(
                              'Temizle',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: Colors.red.shade900,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                // KART ÖNERİ 1: Lazer Hizalı 3 Sabit Sütunlu (İsim | ✕ | Sabit Buton | ⋮) Öğrenci Listesi
                Expanded(
                  child: arananOgrenciler.isEmpty
                      ? const Center(
                          child: Text(
                            'Öğrenci bulunamadı.',
                            style: TextStyle(color: Colors.grey, fontSize: 12),
                          ),
                        )
                      : ListView.builder(
                          key: PageStorageKey<String>(
                              'ogretmen_liste_$normPlaka'),
                          controller: _listeScrollController,
                          padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                          itemCount: arananOgrenciler.length,
                          itemBuilder: (context, index) {
                            final ogr = arananOgrenciler[index];
                            final buOgrencininPlakasi = ogr.plaka;
                            final baskaServisteMi = aramaKelimesi.isNotEmpty &&
                                normalizePlaka(buOgrencininPlakasi) !=
                                    normPlaka;
                            final bool yokSecili = !baskaServisteMi &&
                                _yokSeti(normPlaka).contains(ogr.id);
                            final bool yokButonuGoster = !baskaServisteMi &&
                                ogr.izinli != 'TUM_GUN' &&
                                ogr.adim < 4 &&
                                ((!sabahTamam && ogr.adim < 2) ||
                                    (sabahTamam &&
                                        !aksamHareket &&
                                        ogr.adim >= 2 &&
                                        ogr.adim < 3));
                            final Color durumSeritRengi = _kartDurumCizgiRengi(
                              ogr,
                              yokSecili: yokSecili,
                            );
                            final bool sabahIndiKilitli =
                                ogr.adim == 1 && !sabahGeldi;

                            return Container(
                              key: ValueKey<String>('ogr_${ogr.id}'),
                              margin: const EdgeInsets.only(bottom: 6),
                              decoration: BoxDecoration(
                                color: yokSecili ||
                                        ogr.durum == 'gelmedi' ||
                                        ogr.durum == 'aksam_gelmedi'
                                    ? const Color(0xFFFEF2F2)
                                    : (ogr.izinli.isNotEmpty
                                        ? const Color(0xFFF5F3FF)
                                        : Colors.white),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: yokSecili
                                      ? const Color(0xFFFCA5A5)
                                      : const Color(0xFFE2E8F0),
                                  width: yokSecili ? 1.3 : 1.0,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withAlpha(8),
                                    blurRadius: 3,
                                    offset: const Offset(0, 1),
                                  ),
                                ],
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(9),
                                child: IntrinsicHeight(
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      // Sol 3.5px Durum Şeridi
                                      Container(
                                        width: 3.5,
                                        color: durumSeritRengi,
                                      ),
                                      Expanded(
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                              9, 6, 4, 6),
                                          child: Row(
                                            children: [
                                              // SOL SÜTUN: Öğrenci Bilgisi (dokununca hızlı menü açılır)
                                              Expanded(
                                                child: InkWell(
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                  onTap: baskaServisteMi
                                                      ? null
                                                      : () =>
                                                          _ogrenciAksiyonMenusuAc(
                                                            ogr,
                                                            plaka,
                                                          ),
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    mainAxisAlignment:
                                                        MainAxisAlignment
                                                            .center,
                                                    children: [
                                                      Text(
                                                        ogr.adSoyad,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          fontSize: 12.2,
                                                          color:
                                                              Color(0xFF0F172A),
                                                        ),
                                                      ),
                                                      Text(
                                                        '${ogr.sinif} • ${ogr.koyDurak} • No:${ogr.id}',
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          fontSize: 9.2,
                                                          color:
                                                              Color(0xFF64748B),
                                                        ),
                                                      ),
                                                      const SizedBox(height: 1),
                                                      if (baskaServisteMi)
                                                        Text(
                                                          'SERVİSİ: $buOgrencininPlakasi',
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style:
                                                              const TextStyle(
                                                            fontSize: 9.2,
                                                            fontWeight:
                                                                FontWeight.bold,
                                                            color:
                                                                Colors.indigo,
                                                          ),
                                                        )
                                                      else if (ogr
                                                          .izinli.isNotEmpty)
                                                        Text(
                                                          '📋 İZİNLİ (${ogr.izinli == 'SABAH' ? 'Sabah' : (ogr.izinli == 'AKSAM' ? 'Akşam' : 'Tüm Gün')})',
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style:
                                                              const TextStyle(
                                                            fontSize: 9.2,
                                                            fontWeight:
                                                                FontWeight.bold,
                                                            color: Colors
                                                                .deepPurple,
                                                          ),
                                                        )
                                                      else
                                                        _ogretmenDurumRozeti(
                                                          ogr,
                                                          yokSecili: yokSecili,
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              // SABİT 28px ✕ SÜTUNU (tüm satırlarda jilet gibi aynı hizada!)
                                              SizedBox(
                                                width: 28,
                                                height: 28,
                                                child: yokButonuGoster
                                                    ? Tooltip(
                                                        message: yokSecili
                                                            ? 'Eksik işaretini kaldır'
                                                            : 'Serviste Yok (Eksik)',
                                                        child: InkWell(
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(7),
                                                          onTap: islemYapiliyor
                                                              ? null
                                                              : () =>
                                                                  _servisteYokDegistir(
                                                                    normPlaka,
                                                                    ogr,
                                                                  ),
                                                          child: Container(
                                                            alignment: Alignment
                                                                .center,
                                                            decoration:
                                                                BoxDecoration(
                                                              color: yokSecili
                                                                  ? Colors.red
                                                                      .shade700
                                                                  : const Color(
                                                                      0xFFFEF2F2),
                                                              borderRadius:
                                                                  BorderRadius
                                                                      .circular(
                                                                          7),
                                                              border:
                                                                  Border.all(
                                                                color: Colors
                                                                    .red
                                                                    .shade700,
                                                                width: 1.3,
                                                              ),
                                                            ),
                                                            child: Icon(
                                                              Icons
                                                                  .close_rounded,
                                                              size: 15,
                                                              color: yokSecili
                                                                  ? Colors.white
                                                                  : Colors.red
                                                                      .shade700,
                                                            ),
                                                          ),
                                                        ),
                                                      )
                                                    : const SizedBox.shrink(),
                                              ),
                                              const SizedBox(width: 6),
                                              // SABİT 88px AKSİYON BUTONU SÜTUNU
                                              SizedBox(
                                                width: 88,
                                                height: 28,
                                                child: baskaServisteMi
                                                    ? ElevatedButton(
                                                        style: ElevatedButton
                                                            .styleFrom(
                                                          backgroundColor:
                                                              Colors.indigo,
                                                          foregroundColor:
                                                              Colors.white,
                                                          padding:
                                                              EdgeInsets.zero,
                                                          elevation: 0,
                                                          shape:
                                                              RoundedRectangleBorder(
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                                        7),
                                                          ),
                                                        ),
                                                        onPressed: () {
                                                          final oIndex =
                                                              servisler
                                                                  .indexWhere(
                                                            (s) =>
                                                                normalizePlaka(
                                                                    s.plaka) ==
                                                                normalizePlaka(
                                                                    buOgrencininPlakasi),
                                                          );
                                                          if (oIndex != -1) {
                                                            setState(() {
                                                              seciliServisIndex =
                                                                  oIndex;
                                                              genelAramaController
                                                                  .clear();
                                                              aramaKelimesi =
                                                                  '';
                                                            });
                                                            if (_listeScrollController
                                                                .hasClients) {
                                                              _listeScrollController
                                                                  .jumpTo(0);
                                                            }
                                                          }
                                                        },
                                                        child: const Text(
                                                          'Servise Git',
                                                          style: TextStyle(
                                                            fontSize: 9.2,
                                                            fontWeight:
                                                                FontWeight.w800,
                                                          ),
                                                        ),
                                                      )
                                                    : (ogr.izinli == 'TUM_GUN'
                                                        ? Container(
                                                            alignment: Alignment
                                                                .center,
                                                            decoration:
                                                                BoxDecoration(
                                                              color: const Color(
                                                                  0xFFEDE9FE),
                                                              borderRadius:
                                                                  BorderRadius
                                                                      .circular(
                                                                          7),
                                                            ),
                                                            child: const Text(
                                                              'İZİNLİ',
                                                              style: TextStyle(
                                                                color: Color(
                                                                    0xFF6D28D9),
                                                                fontSize: 9.2,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w800,
                                                              ),
                                                            ),
                                                          )
                                                        : (ogr.adim >= 4
                                                            ? Container(
                                                                alignment:
                                                                    Alignment
                                                                        .center,
                                                                decoration:
                                                                    BoxDecoration(
                                                                  color: const Color(
                                                                      0xFFCCFBF1),
                                                                  borderRadius:
                                                                      BorderRadius
                                                                          .circular(
                                                                              7),
                                                                ),
                                                                child:
                                                                    const Text(
                                                                  '✓ TAMAM',
                                                                  style:
                                                                      TextStyle(
                                                                    color: Color(
                                                                        0xFF0F766E),
                                                                    fontSize:
                                                                        9.2,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w800,
                                                                  ),
                                                                ),
                                                              )
                                                            : ElevatedButton(
                                                                style:
                                                                    ElevatedButton
                                                                        .styleFrom(
                                                                  backgroundColor: sabahIndiKilitli
                                                                      ? Colors
                                                                          .grey
                                                                          .shade400
                                                                      : (ogr.adim %
                                                                                  2 ==
                                                                              0)
                                                                          ? Colors
                                                                              .green
                                                                              .shade700
                                                                          : Colors
                                                                              .blue
                                                                              .shade700,
                                                                  disabledBackgroundColor:
                                                                      Colors
                                                                          .grey
                                                                          .shade300,
                                                                  disabledForegroundColor:
                                                                      Colors
                                                                          .grey
                                                                          .shade700,
                                                                  foregroundColor:
                                                                      Colors
                                                                          .white,
                                                                  elevation: 0,
                                                                  padding: const EdgeInsets
                                                                      .symmetric(
                                                                      horizontal:
                                                                          4),
                                                                  shape:
                                                                      RoundedRectangleBorder(
                                                                    borderRadius:
                                                                        BorderRadius.circular(
                                                                            7),
                                                                  ),
                                                                ),
                                                                onPressed: (islemYapiliyor ||
                                                                        sabahIndiKilitli)
                                                                    ? null
                                                                    : () {
                                                                        _yokSeti(
                                                                                normPlaka)
                                                                            .remove(ogr.id);
                                                                        adimiIlerlet(
                                                                          ogr,
                                                                          plaka,
                                                                        );
                                                                      },
                                                                child: Text(
                                                                  sabahIndiKilitli
                                                                      ? '🔒 2. İndi'
                                                                      : _siradakiButonMetni(
                                                                          ogr.adim,
                                                                        ),
                                                                  maxLines: 1,
                                                                  overflow:
                                                                      TextOverflow
                                                                          .ellipsis,
                                                                  style:
                                                                      const TextStyle(
                                                                    fontSize:
                                                                        9.0,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w800,
                                                                  ),
                                                                ),
                                                              ))),
                                              ),
                                              // SABİT 24px İNCE ⋮ MENÜ SÜTUNU (İzinli, Ara, Sıfırla)
                                              SizedBox(
                                                width: 24,
                                                height: 28,
                                                child: InkWell(
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                  onTap: () =>
                                                      _ogrenciAksiyonMenusuAc(
                                                    ogr,
                                                    baskaServisteMi
                                                        ? buOgrencininPlakasi
                                                        : plaka,
                                                  ),
                                                  child: Icon(
                                                    Icons.more_vert_rounded,
                                                    size: 18,
                                                    color: ogr.izinli.isNotEmpty
                                                        ? Colors.deepPurple
                                                        : const Color(
                                                            0xFF64748B),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }

  Color _kartDurumCizgiRengi(Ogrenci ogr, {bool yokSecili = false}) {
    if (yokSecili || ogr.durum == 'gelmedi' || ogr.durum == 'aksam_gelmedi') {
      return const Color(0xFFDC2626);
    }
    if (ogr.izinli.isNotEmpty) return const Color(0xFF7C3AED);
    if (ogr.adim == 1) return const Color(0xFF0284C7);
    if (ogr.adim == 2) return const Color(0xFFD97706);
    if (ogr.adim == 3) return const Color(0xFF15803D);
    if (ogr.adim >= 4) return const Color(0xFF0F766E);
    return const Color(0xFF94A3B8);
  }

  void _ogrenciAksiyonMenusuAc(Ogrenci ogr, String plaka) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF14110F),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFD4AF37),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                ogr.adSoyad,
                style: const TextStyle(
                  color: Color(0xFFFDE68A),
                  fontWeight: FontWeight.w900,
                  fontSize: 15,
                ),
              ),
              Text(
                'No: ${ogr.id} • ${ogr.sinif} • ${ogr.koyDurak}',
                style: const TextStyle(color: Color(0xFFA8A29E), fontSize: 11),
              ),
              const SizedBox(height: 14),
              ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                tileColor: Colors.white.withAlpha(12),
                leading: const Icon(Icons.event_busy_rounded,
                    color: Colors.purpleAccent),
                title: Text(
                  ogr.izinli.isNotEmpty
                      ? 'İzin Durumunu Düzenle / Kaldır'
                      : 'İzinli İşaretle',
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  if (!islemYapiliyor) izinliPenceresiAc(ogr, plaka);
                },
              ),
              const SizedBox(height: 8),
              ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                tileColor: Colors.white.withAlpha(12),
                leading:
                    const Icon(Icons.phone_rounded, color: Colors.tealAccent),
                title: const Text(
                  'Veli / Öğrenci Ara',
                  style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  akilliAramaPenceresi(
                    context,
                    ogr.adSoyad,
                    ogr.veliTel,
                    ogr.ogrenciTel,
                  );
                },
              ),
              if (ogr.adim > 0) ...[
                const SizedBox(height: 8),
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  tileColor: Colors.white.withAlpha(12),
                  leading: const Icon(Icons.undo_rounded,
                      color: Colors.orangeAccent),
                  title: const Text(
                    'Bugünkü Adımı Sıfırla',
                    style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 13),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    if (!islemYapiliyor) adimiSifirla(ogr, plaka);
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _goreveBaslaGonder() async {
    if (token == null || islemYapiliyor) return;
    setState(() => islemYapiliyor = true);
    final res = await apiPost({
      'token': token,
      'plaka': '-',
      'koy': 'Okul Girişi',
      'adSoyad': seciliOgretmen?.adSoyad ?? 'Nöbetçi',
      'sinif': '-',
      'islem': 'OGRETMEN_GOREVE_BASLADI',
      'yontem': 'Öğretmen Butonu',
      'ogretmen': seciliOgretmen?.adSoyad ?? 'Nöbetçi',
    });
    if (!mounted) return;
    setState(() => islemYapiliyor = false);
    if (res['basarili'] == true) {
      final now = DateTime.now();
      final s = (res['saat'] != null && res['saat'].toString().isNotEmpty)
          ? res['saat'].toString()
          : '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
      setState(() {
        gorevBasladi = true;
        gorevSaati = s;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Colors.green,
          content: Text('Göreve başlama bildirimi müdüre iletildi!'),
        ),
      );
    } else if (res['yetkisiz'] == true) {
      await _yetkisizKontrol(res);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade900,
          content: Text((res['hata'] ?? 'Bildirim gönderilemedi.').toString()),
        ),
      );
    }
  }

  Widget _ustDeriPanel({
    required ServisHatti? aktifServis,
    required int binenSayisi,
    required int inenSayisi,
    required int eveUlasanSayisi,
    required int beklenenSayisi,
  }) {
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(18)),
      child: Container(
        decoration: siyahDeriDekorasyon(
          borderRadius:
              const BorderRadius.vertical(bottom: Radius.circular(18)),
          border: const Border(
            bottom: BorderSide(color: Color(0xAAD4AF37), width: 1.5),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withAlpha(65),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: CustomPaint(
          painter: const _SiyahDeriDokusuPainter(),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(12, kIsWeb ? 12 : 8, 10, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Üst Satır: HD Arslanoğlu Logosu + Nöbetçi + PDF / Yenile / Çıkış
                  Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: const Color(0xFFD4AF37),
                            width: 1.4,
                          ),
                        ),
                        child: ClipOval(
                          child: Image.asset(
                            'assets/arslanoglu_logo.jpg',
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'ARSLANOĞLU SERVİS',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Color(0xFFFDE68A),
                                fontWeight: FontWeight.w900,
                                fontSize: 11.5,
                                letterSpacing: 0.6,
                              ),
                            ),
                            Row(
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: gorevBasladi
                                        ? const Color(0xFF4ADE80)
                                        : const Color(0xFFF59E0B),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    gorevBasladi
                                        ? '${seciliOgretmen?.adSoyad ?? 'Nöbetçi'} ($gorevSaati)'
                                        : '${seciliOgretmen?.adSoyad ?? 'Nöbetçi'} • Görev Bekliyor',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 9.8,
                                      color: Color(0xFFA8A29E),
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (!gorevBasladi)
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: islemYapiliyor ? null : _goreveBaslaGonder,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 5),
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [
                                    Color(0xFFD4AF37),
                                    Color(0xFFB8922A),
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Text(
                                'Göreve Başla',
                                style: TextStyle(
                                  color: Color(0xFF0C0A09),
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (_bekleyenTopluKayitlar.isNotEmpty ||
                          _topluGonderiliyor)
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.teal.shade700,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(
                                  width: 10,
                                  height: 10,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                    color: Colors.white,
                                  ),
                                ),
                                if (_bekleyenTopluKayitlar.isNotEmpty) ...[
                                  const SizedBox(width: 4),
                                  Text(
                                    '${_bekleyenTopluKayitlar.length}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        )
                      else if (_senkronBasariliRozet)
                        const Padding(
                          padding: EdgeInsets.only(right: 4),
                          child: Icon(
                            Icons.cloud_done_rounded,
                            color: Color(0xFF4ADE80),
                            size: 17,
                          ),
                        ),
                      PopupMenuButton<String>(
                        tooltip: 'Resmi MEB PDF Raporları',
                        onSelected: (secim) {
                          if (token == null) return;
                          if (secim == 'gunluk') {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                    'Resmi MEB İmzalı Günlük PDF Hazırlanıyor...'),
                              ),
                            );
                            linkAc(
                              context,
                              '$googleTabloWebhookUrl?islem=pdf_indir&token=$token',
                            );
                          } else if (secim == 'puantaj') {
                            final tr = DateTime.now()
                                .toUtc()
                                .add(const Duration(hours: 3));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                    'MEB Aylık Servis Puantaj PDF Hazırlanıyor...'),
                              ),
                            );
                            linkAc(
                              context,
                              '$googleTabloWebhookUrl?islem=aylik_puantaj_pdf&yil=${tr.year}&ay=${tr.month}&token=$token',
                            );
                          }
                        },
                        itemBuilder: (context) => const [
                          PopupMenuItem(
                            value: 'gunluk',
                            child: Text('📄 Günlük Resmi Yoklama PDF'),
                          ),
                          PopupMenuItem(
                            value: 'puantaj',
                            child: Text('🏛️ MEB Aylık Servis Puantaj PDF'),
                          ),
                        ],
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFFD4AF37), Color(0xFFB8922A)],
                            ),
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: const Text(
                            'PDF',
                            style: TextStyle(
                              color: Color(0xFF0C0A09),
                              fontSize: 9.5,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: yukleniyor ? null : () => verileriYenile(),
                        child: const Padding(
                          padding: EdgeInsets.all(5),
                          child: Icon(Icons.refresh_rounded,
                              color: Color(0xFFE5C158), size: 19),
                        ),
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: ogretmenCikisYap,
                        child: const Padding(
                          padding: EdgeInsets.all(5),
                          child: Icon(Icons.logout_rounded,
                              color: Color(0xFFA8A29E), size: 18),
                        ),
                      ),
                    ],
                  ),
                  if (servisler.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    // Plaka Seçici Kapsüller (Siyah Deri Üst Panel İçinde)
                    SizedBox(
                      height: 28,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        itemCount: servisler.length,
                        itemBuilder: (context, index) {
                          final seciliMi = index == seciliServisIndex;
                          final s = servisler[index];
                          final sDur =
                              servisDurumlari[normalizePlaka(s.plaka)] ?? {};
                          final sayimBekliyor =
                              (sDur['soforSayimSaat'] ?? '').isNotEmpty &&
                                  (sDur['aksamHareket'] ?? '').isEmpty;
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: GestureDetector(
                              onTap: () {
                                setState(() {
                                  seciliServisIndex = index;
                                  genelAramaController.clear();
                                  aramaKelimesi = '';
                                });
                                if (_listeScrollController.hasClients) {
                                  _listeScrollController.jumpTo(0);
                                }
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 11, vertical: 4),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(99),
                                  gradient: seciliMi
                                      ? const LinearGradient(
                                          colors: [
                                            Color(0xFFD4AF37),
                                            Color(0xFFB8922A),
                                          ],
                                        )
                                      : null,
                                  color: seciliMi
                                      ? null
                                      : (sayimBekliyor
                                          ? const Color(0x33F59E0B)
                                          : Colors.white.withAlpha(15)),
                                  border: Border.all(
                                    color: seciliMi
                                        ? const Color(0xFFFDE68A)
                                        : (sayimBekliyor
                                            ? const Color(0xFFF59E0B)
                                            : Colors.white.withAlpha(38)),
                                    width: 1,
                                  ),
                                ),
                                child: Text(
                                  '${sayimBekliyor ? '✋ ' : ''}${s.plaka}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 10.2,
                                    color: seciliMi
                                        ? const Color(0xFF0C0A09)
                                        : const Color(0xFFE7E5E4),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                  if (aktifServis != null) ...[
                    const SizedBox(height: 8),
                    // Modern Küçültülmüş 4'lü Gösterge Şeridi
                    Container(
                      padding: const EdgeInsets.symmetric(
                          vertical: 5, horizontal: 2),
                      decoration: BoxDecoration(
                        color: Colors.white.withAlpha(13),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: const Color(0x52D4AF37),
                          width: 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          _sayacKutusu('Serviste', binenSayisi,
                              const Color(0xFF4ADE80),
                              ayirici: true),
                          _sayacKutusu(
                              'Okulda', inenSayisi, const Color(0xFF60A5FA),
                              ayirici: true),
                          _sayacKutusu(
                              'Eve', eveUlasanSayisi, const Color(0xFF2DD4BF),
                              ayirici: true),
                          _sayacKutusu('Bekleyen', beklenenSayisi,
                              const Color(0xFFFACC15),
                              ayirici: false),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sayacKutusu(
    String baslik,
    int sayi,
    Color renk, {
    bool ayirici = false,
  }) {
    return Expanded(
      child: Container(
        decoration: ayirici
            ? BoxDecoration(
                border: Border(
                  right: BorderSide(color: Colors.white.withAlpha(26), width: 1),
                ),
              )
            : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$sayi',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.05,
                fontWeight: FontWeight.w900,
                color: renk,
              ),
            ),
            const SizedBox(height: 1),
            Text(
              baslik,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 8.5,
                height: 1.05,
                fontWeight: FontWeight.w700,
                color: Color(0xFFA8A29E),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ServisQrTarayiciEkrani extends StatefulWidget {
  final bool sabahMi;
  final String beklenenPlaka;
  final List<ServisHatti> tumServisler;
  final bool qrZorunlu;

  const ServisQrTarayiciEkrani({
    super.key,
    required this.sabahMi,
    required this.beklenenPlaka,
    required this.tumServisler,
    this.qrZorunlu = false,
  });

  @override
  State<ServisQrTarayiciEkrani> createState() => _ServisQrTarayiciEkraniState();
}

class _ServisQrTarayiciEkraniState extends State<ServisQrTarayiciEkrani> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    facing: CameraFacing.back,
  );
  bool _tamamlandi = false;
  bool _flasAcik = false;
  String? _uyariMesaji;
  ServisHatti? _farkliServis;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _qrAlgilandi(BarcodeCapture capture) {
    if (_tamamlandi) return;
    final beklenenNorm = normalizePlaka(widget.beklenenPlaka);

    for (final barcode in capture.barcodes) {
      final ham = (barcode.rawValue ?? '').trim();
      if (ham.isEmpty) continue;

      final temiz = normalizePlaka(
        ham.replaceFirst(RegExp(r'^BALSUYU_SERVIS_', caseSensitive: false), ''),
      );

      if (temiz == beklenenNorm) {
        _tamamlandi = true;
        Navigator.pop(context, {
          'onay': true,
          'qr': true,
          'plaka': widget.beklenenPlaka,
        });
        return;
      }

      final eslesenler = widget.tumServisler
          .where((s) => normalizePlaka(s.plaka) == temiz)
          .toList();
      if (eslesenler.isNotEmpty) {
        final bulunan = eslesenler.first;
        if (_farkliServis?.plaka != bulunan.plaka) {
          setState(() {
            _farkliServis = bulunan;
            _uyariMesaji =
                'Farklı servis okutuldu: ${bulunan.plaka} (Beklenen: ${widget.beklenenPlaka})';
          });
        }
        return;
      }

      setState(() {
        _farkliServis = null;
        _uyariMesaji =
            'Geçersiz QR kod okutuldu. Lütfen servis camındaki veya şoför ekranındaki QR kodu okutunuz.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0D0B0A),
        foregroundColor: const Color(0xFFFDE68A),
        shape: const Border(
          bottom: BorderSide(color: Color(0x8CD4AF37), width: 1.2),
        ),
        title: Text(
          widget.sabahMi
              ? 'Sabah QR Tarama (${widget.beklenenPlaka})'
              : 'Akşam QR Tarama (${widget.beklenenPlaka})',
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            icon: Icon(
              _flasAcik ? Icons.flash_on : Icons.flash_off,
              color: Colors.amberAccent,
            ),
            tooltip: 'Flaş',
            onPressed: () async {
              try {
                await _controller.toggleTorch();
                if (mounted) setState(() => _flasAcik = !_flasAcik);
              } catch (_) {}
            },
          ),
          IconButton(
            icon: const Icon(Icons.cameraswitch_rounded,
                color: Colors.tealAccent),
            tooltip: 'Kamerayı Değiştir',
            onPressed: () async {
              try {
                await _controller.switchCamera();
              } catch (_) {}
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _qrAlgilandi,
            errorBuilder: (context, error) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.videocam_off_rounded,
                          color: Colors.redAccent, size: 52),
                      const SizedBox(height: 12),
                      const Text(
                        'Kamera Açılamadı',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Lütfen tarayıcı/uygulama kamera iznine "İzin Ver" deyiniz.\n'
                        'iPhone kullanıyorsanız linki WhatsApp içinden değil doğrudan Safari\'den (https://) açınız.\n'
                        '(${error.errorCode.name})',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.tealAccent, width: 3),
                borderRadius: BorderRadius.circular(18),
              ),
            ),
          ),
          Positioned(
            top: 16,
            left: 16,
            right: 16,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.black.withAlpha(180),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.tealAccent.withAlpha(120)),
              ),
              child: Text(
                'Beklenen Servis: ${widget.beklenenPlaka}\nServis QR kodunu yeşil çerçevenin içine tutunuz.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 20,
            left: 16,
            right: 16,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_uyariMesaji != null)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: (_farkliServis != null
                              ? Colors.amber.shade900
                              : Colors.red.shade900)
                          .withAlpha(220),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      children: [
                        Text(
                          _uyariMesaji!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (_farkliServis != null) ...[
                          const SizedBox(height: 8),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.teal.shade700,
                              foregroundColor: Colors.white,
                            ),
                            icon: const Icon(Icons.check_circle, size: 16),
                            label: Text(
                              '${_farkliServis!.plaka} Servisini Onayla',
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold),
                            ),
                            onPressed: () {
                              _tamamlandi = true;
                              Navigator.pop(context, {
                                'onay': true,
                                'qr': true,
                                'servis': _farkliServis,
                              });
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                if (widget.qrZorunlu)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withAlpha(200),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.amberAccent),
                    ),
                    child: const Text(
                      '🔒 Akşam hareket onayı için servis camındaki veya şoför ekranındaki Yedek QR kodunun okutulması zorunludur.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.amberAccent,
                        fontWeight: FontWeight.bold,
                        fontSize: 11.5,
                      ),
                    ),
                  )
                else
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      backgroundColor: Colors.black.withAlpha(180),
                      foregroundColor: Colors.amberAccent,
                      side: const BorderSide(color: Colors.amberAccent),
                      minimumSize: const Size(double.infinity, 44),
                    ),
                    icon: const Icon(Icons.touch_app_rounded, size: 18),
                    label: const Text(
                      'Kamera Okumuyor — Manuel Onayla',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                    ),
                    onPressed: () {
                      _tamamlandi = true;
                      Navigator.pop(context, {
                        'onay': true,
                        'qr': false,
                        'plaka': widget.beklenenPlaka,
                      });
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Widget mebLogoRozeti() {
  return Container(
    width: 32,
    height: 32,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: const Color(0xFFE30A17),
      border: Border.all(color: Colors.white, width: 1.2),
    ),
    child: const Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.local_fire_department_rounded,
            color: Colors.white, size: 13),
        Text(
          'MEB',
          style: TextStyle(
            color: Colors.white,
            fontSize: 7,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.5,
          ),
        ),
      ],
    ),
  );
}

Widget arslanogluGroupFooter() {
  return Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 14),
    decoration: BoxDecoration(
      color: const Color(0xFF0D0B0A),
      border: Border(
        top: BorderSide(color: const Color(0xFFD4AF37).withAlpha(115)),
      ),
    ),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0xFFD4AF37), width: 1.1),
          ),
          child: ClipOval(
            child: Image.asset(
              'assets/arslanoglu_logo.jpg',
              fit: BoxFit.cover,
            ),
          ),
        ),
        const SizedBox(width: 7),
        const Text(
          'ARSLANOĞLU GROUP',
          style: TextStyle(
            color: Color(0xFFD4AF37),
            fontWeight: FontWeight.w900,
            fontSize: 9.5,
            letterSpacing: 1.6,
          ),
        ),
        const SizedBox(width: 10),
        Container(height: 11, width: 1, color: Colors.white24),
        const SizedBox(width: 10),
        Text(
          'Yazılım & Yönetim',
          style: TextStyle(fontSize: 9.5, color: Colors.grey.shade400),
        ),
      ],
    ),
  );
}
