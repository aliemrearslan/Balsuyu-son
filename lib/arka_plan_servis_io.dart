import 'dart:convert';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';
import 'main.dart' show BildirimYoneticisi, googleTabloWebhookUrl;

const String _arkaPlanGorevId = 'balsuyu_arka_plan_bildirim_gorevi';
const String _arkaPlanGorevAdi = 'balsuyuBildirimKontrol';

@pragma('vm:entry-point')
void balsuyuArkaPlanCallback() {
  Workmanager().executeTask((task, inputData) async {
    try {
      WidgetsFlutterBinding.ensureInitialized();
      await BildirimYoneticisi.baslat(izinIste: false);

      final prefs = await SharedPreferences.getInstance();
      final aktifRol = (prefs.getString('balsuyu_aktif_rol') ?? '').trim();
      final plaka = (prefs.getString('balsuyu_ogr_plaka') ?? '').trim();
      final nobetGunu = (prefs.getString('balsuyu_nobet_gunu') ?? '').trim();
      final ogrenciKayitli =
          (prefs.getString('balsuyu_ogr_no') ?? '').trim().isNotEmpty;
      final ogretmenKayitli =
          (prefs.getString('balsuyu_ogretmen_ad') ?? '').trim().isNotEmpty;

      if (aktifRol.isEmpty && !ogrenciKayitli && !ogretmenKayitli) {
        return true;
      }

      final uri = Uri.parse(googleTabloWebhookUrl).replace(
        queryParameters: {
          'islem': 'bildirim_kontrol',
          if (plaka.isNotEmpty) 'plaka': plaka,
        },
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return true;

      final decoded = jsonDecode(res.body);
      if (decoded is! Map || decoded['basarili'] != true) return true;

      final rawDuyuru = decoded['duyuru'];
      if (rawDuyuru is Map) {
        await BildirimYoneticisi.duyuruKontrolEtVeBildir(
          Map<String, dynamic>.from(rawDuyuru),
        );
      }

      final rawSrvDurum = decoded['servisDurumu'];
      if (plaka.isNotEmpty && rawSrvDurum is Map) {
        final srvMap = <String, String>{};
        rawSrvDurum.forEach((k, v) {
          srvMap[k.toString()] = (v ?? '').toString();
        });
        await BildirimYoneticisi.soforUyariKontrolEtVeBildir(plaka, srvMap);
        if (aktifRol == 'sofor') {
          await BildirimYoneticisi.hareketOnayiKontrolEtVeBildir(plaka, srvMap);
        }
      }

      final rawSaat = decoded['saatAyarlari'];
      final saatMap = rawSaat is Map
          ? Map<String, dynamic>.from(rawSaat)
          : <String, dynamic>{};
      if (aktifRol == 'ogrenci' || (aktifRol.isEmpty && ogrenciKayitli)) {
        await BildirimYoneticisi.ogrenciBildirimleriniPlanla(saatMap);
      } else if (aktifRol == 'ogretmen' && nobetGunu.isNotEmpty) {
        await BildirimYoneticisi.nobetciBildiriminiPlanla(nobetGunu, saatMap);
      }
    } catch (_) {}
    return true;
  });
}

Future<void> arkaPlanBildirimServisiniBaslat() async {
  if (kIsWeb) return;
  try {
    if (!Platform.isAndroid) return;
    await Workmanager().initialize(balsuyuArkaPlanCallback);
    await Workmanager().registerPeriodicTask(
      _arkaPlanGorevId,
      _arkaPlanGorevAdi,
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected),
    );
  } catch (_) {}
}
